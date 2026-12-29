@preconcurrency import AppKit
import SwiftUI
import Combine
let testHover = PassthroughSubject<String, Never>()
@MainActor var testMouse = CGPoint(x: 5, y: 5)
@main enum HoverTests {
  @MainActor static func main() {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    var fails = 0
    @MainActor func ok(_ c: Bool, _ n: String) { print(c ? "pass" : "FAIL", n); if !c { fails += 1 } }
    @MainActor func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    @MainActor func until(_ done: () -> Bool) async { for _ in 0..<60 where !done() { await wait(0.05) } }
    let eng = League.catalog.first { $0.id == "eng.1" }!
    func team(_ id: String) -> SportsTeam { SportsTeam(id: id, displayName: id, abbreviation: id, shortDisplayName: id, logo: nil) }
    func game(_ e: String) -> SportsGame { SportsGame(eventID: e, league: eng, startsAt: .now, state: "in", clock: "78′", home: .init(team: team("h"+e), score: 2), away: .init(team: team("a"+e), score: 1), scoringPlays: []) }
    Task { @MainActor in
      let d = AppDelegate(), p = d.presentation
      var at = CGPoint(x: -9000, y: 0); d.pointerLocation = { at }
      p.isVisible = true; d.calendar.preview = true; d.createPanel(); d.panel!.alphaValue = 0; d.panel!.ignoresMouseEvents = true
      let g = [game("1"), game("2"), game("3")]
      d.sports.liveGames = g
      d.calendar.meeting = UpcomingMeeting(id: "m", title: "Design review", start: Date().addingTimeInterval(200), location: nil, joinURL: nil)
      d.jobs.jobs = [Job(id: "j", source: .claude, title: "job", startedAt: .now, updatedAt: .now)]
      d.syncPanel(); await wait(0.3)
      var changes = 0, last = p.layout.mode
      let watch = p.$layout.sink { if $0.mode != last { last = $0.mode; changes += 1 } }
      // far right
      let small = p.layout.frame, wide = d.panelLayout(for: .dashboard)!.frame
      ok(small.maxX > wide.maxX + 20, "small island is wider than the open one (\(Int(small.maxX - wide.maxX))pt)")
      at = CGPoint(x: small.maxX - 6, y: small.midY); await wait(2.5)
      ok(p.layout.mode == .dashboard && changes == 1, "opening from the far right stays open (changes: \(changes))")
      at = CGPoint(x: small.maxX - 6, y: small.minY - 40); await wait(0.35); ok(p.layout.mode == .dashboard, "there's time to come down to it")
      at = CGPoint(x: wide.midX, y: wide.midY); await wait(1); ok(p.layout.mode == .dashboard && changes == 1, "still open once inside")
      at = CGPoint(x: small.maxX - 6, y: small.midY); await wait(1.2); ok(changes == 1, "going back out to the right doesn't flip it either")
      at = CGPoint(x: small.maxX + 200, y: small.minY - 300); await wait(1.2); ok(p.layout.mode == .compact && changes == 2, "leaving closes it once")
d.spotify.track = .preview; d.sports.starred = [g[0].id, g[1].id]; d.syncPanel(); await wait(0.4); let left = p.layout.frame.minX
      at = CGPoint(x: left + 4, y: small.midY); await wait(1.5); ok(p.layout.mode == .dashboard && changes == 3, "opening from the far left stays open too"); at = CGPoint(x: -9000, y: 0); await wait(1); d.spotify.track = nil; d.sports.starred = []; d.syncPanel(); await wait(0.4)
      // ending a paused timer under the pointer; the game then moves there
      d.jobs.jobs = []; d.calendar.meeting = nil; d.sports.liveGames = [g[0]]; d.timers.session = .init(kind: .focus, deadline: nil, pausedSeconds: 300); d.syncPanel(); await wait(0.4)
      let tf = p.layout.timerControlFrame; at = CGPoint(x: tf.maxX - 12, y: tf.midY); await wait(0.6); ok(p.layout.mode == .compact && d.timers.session?.paused == true, "resting on the end button doesn't open the island")
      (d.panel!.contentView as! IslandHost).rootView.endTimer(); await wait(0.8); ok(d.timers.session == nil && p.layout.mode == .compact, "ending it doesn't open the island either")
      at = CGPoint(x: -9000, y: 0); await wait(0.4); at = CGPoint(x: p.layout.frame.maxX - 20, y: p.layout.frame.midY); await wait(0.6); ok(p.layout.mode == .dashboard, "coming back opens it as usual"); at = CGPoint(x: -9000, y: 0); await wait(0.8)
      d.jobs.jobs = [Job(id: "j", source: .claude, title: "job", startedAt: .now, updatedAt: .now)]; d.sports.liveGames = g; d.calendar.meeting = UpcomingMeeting(id: "m", title: "Design review", start: Date().addingTimeInterval(200), location: nil, joinURL: nil); d.syncPanel(); await wait(0.4)
      // shelf
      @MainActor func icon() -> CGPoint { let f = p.layout.frame; return CGPoint(x: f.minX + 44, y: f.minY + p.askSpace + 28) }
      @MainActor func open() async { at = CGPoint(x: small.midX, y: small.midY); await wait(0.6); if !p.showsAll { d.toggleDashboardDetails(); await wait(0.4) }; at = icon(); await wait(0.1); d.panel!.contentView.map { ($0 as! IslandHost).rootView.peekShelf() }; await wait(0.5) }
      await open(); let top = p.layout.frame.maxY
      ok(p.utility == .shelf && p.shelfPeeking && d.isOverShelf(at), "peeking opens the Shelf under the pointer"); await wait(1.2); ok(p.utility == .shelf, "it stays while the pointer is on it")
      at = icon(); await wait(1); ok(p.utility == .shelf, "it stays on the bottom row")
      let games = CGPoint(x: small.midX, y: top - 110)
      at = games; await wait(0.2); at = CGPoint(x: small.midX, y: p.layout.frame.minY + p.askSpace + 90); await wait(0.6); ok(p.utility == .shelf, "a brief slip off doesn't close it")
      at = games; await wait(0.8); ok(p.utility == nil && p.layout.mode == .dashboard, "moving off closes the Shelf, not the island")
      at = icon(); await open(); at = CGPoint(x: at.x, y: p.layout.frame.minY + p.askSpace + 90); d.panel!.mousePressed?(); at = games; await wait(1); ok(p.utility == .shelf && !p.shelfPeeking, "clicking in it keeps it open")
      d.setUtility(nil); d.setUtility(.shelf); await wait(1); ok(p.utility == .shelf, "opened with a click, it stays")
      d.setUtility(nil); await open(); d.updateShelfDrag(true); d.updateShelfDrag(false); at = games; await wait(1); ok(p.utility == .shelf, "dropping something keeps it open")
      d.setUtility(nil); await open(); at = CGPoint(x: -9000, y: 0); await wait(1); ok(p.layout.mode == .compact && p.utility == nil && !p.shelfPeeking, "leaving the island closes everything")
      at = CGPoint(x: small.midX, y: small.midY); await wait(0.6); p.pinned = true; at = CGPoint(x: -9000, y: 0); await wait(1.5); ok(p.layout.mode == .dashboard, "pinned, it stays open")
      d.alert(.goal(ScoreMoment(game: g[0], play: .init(player: "x", description: "y")))); await wait(0.3); ok(p.layout.mode == .dashboard && d.alerts.current == nil, "an alert doesn't replace it")
      at = CGPoint(x: small.midX, y: small.midY); await wait(0.4); at = icon(); d.panel!.contentView.map { ($0 as! IslandHost).rootView.peekShelf() }; await wait(0.4); at = CGPoint(x: -9000, y: 0); await wait(1); ok(p.utility == nil && p.layout.mode == .dashboard, "a Shelf peek still closes")
      at = CGPoint(x: small.midX, y: small.midY); await wait(0.3); p.pinned = false; await wait(0.6); ok(p.layout.mode == .dashboard, "unpinning doesn't close it under the pointer"); at = CGPoint(x: -9000, y: 0); await wait(0.9); ok(p.layout.mode == .compact, "then it closes as usual")
      at = CGPoint(x: small.midX, y: small.midY); await wait(0.6); p.pinned = true; d.setVisibility(false); ok(!p.pinned, "hiding the island unpins it"); d.setVisibility(true); d.panel!.alphaValue = 0; at = CGPoint(x: -9000, y: 0); await wait(1)
      // games: real hover events
      at = CGPoint(x: small.midX, y: small.midY); await wait(1)
      var seen: [String?] = []; let w2 = p.$catchUpGameID.dropFirst().sink { seen.append($0) }
      at = CGPoint(x: p.layout.frame.midX, y: p.layout.frame.minY + 70)
      @MainActor func rest(_ i: Int) { testMouse.x += 10; testHover.send(i < 0 ? "" : g[i].id) }
      rest(0); await wait(0.3); rest(1); await wait(0.3); rest(2); await wait(0.3); rest(-1); await wait(0.9)
      ok(seen.isEmpty, "passing over games opens none")
      rest(0); await wait(0.4); ok(p.catchUpGameID == nil, "a short pause doesn't open one"); await until { p.catchUpGameID == g[0].id }; ok(p.catchUpGameID == g[0].id, "resting on a game opens it")
      rest(1); await wait(0.3); rest(2); await wait(0.3); ok(p.catchUpGameID == g[0].id, "it holds still while passing the others"); await until { p.catchUpGameID == g[2].id && seen.count == 2 }; ok(p.catchUpGameID == g[2].id && seen.count == 2, "resting on another swaps once")
      rest(1); await until { p.catchUpGameID == g[1].id }; ok(p.catchUpGameID == g[1].id, "moving up works the same")
      testHover.send(g[0].id); await wait(1); ok(p.catchUpGameID == g[1].id, "a row that slides under a still pointer doesn't open"); testMouse.x += 5; await until { p.catchUpGameID == g[0].id }; ok(p.catchUpGameID == g[0].id, "it does once the pointer moves")
      rest(-1); await until { p.catchUpGameID == nil }; ok(p.catchUpGameID == nil, "moving away closes it")
      rest(0); await wait(0.2); at = CGPoint(x: -9000, y: 0); await wait(1.2); ok(p.layout.mode == .compact && p.catchUpGameID == nil, "leaving the island cancels it")
      // opening easily
      @MainActor func away() async { at = CGPoint(x: -9000, y: 0); await wait(0.8) }
      @MainActor func opens(_ q: CGPoint, _ want: Bool, _ n: String) async { await away(); let c0 = changes; at = q; await wait(0.7); let r = p.layout.mode == .dashboard; ok(r == want && changes - c0 == (want ? 1 : 0), n) }
      d.sports.liveGames = []; d.jobs.jobs = []; d.calendar.meeting = nil; d.timers.session = nil; d.spotify.track = nil; d.syncPanel(); await away(); let e = p.layout.frame, cam = e.minX + p.layout.leadingWing + p.layout.cameraWidth / 2
      await opens(CGPoint(x: cam, y: e.maxY), true, "top middle of the screen opens an empty island"); await opens(CGPoint(x: cam, y: e.midY), true, "under the camera"); await opens(CGPoint(x: e.minX + 1, y: e.maxY), true, "top left corner"); await opens(CGPoint(x: e.maxX - 1, y: e.maxY), true, "top right corner")
      await opens(CGPoint(x: e.minX - 10, y: e.maxY), true, "just beside it"); await opens(CGPoint(x: cam, y: e.minY - 6), true, "just below it"); await opens(CGPoint(x: e.minX - 16, y: e.maxY), false, "not farther out"); await opens(CGPoint(x: cam, y: e.minY - 12), false, "not farther down"); await opens(CGPoint(x: cam, y: e.maxY + 40), false, "not from a display above")
      await away(); let c1 = changes; at = CGPoint(x: cam, y: e.maxY); await wait(0.05); at = CGPoint(x: -9000, y: 0); await wait(0.5); ok(changes == c1, "flying past doesn't open it")
      p.showIdleIndent = false
      d.syncPanel(animate: false)
      let bare = p.layout
      ok(bare.bareNotch && bare.frame == bare.barFrame && bare.frame.width == bare.cameraWidth, "No idle strip or wings")
      ok(!IslandPresentation().showIdleIndent, "Idle indicator preference persists")
      await opens(CGPoint(x: bare.frame.minX - 1, y: bare.frame.midY), false, "No opening beside hidden notch")
      await opens(CGPoint(x: bare.frame.maxX + 1, y: bare.frame.midY), false, "No opening to the right of hidden notch")
      await opens(CGPoint(x: cam, y: bare.frame.minY - 1), false, "No opening below hidden notch")
      await opens(CGPoint(x: cam, y: bare.frame.maxY), true, "Camera opens the hidden idle dashboard")
      await away()
      d.spotify.track = .preview; d.syncPanel(); await away()
      ok(!p.layout.bareNotch && !p.layout.leading.isEmpty, "Playback remains visible with idle indicator off")
      p.showIdleIndent = true
      let mf = p.layout.musicControlsFrame, art = p.layout.artworkFrame
      ok(art.maxX < cam - p.layout.cameraWidth / 2 && mf.minX > cam + p.layout.cameraWidth / 2, "artwork left and transport right")
      await opens(CGPoint(x: art.midX, y: art.midY), false, "artwork stays clickable")
      await opens(CGPoint(x: mf.minX + 13, y: mf.midY), false, "resting on pause doesn't open it")
      await opens(CGPoint(x: mf.maxX - 13, y: mf.midY), false, "resting on next doesn't open it")
      await opens(CGPoint(x: mf.midX, y: mf.maxY), true, "the top edge above playback controls opens it")
      d.timers.session = .init(kind: .focus, deadline: nil, pausedSeconds: 300); d.syncPanel(); await away(); let tf2 = p.layout.timerControlFrame; at = CGPoint(x: tf2.midX, y: tf2.midY); await wait(0.5); (d.panel!.contentView as! IslandHost).rootView.endTimer(); await wait(0.2); at.y = p.layout.frame.maxY; await wait(0.6); ok(p.layout.mode == .compact, "after ending a timer, the top edge doesn't open it until you leave")
      d.spotify.track = nil; d.syncPanel(); await away()
      _ = (watch, w2); print("failures:", fails); exit(Int32(fails))
    }
    app.run()
  }
}
