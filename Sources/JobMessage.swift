import Foundation

/// What the `island` command tells the app. Shared by both.
struct JobMessage: Codable, Equatable {
    enum Source: String, Codable { case claude, codex, command, note }

    enum Event: String, Codable {
        /// Started, or was given something new to do.
        case working
        /// Made progress, so it is no longer waiting on the user.
        case active
        case needsYou
        /// The user answered.
        case answered
        case done, failed
        /// Gone, with nothing to report.
        case ended
    }

    var id: String
    var source: Source
    var event: Event
    var title: String?
    var detail: String?
    /// Set when this came from a subagent rather than the main conversation.
    var subagent: String?
    var progress: Double?
    var bundleID: String?
    var tty: String?
    var pid: Int32?
    /// The tool that sent this. The user decides once whether it may show jobs here.
    var tool: String?
    /// A permission request: the sender keeps its connection open for an answer, `allow` or `deny`.
    var awaitsAnswer: Bool?

    /// Limits what a tool can put on the island. A message is a line or two, not a document, and a tool's
    /// values are shown as they are, so they're kept short and in range here.
    func bounded() -> JobMessage {
        var copy = self
        copy.id = String(id.prefix(200))
        copy.title = title.map { String($0.prefix(120)) }
        copy.detail = detail.map { String($0.prefix(300)) }
        copy.subagent = subagent.map { String($0.prefix(120)) }
        copy.tool = tool.map { String($0.prefix(120)) }
        copy.progress = progress.map { min(max($0, 0), 1) }
        return copy
    }

    static var socketPath: String {
        ProcessInfo.processInfo.environment["MATCH_ISLAND_SOCKET"]
            ?? NSHomeDirectory() + "/Library/Application Support/Match Island/island.sock"
    }

    /// Calls `body` with a Unix socket address, or returns nil if the path is too long for one.
    static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            bytes.withUnsafeBytes { target.copyMemory(from: $0) }
        }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}

enum Processes {
    static func info(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    static func isShell(_ info: kinfo_proc) -> Bool {
        var info = info
        let name = withUnsafeBytes(of: &info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return ["sh", "bash", "zsh", "dash", "fish"].contains(name.trimmingCharacters(in: ["-"]))
    }

    static func isRunning(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// Whether `pid` has a shell that started after `date` and has been running for at least `seconds`.
    static func hasShell(under pid: pid_t, startedAfter date: Date, runningFor seconds: TimeInterval) -> Bool {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(bitPattern: getuid())]
        var size = 0
        guard sysctl(&query, 4, nil, &size, nil, 0) == 0 else { return false }
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 16)
        size = list.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&query, 4, &list, &size, nil, 0) == 0 else { return false }
        return list.prefix(size / MemoryLayout<kinfo_proc>.stride).contains { info in
            guard info.kp_eproc.e_ppid == pid, isShell(info) else { return false }
            let time = info.kp_proc.p_un.__p_starttime
            let started = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
            return started > date && Date().timeIntervalSince(started) >= seconds
        }
    }
}
