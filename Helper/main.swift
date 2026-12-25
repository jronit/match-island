import Foundation

// The `island` command. Scripts use it directly, and coding agents call it from their hooks.

let usage = """
    Usage:
      island <message>                      Show a message in Match Island
      island run [--title <name>] <command> Run a command and alert when it finishes
      island progress <0-100> <name>        Show progress; 100 finishes it
      island --tool <name> <message>        Same, from a tool the user allows first
      island hooks claude|codex             Print the hooks that connect a coding agent
    """

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

/// Connects to the app. Nil if it isn't running.
func connectToApp() -> Int32? {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    // Never hold up an agent or a script for long.
    var timeout = timeval(tv_sec: 0, tv_usec: 300_000)
    setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var on: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    guard JobMessage.withAddress(JobMessage.socketPath, { connect(descriptor, $0, $1) }) == 0 else {
        close(descriptor)
        return nil
    }
    return descriptor
}

/// Writes one message, ended by a newline, which is how the app knows it has all of it.
func writeLine(_ data: Data, to descriptor: Int32) -> Bool {
    let line = data + Data([10])
    return line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) } == line.count
}

@discardableResult
func send(_ message: JobMessage) -> Bool {
    guard let data = try? JSONEncoder().encode(message), let descriptor = connectToApp() else { return false }
    defer { close(descriptor) }
    return writeLine(data, to: descriptor)
}

/// How long a permission request waits for an answer from the notch. Claude Code's own prompt takes over after that.
let replyTimeout = Int(ProcessInfo.processInfo.environment["MATCH_ISLAND_REPLY_TIMEOUT"] ?? "") ?? 100

/// Sends a permission request and waits for `allow` or `deny`. Returns the hook's output, or nil to leave the decision
/// to Claude Code.
func ask(_ message: JobMessage) -> String? {
    guard let data = try? JSONEncoder().encode(message), let descriptor = connectToApp() else { return nil }
    defer { close(descriptor) }
    // The connection stays open for the answer.
    guard writeLine(data, to: descriptor) else { return nil }
    var timeout = timeval(tv_sec: replyTimeout, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    var reply = Data(), byte: UInt8 = 0
    while read(descriptor, &byte, 1) == 1, byte != 10 { reply.append(byte) }
    guard let answer = try? JSONSerialization.jsonObject(with: reply) as? [String: String],
          let behavior = answer["behavior"], behavior == "allow" || behavior == "deny" else { return nil }
    var decision: [String: Any] = ["behavior": behavior]
    if behavior == "deny" { decision["message"] = "Denied in Match Island" }
    let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
    return (try? JSONSerialization.data(withJSONObject: output, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) }
}

// MARK: - Where this was started

func ttyPath(of pid: pid_t) -> String? {
    guard let device = Processes.info(pid)?.kp_eproc.e_tdev, device != -1,
          let name = devname(device, S_IFCHR) else { return nil }
    let path = "/dev/" + String(cString: name)
    return path.hasPrefix("/dev/tty") ? path : nil
}

/// The agent that ran this hook: the nearest parent that isn't the hook's own shell.
func agentPID() -> pid_t? {
    var pid = getppid()
    while pid > 1, let info = Processes.info(pid) {
        if !Processes.isShell(info) { return pid }
        pid = info.kp_eproc.e_ppid
    }
    return nil
}

let appID = ProcessInfo.processInfo.environment["__CFBundleIdentifier"]

// MARK: - Wording

func shortened(_ text: String?, to limit: Int = 200) -> String? {
    guard let text else { return nil }
    let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        .first { $0.contains(where: \.isLetter) && !$0.hasPrefix("```") && !$0.hasPrefix("|") }
    guard var line else { return nil }
    line = line.replacingOccurrences(of: #"^(#+|[-*>]|\d+\.)\s+"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
    return line.count > limit ? line.prefix(limit - 1) + "…" : line
}

/// What an agent is asking for, in a sentence.
func request(_ agent: String, tool: String, input: [String: Any]) -> String {
    func file(_ key: String) -> String? { (input[key] as? String).map { ($0 as NSString).lastPathComponent } }
    switch tool {
    case "AskUserQuestion":
        let questions = input["questions"] as? [[String: Any]]
        return shortened(questions?.first?["question"] as? String) ?? "\(agent) has a question"
    case "ExitPlanMode": return "\(agent) has a plan for you to review"
    case "Bash":
        if let reason = shortened(input["description"] as? String) { return "\(agent) wants permission: \(reason)" }
        return "\(agent) wants to run \(shortened(input["command"] as? String, to: 120) ?? "a command")"
    case "Edit", "Write", "MultiEdit", "NotebookEdit":
        return "\(agent) wants to edit \(file("file_path") ?? file("notebook_path") ?? "a file")"
    case "apply_patch": return "\(agent) wants to edit files"
    case "Read": return "\(agent) wants to read \(file("file_path") ?? "a file")"
    case "WebFetch":
        return "\(agent) wants to open \((input["url"] as? String).flatMap { URL(string: $0)?.host } ?? "a web page")"
    default:
        let name = tool.hasPrefix("mcp__") ? tool.components(separatedBy: "__").dropFirst().joined(separator: " ") : tool
        return "\(agent) wants to use \(name.replacingOccurrences(of: "_", with: " "))"
    }
}

// MARK: - Hooks

func hookMessage(_ input: [String: Any], source: JobMessage.Source) -> JobMessage? {
    guard let session = input["session_id"] as? String, let event = input["hook_event_name"] as? String else { return nil }
    let agent = source == .claude ? "Claude" : "Codex"
    let tool = input["tool_name"] as? String ?? ""
    let folder = (input["cwd"] as? String).map { ($0 as NSString).lastPathComponent }
    let pid = agentPID()
    var message = JobMessage(id: "\(source.rawValue):\(session)", source: source, event: .active, title: folder,
                             subagent: input["agent_id"] as? String, bundleID: appID,
                             tty: pid.flatMap(ttyPath), pid: pid)
    switch event {
    case "UserPromptSubmit":
        message.event = .working
        // Skips wrappers around pasted text and messages the agent sends itself.
        let prompt = (input["prompt"] as? String)?.split(whereSeparator: \.isNewline)
            .first { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("<") }
        message.detail = shortened(prompt.map(String.init))
    case "PreToolUse", "PermissionRequest":
        message.event = .needsYou
        message.awaitsAnswer = event == "PermissionRequest"
        message.detail = request(agent, tool: tool, input: input["tool_input"] as? [String: Any] ?? [:])
    case "PostToolUse", "PostToolBatch":
        message.event = .active
    case "Notification":
        switch input["notification_type"] as? String {
        case "permission_prompt", "elicitation_dialog", "elicitation_url_dialog":
            message.event = .needsYou
            // No detail: the app keeps the more specific request if it already has one.
        case "elicitation_response", "elicitation_complete": message.event = .answered
        default: return nil
        }
    case "SubagentStop":
        guard message.subagent != nil else { return nil }
        message.event = .answered
    case "Stop":
        message.subagent = nil
        // Subagents will wake the session again, so it isn't finished. A dev server left running is fine.
        let running = (input["background_tasks"] as? [[String: Any]] ?? []).contains {
            ["subagent", "workflow", "teammate", "cloud session"].contains($0["type"] as? String ?? "")
        }
        message.event = running ? .active : .done
        message.detail = running ? nil : shortened(input["last_assistant_message"] as? String)
    case "StopFailure":
        message.subagent = nil
        message.event = .failed
        message.detail = shortened(input["last_assistant_message"] as? String) ?? "\(agent) stopped with an error"
    case "Interrupt":
        message.event = .ended
    case "SessionEnd":
        // A scripted run ends by itself right after its result, which should stay visible.
        let reason = input["reason"] as? String
        guard reason != "other" else { return nil }
        message.event = .ended
    default: return nil
    }
    return message
}

func hooks(for source: JobMessage.Source) -> String {
    let command = "[ ! -x \"$HOME/.local/bin/island\" ] || \"$HOME/.local/bin/island\" hook \(source.rawValue)"
    let events: [(String, String?)] = source == .claude ? [
        ("UserPromptSubmit", nil), ("PreToolUse", "AskUserQuestion|ExitPlanMode"), ("PermissionRequest", nil),
        ("PostToolBatch", nil),
        ("Notification", "permission_prompt|elicitation_dialog|elicitation_url_dialog|elicitation_response|elicitation_complete"),
        ("SubagentStop", nil), ("Stop", nil), ("StopFailure", nil), ("Interrupt", nil), ("SessionEnd", nil)
    ] : [
        ("UserPromptSubmit", nil), ("PermissionRequest", nil), ("PostToolUse", nil),
        ("SubagentStop", nil), ("Stop", nil), ("Interrupt", nil), ("SessionEnd", nil)
    ]
    var entries: [String: Any] = [:]
    for (event, matcher) in events {
        // A permission request waits for the notch to answer, so its hook gets longer.
        var entry: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": event == "PermissionRequest" ? 120 : 2]]]
        entry["matcher"] = matcher
        entries[event] = [entry]
    }
    let data = try! JSONSerialization.data(withJSONObject: ["hooks": entries],
                                           options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    return String(decoding: data, as: UTF8.self)
}

// MARK: - Running a command

func duration(_ seconds: TimeInterval) -> String {
    let seconds = Int(seconds.rounded())
    if seconds < 60 { return "\(seconds)s" }
    return seconds < 3600 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds / 3600)h \(seconds / 60 % 60)m"
}

var childPID: pid_t = 0

func run(_ command: [String], title: String, tool: String?) -> Never {
    var message = JobMessage(id: "run:\(UUID().uuidString)", source: .command, event: .working, title: title,
                             bundleID: appID, tty: ttyPath(of: getpid()), pid: getpid(), tool: tool)
    // Ctrl-C reaches the command directly. This process stays to report the result.
    for name in [SIGINT, SIGQUIT] { signal(name, SIG_IGN) }
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    var defaults = sigset_t()
    sigemptyset(&defaults)
    for name in [SIGINT, SIGQUIT] { sigaddset(&defaults, name) }
    posix_spawnattr_setsigdefault(&attributes, &defaults)
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))
    var arguments = command.map { strdup($0) }
    arguments.append(nil)
    let started = Date()
    let error = posix_spawnp(&childPID, command[0], nil, &attributes, arguments, environ)
    guard error == 0 else {
        fail("island: \(command[0]): \(String(cString: strerror(error)))", code: error == ENOENT ? 127 : 126)
    }
    for name in [SIGTERM, SIGHUP] { signal(name) { kill(childPID, $0) } }
    send(message)

    var status: Int32 = 0
    while waitpid(childPID, &status, 0) == -1, errno == EINTR {}
    let time = duration(Date().timeIntervalSince(started))
    let signalNumber = status & 0x7f
    let code = signalNumber == 0 ? (status >> 8) & 0xff : 128 + signalNumber
    switch code {
    case 0: (message.event, message.detail) = (.done, "Finished in \(time)")
    // Stopped on purpose.
    case 128 + SIGINT, 128 + SIGTERM, 128 + SIGHUP: message.event = .ended
    default: (message.event, message.detail) = (.failed, "Exited with code \(code) after \(time)")
    }
    send(message)
    exit(code)
}

// MARK: - Commands

var arguments = Array(CommandLine.arguments.dropFirst())
var tool: String?
if arguments.first == "--tool", arguments.count > 2 {
    tool = arguments[1]
    arguments.removeFirst(2)
}
guard let first = arguments.first else { fail(usage, code: 64) }

switch first {
case "help", "--help", "-h":
    print(usage)
case "hook":
    // Agents treat errors from hooks as problems of their own, so this always succeeds quietly.
    guard arguments.count == 2, let source = JobMessage.Source(rawValue: arguments[1]) else { exit(0) }
    let data = FileHandle.standardInput.readDataToEndOfFile()
    if let input = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
       let message = hookMessage(input, source: source) {
        if message.awaitsAnswer == true {
            if let output = ask(message) { print(output) }
        } else {
            send(message)
        }
    }
case "hooks":
    guard arguments.count == 2, let source = JobMessage.Source(rawValue: arguments[1]),
          source == .claude || source == .codex else { fail(usage, code: 64) }
    print(hooks(for: source))
case "run":
    arguments.removeFirst()
    var title: String?
    if arguments.first == "--title", arguments.count > 1 {
        title = arguments[1]
        arguments.removeFirst(2)
    }
    if arguments.first == "--" { arguments.removeFirst() }
    guard let program = arguments.first else { fail(usage, code: 64) }
    let name = ([(program as NSString).lastPathComponent] + arguments.dropFirst()).joined(separator: " ")
    run(arguments, title: title ?? shortened(name, to: 80) ?? name, tool: tool)
case "progress":
    let name = arguments.dropFirst(2).joined(separator: " ")
    guard arguments.count > 2, let percent = Double(arguments[1]), (0...100).contains(percent) else { fail(usage, code: 64) }
    let message = JobMessage(id: "progress:\(name)", source: .command, event: percent == 100 ? .done : .working,
                             title: name, progress: percent / 100, bundleID: appID, tty: ttyPath(of: getpid()), tool: tool)
    if !send(message) { fail("Match Island isn’t running.") }
default:
    guard !first.hasPrefix("-") else { fail(usage, code: 64) }
    let text = arguments.joined(separator: " ")
    let message = JobMessage(id: "note:\(UUID().uuidString)", source: .note, event: .done,
                             title: shortened(text) ?? text, bundleID: appID, tty: ttyPath(of: getpid()), tool: tool)
    if !send(message) { fail("Match Island isn’t running.") }
}
