import AppKit
import Combine

/// A coding agent's turn, a command, or a message sent with `island`.
struct Job: Identifiable, Equatable {
    enum State: Equatable { case working, needsYou, done, failed }

    let id: String
    let source: JobMessage.Source
    var title: String
    var startedAt: Date
    var updatedAt: Date
    /// What it was asked to do.
    var task: String?
    var result: String?
    var failed = false
    var finished = false
    var progress: Double?
    var requests: [Request] = []
    var bundleID: String?
    var tty: String?
    var pid: Int32?
    /// A permission request that the notch can answer right now.
    var answerable = false

    /// Something only the user can answer. Subagents can each have one open.
    struct Request: Equatable {
        let subagent: String?
        var text: String
        let askedAt: Date
    }

    /// The card asking whether a tool may show jobs here.
    static func approvalID(_ tool: String) -> String { "approve:" + tool }
    var approvalTool: String? { id.hasPrefix("approve:") ? String(id.dropFirst("approve:".count)) : nil }

    var state: State {
        if finished { return failed ? .failed : .done }
        return requests.isEmpty ? .working : .needsYou
    }

    var isAgent: Bool { source == .claude || source == .codex }
    private var agentName: String { source == .claude ? "Claude" : "Codex" }

    var icon: String {
        switch state {
        case .working: "terminal"
        case .needsYou: "exclamationmark.bubble"
        case .done: source == .note ? "bell" : "checkmark.circle"
        case .failed: "xmark.circle"
        }
    }

    /// Shown beside the title.
    func status(at now: Date, seconds: Bool = false) -> String {
        switch state {
        case .working: progress.map { "\(Int($0 * 100))%" } ?? elapsed(at: now, seconds: seconds)
        case .needsYou: "Needs you"
        case .done: source == .note ? "" : "Done"
        case .failed: "Failed"
        }
    }

    var detail: String? {
        switch state {
        case .working: isAgent ? [agentName, task].compactMap { $0 }.joined(separator: " · ") : nil
        case .needsYou: requests.first?.text
        case .done, .failed: result ?? (isAgent ? agentName : nil)
        }
    }

    func elapsed(at now: Date, seconds showsSeconds: Bool = false) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        if seconds < 60 { return "\(seconds)s" }
        let time = seconds < 3600 ? "\(seconds / 60)m" : "\(seconds / 3600)h \(seconds / 60 % 60)m"
        return showsSeconds ? time + " \(seconds % 60)s" : time
    }

    func isUrgent(at now: Date) -> Bool {
        state == .needsYou || (finished && now.timeIntervalSince(updatedAt) < 60)
    }
}

@MainActor
final class IslandJobs: ObservableObject {
    @Published private(set) var jobs: [Job] = []
    /// Closed from the island. The commands and agents themselves keep running.
    @Published private(set) var hiddenIDs: Set<Job.ID> = []
    /// A job that needs the user or has finished while they were in another app.
    let alerts = PassthroughSubject<Job, Never>()

    private var listener: DispatchSourceRead?
    private var ticker: Timer?
    private var visitedAt: [String: Date] = [:]
    var frontmostApp: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    /// Tools the user has allowed or refused to show jobs here. Kept on this Mac.
    @Published private(set) var allowedTools: Set<String>
    @Published private(set) var refusedTools: Set<String>
    /// Messages from tools that haven't been allowed yet, held until the user decides.
    private var held: [String: [JobMessage]] = [:]
    /// Permission requests waiting for an answer from the notch, by job.
    private var replies: [Job.ID: Reply] = [:]
    private struct Reply { let descriptor: Int32; let watch: DispatchSourceRead }
    private let defaults: UserDefaults
    private static let allowedKey = "integrations.allowed"
    private static let refusedKey = "integrations.refused"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allowedTools = Set(defaults.stringArray(forKey: Self.allowedKey) ?? [])
        refusedTools = Set(defaults.stringArray(forKey: Self.refusedKey) ?? [])
    }

    static let visibleLimit = 4

    /// Oldest first, so rows never trade places. Running jobs make way when there are too many.
    var visible: [Job] { visibleJobs(activeOnly: false) }

    func visibleJobs(activeOnly: Bool) -> [Job] {
        let shown = activeOnly ? shown.filter { !$0.finished } : shown
        let extra = shown.count - Self.visibleLimit
        guard extra > 0 else { return shown }
        let left = Set(shown.filter { $0.state == .working }.suffix(extra).map(\.id))
        return Array(shown.filter { !left.contains($0.id) }.suffix(Self.visibleLimit))
    }

    /// Everything that hasn't been hidden.
    var shown: [Job] { jobs.filter { !hiddenIDs.contains($0.id) } }
    var hiddenJobs: [Job] { jobs.filter { hiddenIDs.contains($0.id) } }

    /// Stops showing a job, including anything it would alert about later. A finished job is simply cleared.
    func hide(_ job: Job) {
        // Not now: the tool's question goes, and it can ask again later.
        if let tool = job.approvalTool {
            held[tool] = nil
            jobs.removeAll { $0.id == job.id }
            return
        }
        if job.finished { jobs.removeAll { $0.id == job.id } } else { hiddenIDs.insert(job.id) }
    }

    func showHidden(_ job: Job) { hiddenIDs.remove(job.id) }

    /// The job the compact bar stands for.
    var foremost: Job? {
        let shown = shown
        return shown.first { $0.state == .needsYou } ?? shown.last { $0.finished } ?? shown.first
    }

    // MARK: Messages

    private var enabled = true

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            listen()
        } else {
            listener?.cancel()
            listener = nil
            ticker?.invalidate()
            ticker = nil
            for id in Array(replies.keys) { endReply(id) }
            held.removeAll()
            jobs = []
            hiddenIDs = []
        }
    }

    func receive(_ received: JobMessage) {
        guard enabled else { return }
        let message = received.bounded()
        if let tool = message.tool, !allowedTools.contains(tool) {
            hold(message, from: tool)
            return
        }
        // Anything but a new permission request means Claude carried on, so its waiting hook is no longer needed.
        if message.awaitsAnswer != true { endReply(message.id) }
        let now = Date()
        let index = jobs.firstIndex { $0.id == message.id }
        if message.event == .ended {
            if let index { jobs.remove(at: index) }
            hiddenIDs.remove(message.id)
            return
        }
        // Nothing is known about this job, so there is nothing to resolve.
        if index == nil, message.event == .answered || (message.event == .active && message.subagent != nil) { return }

        var job = index.map { jobs[$0] } ?? Job(id: message.id, source: message.source, title: message.title ?? "Command",
                                                startedAt: now, updatedAt: now)
        let previous = job
        job.title = message.title ?? job.title
        job.bundleID = message.bundleID ?? job.bundleID
        job.tty = message.tty ?? job.tty
        job.pid = message.pid ?? job.pid
        job.progress = message.progress
        job.updatedAt = now

        switch message.event {
        case .working:
            if job.finished || job.isAgent { job.startedAt = now }
            job.task = message.detail
            restart(&job)
            job.requests = []
        case .active:
            job.requests.removeAll { $0.subagent == message.subagent }
            // A subagent can outlive its turn without restarting it.
            if message.subagent == nil, job.finished {
                job.startedAt = now
                restart(&job)
            }
        case .needsYou:
            if job.finished { restart(&job) }
            if let open = job.requests.firstIndex(where: { $0.subagent == message.subagent }) {
                if let text = message.detail, text != job.requests[open].text {
                    job.requests[open] = .init(subagent: message.subagent, text: text, askedAt: now)
                }
            } else if message.detail != nil || job.requests.isEmpty {
                job.requests.append(.init(subagent: message.subagent,
                                          text: message.detail ?? "It’s waiting for your answer", askedAt: now))
            }
        case .answered:
            job.requests.removeAll { $0.subagent == message.subagent }
        case .done, .failed:
            job.finished = true
            job.failed = message.event == .failed
            job.result = message.detail
            job.requests = []
        case .ended: break
        }

        // A hidden job leaves quietly. An agent stays hidden if its session goes on to something else.
        if job.finished, hiddenIDs.contains(job.id) {
            if let index { jobs.remove(at: index) }
            if !job.isAgent { hiddenIDs.remove(job.id) }
            return
        }
        job.answerable = replies[job.id] != nil
        if let index { jobs[index] = job } else { jobs.append(job) }
        startTicking()
        let asked = job.state == .needsYou && job.requests != previous.requests
        let ended = job.finished && (index == nil || !previous.finished)
        if asked || ended { announce(job) }
    }

    private func restart(_ job: inout Job) {
        job.finished = false
        job.failed = false
        job.result = nil
    }

    /// Waits a moment, because an agent can settle a request or carry on by itself.
    private func announce(_ job: Job) {
        guard job.source != .note else { return alerts.send(job) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, let current = self.jobs.first(where: { $0.id == job.id }),
                  current.state == job.state, current.requests == job.requests,
                  !self.hiddenIDs.contains(job.id), !self.isInFront(current) else { return }
            self.alerts.send(current)
        }
    }

    private func isInFront(_ job: Job) -> Bool {
        job.bundleID != nil && job.bundleID == frontmostApp()
    }

    // MARK: Upkeep

    private func startTicking() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tidy() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tidy(now: Date = .now) {
        var remaining = jobs
        for job in jobs where isInFront(job) { visitedAt[job.id] = now }
        remaining.removeAll { job in
            let age = now.timeIntervalSince(job.updatedAt)
            if job.finished {
                // Its result is in the app the user is looking at.
                return age > 1800 || (age > 8 && job.source != .note && isInFront(job))
            }
            if let pid = job.pid { return !Processes.isRunning(pid) }
            return age > 600
        }
        for index in remaining.indices {
            // Agents don't report an approval, only the finished command. Once the user has been
            // to the terminal and a new command is running, they must have said yes.
            guard let request = remaining[index].requests.first, let pid = remaining[index].pid,
                  let visited = visitedAt[remaining[index].id], visited > request.askedAt,
                  Processes.hasShell(under: pid, startedAfter: request.askedAt, runningFor: 1.5) else { continue }
            remaining[index].requests.removeFirst()
        }
        if remaining != jobs { jobs = remaining }
        // A tool's held messages go with its question, and a reply goes with its job.
        let asking = Set(jobs.compactMap(\.approvalTool))
        held = held.filter { asking.contains($0.key) }
        for id in Array(replies.keys) where !jobs.contains(where: { $0.id == id }) { endReply(id) }
        visitedAt = visitedAt.filter { entry in jobs.contains { $0.id == entry.key } }
        if jobs.isEmpty {
            ticker?.invalidate()
            ticker = nil
        }
    }

    /// Finished jobs leave once the user has seen them in the dashboard.
    func clearFinished() {
        if jobs.contains(where: \.finished) { jobs.removeAll(where: \.finished) }
    }

    // MARK: Opening the terminal

    func canOpen(_ job: Job) -> Bool { job.bundleID != nil }

    func open(_ job: Job) {
        if job.finished { jobs.removeAll { $0.id == job.id } }
        guard let bundleID = job.bundleID,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        app.activate()
        guard bundleID == "com.apple.Terminal", let tty = job.tty else { return }
        // Runs separately so the first permission prompt doesn't freeze the island.
        let script = Process()
        script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        script.arguments = ["-e", """
            on run {target}
                tell application "Terminal"
                    repeat with w in windows
                        repeat with t in tabs of w
                            if tty of t is target then
                                set selected of t to true
                                set miniaturized of w to false
                                set index of w to 1
                                return
                            end if
                        end repeat
                    end repeat
                end tell
            end run
            """, tty]
        script.standardError = FileHandle.nullDevice
        try? script.run()
    }

    // MARK: Tools and answers

    /// A tool that hasn't been allowed gets one card asking. Its messages wait behind that card.
    private func hold(_ message: JobMessage, from tool: String) {
        guard !refusedTools.contains(tool) else { return }
        var waiting = held[tool] ?? []
        waiting.append(message)
        held[tool] = Array(waiting.suffix(10))
        let id = Job.approvalID(tool)
        guard !jobs.contains(where: { $0.id == id }) else { return }
        let now = Date()
        var job = Job(id: id, source: .command, title: tool, startedAt: now, updatedAt: now)
        job.requests = [.init(subagent: nil, text: "Allow \(tool) to show jobs here?", askedAt: now)]
        jobs.append(job)
        startTicking()
        announce(job)
    }

    /// The user's answer about a tool. Its held messages show if it's allowed, and are dropped if it's refused.
    func decide(_ tool: String, allow: Bool) {
        if allow {
            allowedTools.insert(tool)
            defaults.set(Array(allowedTools), forKey: Self.allowedKey)
        } else {
            refusedTools.insert(tool)
            defaults.set(Array(refusedTools), forKey: Self.refusedKey)
        }
        let waiting = held.removeValue(forKey: tool) ?? []
        jobs.removeAll { $0.id == Job.approvalID(tool) }
        if allow { for message in waiting { receive(message) } }
    }

    /// Answers a permission request. The hook that asked gets the answer, and Claude Code goes on with it.
    func answer(_ job: Job, allow: Bool) {
        guard replies[job.id] != nil else { return }
        endReply(job.id, line: #"{"behavior":"\#(allow ? "allow" : "deny")"}"# + "\n")
        if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index].requests = [] }
    }

    /// Keeps the connection so the answer can go back to the hook. When the hook closes, its prompt is Claude Code's again.
    private func holdAnswer(_ client: Int32, for message: JobMessage) {
        guard enabled else { close(client); return }
        receive(message)
        endReply(message.id)
        let watch = DispatchSource.makeReadSource(fileDescriptor: client, queue: .main)
        watch.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                // Readable with nothing to read means the hook has gone.
                var byte: UInt8 = 0
                if recv(client, &byte, 1, MSG_PEEK) == 0 { self?.endReply(message.id) }
            }
        }
        watch.setCancelHandler { close(client) }
        replies[message.id] = Reply(descriptor: client, watch: watch)
        watch.resume()
        setAnswerable(message.id, true)
    }

    private func endReply(_ id: Job.ID, line: String? = nil) {
        guard let reply = replies.removeValue(forKey: id) else { return }
        if let line { _ = line.withCString { write(reply.descriptor, $0, strlen($0)) } }
        reply.watch.cancel()
        setAnswerable(id, false)
    }

    private func setAnswerable(_ id: Job.ID, _ flag: Bool) {
        if let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].answerable != flag { jobs[index].answerable = flag }
    }

    // MARK: Socket

    func listen(at path: String = JobMessage.socketPath) {
        let folder = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        guard server >= 0 else { return }
        guard JobMessage.withAddress(path, { bind(server, $0, $1) }) == 0,
              chmod(path, 0o600) == 0, Darwin.listen(server, 32) == 0 else {
            close(server)
            return
        }
        _ = fcntl(server, F_SETFL, O_NONBLOCK)
        // One serial queue keeps messages in the order they were sent.
        let source = DispatchSource.makeReadSource(fileDescriptor: server, queue: DispatchQueue(label: "MatchIsland.jobs"))
        source.setEventHandler { [weak self] in
            while case let client = accept(server, nil, nil), client >= 0 {
                let message = Self.read(client)
                if let message, message.awaitsAnswer == true {
                    // The connection stays open for the answer, so the main queue takes it over.
                    var on: Int32 = 1
                    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                    DispatchQueue.main.async { self?.holdAnswer(client, for: message) }
                    continue
                }
                close(client)
                if let message { DispatchQueue.main.async { self?.receive(message) } }
            }
        }
        source.setCancelHandler { close(server) }
        source.resume()
        listener = source
    }

    nonisolated private static func read(_ client: Int32) -> JobMessage? {
        _ = fcntl(client, F_SETFL, 0)
        var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while data.count < 65_536 {
            let count = Darwin.read(client, &buffer, buffer.count)
            guard count > 0 else { break }
            data.append(contentsOf: buffer[..<count])
            // A message ends with a newline, which lets a permission request keep its connection open.
            if data.contains(10) { break }
        }
        return try? JSONDecoder().decode(JobMessage.self, from: data)
    }
}
