@preconcurrency import AppKit
import Foundation

// Runs the real `island` helper against a private socket, the way Claude Code's hooks and scripts do,
// and checks what the app's job list makes of each message. Arguments: <output folder> <island helper>.
@main enum AgentTests {
  @MainActor static func main() {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    var fails = 0
    @MainActor func ok(_ c: Bool, _ n: String) { print(c ? "pass" : "FAIL", n); if !c { fails += 1 } }
    @MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    let out = CommandLine.arguments[1], helper = CommandLine.arguments[2]
    let socket = out + "/agent.sock"

    Task { @MainActor in
      unlink(socket)
      let jobs = IslandJobs()
      jobs.listen(at: socket)
      await wait(0.2)

      // Runs the helper with arguments and optional stdin. Returns its exit status and stdout.
      @MainActor func island(_ arguments: [String], input: String? = nil) async -> (Int32, String) {
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["MATCH_ISLAND_SOCKET": socket]) { _, new in new }
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (-1, "") }
        if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        try? stdin.fileHandleForWriting.close()
        // Waits without blocking the main thread, which delivers the message to the job list.
        while process.isRunning { await wait(0.02) }
        await wait(0.3)
        let text = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, text)
      }
      @MainActor func hook(_ event: String, _ fields: [String: Any]) async {
        var payload = fields; payload["session_id"] = "s1"; payload["hook_event_name"] = event; payload["cwd"] = "/Users/someone/demo"
        let data = try! JSONSerialization.data(withJSONObject: payload)
        _ = await island(["hook", "claude"], input: String(decoding: data, as: UTF8.self))
      }
      @MainActor func job(_ id: String) -> Job? { jobs.jobs.first { $0.id == id } }

      // Claude Code hooks
      await hook("UserPromptSubmit", ["prompt": "refactor the parser"])
      ok(job("claude:s1")?.state == .working, "a prompt starts a working job")
      ok(job("claude:s1")?.title == "demo" && job("claude:s1")?.detail == "Claude · refactor the parser", "it's named for the folder and shows the task (\(job("claude:s1")?.detail ?? "nil"))")

      await hook("PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": "npm install", "description": "Install dependencies"]])
      ok(job("claude:s1")?.state == .needsYou, "a permission request needs the user")
      ok(job("claude:s1")?.requests.first?.text == "Claude wants permission: Install dependencies", "the request says what it wants (\(job("claude:s1")?.requests.first?.text ?? "nil"))")

      await hook("PostToolBatch", [:])
      ok(job("claude:s1")?.state == .working, "carrying on after an answer clears the request")

      await hook("Stop", ["last_assistant_message": "All done.\n\nTests pass."])
      ok(job("claude:s1")?.state == .done && job("claude:s1")?.result == "All done.", "a stop finishes it with the summary (\(job("claude:s1")?.result ?? "nil"))")

      await hook("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "Which branch?"]]]])
      await hook("UserPromptSubmit", ["prompt": "second turn"])
      ok(job("claude:s1")?.state == .working, "a new prompt restarts a finished job")
      await hook("PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "Which branch?"]]]])
      ok(job("claude:s1")?.state == .needsYou && job("claude:s1")?.requests.first?.text == "Which branch?", "a question from Claude asks the user")

      await hook("StopFailure", ["last_assistant_message": "Rate limited"])
      ok(job("claude:s1")?.state == .failed, "a failed stop shows as failed")

      await hook("Notification", ["notification_type": "idle_prompt"])
      ok(job("claude:s1")?.state == .failed, "an unrelated notification is ignored")

      await hook("SessionEnd", ["reason": "other"])
      ok(job("claude:s1") != nil, "a scripted session's end is ignored, so its result stays")
      await hook("SessionEnd", ["reason": "logout"])
      ok(job("claude:s1") == nil, "a real session end clears the job")

      // Subagents
      await hook("UserPromptSubmit", ["prompt": "big task"])
      await hook("PermissionRequest", ["tool_name": "Read", "tool_input": ["file_path": "/x/main.swift"], "agent_id": "sub1"])
      ok(job("claude:s1")?.requests.first?.subagent == "sub1", "a subagent's request is tracked on its own")
      await hook("SubagentStop", ["agent_id": "sub1"])
      ok(job("claude:s1")?.requests.isEmpty == true, "the subagent finishing clears its request")
      await hook("Stop", [:])
      ok(job("claude:s1")?.state == .done, "the main session can finish after its subagents")

      // Unknown events and messages are ignored
      await hook("SomethingNew", [:])
      ok(job("claude:s1")?.state == .done, "an event the app doesn't know is ignored")
      let (noSession, _) = await island(["hook", "claude"], input: #"{"hook_event_name":"Stop"}"#)
      ok(noSession == 0, "a hook without a session exits quietly")

      // Commands run through `island run`
      let (passed, _) = await island(["run", "--", "/usr/bin/true"])
      ok(passed == 0, "island run passes through a successful exit code")
      let (failed, _) = await island(["run", "--", "/usr/bin/false"])
      ok(failed == 1, "island run passes through a failing exit code")
      await wait(0.3)
      let runs = jobs.jobs.filter { $0.source == .command }
      ok(runs.contains { $0.title == "true" && $0.state == .done && $0.result?.hasPrefix("Finished in") == true }, "a successful command shows as done")
      ok(runs.contains { $0.title == "false" && $0.state == .failed && $0.result == "Exited with code 1 after 0s" }, "a failing command shows as failed (\(runs.map { "\($0.title):\($0.state)" }))")

      // Progress
      _ = await island(["progress", "40", "Upload"])
      ok(jobs.jobs.first { $0.title == "Upload" }?.status(at: .now) == "40%", "progress shows a percentage")
      _ = await island(["progress", "100", "Upload"])
      ok(jobs.jobs.first { $0.title == "Upload" }?.state == .done, "100 finishes the progress")

      // Messages sent by hand
      _ = await island(["Deploy finished"])
      ok(jobs.jobs.contains { $0.source == .note && $0.title == "Deploy finished" && $0.state == .done }, "a plain message shows as a note")

      // A tool's values are kept short and in range
      jobs.receive(JobMessage(id: String(repeating: "x", count: 500), source: .command, event: .working, title: String(repeating: "t", count: 500),
                              detail: String(repeating: "d", count: 900), progress: 3))
      let long = jobs.jobs.first { $0.id.count == 200 }
      ok(long?.title.count == 120 && long?.task?.count == 300 && long?.progress == 1, "a tool's text is cut short and progress stays in range")
      ok(long != nil && jobs.jobs.filter { $0.id.count == 200 }.count == 1, "a long id is cut to a shorter id, not dropped")

      // Starts the helper without waiting, for requests that wait for an answer.
      @MainActor func start(_ arguments: [String], input: String, environment: [String: String] = [:]) -> (Process, Pipe) {
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["MATCH_ISLAND_SOCKET"] = socket
        for (key, value) in environment { env[key] = value }
        process.environment = env
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try? process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try? stdin.fileHandleForWriting.close()
        return (process, stdout)
      }
      @MainActor func finished(_ process: Process) async { while process.isRunning { await wait(0.02) } }
      @MainActor func waitFor(_ condition: () -> Bool) async { for _ in 0..<250 where !condition() { await wait(0.02) } }
      @MainActor func permission(_ session: String, _ command: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [
          "session_id": session, "hook_event_name": "PermissionRequest", "cwd": "/Users/someone/demo",
          "tool_name": "Bash", "tool_input": ["command": command, "description": "Run \(command)"]
        ])
        return String(decoding: data, as: UTF8.self)
      }
      /// The behavior and message in a permission hook's output.
      func decision(_ text: String) -> (String?, String?) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let output = object["hookSpecificOutput"] as? [String: Any],
              output["hookEventName"] as? String == "PermissionRequest",
              let choice = output["decision"] as? [String: Any] else { return (nil, nil) }
        return (choice["behavior"] as? String, choice["message"] as? String)
      }

      // Tools ask before their jobs show, and the user decides once
      let tool = "Deploy bot \(UUID().uuidString.prefix(6))"
      _ = await island(["--tool", tool, "Gated message"])
      await wait(0.3)
      ok(jobs.jobs.contains { $0.id == Job.approvalID(tool) && $0.state == .needsYou }, "a new tool asks before its jobs show")
      ok(!jobs.jobs.contains { $0.title == "Gated message" }, "its message waits for the answer")
      jobs.decide(tool, allow: true)
      ok(jobs.jobs.contains { $0.title == "Gated message" && $0.source == .note }, "allowing it shows the waiting message")
      _ = await island(["--tool", tool, "Second message"])
      await wait(0.3)
      ok(jobs.jobs.contains { $0.title == "Second message" }, "an allowed tool doesn't ask again")

      let refused = "Spam \(UUID().uuidString.prefix(6))"
      _ = await island(["--tool", refused, "spam"])
      await wait(0.3)
      jobs.decide(refused, allow: false)
      _ = await island(["--tool", refused, "more spam"])
      await wait(0.3)
      ok(!jobs.jobs.contains { $0.title == "more spam" || $0.id == Job.approvalID(refused) }, "a refused tool is silent from then on")
      jobs.decide(refused, allow: true)

      // Permission requests are answered from the notch
      let (asking, asked) = start(["hook", "claude"], input: permission("p1", "npm test"))
      await waitFor { job("claude:p1")?.answerable == true }
      ok(job("claude:p1")?.state == .needsYou && job("claude:p1")?.answerable == true, "a permission request waits on the notch")
      if let waiting = job("claude:p1") { jobs.answer(waiting, allow: true) }
      await finished(asking)
      let allowed = decision(String(decoding: asked.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
      ok(asking.terminationStatus == 0 && allowed.0 == "allow", "Allow goes back to Claude Code (\(allowed.0 ?? "nil"))")
      ok(job("claude:p1")?.answerable == false && job("claude:p1")?.state == .working, "after an answer the request is cleared")

      let (refusing, refusal) = start(["hook", "claude"], input: permission("p3", "rm -rf build"))
      await waitFor { job("claude:p3")?.answerable == true }
      if let waiting = job("claude:p3") { jobs.answer(waiting, allow: false) }
      await finished(refusing)
      let denied = decision(String(decoding: refusal.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
      ok(denied.0 == "deny" && denied.1 == "Denied in Match Island", "Deny goes back with a reason")

      // Without an answer, Claude Code's own prompt is left alone
      let (waiting, quiet) = start(["hook", "claude"], input: permission("p2", "rm x"), environment: ["MATCH_ISLAND_REPLY_TIMEOUT": "1"])
      await finished(waiting)
      let none = quiet.fileHandleForReading.readDataToEndOfFile()
      ok(waiting.terminationStatus == 0 && none.isEmpty, "without an answer the hook prints nothing and exits cleanly")
      await waitFor { job("claude:p2")?.answerable == false }
      ok(job("claude:p2")?.answerable == false, "and the notch stops offering Allow")

      // Mixed with the hook's own permission flow: the island's hook config gives permission requests time to answer
      let (_, hookOutput) = await island(["hooks", "claude"])
      let hookConfig = (try? JSONSerialization.jsonObject(with: Data(hookOutput.utf8))) as? [String: Any]
      let permissionHooks = ((hookConfig?["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]])?.first?["hooks"] as? [[String: Any]]
      let permissionTimeout = permissionHooks?.first
      ok((permissionTimeout?["timeout"] as? Int ?? 0) >= 60, "the hook config gives a permission request time to answer")

      // Wording the hook script relies on
      let (status, text) = await island(["hooks", "claude"])
      ok(status == 0 && text.contains("PermissionRequest") && text.contains("SessionEnd") && text.contains("hook claude"), "island hooks claude prints the hook configuration")

      print("failures:", fails); exit(Int32(fails))
    }
    app.run()
  }
}
