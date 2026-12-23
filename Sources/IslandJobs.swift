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

    /// Something only the user can answer. Subagents can each have one open.
    struct Request: Equatable {
        let subagent: String?
        var text: String
        let askedAt: Date
    }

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

    static let visibleLimit = 4

    /// Oldest first, so rows never trade places. Running jobs make way when there are too many.
    var visible: [Job] {
        let shown = shown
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
        if job.finished { jobs.removeAll { $0.id == job.id } } else { hiddenIDs.insert(job.id) }
    }

    func showHidden(_ job: Job) { hiddenIDs.remove(job.id) }

    /// The job the compact bar stands for.
    var foremost: Job? {
        let shown = shown
        return shown.first { $0.state == .needsYou } ?? shown.last { $0.finished } ?? shown.first
    }

    // MARK: Messages

    func receive(_ message: JobMessage) {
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
        }
        return try? JSONDecoder().decode(JobMessage.self, from: data)
    }
}
