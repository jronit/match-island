import AppKit
import SwiftUI
@main enum Tests {
  @MainActor static func main() {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    var fails = 0
    @MainActor func ok(_ c: Bool, _ n: String) { print(c ? "pass" : "FAIL", n); if !c { fails += 1 } }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func meet(_ s: Double) -> UpcomingMeeting { .init(id: "m\(s)", title: "Review", start: Date().addingTimeInterval(s), location: nil, joinURL: URL(string: "https://meet.google.com/")) }
    func team(_ n: String) -> SportsTeam { .init(id: n, displayName: n, abbreviation: n) }
    func goal(_ id: String, _ d: String = "shot") -> ScoreMoment { .init(game: .init(eventID: id, league: League.catalog[0], startsAt: .now, state: "in", clock: "1", home: .init(team: team("A"), score: 1), away: .init(team: team("B"), score: 0), scoringPlays: []), play: .init(player: "P", description: d)) }
    let done = TimerSession(kind: .timer, deadline: nil, pausedSeconds: 0)
    let all = Set(IslandAlert.Kind.allCases)
    let order = Task { @MainActor in let c = AlertCenter()
      c.add(.goal(goal("1"))); await wait(1); c.add(.timer(done)); c.add(.meeting(meet(50)))
      ok(c.current?.kind == .goal, "running goal isn't cut off"); await wait(5.9)
      ok(c.current?.kind == .meeting, "meeting goes before timer"); await wait(9.6); ok(c.current?.kind == .meeting, "meeting lasts 12s")
      await wait(2.4); ok(c.current?.kind == .timer, "timer follows"); await wait(8.2); ok(c.current == nil, "queue empties") }
    let hold = Task { @MainActor in let c = AlertCenter()
      c.add(.goal(goal("1"))); c.held = true; c.add(.goal(goal("2"))); await wait(31)
      ok(c.current?.id == IslandAlert.goal(goal("1")).id, "held alert stays open"); c.held = false; await wait(1)
      ok(c.current != nil, "released alert doesn't vanish at once"); await wait(6); ok(c.current == nil, "goal expires after 30s waiting") }
    let hush = Task { @MainActor in let store = UserDefaults(suiteName: "matchisland.harness.quiet")!; store.removePersistentDomain(forName: "matchisland.harness.quiet")
      let q = DoNotDisturb(defaults: store); ok(q.muted.isEmpty, "off to begin with"); q.turnOn(.hour); ok(!q.muted.contains(.timer) && !q.muted.contains(.meeting) && q.muted.contains(.goal) && q.muted.contains(.request), "timers and meetings come through")
      ok(DoNotDisturb(defaults: store).until == q.until, "survives a relaunch"); q.setAllowsMeetings(false); ok(q.muted.contains(.meeting) && q.muted.contains(.ending) && !q.muted.contains(.timer), "meetings can be held back"); ok(!DoNotDisturb(defaults: store).allowsMeetings, "and that's remembered")
      store.set(Date.now.addingTimeInterval(-5), forKey: "quiet.until"); ok(!DoNotDisturb(defaults: store).isOn, "one that ended while closed is off"); store.set(Date.now.addingTimeInterval(1), forKey: "quiet.until"); let short = DoNotDisturb(defaults: store); ok(short.isOn, "still on"); await wait(1.5); ok(!short.isOn, "ends on time")
      var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt; func at(_ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: h))! }
      ok(DoNotDisturb.Length.morning.end(from: at(22), calendar: cal) == at(31) && DoNotDisturb.Length.morning.end(from: at(1), calendar: cal) == at(7), "morning is the next 7 AM")
      let c = AlertCenter(); c.muted = q.muted; var ask = Job(id: "dnd", source: .claude, title: "t", startedAt: .now, updatedAt: .now); ask.requests = [.init(subagent: nil, text: "q", askedAt: .now)]
      c.add(.job(ask)); c.add(.meeting(meet(50))); ok(c.current == nil, "nothing opens"); c.add(.timer(done)); ok(c.current?.kind == .timer, "a timer does"); c.dismiss(); ok(c.current == nil, "the rest keeps waiting")
      c.muted = []; ok(c.current?.kind == .meeting, "what still matters shows afterward"); c.dismiss(); ok(c.current?.kind == .request, "one at a time"); c.muted = q.muted; ok(c.current == nil, "turning it on closes an open alert")
      let g = AlertCenter(); g.muted = q.muted; g.add(.goal(goal("old"))); await wait(31); g.muted = []; ok(g.current == nil, "an old score doesn't") }
    let dash = Task { @MainActor in let c = AlertCenter()
      c.add(.goal(goal("1"))); c.add(.timer(done)); c.dashboardChanged(open: true, showing: all); ok(c.current == nil, "dashboard replaces alert")
      c.add(.meeting(meet(50))); c.dashboardChanged(open: false, showing: []); ok(c.current == nil, "seen alerts don't repeat")
      c.dashboardChanged(open: true, showing: [.meeting]); c.add(.timer(done)); c.add(.meeting(meet(50))); ok(c.current == nil, "Mirror blocks alerts")
      c.dashboardChanged(open: false, showing: []); ok(c.current?.kind == .timer, "timer hidden by Mirror shows afterwards")
      c.withdraw(.timer); ok(c.current == nil, "dismissed timer closes")
      c.controlsInUse = true; c.add(.goal(goal("3"))); ok(c.current == nil, "waits while a control is in use"); c.controlsInUse = false; ok(c.current?.kind == .goal, "then shows")
      await wait(4); c.update(.goal(goal("3", "volley"))); if case .goal(let m)? = c.current { ok(m.detail == "volley", "late details fill in") } else { ok(false, "late details") }
      await wait(3.0); ok(c.current == nil, "details don't extend the alert")
      c.add(.meeting(meet(-121))); ok(c.current == nil, "stale meeting is skipped")
      c.add(.goal(goal("4"))); c.held = true; c.reset(); await wait(1); c.add(.timer(done)); await wait(4); ok(c.current?.kind == .timer, "no stray close after reset") }
    let live = Task { @MainActor in let d = AppDelegate(), p = d.presentation
      p.isVisible = true; d.calendar.preview = true; d.createPanel(); d.panel!.alphaValue = 0; d.panel!.ignoresMouseEvents = true
      d.pointerTimer?.invalidate(); d.connectAlerts()
      // A real click during the test would close the alert.
      d.pointerLocation = { CGPoint(x: p.layout.frame.midX, y: p.layout.frame.midY) }
      d.alerts.$current.receive(on: DispatchQueue.main).sink { _ in d.syncPanel() }.store(in: &d.subscriptions)
      d.syncPanel(); let m = meet(63); d.calendar.meeting = m; d.calendar.scheduleAlert(); d.syncPanel()
      ok(p.layout.mode == .compact && p.urgent == .meeting, "meeting is emphasized before it alerts"); await wait(2); ok(p.layout.mode == .compact, "no early alert")
      await wait(1.6); ok(p.layout.mode == .alert && d.alerts.current?.kind == .meeting, "alerts 1 minute before")
      d.timers.session = .init(kind: .timer, deadline: Date().addingTimeInterval(0.2), pausedSeconds: 0); d.timers.scheduleDeadline(); await wait(0.6)
      ok(d.alerts.current?.kind == .meeting, "finished timer waits"); d.calendar.joined.insert(m.key); d.calendar.meetings = []; await wait(0.3)
      ok(d.alerts.current?.kind == .timer, "joining closes it and shows the timer"); ok(p.urgent == .timer, "joined meeting stops being urgent")
      d.setDashboardExpanded(true); ok(p.layout.mode == .dashboard && p.lifted == .timer, "dashboard lifts the finished timer")
      d.sports.record(goal("9")); d.timers.dismiss(); await wait(0.3); d.syncPanel(); ok(p.lifted == .timer && p.urgent == .game(goal("9").game.id), "later goal is highlighted, not moved")
      d.setDashboardExpanded(false); ok(p.lifted == nil && p.layout.mode == .compact, "closing resets, with no repeat alert")
      d.calendar.scheduleAlert(); await wait(0.3); ok(d.alerts.current == nil, "a meeting alerts only once")
      d.sports.replayGoal(); await wait(3.4); ok(d.alerts.current?.kind == .goal && p.layout.mode == .alert, "Replay Goal alerts")
      d.setVisibility(false); d.alert(.timer(done)); ok(d.alerts.current == nil, "hidden island stays quiet"); d.panel!.orderOut(nil) }
    let jobsT = Task { @MainActor in
      let bin = CommandLine.arguments[1], sock = NSTemporaryDirectory() + "mi-\(getpid()).sock"
      setenv("MATCH_ISLAND_SOCKET", sock, 1); let j = IslandJobs(); j.listen(at: sock); j.frontmostApp = { nil }
      var sent: [Job] = []; let sub = j.alerts.sink { sent.append($0) }; defer { _ = sub }
      @MainActor func cli(_ a: [String], _ input: String? = nil, done: Bool = true) async -> Process { let p = Process(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = a
        p.environment = ProcessInfo.processInfo.environment.merging(["__CFBundleIdentifier": "test.app"]) { $1 }
        let i = Pipe(); p.standardInput = i; p.standardError = Pipe(); try! p.run(); if let input { i.fileHandleForWriting.write(Data(input.utf8)) }; try? i.fileHandleForWriting.close()
        if done { while p.isRunning { await wait(0.01) }; await wait(0.05) }; return p }
      func hook(_ e: String, _ x: String = "", src: String = "claude") async { _ = await cli(["hook", src], "{\"session_id\":\"s\",\"cwd\":\"/x/website\",\"hook_event_name\":\"\(e)\"\(x.isEmpty ? "" : ","+x)}") }
      // A permission request waits on the notch for an answer, so the test doesn't wait for the hook to exit.
      func ask(_ e: String, _ x: String = "", src: String = "claude") async { _ = await cli(["hook", src], "{\"session_id\":\"s\",\"cwd\":\"/x/website\",\"hook_event_name\":\"\(e)\"\(x.isEmpty ? "" : ","+x)}", done: false); await wait(0.3) }
      await hook("UserPromptSubmit", "\"prompt\":\"<pasted_content id=1>\\nFix the login bug\""); let id = "claude:s"
      @MainActor func s() -> Job? { j.jobs.first { $0.id == id } }
      ok(s()?.state == .working && s()?.title == "website" && s()?.task == "Fix the login bug", "prompt starts a job"); ok(s()?.pid == getpid(), "finds the agent process")
      await ask("PermissionRequest", "\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"npm test\"}"); ok(s()?.detail == "Claude wants to run npm test" && sent.isEmpty, "asks, after a moment")
      await hook("Notification", "\"notification_type\":\"permission_prompt\""); ok(s()?.detail == "Claude wants to run npm test", "general notice keeps the detail")
      await wait(1.2); ok(sent.count == 1 && sent.last?.state == .needsYou, "alerts once");
      await ask("PermissionRequest", "\"agent_id\":\"sub\",\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"/a/App.swift\"}"); await hook("PostToolBatch", "\"agent_id\":\"other\""); ok(s()?.requests.count == 2, "another subagent doesn't clear requests")
      await hook("PostToolBatch"); ok(s()?.detail == "Claude wants to edit App.swift", "each request clears separately"); await hook("SubagentStop", "\"agent_id\":\"sub\""); ok(s()?.state == .working, "back to working"); await wait(1.2)
      let n = sent.count; await ask("PermissionRequest", "\"tool_name\":\"Read\",\"tool_input\":{}"); await hook("PostToolBatch"); await wait(1.2); ok(sent.count == n, "settled at once, no alert")
      await hook("Stop", "\"last_assistant_message\":\"x\",\"background_tasks\":[{\"type\":\"subagent\"}]"); ok(s()?.state == .working, "waits for subagents")
      await hook("Stop", "\"last_assistant_message\":\"## All **fixed**.\\nMore\",\"background_tasks\":[{\"type\":\"shell\"}]"); ok(s()?.state == .done && s()?.result == "All fixed.", "done, with a plain summary"); await wait(1.2); ok(sent.count == n+1 && sent.last?.state == .done, "done alerts")
      await hook("SessionEnd", "\"reason\":\"other\""); ok(s() != nil, "result outlives a scripted run"); await hook("PostToolBatch"); ok(s()?.state == .working, "carrying on reopens it")
      j.frontmostApp = { "test.app" }; await hook("Stop"); await wait(1.2); ok(sent.count == n+1, "quiet while its app is in front"); j.jobs[0].updatedAt = Date().addingTimeInterval(-9); j.tidy(); ok(s() == nil, "then clears itself"); j.frontmostApp = { nil }
      await hook("UserPromptSubmit"); await hook("Interrupt"); ok(s() == nil, "interrupt removes it"); await ask("PermissionRequest", "\"tool_name\":\"apply_patch\"", src: "codex"); ok(j.jobs.first?.detail == "Codex wants to edit files", "Codex works"); j.jobs = []
      // approval of a long command
      await ask("PermissionRequest", "\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"sleep 9\"}"); await wait(0.1); let sh = Process(); sh.executableURL = URL(fileURLWithPath: "/bin/zsh"); sh.arguments = ["-c", "sleep 9; true"]; try! sh.run(); await wait(1.8)
      j.tidy(); ok(s()?.state == .needsYou, "a new shell alone doesn't count"); j.frontmostApp = { "test.app" }; j.tidy(); ok(s()?.state == .working, "approved long command stops asking"); sh.terminate(); j.frontmostApp = { nil }; j.jobs = []
      var p = await cli(["run", "--title", "Build", "sh", "-c", "sleep 0.5; exit 3"], done: false); await wait(0.3); ok(j.jobs.first?.state == .working && j.jobs.first?.title == "Build", "run shows while working"); while p.isRunning { await wait(0.05) }; await wait(0.05)
      ok(p.terminationStatus == 3 && j.jobs.first?.state == .failed && j.jobs.first?.result?.hasPrefix("Exited with code 3") == true, "run passes on the exit code"); j.jobs = []
      p = await cli(["run", "true"]); ok(j.jobs.first?.state == .done, "run finishes"); j.jobs = []; p = await cli(["run", "nope-xyz"]); ok(p.terminationStatus == 127 && j.jobs.isEmpty, "missing command")
      p = await cli(["run", "sleep", "20"], done: false); await wait(0.3); p.terminate(); await wait(0.4); ok(!p.isRunning && j.jobs.isEmpty, "stopping it leaves nothing")
      p = await cli(["run", "sleep", "3"], done: false); await wait(0.3); kill(p.processIdentifier, SIGKILL); await wait(0.3); j.tidy(); ok(j.jobs.isEmpty, "killed wrapper is dropped")
      _ = await cli(["progress", "40", "Upload", "photos"]); ok(j.jobs.first?.status(at: .now) == "40%", "progress"); _ = await cli(["progress", "100", "Upload", "photos"]); ok(j.jobs.count == 1 && j.jobs[0].state == .done, "100 finishes it")
      _ = await cli(["Deploy", "finished"]); ok(j.jobs.last?.title == "Deploy finished" && sent.last?.source == .note, "message alerts"); p = await cli(["--bogus"]); ok(p.terminationStatus == 64, "bad flag shows usage")
      j.clearFinished(); ok(j.jobs.isEmpty, "seen jobs clear"); let big = String(repeating: "y", count: 3_000_000); await hook("PostToolBatch", "\"tool_calls\":[\"\(big)\"]"); ok(s() != nil, "large hook input"); j.jobs = []
      let c = AlertCenter(); var a = Job(id: "z", source: .claude, title: "t", startedAt: .now, updatedAt: .now); a.requests = [.init(subagent: nil, text: "q", askedAt: .now)]; c.add(.goal(goal("1"))); c.add(.timer(done)); c.add(.job(a)); await wait(7.0); ok(c.current?.kind == .request, "request goes before timer"); c.refresh([]); ok(c.current?.kind == .timer, "answered request closes")
      unlink(sock); p = await cli(["hi"]); ok(p.terminationStatus == 1, "message reports when the app is closed"); p = await cli(["hook", "claude"], "{\"session_id\":\"s\",\"hook_event_name\":\"Stop\"}"); ok(p.terminationStatus == 0, "hooks stay quiet when it is") }
    Task { @MainActor in await hush.value; await order.value; await hold.value; await dash.value; await jobsT.value; await live.value; print("failures:", fails); exit(Int32(fails)) }
    app.run()
  }
}
