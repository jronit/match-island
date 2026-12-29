import AppKit
import SwiftUI
@MainActor var forceHover = false
@main enum CloseTests {
  @MainActor static func main() {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    var fails = 0
    @MainActor func ok(_ c: Bool, _ n: String) { print(c ? "pass" : "FAIL", n); if !c { fails += 1 } }
    let suite = UserDefaults(suiteName: "matchisland.harness.close")!; suite.removePersistentDomain(forName: "matchisland.harness.close")
    let eng = League.catalog.first { $0.id == "eng.1" }!
    func team(_ id: String, _ n: String) -> SportsTeam { SportsTeam(id: id, displayName: n, abbreviation: n, shortDisplayName: n, logo: nil) }
    func game(_ e: String, _ state: String = "in") -> SportsGame { SportsGame(eventID: e, league: eng, startsAt: .now, state: state, clock: "78′", home: .init(team: team("h"+e, "Home"+e), score: 2), away: .init(team: team("a"+e, "Away"+e), score: 1), scoringPlays: []) }
    func job(_ id: String, _ src: JobMessage.Source = .claude) -> Job { Job(id: id, source: src, title: id, startedAt: .now, updatedAt: .now) }
    Task { @MainActor in
      // games
      let s = LiveSports(defaults: suite); let a = game("1"), b = game("2")
      @MainActor func feed(_ g: [SportsGame]) { s.snapshots[eng.id] = .init(games: g, fetchedAt: .now); s.updateLiveGames(at: .now) }
      s.preferences.leagues = [eng.id]; s.preferences.follow(b); feed([a, b])
      ok(s.liveGames.count == 2, "both games live")
      s.recentMoments[a.id] = .init(moment: ScoreMoment(game: a, play: .init(player: "x", description: "y")), at: .now)
      s.hide(a); ok(!s.expandedGames.contains { $0.id == a.id }, "hidden game leaves at once, even after a goal")
      ok(s.hiddenGames.map(\.id) == [a.id] && s.preferences.leagues == [eng.id], "it can come back and the league stays followed")
      s.hide(b); ok(s.liveGames.isEmpty && s.hiddenGames.count == 2, "both hidden")
      s.hiddenGames.forEach(s.showHidden); ok(s.liveGames.count == 2 && s.hiddenGames.isEmpty, "both come back")
      ok(s.preferences.isFollowingIndividually(b) && !s.preferences.isFollowingIndividually(a), "each is followed the way it was")
      s.hide(a); feed([game("1", "post"), b]); ok(s.hiddenGames.isEmpty, "a finished game is no longer offered")
      feed([a, b]); s.toggle(a); ok(s.hiddenGames.isEmpty && s.liveGames.count == 2, "following it in Settings also brings it back")
      // jobs
      let j = IslandJobs(); j.frontmostApp = { nil }; var sent: [String] = []
      let sub = j.alerts.sink { sent.append($0.id) }
      j.jobs = [job("one"), job("two")]; j.hide(j.jobs[0])
      ok(j.jobs.count == 2 && j.shown.map(\.id) == ["two"] && j.hiddenJobs.map(\.id) == ["one"], "hidden job is still tracked")
      ok(j.foremost?.id == "two" && j.visible.map(\.id) == ["two"], "hidden job is not in the bar or list")
      j.hiddenJobs.forEach(j.showHidden); ok(j.shown.map(\.id) == ["one", "two"], "it returns to its place")
      j.jobs[1].finished = true; j.hide(j.jobs[1]); ok(j.jobs.map(\.id) == ["one"] && j.hiddenJobs.isEmpty, "a finished job is cleared")
      j.hide(j.jobs[0]); j.jobs[0].requests = [.init(subagent: nil, text: "q", askedAt: .now)]; j.announce(j.jobs[0]); try? await Task.sleep(for: .seconds(1.3))
      ok(sent.isEmpty, "a hidden job doesn't alert"); j.hiddenJobs.forEach(j.showHidden); j.announce(j.jobs[0]); try? await Task.sleep(for: .seconds(1.3)); ok(sent == ["one"], "a shown one does")
      // meetings
      let c = MeetingCalendar(); c.start(preview: true); let m = c.meeting!; c.hide(m)
      ok(c.meeting == nil && c.hiddenMeetings.map(\.key) == [m.key], "meeting hides"); c.hiddenMeetings.forEach(c.showHidden); ok(c.meeting?.key == m.key && c.hiddenMeetings.isEmpty, "meeting returns")
      // alerts
      let q = AlertCenter(); q.add(.job(job("x"))); q.dismiss(); ok(q.current == nil, "dismiss closes the alert"); q.dismiss()
      // real clicks
      let d = AppDelegate(); d.presentation.showsAll = true; d.spotify.track = nil; d.calendar.meeting = nil; d.jobs.jobs = [job("cmd", .command)]; forceHover = true
      var sportsClicks = 0; var dismissed = 0; var opened: [String] = []
      @MainActor func window(_ mode: IslandPresentation.Mode) -> (NSWindow, CGRect) {
        let l = d.panelLayout(for: mode)!; d.presentation.updateLayout(l, animated: false); d.presentation.canvasFrame = l.frame
        let w = NSPanel(contentRect: NSRect(x: -4000, y: 0, width: l.frame.width, height: l.frame.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.contentView = NSHostingView(rootView: IslandView(spotify: d.spotify, sports: d.sports, calendar: d.calendar, timers: d.timers, jobs: d.jobs, shelf: d.shelf, clipboard: d.clipboard, mirror: d.mirror, alerts: d.alerts, quiet: d.quiet, glances: d.glances, devices: d.devices, presentation: d.presentation, openSettings: {}, openSports: { sportsClicks += 1 }, openGame: { g, p in opened.append(g.eventID + (p == .lineups ? "L" : "")) }, setDashboardExpanded: { _ in }, setTimerSetup: { _ in }, setTyping: { _ in }, setUtility: { _ in }, peekShelf: {}, showDay: { _ in }, toggleEvent: { _ in }, setCatchUpGame: { _ in }, togglePowerOptions: {}, toggleQuiet: { if d.quiet.isOn { d.quiet.turnOff() } else { d.presentation.quietSetupOpen.toggle() } }, startQuiet: { d.quiet.turnOn($0); d.presentation.quietSetupOpen = false }, toggleHidden: { d.presentation.hiddenOpen.toggle() }, dismissAlert: { dismissed += 1 }, endTimer: { d.timers.dismiss() }, hideIsland: {}, quit: {}).frame(width: l.frame.width, height: l.frame.height)); w.orderFrontRegardless(); return (w, l.frame) }
      @MainActor func click(_ w: NSWindow, _ p: CGPoint) async { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); try? await Task.sleep(for: .milliseconds(80)) } }
      var (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1)); let bar = d.presentation.layout.barHeight, bar0 = bar
      await click(w, CGPoint(x: f.width - IslandPresentation.contentInset + 8, y: f.height - bar - IslandPresentation.activityHeight / 2)); try? await Task.sleep(for: .seconds(0.3))
      ok(d.jobs.shown.isEmpty && d.jobs.hiddenJobs.count == 1, "clicking the x beside a command hides it")
      (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1))
      let precedingTools = [d.presentation.enabled(.shelf), d.presentation.enabled(.mirror), d.calendar.enabled].filter { $0 }.count
      let sportsX = IslandPresentation.contentInset + 8 + CGFloat(precedingTools) * 34
      await click(w, CGPoint(x: sportsX, y: IslandPresentation.bottomPadding + d.presentation.askSpace + 14))
      ok(sportsX < f.width / 2 && sportsClicks == 1, "Sports opens from the left-hand tools")
      let folded = f.height; for y in stride(from: 20, through: 40, by: 4) where !d.presentation.hiddenOpen { await click(w, CGPoint(x: f.width / 2 + 34, y: CGFloat(y) + d.presentation.askSpace)) }
      ok(d.presentation.hiddenOpen && d.jobs.hiddenJobs.count == 1, "clicking Show hidden opens the list"); (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1)); ok(f.height > folded, "the list gets its height")
      for y in stride(from: 18, through: 34, by: 4) where !d.jobs.hiddenJobs.isEmpty { await click(w, CGPoint(x: f.width - IslandPresentation.contentInset - 18, y: CGFloat(y) + d.presentation.askSpace)) }
      ok(!d.presentation.hiddenOpen, "restoring the last one closes the list")
      ok(d.jobs.shown.count == 1, "clicking Restore brings it back")
      (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1)); let pin = CGPoint(x: f.width - IslandPresentation.contentInset - 8, y: f.height - bar / 2)
      await click(w, CGPoint(x: pin.x + 16, y: pin.y + 14)); ok(d.presentation.pinned, "clicking the pin turns it on"); await click(w, pin); ok(!d.presentation.pinned, "clicking again turns it off")
      let moon = CGPoint(x: pin.x - 34, y: pin.y); await click(w, CGPoint(x: moon.x - 18, y: moon.y + 14)); ok(d.presentation.quietSetupOpen && !d.quiet.isOn && !d.presentation.pinned, "clicking the moon opens the choices"); (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1));
      let choice = f.height - bar - IslandPresentation.quietSetupHeight / 2; await click(w, CGPoint(x: f.width - IslandPresentation.contentInset - 40, y: choice)); ok(d.quiet.until == .distantFuture && !d.presentation.quietSetupOpen, "the last choice stays on, and the row closes"); ok(d.panelLayout(for: .compact)!.trailing.last == .quiet, "the bar shows it on the outside")
      (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1)); await click(w, CGPoint(x: moon.x, y: f.height - bar / 2)); ok(!d.quiet.isOn && !d.presentation.quietSetupOpen && d.panelLayout(for: .compact)!.trailing.last != .quiet, "clicking the moon again turns it off")
      do { d.presentation.quietSetupOpen = false; let a = d.panelLayout(for: .dashboard)!.contentHeight; d.presentation.quietSetupOpen = true; ok(d.panelLayout(for: .dashboard)!.contentHeight == a + 44, "the row gets its height"); d.closeDashboardOptions(); ok(!d.presentation.quietSetupOpen, "closing the island closes it") }
      d.alerts.current = .job(d.jobs.jobs[0]); (w, f) = window(.alert); try? await Task.sleep(for: .seconds(1))
      let x = d.presentation.layout.alertCloseFrame; await click(w, CGPoint(x: x.midX - f.minX, y: x.midY - f.minY)); ok(dismissed == 1, "the alert's x is inside the area that keeps the dashboard closed")
      // cards
      d.alerts.current = nil; forceHover = false; var c1 = job("card"); c1.bundleID = "test.none"; c1.finished = true; d.jobs.jobs = [c1]
      d.spotify.track = .preview; let withJob = d.panelLayout(for: .dashboard)!.contentHeight; d.jobs.jobs = []; ok(withJob - d.panelLayout(for: .dashboard)!.contentHeight == IslandPresentation.activityHeight + IslandPresentation.sectionSpacing, "a finished job shows in the active view"); d.jobs.jobs = [c1]; d.spotify.track = nil
      d.presentation.showsAll = true
      let st = Date(timeIntervalSince1970: 1000); let c2 = Job(id: "e", source: .command, title: "e", startedAt: st, updatedAt: st)
      ok([5, 192, 3792].map { c2.status(at: st.addingTimeInterval($0), seconds: true) } == ["5s", "3m 12s", "1h 3m 12s"], "expanded time has seconds"); ok([5, 192, 3792].map { c2.status(at: st.addingTimeInterval($0)) } == ["5s", "3m", "1h 3m"], "the small island's doesn't")
      (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1)); await click(w, CGPoint(x: f.width * 0.8, y: f.height - bar0 - 18)); ok(d.jobs.jobs.isEmpty, "clicking the empty part of a card opens it")
      c1.finished = false; d.jobs.jobs = [c1]; forceHover = true; (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1)); await click(w, CGPoint(x: f.width - IslandPresentation.contentInset + 8, y: f.height - bar0 - 18)); ok(d.jobs.hiddenJobs.count == 1, "its x still only hides it"); d.jobs.hiddenJobs.forEach(d.jobs.showHidden)
      // Scrub through the real panel with a simulated Spotify track.
      do {
        d.spotify.start(preview: true)
        d.jobs.jobs = []
        let (music, _) = window(.dashboard)
        try? await Task.sleep(for: .milliseconds(600))
        @MainActor func surface(_ view: NSView) -> SpotifyScrubber.Surface? {
            if let bar = view as? SpotifyScrubber.Surface { return bar }
            for child in view.subviews { if let bar = surface(child) { return bar } }
            return nil
        }
        if let bar = surface(music.contentView!) {
            let rect = bar.convert(bar.bounds, to: nil)
            ok(rect.width > 200 && rect.height == 24, "scrubber covers the timeline")
            bar.updateTrackingAreas()
            let hoverRect = bar.trackingAreas.first { $0.options.contains(.mouseEnteredAndExited) && ($0.owner as? NSView) === bar }?.rect
            ok(hoverRect == bar.bounds,
               "The scrubber tracks hover on its own visible rectangle")
            @MainActor func mouse(_ type: NSEvent.EventType, _ fraction: CGFloat, offset: CGFloat = 0) {
                let point = CGPoint(x: rect.minX + rect.width * fraction, y: rect.midY + offset)
                music.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: music.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            }
            for (index, offset) in [CGFloat(-13), -11, 11, 13].enumerated() {
                let fraction = CGFloat(index + 1) / 10
                let point = NSPoint(x: rect.minX + rect.width * fraction, y: rect.midY + offset)
                let inside = hoverRect?.contains(bar.convert(point, from: nil)) == true
                let before = d.spotify.track!.position
                mouse(.leftMouseDown, fraction, offset: offset)
                mouse(.leftMouseUp, fraction, offset: offset)
                let expected = inside ? Track.preview.duration * fraction : before
                ok(inside == (abs(offset) < 12) && abs(d.spotify.track!.position - expected) < 1,
                   "Seeking matches hover at \(offset), expected \(expected), got \(d.spotify.track!.position), area \(String(describing: hoverRect))")
            }
            mouse(.leftMouseDown, 0.25, offset: 11)
            mouse(.leftMouseUp, 0.25)
            ok(abs((d.spotify.track?.position ?? 0) - Track.preview.duration * 0.25) < 1, "click seeks through the dashboard")
            mouse(.leftMouseDown, 0.3, offset: -11)
            mouse(.leftMouseDragged, 0.6)
            try? await Task.sleep(for: .milliseconds(300))
            mouse(.leftMouseUp, 0.8)
            ok(abs((d.spotify.track?.position ?? 0) - Track.preview.duration * 0.8) < 1, "drag commits the release point after a timeline redraw")
            mouse(.leftMouseDown, 0.5)
            mouse(.leftMouseUp, -0.1)
            ok(d.spotify.track?.position == 0, "dragging outside clamps to the start")
        } else { ok(false, "scrubber installed in dashboard") }
        music.orderOut(nil)
        d.spotify.stop()
      }
      // slots
      d.alerts.current = nil; forceHover = false; d.jobs.jobs = []; d.sports.starred = []; let t = Track.preview; let x3 = game("3")
      @MainActor func slots() -> String { let c = d.compactItems; func n(_ i: CompactItem) -> String { if case .game(let id) = i { return "g" + id.suffix(1) }; if case .team(let id, let home) = i { return (home ? "home" : "away") + id.suffix(1) }; if i.isTimer { return "timer" }; return "\(i)" }; return c.leading.map(n).joined(separator: " ") + " | " + c.trailing.map(n).joined(separator: " ") }
      @MainActor func expect(_ e: String, _ n: String) { ok(slots() == e, n + " (" + slots() + ")") }
      @MainActor func set(_ music: Bool, _ g: [SportsGame], job js: [Job] = [], timer: Bool = false, meet: Bool = false) { d.spotify.track = music ? t : nil; d.sports.liveGames = g; d.jobs.jobs = js; d.timers.session = timer ? .init(kind: .focus, deadline: Date().addingTimeInterval(600), pausedSeconds: 0) : nil; d.calendar.meeting = meet ? m : nil }
      let run = job("r", .command); var ask = job("q"); ask.requests = [.init(subagent: nil, text: "q", askedAt: .now)]
      set(false, []); expect(" | ", "nothing"); set(true, []); expect("artwork | transport", "Spotify alone"); set(true, [a]); expect("music | g1", "Spotify and a game: the score moves right")
      set(true, [a, b], job: [run]); expect("music | g1 g2", "with Spotify, scores fill the right")
      d.sports.starred = [a.id, b.id]; expect("music | g1 g2", "two stars keep their order"); d.sports.starred = [b.id]; expect("music | g2 g1", "a chosen game takes the main spot"); d.sports.unstarred = [a.id]; expect("music | g2 job", "one without a star isn't shown"); d.sports.unstarred = []; d.sports.starred = [b.id, a.id]; expect("music | g2 g1", "first star is the main one"); d.sports.starred = []
      set(false, [a, b]); expect("g1 | g2", "two games without Spotify")
      set(false, [a, b, x3]); expect("g1 | g2", "ties preserve the original order")
      var late = x3
      late.secondsLeft = 89 * 60
      set(false, [a, b, late]); expect("g3 | g1", "the latest game gets priority")
      UserDefaults.standard.removeObject(forKey: IslandPresentation.splitKey); ok(IslandPresentation().splitsSingleGame, "a single game splits unless asked otherwise"); d.presentation.splitsSingleGame = true
      set(false, [a]); expect("home1 | away1", "one game has a team on each side")
      set(false, [a], job: [run], timer: true); expect("home1 | away1 timer", "with room for one other thing")
      d.presentation.splitsSingleGame = false; ok(!IslandPresentation().splitsSingleGame, "the choice is kept")
      expect("g1 | timer job", "together, two other things fit"); set(false, [a]); expect("g1 | ", "one game, together on the left")
      set(false, [a, b]); expect("g1 | g2", "two games look the same either way"); set(true, [a]); expect("music | g1", "so does one beside Spotify")
      d.presentation.splitsSingleGame = true
      let player = Spotify()
      ok(player.pauseMinutes == Spotify.neverHides && IslandPresentation().pauseMinutes == Spotify.neverHides, "a paused song stays unless asked otherwise")
      let paused = Track(id: t.id, title: t.title, artist: t.artist, artworkURL: nil, duration: t.duration, position: 1, playing: false, sampledAt: .now)
      player.update(t)
      player.update(paused)
      ok(player.track == paused, "pause grace period")
      player.pausedAt = Date().addingTimeInterval(-86_400); player.update(paused); ok(player.track == paused && player.pauseTimer == nil, "even a day later")
      player.pausedAt = Date().addingTimeInterval(-60); player.pauseMinutes = 2; ok(player.track == paused && player.pauseTimer != nil, "a delay counts from the pause")
      player.pausedAt = Date().addingTimeInterval(-121)
      player.update(paused)
      player.update(paused)
      ok(player.track == nil, "polling does not revive an expired pause")
      player.update(t)
      ok(player.track == t, "resuming brings Spotify back")
      player.update(paused)
      player.pauseMinutes = 0
      ok(player.track == nil, "changing the delay affects an ongoing pause")
      player.pauseMinutes = Spotify.neverHides; ok(player.track == paused, "Never brings a hidden song back")
      set(false, [], timer: true, meet: true); expect(" | meeting timer", "no games: scores left, everything else right"); set(true, [], job: [run], timer: true, meet: true); expect("music | meeting timer", "no game leaves room for two")
      set(true, [a], job: [run], timer: true); expect("music | g1 timer", "a timer goes before a running command"); set(true, [a], job: [ask], timer: true, meet: true); expect("music | job g1", "Claude's question goes first, ahead of the score while Spotify plays"); set(true, [a, b], job: [ask]); expect("music | job g1", "with two games, a question still gets a place on the bar")
      // widest
      d.sports.starred = [a.id, b.id]; set(true, [a, b, x3], job: [run]); var l = d.panelLayout(for: .compact)!; ok(l.leadingWing <= 232 && l.trailingWing <= 260, "at its widest it still fits (\(Int(l.leadingWing)), \(Int(l.trailingWing)))"); d.sports.starred = []
      // stars
      let s2 = LiveSports(defaults: suite); @MainActor func feed2(_ g: [SportsGame]) { s2.snapshots[eng.id] = .init(games: g, fetchedAt: .now); s2.updateLiveGames(at: .now) }
      s2.preferences.leagues = [eng.id]; feed2([a, b, x3]); @MainActor func shown() -> [String] { s2.barGames.map(\.id) }
      ok(shown() == [a.id, b.id] && s2.isStarred(a) && s2.isStarred(b) && !s2.isStarred(x3), "the first two come starred"); s2.toggleStar(x3); ok(shown() == [b.id, x3.id], "a third star replaces the oldest"); ok(LiveSports(defaults: suite).starred == [b.id, x3.id], "stars survive a restart")
      s2.toggleStar(x3); ok(shown() == [b.id], "removing a star takes the game off the bar, and nothing replaces it"); feed2([a, b, x3]); ok(shown() == [b.id], "it stays off"); ok(LiveSports(defaults: suite).unstarred == [x3.id], "even after a restart")
      let x4 = game("4"); feed2([a, b, x3, x4]); ok(shown() == [b.id, x4.id], "a game that starts later takes the free place"); feed2([a, game("2", "post"), x3, x4]); ok(shown().count == 2 && shown().contains(a.id) && !shown().contains(x3.id), "when one ends, a waiting game takes over, but not a removed one")
      s2.toggleStar(x3); ok(s2.isStarred(x3) && s2.unstarred.isEmpty, "starring it again brings it back"); feed2([a]); s2.toggleStar(a); ok(shown().isEmpty, "a lone game can be removed too"); s2.toggleStar(a); ok(shown() == [a.id], "and put back")
      // timer clicks on either side, then the star
      for g in [[a], []] as [[SportsGame]] { set(false, g, timer: true, meet: g.isEmpty); (w, f) = window(.compact); try? await Task.sleep(for: .seconds(0.8)); l = d.presentation.layout; let r = l.timerControlFrame
        await click(w, CGPoint(x: r.midX - f.minX, y: r.midY - f.minY)); let side = "right"; ok(d.timers.session?.paused == true, "timer pauses on the " + side)
        (w, f) = window(.compact); try? await Task.sleep(for: .seconds(0.6)); l = d.presentation.layout; let r2 = l.timerControlFrame
        ok(r2.width == 86 && abs(r2.minX - r.minX) < 1, "pausing adds an end button on the " + side)
        // the same spot, measured from the camera, resumes
        let same = r2.minX + 31; await click(w, CGPoint(x: same - f.minX, y: r2.midY - f.minY)); ok(d.timers.session?.paused == false, "clicking the time again resumes on the " + side)
        d.timers.togglePause(); (w, f) = window(.compact); try? await Task.sleep(for: .seconds(0.6)); let r3 = d.presentation.layout.timerControlFrame
        await click(w, CGPoint(x: (r3.maxX - 12) - f.minX, y: r3.midY - f.minY)); ok(d.timers.session == nil, "the x ends it on the " + side) }
      set(true, [a, b]); d.sports.starred = [a.id, b.id]; (w, f) = window(.compact); try? await Task.sleep(for: .seconds(0.8)); l = d.presentation.layout; ok(l.musicControlsFrame.maxX <= f.minX + l.leadingWing && f.minX + l.leadingWing - l.musicControlsFrame.maxX <= 10, "Spotify's controls sit next to the camera")
      set(false, [a, b]); d.sports.starred = []; forceHover = true; (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1))
      let star = CGPoint(x: IslandPresentation.contentInset - 8, y: f.height - bar0 - 21); await click(w, star); ok(d.sports.barGames.map(\.id) == [b.id], "clicking the star takes the game off the bar"); await click(w, star); ok(d.sports.isStarred(a), "clicking again puts it back")
      for (x, n) in [(IslandPresentation.contentInset + 4, "inside"), (IslandPresentation.contentInset - 18, "outside")] { await click(w, CGPoint(x: x, y: star.y)); ok(!d.sports.isStarred(a) && opened.isEmpty, "a click just \(n) the star counts"); await click(w, CGPoint(x: x, y: star.y)) }
      ok(d.presentation.layout.sportsHeight == IslandPresentation.gameHeight, "two games share a row")
      set(false, [a, b, x3])
      ok(d.panelLayout(for: .dashboard)?.sportsHeight == 2 * IslandPresentation.gameHeight + IslandPresentation.gameSpacing, "three games take two rows")
      do { // rows, with no empty space at any count
        let p = d.presentation; let all = (1...5).map { game("\($0)") }
        for (n, sizes) in [(1, [1]), (2, [2]), (3, [1, 2]), (4, [2, 2]), (5, [1, 2, 2])] {
          set(false, Array(all.prefix(n))); let rows = p.gameRows(d.sports); ok(rows.map(\.count) == sizes && rows.flatMap { $0 }.map(\.id) == all.prefix(n).map(\.id), "\(n) games in rows of \(sizes)") }
        set(false, Array(all.prefix(3))); p.leadGameID = all[1].id; ok(p.gameRows(d.sports)[0].map(\.id) == [all[1].id], "the main game gets the whole row")
        p.lifted = .game(all[2].id); ok(p.gameRows(d.sports)[0].map(\.id) == [all[2].id], "a game that just scored takes it"); p.lifted = nil; p.leadGameID = nil }
      set(false, [a, b])
      opened = []; await click(w, CGPoint(x: f.width * 0.75, y: f.height - bar0 - 21)); ok(opened == ["2"], "right column opens its own game")
      // opening a game
      opened = []; await click(w, CGPoint(x: f.width / 4, y: f.height - bar0 - 21)); ok(opened == ["1"], "clicking a game opens it \(opened)")
      await click(w, star); await click(w, star); ok(opened == ["1"], "its star doesn't open it")
      await click(w, CGPoint(x: f.width / 2 - 12, y: f.height - bar0 - 21)); ok(opened == ["1"] && d.sports.hiddenGames.map(\.id) == [a.id], "its x only hides it"); d.sports.hiddenGames.forEach(d.sports.showHidden)
      d.alerts.current = .goal(ScoreMoment(game: b, play: .init(player: "x", description: "y"))); (w, f) = window(.alert); try? await Task.sleep(for: .seconds(1)); let was = dismissed
      await click(w, CGPoint(x: f.width / 2, y: f.height - bar0 - 50)); ok(opened == ["1", "2"] && dismissed == was, "clicking a goal opens its game \(opened)")
      let gx = d.presentation.layout.alertCloseFrame; await click(w, CGPoint(x: gx.midX - f.minX, y: gx.midY - f.minY)); ok(opened == ["1", "2"] && dismissed == was + 1, "its x only closes it")
      // next game and pregame alerts
      opened = []; d.alerts.current = nil; set(false, []); func pre(_ id: String) -> SportsGame { SportsGame(eventID: id, league: eng, startsAt: Date().addingTimeInterval(599), state: "pre", clock: "", home: a.home, away: a.away, scoringPlays: []) }
      d.presentation.showsAll = false
      let empty = d.panelLayout(for: .dashboard)!.contentHeight
      d.sports.nextGame = pre("n")
      ok(d.panelLayout(for: .dashboard)!.contentHeight == empty, "Upcoming game takes no room in active view")
      set(true, [])
      ok(d.panelLayout(for: .dashboard)!.contentHeight == empty + IslandPresentation.musicHeight, "Music-only dashboard")
      set(false, [a])
      ok(d.panelLayout(for: .dashboard)!.contentHeight == empty + IslandPresentation.gameHeight, "Live game alone fills one row")
      set(false, [])
      d.presentation.showsAll = true
      d.sports.nextGame = pre("n"); (w, f) = window(.dashboard); try? await Task.sleep(for: .seconds(1)); await click(w, CGPoint(x: f.width / 2, y: f.height - bar0 - 11)); ok(opened == ["n"], "clicking the next game opens it \(opened)")
      let tall = f.height; set(false, [a]); d.sports.nextGame = pre("n"); let live = d.panelLayout(for: .dashboard)!; d.sports.nextGame = nil; ok(live.frame.height > d.panelLayout(for: .dashboard)!.frame.height, "Show more includes the next game beside live scores"); set(false, []); ok(d.panelLayout(for: .dashboard)!.frame.height < tall, "no empty space without one")
      for (k, e) in [(PregameNotice.Kind.starting, "p"), (.lineups, "pL")] { opened = []; d.alerts.current = .pregame(.init(game: pre("p"), kind: k)); (w, f) = window(.alert); try? await Task.sleep(for: .seconds(1)); await click(w, CGPoint(x: f.width / 2, y: f.height - bar0 - 50)); ok(opened == [e], "clicking a \(k) alert opens the right page \(opened)") }
      // keys, with pretend controls so the real volume never moves
      let kd = UserDefaults(suiteName: "matchisland.harness.keys")!; kd.removePersistentDomain(forName: "matchisland.harness.keys")
      let k = SystemKeys(defaults: kd); var vol = 0.5, br = 0.5, mu = false, works = true, vis = true, got: [SystemLevel] = []
      k.controls = SystemControls(volume: { works ? vol : nil }, setVolume: { vol = $0; return true }, muted: { mu }, setMuted: { mu = $0; return true }, brightness: { works ? br : nil }, setBrightness: { br = $0; return true })
      k.canShow = { vis }; k.changed = { got.append($0) }
      ok(k.handle(.volumeUp, down: true) && vol == 0.5625 && got.last == .init(kind: .volume, value: 0.5625), "volume up is one of 16 steps"); ok(k.handle(.volumeUp, down: false), "its release is handled too"); ok(!k.handle(.volumeUp, down: false), "a stray release goes to macOS")
      ok(k.handle(.volumeDown, down: true, modifiers: [.shift, .option]) && vol == 0.546875, "fine step"); vol = 0.03; _ = k.handle(.volumeDown, down: true); ok(vol == 0 && got.last!.isSilent && got.last!.icon == "speaker.slash.fill", "stops at zero"); vol = 1; _ = k.handle(.volumeUp, down: true); ok(vol == 1 && got.last?.value == 1, "stops at full and still shows")
      ok(k.handle(.mute, down: true) && mu && got.last!.muted, "mute"); let n0 = got.count; ok(k.handle(.mute, down: true, repeating: true) && mu && got.count == n0, "holding mute doesn't flicker"); _ = k.handle(.volumeUp, down: true); ok(!mu, "volume up unmutes")
      ok(k.handle(.brightnessDown, down: true) && br == 0.4375 && got.last?.kind == .brightness, "brightness")
      let n1 = got.count; ok(!k.handle(.volumeUp, down: true, modifiers: .option) && !k.handle(.brightnessUp, down: true, modifiers: .control), "Option and Control go to macOS"); works = false; ok(!k.handle(.volumeUp, down: true) && !k.handle(.brightnessUp, down: true) && !k.handle(.mute, down: true), "unsupported outputs go to macOS"); works = true; vis = false; ok(!k.handle(.volumeUp, down: true) && got.count == n1, "hidden island leaves keys to macOS")
      // real controls: read, then set the very same value
      let real = SystemControls(); if let v = real.volume() { ok(real.setVolume(v) && abs(real.volume()! - v) < 0.001, "real volume can be set") }; if let b = real.brightness() { ok(real.setBrightness(b) && abs(real.brightness()! - b) < 0.02, "real brightness can be set") } else { print("note: no adjustable display") }
      // glances
      let gl = SystemGlances(defaults: kd); let pods = DeviceStatus.headphones(name: "AirPods Pro", icon: "airpodspro", battery: 82)
      gl.show(pods); ok(gl.showing == .device(wide: false), "headphones show"); gl.show(.init(kind: .volume, value: 0.5)); ok(gl.showing == .level, "a key takes over"); try? await Task.sleep(for: .seconds(1.6)); ok(gl.showing == .device(wide: false) && gl.device == pods, "headphones come back"); try? await Task.sleep(for: .seconds(3.7)); ok(gl.showing == nil, "then it closes")
      gl.barIsFree = false; gl.show(pods); ok(gl.showing == nil, "waits for the small bar"); gl.barIsFree = true; ok(gl.showing != nil, "then shows"); gl.reset(); gl.setShowsDevices(false); gl.show(pods); ok(gl.showing == nil && !SystemGlances(defaults: kd).showsDevices, "turned off and remembered")
      var bw = BatteryWatch(); let seq = [(28,true),(21,true),(20,true),(19,true),(11,true),(10,true),(9,true),(9,false),(15,false),(15,true),(14,true)].map { bw.update(level: $0.0, onBattery: $0.1) }; ok(seq == [nil,nil,20,nil,nil,10,nil,nil,nil,15,nil], "battery once at 20 and 10, again after charging \(seq)"); var b2 = BatteryWatch(); ok(b2.update(level: 8, onBattery: true) == nil, "opening the app isn't news")
      let bt = #"{"SPBluetoothDataType":[{"device_connected":[{"My Pods":{"device_address":"AA:BB:CC:DD:EE:FF","device_vendorID":"0x004C","device_productID":"0x2014","device_minorType":"Headphones","device_batteryLevelLeft":"82%","device_batteryLevelRight":"79%","device_batteryLevelCase":"40%"}},{"Boom":{"device_address":"11:22:33:44:55:66","device_minorType":"Speaker"}}],"device_not_connected":[{"Old":{}}]}]}"#
      let bd = BluetoothDevice.connected(in: Data(bt.utf8)); let mt = BluetoothDevice.match(uid: "AA-BB-CC-DD-EE-FF:output", name: "x", in: bd); ok(bd.count == 2 && mt?.battery == 79 && mt?.icon == "airpodspro" && bd[1].isSpeaker, "reads the earbud battery and model"); ok(BluetoothDevice.connected(in: Data("{}".utf8)).isEmpty, "odd output is fine")
      for ic in ["battery.25percent","battery.0percent","speaker.wave.1.fill","airpodspro","airpodsmax","airpods.gen3","beats.headphones"] { ok(NSImage(systemSymbolName: ic, accessibilityDescription: nil) != nil, ic) }
      // the bar holds still when it's already wide enough
      set(true, [a]); d.alerts.current = nil; d.glances.showing = nil; let wide = d.panelLayout(for: .compact)!; d.glances.showing = .level; let lit = d.panelLayout(for: .compact)!; ok(wide.frame == lit.frame && lit.trailing == [.level] && lit.leading == wide.leading, "a busy bar doesn't resize"); set(false, []); ok(d.panelLayout(for: .compact)!.trailingWing == 118, "an idle bar grows to fit"); d.glances.showing = nil
      // links
      func link(_ u: String?, _ loc: String?, _ notes: String?) -> String? { UpcomingMeeting.joinURL(eventURL: u.flatMap(URL.init), location: loc, notes: notes)?.absoluteString }
      do { // batteries
        let js = #"{"SPBluetoothDataType":[{"device_connected":[{"Pods":{"device_address":"AA:BB:CC:DD:EE:FF","device_vendorID":"0x004C","device_productID":"0x2014","device_batteryLevelLeft":"82%","device_batteryLevelRight":"79%","device_batteryLevelCase":"60%"}}]}]}"#
        let bd = BluetoothDevice.connected(in: Data(js.utf8))[0]; let bi = BatteryItem(id: "u", name: "Pods", headphones: bd); ok(bi.gauges.map(\.level) == [79, 60] && bi.gauges[1].icon.contains("case"), "even buds share a ring, then the case")
        var ub = bd; ub.right = 45; ok(BatteryItem(id: "u", name: "Pods", headphones: ub).gauges.map(\.level) == [82, 45, 60], "uneven buds split"); ub.right = nil; ok(BatteryItem(id: "u", name: "Pods", headphones: ub).gauges.map(\.name) == ["Pods left", "Pods case"], "one bud on its own")
        ok(BatteryItem(macLevel: 21, onBattery: true, minutesLeft: 60) == nil && BatteryItem(macLevel: 15, onBattery: false, minutesLeft: nil) == nil, "Mac only when low and unplugged")
        let mb = BatteryItem(macLevel: 18, onBattery: true, minutesLeft: 70)!; ok(mb.gauges[0].isLow && mb.gauges[0].label == "Mac, 18%, 1 hr 10 min left", "Mac low with time left"); ok(BatteryItem(macLevel: 18, onBattery: true, minutesLeft: -1)?.gauges[0].detail == nil, "no time while macOS works it out")
        ok(BatteryItem(accessory: BluetoothDevice(name: "M", address: "1", type: "Mouse", battery: 50)) == nil && BatteryItem(accessory: BluetoothDevice(name: "M", address: "1", type: "Mouse", battery: 12))?.gauges[0].level == 12 && BatteryItem(accessory: BluetoothDevice(name: "S", address: "1", type: "Speaker", battery: 5)) == nil, "accessories only when low")
        ub.right = 45; let many = BatteryItem.gauges(for: [mb, BatteryItem(id: "u", name: "Pods", headphones: ub), BatteryItem(accessory: BluetoothDevice(name: "M", address: "1", type: "Mouse", battery: 12))!]); ok(many.map(\.level) == [45, 60, 12, 18], "four at most, the lowest, Mac last \(many.map(\.level))")
        ok(Set(["airpodspro","airpods.gen3","airpods","airpodsmax","beats.headphones","headphones","laptopcomputer","computermouse.fill","keyboard.fill","airpodpro.left","airpod.gen3.right","airpod.left","airpodspro.chargingcase.wireless.fill","airpods.gen3.chargingcase.wireless.fill","airpods.chargingcase.fill"]).allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }, "every icon exists")
        let m = DeviceMonitor { _ in }; m.set(bi, for: "u"); m.set(mb, for: "mac"); m.hideVisible(); ok(m.visible.isEmpty && m.hiddenItems.count == 2, "hides the line"); m.set(nil, for: "u"); m.set(bi, for: "u"); ok(m.visible == [bi], "back after reconnecting"); m.showHiddenItems(); ok(m.visible.count == 2, "show hidden brings it back")
        let ad = AppDelegate(); ad.presentation.showsAll = true; ad.glances.setShowsDevices(true); let e0 = ad.dashboardSize(available: 900, hasMusic: false).1; ad.devices.set(bi, for: "u"); ad.devices.set(mb, for: "mac"); let e1 = ad.dashboardSize(available: 900, hasMusic: false).1; ok(e1 - e0 == BatteryStrip.height + IslandPresentation.sectionSpacing, "one line however many"); ad.glances.setShowsDevices(false); ok(ad.dashboardSize(available: 900, hasMusic: false).1 == e0, "turned off in Settings"); ad.glances.setShowsDevices(true)
        // volume not from keys
        var lv = SystemLevel(kind: .volume, value: 0.5), seen: [Double] = []; let vw = VolumeWatch { lv }; vw.changed = { seen.append($0.muted ? -1 : $0.value) }
        vw.stayQuiet(for: 0); lv.value = 0.6; vw.check(); vw.check(); ok(seen == [0.6], "outside change shows once"); lv.muted = true; vw.check(); ok(seen == [0.6, -1], "outside mute shows")
        lv.muted = false; vw.stayQuiet(for: 0.3); lv.value = 0.61; vw.check(); ok(seen.count == 2, "settling after a key or switch stays quiet"); try? await Task.sleep(for: .seconds(0.35)); lv.value = 0.7; vw.check(); ok(seen.last == 0.7, "then listens again") }
      do { // clicking away from the mirror
        let ad = AppDelegate(); ad.spotify.track = nil; ad.createPanel(); let p = ad.panel!; p.alphaValue = 0; p.ignoresMouseEvents = true; ad.pointerTimer?.invalidate(); ad.presentation.isVisible = true
        @MainActor func open(pinned: Bool = false) { ad.setDashboardExpanded(true); ad.dashboardOpenedByAccessibility = false; ad.presentation.pinned = pinned; ad.presentation.utility = .mirror; ad.syncPanel() }
        let f = { ad.presentation.layout.frame }; open(); ad.pointerLocation = { CGPoint(x: f().midX, y: f().midY) }; ad.clickedAway(undecided: false); ok(ad.presentation.utility == .mirror, "clicking the mirror keeps it")
        ad.pointerLocation = { CGPoint(x: f().midX, y: f().minY - 60) }; ad.mirror.state = .starting; ad.clickedAway(undecided: true); ok(ad.presentation.utility == .mirror, "answering the camera prompt keeps it")
        ad.mirror.state = .live; ad.clickedAway(undecided: false); ok(ad.presentation.utility == nil && ad.mirror.state == .idle && ad.presentation.layout.mode == .compact, "clicking anywhere else closes it and stops the camera")
        open(pinned: true); ad.clickedAway(undecided: false); ok(ad.presentation.utility == nil && ad.presentation.layout.mode == .dashboard && ad.presentation.pinned, "a pinned island only loses the mirror"); ad.setDashboardExpanded(false); ad.presentation.utility = .shelf; ad.clickedAway(undecided: false); ok(ad.presentation.utility == .shelf, "other tools aren't affected"); ad.presentation.utility = nil; p.orderOut(nil) }
      do { // clicking away from an alert
        let ad = AppDelegate(); ad.spotify.track = nil; ad.createPanel(); let p = ad.panel!; p.alphaValue = 0; p.ignoresMouseEvents = true; ad.pointerTimer?.invalidate(); ad.presentation.isVisible = true
        let f = { ad.presentation.layout.frame }, mode = { ad.presentation.layout.mode }
        @MainActor func goal(_ id: String) -> IslandAlert { .goal(ScoreMoment(game: game(id), play: .init(player: "x", description: "y"))) }
        ad.syncPanel(); ok(ad.clickMonitors.isEmpty, "nothing open, so clicks aren't watched")
        ad.alerts.add(goal("c1")); ad.syncPanel(); ok(mode() == .alert && ad.clickMonitors.count == 2, "an alert watches for clicks")
        ad.pointerLocation = { CGPoint(x: f().midX, y: f().midY) }; ad.clickedAway(undecided: false); ok(mode() == .alert && ad.alerts.current != nil, "clicking the alert keeps it")
        ad.pointerLocation = { CGPoint(x: f().midX, y: f().minY - 60) }; ad.clickedAway(undecided: true); ok(mode() == .compact && ad.alerts.current == nil && ad.clickMonitors.isEmpty, "clicking anywhere else closes it and stops watching")
        ad.alerts.add(goal("c2")); ad.syncPanel(); ad.setDashboardExpanded(true); ok(mode() == .dashboard && ad.clickMonitors.isEmpty, "opening the island stops watching"); ad.setDashboardExpanded(false); ad.alerts.reset(); p.orderOut(nil) }
      do { // hovering shows whatever the bar does
        let ad = AppDelegate(); ad.spotify.track = .preview; ad.createPanel(); let p = ad.panel!; p.alphaValue = 0; p.ignoresMouseEvents = true; ad.pointerTimer?.invalidate(); ad.presentation.isVisible = true
        @MainActor func height() -> CGFloat { ad.syncPanel(); return ad.presentation.layout.contentHeight }
        let row = IslandPresentation.activityHeight + IslandPresentation.sectionSpacing
        ad.setDashboardExpanded(true); let alone = height(); ok(!ad.presentation.showsAll, "only what's active")
        ad.calendar.meeting = UpcomingMeeting(id: "soon", title: "soon", start: Date().addingTimeInterval(120), location: nil, joinURL: nil); ok(height() > alone, "a meeting about to start is there"); ad.calendar.meetings = []
        ad.timers.session = .init(kind: .timer, deadline: nil, pausedSeconds: 0); ok(height() == alone + row, "so is a finished timer"); ad.timers.session = nil
        ad.spotify.track = Track(id: "p", title: "p", artist: "p", artworkURL: nil, duration: 100, position: 1, playing: false, sampledAt: .now); ad.sports.liveGames = [a]; ok(height() == alone + IslandPresentation.gameHeight + IslandPresentation.sectionSpacing && !ad.presentation.showsAll, "and a paused song")
        ad.sports.liveGames = [a, b, x3]; ad.sports.starred = [b.id]; ad.setDashboardExpanded(false); ad.setDashboardExpanded(true); ok(ad.presentation.gameRows(ad.sports)[0].map(\.id) == [b.id], "a starred game leads when it opens")
        ad.sports.starred = [a.id]; ad.syncPanel(); ok(ad.presentation.gameRows(ad.sports)[0].map(\.id) == [b.id], "and rows hold still until it closes")
        ad.sports.starred = []; ad.sports.liveGames = []; ad.setDashboardExpanded(false); p.orderOut(nil) }
      do { // typing a time
        let ad = AppDelegate(); ad.spotify.track = nil; ad.createPanel(); let p = ad.panel!; p.alphaValue = 0; p.ignoresMouseEvents = true; ad.pointerTimer?.invalidate(); var asked = 0; ad.takeKeyboard = { _ in asked += 1 }
        ad.presentation.isVisible = true; ad.setDashboardExpanded(true); let rv = (p.contentView as! IslandHost).rootView
        try? await Task.sleep(for: .seconds(0.5))
        ok(ad.presentation.requiresFullDashboard && ad.presentation.showsAll && ad.presentation.askSpace > 0, "Idle notch opens all tools")
        rv.toggleDashboardDetails()
        ok(ad.presentation.showsAll && !IslandPresentation().showsAll, "Idle view cannot collapse or overwrite preference")
        ad.spotify.track = Track.preview
        ad.syncPanel()
        try? await Task.sleep(for: .seconds(0.5))
        ok(!ad.presentation.showsAll && ad.presentation.askSpace == 0, "Activity restores the saved view")
        tap(NSPoint(x: IslandPresentation.contentInset - 8, y: p.frame.height - 2))
        try? await Task.sleep(for: .seconds(0.5))
        ok(ad.presentation.showsAll && ad.presentation.askSpace > 0, "Show more reveals Quick Ask")
        // near misses
        tap(NSPoint(x: IslandPresentation.contentInset + 15, y: ad.presentation.askSpace + IslandPresentation.bottomPadding + IslandPresentation.controlsHeight + 4)); try? await Task.sleep(for: .seconds(0.4))
        ok(ad.presentation.utility == .shelf, "a click just above a tool's icon counts"); ad.setUtility(nil); try? await Task.sleep(for: .seconds(0.4))
        ad.presentation.ask.question = "hi"; try? await Task.sleep(for: .seconds(0.3))
        tap(NSPoint(x: p.frame.width - IslandPresentation.contentInset - 5 - 30 - 2 - 4, y: IslandPresentation.bottomPadding + 28)); try? await Task.sleep(for: .seconds(0.3))
        ok(ad.presentation.ask.question.isEmpty, "so does one beside Quick Ask's x, not only on its lines")
        rv.setTimerSetup(true); ok(!p.canBecomeKey, "never takes the keyboard on its own"); try? await Task.sleep(for: .seconds(0.6))
        @MainActor func tap(_ q: NSPoint) { for k in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { p.sendEvent(NSEvent.mouseEvent(with: k, location: q, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) } }
        @MainActor func type(_ t: String, _ code: UInt16 = 0) { p.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, characters: t, charactersIgnoringModifiers: t, isARepeat: false, keyCode: code)!) }
        let row = ad.presentation.askSpace + IslandPresentation.bottomPadding + IslandPresentation.controlsHeight + IslandPresentation.sectionSpacing + IslandPresentation.timerSetupHeight * 0.75
        @MainActor func begin() async { for x in stride(from: 120.0, through: 150, by: 4) where !ad.presentation.isTyping { tap(NSPoint(x: p.frame.width - x, y: row)); try? await Task.sleep(for: .seconds(0.12)) }; try? await Task.sleep(for: .seconds(0.3)) }
        await begin(); ok(ad.presentation.isTyping && asked == 1 && p.canBecomeKey, "clicking the number starts typing"); ok(p.firstResponder is NSTextView, "the field is ready for keys")
        for c in "4x7" { type(String(c)) }; try? await Task.sleep(for: .seconds(0.2)); ok((p.firstResponder as? NSTextView)?.string == "47", "only digits stay")
        type("\r", 36); try? await Task.sleep(for: .seconds(0.3)); ok(abs((ad.timers.session?.secondsLeft(at: .now) ?? 0) - 47 * 60) < 3, "Return starts what was typed"); ok(!ad.presentation.isTyping && !p.canBecomeKey, "and gives the keyboard back")
        ad.timers.dismiss(); rv.setTimerSetup(true); try? await Task.sleep(for: .seconds(0.5)); await begin(); type("9"); type("\u{1b}", 53); try? await Task.sleep(for: .seconds(0.3)); ok(!ad.presentation.isTyping && ad.timers.session == nil, "Escape cancels"); await begin(); rv.setTimerSetup(false); ok(!ad.presentation.isTyping, "closing the setup ends typing")
        try? await Task.sleep(for: .seconds(0.5))
        tap(NSPoint(x: p.frame.width / 2, y: IslandPresentation.bottomPadding + 17))
        try? await Task.sleep(for: .seconds(0.3))
        ok(ad.presentation.editingQuestion && p.canBecomeKey, "Quick Ask takes focus on click")
        type("q"); try? await Task.sleep(for: .seconds(0.2))
        ok(ad.presentation.ask.question == "q", "Quick Ask accepts keyboard input")
        let select = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        p.sendEvent(select)
        ok((p.firstResponder as? NSTextView)?.selectedRange().length == 1, "Command-A selects Quick Ask text")
        type("\u{1b}", 53); try? await Task.sleep(for: .seconds(0.3))
        ok(!p.canBecomeKey && ad.presentation.ask.question.isEmpty, "Escape clears Quick Ask and releases focus")
        ad.setDashboardExpanded(false)
        ad.setDashboardExpanded(true)
        ok(ad.presentation.showsAll && ad.presentation.askSpace > 0 && IslandPresentation().showsAll, "Show more survives reopening and relaunch")
        try? await Task.sleep(for: .seconds(0.5))
        tap(NSPoint(x: IslandPresentation.contentInset - 8, y: p.frame.height - 2))
        try? await Task.sleep(for: .seconds(0.4))
        ok(!ad.presentation.showsAll, "Upper-left arrow collapses the full dashboard")
        ad.spotify.track = nil
        ad.syncPanel()
        ok(ad.presentation.requiresFullDashboard && ad.presentation.showsAll, "Stopping final activity reveals all tools")
        ad.setDashboardExpanded(false)
        ok(!ad.presentation.showsAll && !IslandPresentation().showsAll, "Show less survives closing and relaunch")
        ad.presentation.showsAll = true
        ad.closeDashboardOptions()
        ok(!ad.presentation.showsAll, "Temporary expansion does not overwrite Show less")
        p.orderOut(nil) }
      do { let q = DateComponents(calendar: .current, year: 2026, month: 3, day: 7, hour: 23, minute: 30).date!; ok(UpcomingMeeting.googleURL(on: q)?.absoluteString == "https://calendar.google.com/calendar/r/day/2026/3/7", "google day link")
        let mc = MeetingCalendar(defaults: suite); var ic = UpcomingMeeting(id: "i", title: "i", start: q, location: nil, joinURL: nil); ok(!mc.opensInGoogle(nil), "Calendar app by default"); mc.setOpensGoogle(true)
        ok(mc.opensInGoogle(nil) && mc.opensInGoogle(ic) && MeetingCalendar(defaults: suite).opensGoogle, "google choice is kept"); ic.mayBeGoogle = false; ok(!mc.opensInGoogle(ic), "iCloud events stay in Calendar"); mc.setOpensGoogle(false) }
      do { func lab(_ l: String?, _ n: String?) -> String { UpcomingMeeting(id: "x", title: "x", start: .now, location: nil, joinURL: UpcomingMeeting.joinURL(eventURL: nil, location: l, notes: n)).joinLabel }
        ok(lab(nil, "-::~:~::-\nJoin with Google Meet: https://meet.google.com/abc-defg-hij\nOr dial: +1 555 010 0000\nhttps://tel.meet/abc-defg-hij?pin=1\n-::~:~::-") == "Join Meet", "google invite is Meet")
        ok(lab("https://us02web.zoom.us/j/123", "https://meet.google.com/abc") == "Join Zoom", "location wins over notes"); ok(lab(nil, "https://app.slack.com/huddle/T1/C1") == "Join Slack", "slack huddle")
        ok(UpcomingMeeting.joinURL(eventURL: nil, location: nil, notes: "see https://app.slack.com/client/T1/C1 and https://discord.com/channels/1/2") == nil, "chat messages aren't meetings")
        ok(lab(nil, "https://discord.gg/abc") == "Join Discord" && lab(nil, "https://whereby.com/room") == "Join Whereby" && lab(nil, "https://v.ringcentral.com/join/1") == "Join RingCentral" && lab(nil, "https://meet.goto.com/1") == "Join GoTo", "other services named")
        ok(lab("https://riverside.fm/studio/x", nil) == "Open Link", "unknown link in the location still opens"); ok(UpcomingMeeting.joinURL(eventURL: nil, location: "Room 4", notes: "https://example.com/doc") == nil, "a document isn't a meeting") }
      let z = "https://us02web.zoom.us/j/123456789?pwd=aB.1", gm = "https://meet.google.com/abc-defg-hij"
      ok(link("https://docs.google.com/document/d/1", nil, "Join: \(z)\nMore") == z, "the meeting beats a doc in the URL field"); ok(link(nil, nil, "Find your number https://us02web.zoom.us/u/abc then \(z)") == z, "skips Zoom's dial-in page"); ok(link(nil, gm, z) == gm, "location before notes"); ok(link("https://docs.google.com/document/d/1", nil, "hi") == "https://docs.google.com/document/d/1", "a plain event link still opens"); ok(link(nil, nil, "see https://example.com") == nil, "other links in notes don't count")
      let tms = "https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d"; let enc = tms.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
      ok(link(nil, nil, "Click <https://nam02.safelinks.protection.outlook.com/?url=\(enc)&data=05&reserved=0>") == tms, "finds Teams inside an Outlook safe link"); ok(link(nil, nil, "https://urldefense.com/v3/__\(z)__;!!abc") == z, "and inside a mail filter's"); ok(link(nil, nil, "https://teams.microsoft.com/meetingOptions/?x=1 \(tms)") == tms, "skips Teams meeting options"); ok(link(nil, nil, "https://notzoom.us/j/1") == nil, "lookalike host")
      func app(_ u: String) -> String? { UpcomingMeeting.appURL(for: URL(string: u)!)?.absoluteString }
      ok(app(z) == "zoommtg://us02web.zoom.us/join?action=join&confno=123456789&pwd=aB.1", "opens in Zoom \(app(z) ?? "")"); ok(app("https://zoom.us/my/sam") == nil && app("https://zoom.us/j/1?tk=a") == nil && app(gm) == nil, "others use the browser"); ok(app(tms) == tms.replacingOccurrences(of: "https:", with: "msteams:"), "opens in Teams"); print("note: zoom app handles it:", NSWorkspace.shared.urlForApplication(toOpen: URL(string: app(z)!)!) != nil)
      // timing
      let t0 = Date(); func mk(_ id: String, _ s: Double, _ l: String? = z, guests: Bool = true, len: Double = 3600) -> UpcomingMeeting { .init(id: id, title: id, start: t0.addingTimeInterval(s), location: nil, joinURL: l.flatMap(URL.init), end: t0.addingTimeInterval(s + len), hasGuests: guests) }
      ok([200.0, 45, -10, -190].map { mk("a", $0).timing(at: t0) } == ["In 4 min","In 45 sec","Starting now","Started 3 min ago"] && [200.0, 45, -10, -190].map { mk("a", $0).countdown(at: t0) } == ["4m","45s","Now","3m ago"], "timing words"); ok(mk("a", 1).joinLabel == "Join Zoom" && mk("a", 1, gm).joinLabel == "Join Meet" && mk("a", 1, "https://x.com/1").joinLabel == "Open Link", "button names")
      // what shows
      let md = UserDefaults(suiteName: "matchisland.harness.meet")!; md.removePersistentDomain(forName: "matchisland.harness.meet"); @MainActor func fresh() -> MeetingCalendar { let c = MeetingCalendar(defaults: md); c.preview = true; return c }
      let mq = fresh(); mq.events = [mk("old", -1000), mk("late", -600), mk("nolink", -400, nil), mk("solo", 100, nil, guests: false), mk("soon", 120), mk("far", 400)]; mq.refresh(); ok(mq.meetings.map(\.id) == ["late","soon"], "shows late and soon ones \(mq.meetings.map(\.id))"); ok(mq.meeting?.id == "soon", "the bar takes the nearest"); mq.setIncludesSolo(true); ok(mq.meetings.map(\.id) == ["late","solo","soon"], "solo when asked"); mq.setLeadMinutes(10); ok(mq.meetings.map(\.id).contains("far"), "earlier countdown"); let q2 = fresh(); ok(q2.leadMinutes == 10 && q2.includesSolo, "remembered"); mq.setIncludesSolo(false); mq.setLeadMinutes(5)
      mq.joined.insert(mk("late", -600).key); mq.refresh(); ok(mq.meetings.map(\.id) == ["soon"], "joining clears it"); if Calendar.current.isDateInToday(t0.addingTimeInterval(400)), Calendar.current.isDateInToday(t0.addingTimeInterval(-1000)) { ok(mq.agenda.map(\.id).contains("late") && mq.agenda.map(\.id).contains("soon"), "but it can be rejoined from the schedule"); ok(mq.next?.id == "solo", "next today") } else { print("note: near midnight, schedule checks skipped") }
      mq.setEnabled(false); ok(mq.meetings.isEmpty, "off"); mq.setEnabled(true)
      // alerts
      @MainActor func fired(_ e: [UpcomingMeeting], _ secs: Double, join: String? = nil) async -> [String] { let c = fresh(); var got: [String] = []; let s = c.alerts.sink { got.append($0.id) }; c.events = e; if let join { c.joined.insert(e.first { $0.id == join }!.key) }; c.refresh(); try? await Task.sleep(for: .seconds(secs)); c.refresh(); _ = s; return got }
      func soon(_ id: String, _ s: Double, _ l: String? = z) -> UpcomingMeeting { .init(id: id, title: id, start: Date().addingTimeInterval(s), location: nil, joinURL: l.flatMap(URL.init), end: Date().addingTimeInterval(3600)) }
      var r = await fired([soon("a", 1)], 1.6); ok(r == ["a","a"], "a minute before, then at the start \(r)"); r = await fired([soon("a", 1, nil)], 1.6); ok(r == ["a"], "no second nudge without a link"); r = await fired([soon("a", 1), soon("b", 1.01)], 1.6); ok(r == ["a","a"], "two together share an alert \(r)"); r = await fired([soon("a", 1), soon("b", 1.01)], 1.6, join: "a"); ok(r == ["b"], "no nudge for the one you skipped \(r)"); r = await fired([soon("a", -200)], 0.3); ok(r.isEmpty, "opening the app late doesn't alert"); r = await fired([soon("a", 60.5)], 1); ok(r == ["a"], "on time")
      // clicks in the open island
      d.presentation.showsAll = true; d.calendar.preview = true; d.calendar.events = []; d.calendar.meetings = [mk("m1", 50, nil), mk("m2", 50, nil)]; set(false, []); d.calendar.meetings = [mk("m1", 50, nil), mk("m2", 50, nil)]; let h2 = d.panelLayout(for: .dashboard)!.frame.height; d.calendar.meetings = [mk("m1", 50, nil)]; ok(h2 - d.panelLayout(for: .dashboard)!.frame.height == 30, "room for both"); d.calendar.meetings = []
      // notes
      func n(_ t: String) -> MeetingNotes { MeetingNotes(t) }
      let zoomInvite = "Agenda: pick a layout\nSpec: https://docs.google.com/document/d/1/edit\n\nMaya Chen is inviting you to a scheduled Zoom meeting.\n\nJoin Zoom Meeting\nhttps://us02web.zoom.us/j/123456789?pwd=x\n\nMeeting ID: 123 456 789\nPasscode: 112233\n\n---\n\nOne tap mobile\n+16699006833,,123456789#,,,,*112233# US (San Jose)\n\nDial by your location\n• +1 669 900 6833 US (San Jose)\nMeeting ID: 123 456 789\nFind your local number: https://us02web.zoom.us/u/abc"
      let nz = n(zoomInvite); ok(nz.text?.hasPrefix("Agenda: pick a layout") == true && !nz.text!.contains("669") && !nz.text!.contains("Passcode") && !nz.text!.contains("zoom") && nz.links == [.init(title: "Spec", url: URL(string: "https://docs.google.com/document/d/1/edit")!)], "Zoom invite leaves the agenda and doc: \(nz)")
      let ng = n("Weekly sync<br><ul><li>Hiring</li><li>Launch &amp; press</li></ul><a href=\"https://www.google.com/url?q=https://figma.com/file/9&amp;sa=D\">Launch board</a><br>-::~:~::~:~:~:~:~::~:~::-<br>Join with Google Meet: https://meet.google.com/abc-defg-hij<br>Learn more about Meet at: https://support.google.com/a/users/answer/9282720<br>-::~:~::~:~:~:~:~::~:~::-"); ok(ng.text == "Weekly sync\n\n• Hiring\n• Launch & press", "Google HTML: \(ng.text ?? "nil")"); ok(ng.links == [.init(title: "Launch board", url: URL(string: "https://figma.com/file/9")!)], "with its link \(ng.links)")
      let nt = n("Budget check-in\n\n________________________________________________________________________________\nMicrosoft Teams meeting\nJoin: https://teams.microsoft.com/l/meetup-join/x\nMeeting ID: 212 333 444 55\nPasscode: aB12\n________________________________\nNeed help? | System reference\nDial in by phone\n+1 323-555-0100,,1# United States, Los Angeles\nFor organizers: Meeting options\n________________________________________________________________________________"); ok(nt.text == "Budget check-in" && !nt.text!.contains("323") && !nt.text!.contains("Passcode") && nt.links.isEmpty, "Teams invite: \(nt)")
      ok(n(zoomInvite.components(separatedBy: "\n\n")[1]).text == nil && n("").text == nil && n("  \n ").text == nil, "nothing worth showing is nothing"); ok(n("Budget: 2026-01-15 10:00, call Sam at 3").text != nil && n("1. Intro\n2. Demo\n2026 goals").text == "1. Intro\n2. Demo\n2026 goals", "ordinary numbers stay"); ok(n("See https://github.com/a/b and https://example.com/x for context").links.map(\.title) == ["GitHub","example.com"], "links inside a sentence"); ok(n("[file](file:///etc/passwd) javascript:alert(1)").links.isEmpty, "only web links")
      // people
      let gs: [MeetingGuest] = [.init(name: "Sam", reply: .none), .init(name: "Ana", reply: .declined), .init(name: "Maya", reply: .accepted, isOrganizer: true), .init(name: "Leo", reply: .maybe), .init(name: "Priya", reply: .accepted)]; ok(gs.summary == "Maya (organizer), Priya, Leo and 2 more", gs.summary); ok(gs.replies == "2 accepted, 1 maybe, 1 declined, 1 no reply", gs.replies); ok([gs[2]].replies == "Accepted" && [gs[0], gs[0]].replies == "No replies yet", "short replies")
      // gaps
      let gb = Date(); func g(_ id: String, _ a: Double, _ b: Double) -> UpcomingMeeting { .init(id: id, title: id, start: gb.addingTimeInterval(a * 60), location: nil, joinURL: nil, end: gb.addingTimeInterval(b * 60)) }
      func gapsOf(_ e: [UpcomingMeeting], _ now: Date?) -> [String] { AgendaLine.lines(for: e, from: now).map { if case .gap(let m, _) = $0 { return "\(m)" }; return "e" } }
      ok(gapsOf([g("a", -10, 60), g("b", 20, 30), g("c", 80, 90), g("d", 150, 160)], gb) == ["e","e","e","60","e"], "gaps ignore overlaps and short breaks"); ok(gapsOf([g("a", 80, 90)], gb) == ["80","e"] && gapsOf([g("a", 80, 90)], nil) == ["e"], "free until the first one, today only"); ok(UpcomingMeeting.duration(80) == "1 hr 20 min" && UpcomingMeeting.duration(60) == "1 hr" && UpcomingMeeting.duration(5) == "5 min", "durations")
      // in a meeting
      let im = fresh(); func iv(_ id: String, _ a: Double, _ b: Double, _ l: String? = z) -> UpcomingMeeting { .init(id: id, title: id, start: Date().addingTimeInterval(a), location: nil, joinURL: l.flatMap(URL.init), end: Date().addingTimeInterval(b)) }
      let i1 = iv("a", -600, 301), i2 = iv("b", 900, 1800); im.events = [i1, i2]; im.refresh(); ok(im.current == nil && im.meetings.map(\.id) == ["a"], "not in it until you join"); var ends: [String] = []; let es = im.ending.sink { ends.append($0.id) }
      im.joined.insert(i1.key); im.refresh(); ok(im.current?.id == "a" && im.meetings.isEmpty && im.rows.map(\.id) == ["a"], "joined, it's the current one"); ok(ends.isEmpty, "no early warning"); try? await Task.sleep(for: .seconds(1.4)); im.refresh(); ok(ends == ["a"], "one warning at five minutes \(ends)"); ok(im.following(i1)?.id == "b", "knows what's next"); im.hide(i1); ok(im.current == nil && im.hiddenMeetings.map(\.id) == ["a"], "× hides it"); im.hiddenMeetings.forEach(im.showHidden); ok(im.current?.id == "a", "and it comes back"); _ = es
      let nl = fresh(); nl.events = [iv("room", -60, 1800, nil)]; nl.refresh(); ok(nl.current?.id == "room" && nl.meetings.isEmpty, "a meeting with no link counts once it starts"); ok(i1.timeLeft(at: i1.finish.addingTimeInterval(-700)) == "12m left" && i1.afterward(nil) == "Nothing after this today" && i1.afterward(i2).hasPrefix("b is next") == true, "words \(i1.afterward(i2))"); ok(iv("a", -600, -1).isOver(at: .now), "over")
      ok(UpcomingMeeting(id: "A:B/1", title: "", start: Date(timeIntervalSince1970: 0), location: nil, joinURL: nil, repeats: true).calendarURL?.absoluteString.hasPrefix("ical://ekevent/19700101T000000Z/") == true, "Calendar link for a repeating event"); print("note: Calendar handles its links:", NSWorkspace.shared.urlForApplication(toOpen: mk("a", 0).calendarURL!)?.lastPathComponent ?? "no", "| maps:", NSWorkspace.shared.urlForApplication(toOpen: URL(string: "maps://?daddr=x")!)?.lastPathComponent ?? "no")
      // clicks: real buttons in the real panel layout
      d.calendar.events = [mk("m1", 100)]; d.calendar.meetings = d.calendar.events; d.calendar.current = nil; ok(d.panelLayout(for: .dashboard) != nil, "layout with a meeting"); d.createPanel(); d.pointerTimer?.invalidate(); d.panel!.alphaValue = 0; d.panel!.ignoresMouseEvents = true; let rv = (d.panel!.contentView as! IslandHost).rootView
      let k1 = d.calendar.events[0].key; d.setDashboardExpanded(true); let h0 = d.presentation.layout.frame.height
      rv.toggleEvent(k1); let h1 = d.presentation.layout.frame.height; ok(d.presentation.utility == nil && h1 > h0 + 40, "clicking a meeting unfolds it without opening the day"); rv.toggleEvent(k1); ok(d.presentation.layout.frame.height == h0 && d.presentation.openEvent == nil, "clicking again puts back exactly what was there")
      rv.toggleEvent(k1); rv.showDay(.today); ok(d.presentation.openEvent == k1 && d.presentation.layout.frame.height > h1, "opening the day keeps it unfolded"); rv.showDay(.tomorrow); ok(d.presentation.openEvent == nil && d.presentation.agendaDay == .tomorrow, "another day starts folded"); d.setUtility(nil); ok(d.presentation.layout.frame.height == h0 && d.presentation.agendaDay == .today, "closing the day returns to the one row")
      d.setDashboardExpanded(false); d.alerts.current = .meeting(d.calendar.events[0]); d.syncPanel(); ok(d.presentation.layout.mode == .alert, "alert"); rv.toggleEvent(k1); ok(d.presentation.layout.mode == .dashboard && d.presentation.openEvent == k1, "clicking an alert opens the island unfolded"); d.alerts.current = nil; d.dashboardOpen = false; d.setDashboardExpanded(false); d.panel!.orderOut(nil); d.calendar.meetings = []; d.calendar.events = []
      _ = sub; print("failures:", fails); exit(Int32(fails))
    }
    app.run()
  }
}
