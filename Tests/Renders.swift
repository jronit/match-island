import AppKit
import SwiftUI
@MainActor var forceHover = false
@main enum IslHarness {
  @MainActor static func main() {
    let out = CommandLine.arguments[1]
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let d = AppDelegate()
    let lg = { (id: String) in League.catalog.first { $0.id == id }! }
    func team(_ id: String, _ n: String, _ a: String, _ s: String, _ p: String) -> SportsTeam { SportsTeam(id: id, displayName: n, abbreviation: a, shortDisplayName: s, logo: URL(string: "https://a.espncdn.com/i/teamlogos/\(p).png")) }
    func game(_ l: String, _ e: String, _ c: String, _ h: SportsTeam, _ hs: Int, _ aw: SportsTeam, _ as_: Int, _ plays: [GamePlay] = []) -> SportsGame {
      SportsGame(eventID: e, league: lg(l), startsAt: .now, state: "in", clock: c, home: .init(team: h, score: hs), away: .init(team: aw, score: as_), scoringPlays: plays) }
    let ars = team("359","Arsenal","ARS","Arsenal","soccer/500/359"), tot = team("367","Tottenham Hotspur","TOT","Tottenham","soccer/500/367")
    let gsw = team("9","Golden State Warriors","GS","Warriors","nba/500/gs"), min = team("16","Minnesota Timberwolves","MIN","Timberwolves","nba/500/min")
    let dal = team("6","Dallas Cowboys","DAL","Cowboys","nfl/500/dal"), phi = team("21","Philadelphia Eagles","PHI","Eagles","nfl/500/phi")
    let g1 = game("eng.1","1","78′",ars,2,tot,1,[.init(teamID:"359",player:"Leandro Trossard",clock:"35′",seconds:2100,kind:"Close-range finish"),.init(teamID:"367",player:"Dejan Kulusevski",clock:"61′",seconds:3660,kind:"Penalty"),.init(teamID:"359",player:"Bukayo Saka",clock:"78′",seconds:4680,kind:"Left-footed shot")])
    let g2 = game("nba","2","4:12 - 4th",gsw,108,min,111), g3 = game("nfl","3","2:00 - 2nd",dal,14,phi,17)
    let playA = ScoringPlay(player: "Bukayo Saka", description: "Left-footed shot · Assisted by Martin Ødegaard · 78′")
    let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 640, height: 720), styleMask: [.borderless], backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: .darkAqua)
    let root = IslandView(spotify: d.spotify, sports: d.sports, calendar: d.calendar, timers: d.timers, jobs: d.jobs, shelf: d.shelf, clipboard: d.clipboard, mirror: d.mirror, alerts: d.alerts, quiet: d.quiet, glances: d.glances, devices: d.devices, presentation: d.presentation, openSettings: {}, openSports: {}, openGame: { _, _ in }, setDashboardExpanded: { _ in }, setTimerSetup: { _ in }, setTyping: { _ in }, setUtility: { _ in }, peekShelf: {}, showDay: { _ in }, toggleEvent: { _ in }, setCatchUpGame: { _ in }, togglePowerOptions: {}, toggleQuiet: { if d.quiet.isOn { d.quiet.turnOff() } else { d.presentation.quietSetupOpen.toggle() } }, startQuiet: { d.quiet.turnOn($0); d.presentation.quietSetupOpen = false }, toggleHidden: {}, dismissAlert: {}, endTimer: { d.timers.dismiss() }, hideIsland: {}, quit: {})
    @MainActor func reset() { d.presentation.powerOptionsOpen=false; d.presentation.timerSetupOpen=false; d.presentation.utility=nil; d.presentation.catchUpGameID=nil; d.presentation.shelfReceiving=false
      d.sports.liveGames=[]; d.sports.recentMoments=[:]; d.alerts.current=nil; d.presentation.urgent=nil; d.presentation.lifted=nil; d.calendar.joined=[]; d.sports.latestPlays=[:]; d.spotify.track=nil; d.spotify.artwork=nil; d.spotify.light=nil; d.calendar.meeting=nil; d.calendar.current=nil; d.presentation.openEvent=nil; d.presentation.agendaDay = .today; d.calendar.events=[]; d.timers.session=nil; d.jobs.jobs=[]; d.shelf.clear() }
    let part = Int(CommandLine.arguments[2])!; var count = 0
    @MainActor func snap(_ n: String, _ mode: IslandPresentation.Mode) async {
      count += 1; if count % 4 != part { return }
      if mode == .dashboard {
        d.presentation.updateDashboardActivity(playing: d.spotify.track?.playing == true, sports: d.sports, calendar: d.calendar, timers: d.timers, jobs: d.jobs)
      }
      var l = d.panelLayout(for: mode)!; let H = l.frame.height
      d.presentation.updateLayout(l, animated: false); d.presentation.canvasFrame = l.frame
      let W = l.frame.width + 60
      w.setContentSize(NSSize(width: W, height: H + 40))
      let isl = root.frame(width: l.frame.width, height: H)
      w.contentView = NSHostingView(rootView: VStack(spacing: 0) { isl; Spacer(minLength: 0) }.frame(width: W, height: H + 40).background(LinearGradient(colors: [Color(red: 0.45, green: 0.55, blue: 0.7), Color(red: 0.7, green: 0.6, blue: 0.55)], startPoint: .top, endPoint: .bottom)))
      w.orderFrontRegardless(); try? await Task.sleep(for: .seconds(1.3))
      let v = w.contentView!; let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
      try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(n).png")); l = d.presentation.layout }
    Task { @MainActor in
      d.spotify.start(preview: true); d.calendar.start(preview: true)
      try? await Task.sleep(for: .seconds(1))
      let track = d.spotify.track, art = d.spotify.artwork, art0 = d.spotify.artwork, meet = d.calendar.meeting
      let timer = TimerSession(kind: .focus, deadline: Date().addingTimeInterval(754), pausedSeconds: 0), done = TimerSession(kind: .timer, deadline: nil, pausedSeconds: 0)
      reset(); await snap("01-compact-idle", .compact)
      d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g1]; d.timers.session=timer; await snap("02-compact-busy", .compact)
      reset(); d.quiet.turnOn(.open); await snap("q1-quiet-idle", .compact); d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g1]; d.timers.session=timer; await snap("q2-quiet-busy", .compact); await snap("q3-quiet-dash", .dashboard); d.quiet.turnOff(); d.presentation.quietSetupOpen = true; await snap("q4-quiet-setup", .dashboard); reset(); d.presentation.quietSetupOpen = true; await snap("q5-quiet-setup-empty", .dashboard); d.presentation.quietSetupOpen = false
      reset(); await snap("03-dash-empty", .dashboard)
      d.spotify.track=track; d.spotify.artwork=art; await snap("04-dash-music", .dashboard)
      d.sports.liveGames=[g1,g2]; d.sports.latestPlays=[g1.id: playA]; await snap("05-dash-music-games", .dashboard)
      d.calendar.meeting=meet; d.timers.session=timer; d.sports.liveGames=[g1,g2,g3]; await snap("06-dash-full", .dashboard)
      d.calendar.meeting=nil; d.timers.session=nil; d.sports.liveGames=[g1,g2]; d.presentation.catchUpGameID=g1.id; await snap("07-dash-catchup", .dashboard)
      d.presentation.showsAll=true; d.presentation.catchUpGameID=nil; d.sports.liveGames=[]; d.presentation.timerSetupOpen=true; await snap("08-dash-timer-setup", .dashboard)
      d.presentation.timerSetupOpen=false; d.presentation.utility = .shelf; await snap("09-dash-shelf-empty", .dashboard)
      d.shelf.add([URL(fileURLWithPath: "/Users/Shared/Quarterly report final.pdf"), URL(string: "https://www.figma.com/file")!, URL(fileURLWithPath: "/Users/Shared/IMG_2041.png")]); await snap("10-dash-shelf", .dashboard)
      reset(); d.presentation.utility = .mirror; d.mirror.state = .denied; await snap("11-mirror-denied", .dashboard)
      reset(); d.presentation.powerOptionsOpen=true; d.sports.liveGames=[g2]; await snap("12-power", .dashboard)
      reset(); d.sports.liveGames=[g1]; d.alerts.current = .goal(ScoreMoment(game: g1, play: playA)); d.spotify.track=track; d.spotify.artwork=art; await snap("13-goal", .alert)
      d.sports.liveGames=[g2]; d.alerts.current = .goal(ScoreMoment(game: g2, play: .init(player: "Anthony Edwards", description: "Edwards makes 26-foot three point pullup jump shot (Naz Reid assists)"))); d.spotify.track=nil; await snap("14-basket", .alert)
      reset(); d.timers.session=done; d.alerts.current = .timer(done); await snap("15-timer-done", .alert)
      d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g1]; await snap("16-timer-done-busy", .alert)
      reset(); d.timers.session=done; d.calendar.meeting=meet; await snap("17-dash-meeting-done", .dashboard)
      reset(); d.calendar.meeting=meet; d.alerts.current = .meeting(meet!); await snap("18-meeting-alert", .alert)
      reset(); d.spotify.track=track; d.sports.liveGames=[g1]; d.calendar.meeting=meet; d.timers.session=timer; d.presentation.urgent = .meeting; await snap("19-compact-urgent", .compact)
      d.sports.liveGames=[g1,g2]; d.sports.latestPlays=[g1.id: playA]; d.presentation.lifted = .meeting; await snap("20-lift-meeting", .dashboard)
      d.presentation.lifted = nil; d.calendar.meeting=nil; d.presentation.urgent = .game(g2.id); await snap("21-highlight-game", .dashboard)
      d.presentation.lifted = .game(g2.id); await snap("22-lift-games", .dashboard)
      d.presentation.lifted = nil; d.timers.session=done; d.presentation.urgent = .timer; await snap("23-highlight-timer", .dashboard)
      reset(); d.calendar.meeting=meet; d.presentation.utility = .mirror; await snap("24-mirror-meeting", .dashboard)
      let now = Date()
      func job(_ id: String, _ t: String, _ s: JobMessage.Source = .claude, ago: Double = 0, task: String? = nil, ask: String? = nil, done: String? = nil, failed: Bool = false, progress: Double? = nil) -> Job {
        var j = Job(id: id, source: s, title: t, startedAt: now.addingTimeInterval(-ago), updatedAt: now); j.task = task; j.bundleID = "com.apple.Terminal"; j.progress = progress
        if let ask { j.requests = [.init(subagent: nil, text: ask, askedAt: now)] }; if let done { j.finished = true; j.result = done; j.failed = failed }; return j }
      let working = job("a", "dynamic island mac", ago: 754, task: "Build the agent feature as well as idea 1")
      let needs = job("b", "website", .codex, ago: 90, ask: "Codex wants permission: Install the project's dependencies")
      let long = job("b", "website", ago: 90, ask: "Should the signup form ask for a company name up front, or only after someone picks the team plan?")
      let built = job("c", "build.sh --release", .command, ago: 130, done: "Finished in 2m 10s"), bad = job("d", "npm test", .command, ago: 12, done: "Exited with code 1 after 12s", failed: true)
      reset(); d.jobs.jobs=[working]; await snap("30-compact-working", .compact)
      d.jobs.jobs=[working,needs]; d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g1]; d.timers.session=timer; d.presentation.urgent = .job("b"); await snap("31-compact-needs", .compact)
      reset(); d.jobs.jobs=[working,needs,built,bad]; await snap("32-dash-jobs", .dashboard)
      d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g1]; d.jobs.jobs=[working,needs]; d.presentation.urgent = .job("b"); await snap("33-dash-highlight", .dashboard)
      d.presentation.lifted = .job("b"); await snap("34-dash-lift", .dashboard)
      reset(); d.jobs.jobs=[long]; d.alerts.current = .job(long); await snap("35-alert-question", .alert)
      reset(); d.jobs.jobs=[needs]; d.alerts.current = .job(needs); await snap("36-alert-permission", .alert)
      reset(); let fin = job("a", "dynamic island mac", done: "The agent feature is built and all of the checks pass."); d.jobs.jobs=[fin]; d.alerts.current = .job(fin); await snap("37-alert-done", .alert)
      var note = job("n", "Deploy finished", .note, done: ""); note.result = nil; note.bundleID = nil; d.jobs.jobs=[note]; d.alerts.current = .job(note); await snap("38-alert-note", .alert)
      d.alerts.current=nil; d.jobs.jobs=[built]; d.presentation.urgent = .job("c"); await snap("39-compact-done", .compact)
      reset(); d.presentation.utility = .shelf; let pic = URL(fileURLWithPath: "\(out)/01-compact-idle.png"), doc = URL(fileURLWithPath: "/Users/Shared/Quarterly report final.pdf"), link = URL(string: "https://www.figma.com/file")!
      try? FileManager.default.createDirectory(atPath: "\(out)/f", withIntermediateDirectories: true)
      func make(_ n: String, _ c: NSColor) -> URL { let u = URL(fileURLWithPath: "\(out)/f/\(part)-\(n)"); let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!; NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); c.setFill(); NSRect(x: 0, y: 0, width: 600, height: 400).fill(); try? r.representation(using: .png, properties: [:])!.write(to: u); return u }
      _ = pic; _ = doc; func pict(_ n: String, _ sz: NSSize, _ a: NSColor, _ b: NSColor) -> URL { let u = URL(fileURLWithPath: "\(NSTemporaryDirectory())matchisland-shelf/\(part)/\(n)"); try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sz.width), pixelsHigh: Int(sz.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!; NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); NSGradient(starting: a, ending: b)!.draw(in: NSRect(origin: .zero, size: sz), angle: 70); try? r.representation(using: .png, properties: [:])!.write(to: u); return u }
      let a1 = pict("beach.png", NSSize(width: 900, height: 600), .systemTeal, .systemIndigo), a2 = pict("portrait photo.png", NSSize(width: 600, height: 900), .systemOrange, .systemPink)
      let pdf = URL(fileURLWithPath: "\(NSTemporaryDirectory())matchisland-shelf/\(part)/Quarterly report final.pdf"); do { var box = CGRect(x: 0, y: 0, width: 612, height: 792); let c = CGContext(pdf as CFURL, mediaBox: &box, nil)!; c.beginPDFPage(nil); c.setFillColor(.white); c.fill(box); c.setFillColor(.init(gray: 0.3, alpha: 1)); for k in 0..<14 { c.fill(CGRect(x: 70, y: 700 - k*40, width: k == 0 ? 260 : 460 - (k%4)*40, height: k == 0 ? 26 : 12)) }; c.endPDFPage(); c.closePDF() }
      let z = URL(fileURLWithPath: "\(NSTemporaryDirectory())matchisland-shelf/\(part)/Archive.zip"); try? Data(count: 48_000).write(to: z)
      d.shelf.add([a1,pdf,a2,link]); let its = d.shelf.items; await snap("40-shelf-items", .dashboard)
      d.shelf.selection=[its[0],its[2]]; await snap("41-shelf-selected", .dashboard)
      d.shelf.selection=[]; d.shelf.activity="Shrinking…"; await snap("42-shelf-busy", .dashboard)
      d.shelf.activity=nil; d.shelf.problem="Couldn’t find Quarterly report final.pdf"; await snap("43-shelf-problem", .dashboard)
      d.shelf.problem=nil; d.shelf.add([z]); d.shelf.selection=[its[1]]; d.spotify.track=track; d.spotify.artwork=art0; await snap("44-shelf-music", .dashboard)
      d.spotify.track=nil; d.shelf.clear(); d.shelf.add(.text("Hi Sam, here are the notes from today's call. We agreed to ship the new signup form on Friday and look at the numbers the week after.")); d.shelf.add([link,a1]); await snap("46-shelf-text", .dashboard)
      d.shelf.selection=[d.shelf.items[0]]; await snap("47-shelf-text-selected", .dashboard)
      let its2 = d.shelf.items; d.shelf.selection=[]; Task { try? await Task.sleep(for: .seconds(0.7)); d.shelf.hovered=its2[0] }; await snap("48-shelf-hover", .dashboard)
      d.shelf.selection=[its2[0],its2[2]]; d.shelf.copied=[its2[0],its2[2]]; Task { try? await Task.sleep(for: .seconds(0.7)); d.shelf.hovered=its2[2] }; await snap("49-shelf-copied", .dashboard)
      _ = d.clipboard.shelf.insertFirst([a2]); _ = d.clipboard.shelf.insertFirst("git push origin main"); _ = d.clipboard.shelf.insertFirst([link]); _ = d.clipboard.shelf.insertFirst("The new signup form ships on Friday."); d.presentation.showsClipboard=true; await snap("50-clipboard", .dashboard)
      d.clipboard.shelf.select([d.clipboard.shelf.items[0]]); await snap("51-clipboard-selected", .dashboard)
      d.clipboard.shelf.clear(); await snap("52-clipboard-empty", .dashboard); d.presentation.showsClipboard=false
      reset(); d.shelf.copied=[]; d.presentation.utility = .shelf; await snap("45-shelf-empty", .dashboard)
      reset()
      func album(_ f: (CGContext) -> Void) -> CGImage { let c = CGContext(data: nil, width: 640, height: 640, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; f(c); return c.makeImage()! }
      func grad(_ c: CGContext, _ a: NSColor, _ b: NSColor) { c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [a.cgColor, b.cgColor] as CFArray, locations: nil)!, start: .zero, end: CGPoint(x: 640, y: 640), options: []) }
      let neon = album { c in grad(c, NSColor(srgbRed: 0.1, green: 0.05, blue: 0.3, alpha: 1), NSColor(srgbRed: 0.95, green: 0.2, blue: 0.5, alpha: 1)); c.setFillColor(CGColor(red: 1, green: 0.75, blue: 0.35, alpha: 1)); c.fillEllipse(in: CGRect(x: 200, y: 260, width: 240, height: 240)) }
      let ocean = album { c in grad(c, NSColor(srgbRed: 0.02, green: 0.12, blue: 0.2, alpha: 1), NSColor(srgbRed: 0.1, green: 0.55, blue: 0.6, alpha: 1)); c.setFillColor(CGColor(red: 0.9, green: 0.95, blue: 0.95, alpha: 1)); c.fill(CGRect(x: 90, y: 90, width: 460, height: 14)) }
      let mono = album { c in grad(c, .black, NSColor(white: 0.75, alpha: 1)); c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: CGRect(x: 170, y: 170, width: 300, height: 300)) }
      @MainActor func play(_ c: CGImage, _ on: Bool = true) { let t = track!; d.spotify.track = Track(id: t.id, title: t.title, artist: t.artist, artworkURL: nil, duration: 243, position: 98, playing: on, sampledAt: .now); d.spotify.artwork = NSImage(cgImage: c, size: NSSize(width: 640, height: 640)); d.spotify.light = AlbumLight(cover: c) }
      play(neon); d.sports.liveGames=[g1]; await snap("60-m-compact", .compact); play(neon, false); await snap("61-m-compact-paused", .compact); play(ocean); d.sports.liveGames=[]; await snap("62-m-compact-ocean", .compact)
      play(neon); await snap("63-m-neon", .dashboard); play(neon, false); await snap("64-m-paused", .dashboard); play(ocean); d.sports.liveGames=[g1,g2]; d.timers.session=timer; await snap("65-m-ocean-busy", .dashboard); d.timers.session=nil; d.sports.liveGames=[]; play(mono); await snap("66-m-mono", .dashboard)
      play(neon); d.timers.session=done; d.presentation.lifted = .timer; await snap("67-m-lifted", .dashboard)
      reset(); d.jobs.hiddenJobs.forEach(d.jobs.showHidden)
      func jb(_ id: String, _ s: JobMessage.Source, _ t: String) -> Job { Job(id: id, source: s, title: t, startedAt: Date().addingTimeInterval(-190), updatedAt: .now) }
      forceHover = true; d.sports.liveGames=[g1,g2]; d.jobs.jobs=[jb("a", .claude, "match-island"), jb("b", .command, "npm run build")]; d.calendar.meeting=meet; await snap("70-x-all", .dashboard)
      forceHover = false; d.calendar.meeting=nil; d.jobs.hide(d.jobs.jobs[1]); await snap("71-x-hidden", .dashboard)
      d.sports.liveGames=[]; d.jobs.hide(d.jobs.jobs[0]); await snap("72-x-all-hidden", .dashboard); await snap("73-x-hidden-compact", .compact)
      d.jobs.hiddenJobs.forEach(d.jobs.showHidden); d.sports.liveGames=[g1]; d.alerts.current = .job(d.jobs.jobs[0]); await snap("74-x-alert", .alert); play(neon); d.alerts.current = .goal(ScoreMoment(game: g1, play: playA)); await snap("75-x-goal", .alert)
      reset(); d.sports.liveGames=[g1,g2]; d.shelf.add([URL(fileURLWithPath: "/Users/Shared/Quarterly report final.pdf"), URL(fileURLWithPath: "/Users/Shared/IMG_2041.png")]); play(neon); await snap("80-shelf-place-before", .dashboard); d.presentation.utility = .shelf; await snap("81-shelf-place", .dashboard); d.shelf.clear()
      reset(); d.sports.liveGames=[g1,g2]; play(neon); d.presentation.pinned=false; await snap("90-pin-off", .dashboard); d.presentation.pinned=true; await snap("91-pin-on", .dashboard); d.presentation.pinned=false
      reset(); forceHover = false; let jobA = jb("a", .claude, "match-island")
      play(neon); d.sports.liveGames=[g1,g2,g3]; d.jobs.jobs=[jobA]; d.sports.starred=[g1.id,g3.id]; await snap("95-bar-full", .compact); await snap("96-bar-stars", .dashboard)
      d.sports.starred=[]; await snap("97-bar-nostar", .compact); d.spotify.track=nil; d.jobs.jobs=[]; await snap("98-bar-two-games", .compact)
      d.sports.liveGames=[g2]; d.timers.session=timer; await snap("99-bar-game-timer", .compact); forceHover = true; d.timers.session=nil; d.sports.liveGames=[g1,g2]; await snap("99b-bar-hover", .dashboard); forceHover = false; d.sports.starred=[]
      reset(); var o1 = jb("a", .claude, "match-island"); o1.bundleID = "com.apple.Terminal"; o1.task = "Fix the island"; var o2 = jb("b", .claude, "website"); o2.bundleID = "com.apple.Terminal"; o2.requests = [.init(subagent: nil, text: "Run npm install in the website folder and then restart the development server?", askedAt: .now)]
      d.jobs.jobs=[o1,o2]; await snap("9a-cards", .dashboard); d.alerts.current = .job(o2); await snap("9b-card-alert", .alert); d.alerts.current=nil; d.jobs.jobs=[o1]; await snap("9c-card-compact", .compact)
      reset(); let held = TimerSession(kind: .focus, deadline: nil, pausedSeconds: 730); play(neon); d.sports.liveGames=[g1]; d.timers.session=timer; await snap("a1-timer-run", .compact); d.timers.session=held; await snap("a2-timer-paused", .compact)
      d.spotify.track=nil; d.sports.liveGames=[]; d.calendar.meeting=meet; await snap("a3-timer-left", .compact); play(neon); d.calendar.meeting=nil; d.sports.liveGames=[g1]; d.timers.session=done; d.presentation.lifted = .timer; await snap("a4-order", .dashboard); reset()
      reset(); let ng = SportsGame(eventID: "n", league: lg("nba"), startsAt: Date().addingTimeInterval(86400), state: "pre", clock: "", home: .init(team: gsw, score: nil), away: .init(team: min, score: nil), scoringPlays: []); d.sports.nextGame = ng; await snap("80-next", .dashboard)
      d.spotify.track=track; d.spotify.artwork=art; await snap("81-next-music", .dashboard)
      let soon = SportsGame(eventID: "s", league: lg("nba"), startsAt: Date().addingTimeInterval(595), state: "pre", clock: "", home: .init(team: gsw, score: nil), away: .init(team: min, score: nil), scoringPlays: []); d.alerts.current = .pregame(.init(game: soon, kind: .starting, channels: ["ESPN", "ABC"])); await snap("82-pregame", .alert)
      let kick = SportsGame(eventID: "k", league: lg("eng.1"), startsAt: Date().addingTimeInterval(3500), state: "pre", clock: "", home: .init(team: ars, score: nil), away: .init(team: tot, score: nil), scoringPlays: []); d.alerts.current = .pregame(.init(game: kick, kind: .lineups)); await snap("83-lineups", .alert)
      d.sports.nextGame = nil; reset(); @MainActor func lv(_ k: SystemLevel.Kind, _ v: Double, _ m: Bool = false) { d.glances.level = .init(kind: k, value: v, muted: m); d.glances.showing = .level }
      @MainActor func dv(_ x: DeviceStatus) { d.glances.device = x; d.glances.showing = .device(wide: x.text.count > 4) }
      lv(.volume, 0.6); await snap("90-vol-idle", .compact); d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g1]; await snap("91-vol-busy", .compact)
      lv(.volume, 0.45, true); await snap("92-muted", .compact); lv(.brightness, 0.8); await snap("93-bright", .compact); lv(.volume, 0.0625); await snap("94-vol-low", .compact)
      lv(.volume, 0.6); await snap("95-vol-dash", .dashboard); d.alerts.current = .goal(ScoreMoment(game: g1, play: playA)); await snap("96-vol-alert", .alert); d.alerts.current = nil
      dv(.headphones(name: "AirPods Pro", icon: "airpodspro", battery: 82)); await snap("97-airpods", .compact); dv(.lowBattery(20)); await snap("98-low", .compact)
      reset(); dv(.headphones(name: "WH-1000", icon: "headphones", battery: nil)); await snap("99-headphones", .compact); d.glances.showing = nil; reset(); d.calendar.preview = true; let nw = Date(); let day = Calendar.current.startOfDay(for: nw)
      @MainActor func ev(_ t: String, _ at: Date, _ link: String? = nil, _ loc: String? = nil) -> UpcomingMeeting { .init(id: t, title: t, start: at, location: loc, joinURL: link.flatMap(URL.init), end: at.addingTimeInterval(3600)) }
      // Late in the day, times are pinned to today so the list still fills.
      @MainActor func later(_ i: Int) -> Date { min_(nw.addingTimeInterval(Double(i) * 2400 + 900), day.addingTimeInterval(86400 - 600 + Double(i))) }
      @MainActor func min_(_ a: Date, _ b: Date) -> Date { a < b ? a : b }
      let zoom = "https://us02web.zoom.us/j/123456789?pwd=x", mt = "https://meet.google.com/abc-defg-hij", tm = "https://teams.microsoft.com/l/meetup-join/x"
      let evs = [ev("1:1 with Sam", nw.addingTimeInterval(-900), mt), ev("Design review", later(1), zoom), ev("Dentist", later(2), nil, "450 Sutter Street"), ev("Quarterly planning with the platform and infrastructure teams", later(3), tm), ev("Coffee", later(4)), ev("Board prep", later(5), zoom), ev("Wrap up", later(6), mt)]
      d.calendar.events = Array(evs[1...]); await snap("b0-next", .dashboard)
      d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g1]; await snap("b1-next-busy", .dashboard)
      reset(); d.calendar.events = Array(evs[0...3]); d.presentation.utility = .agenda; await snap("b2-agenda", .dashboard)
      d.calendar.events = evs; d.spotify.track=track; d.spotify.artwork=art; await snap("b3-agenda-more", .dashboard)
      reset(); d.presentation.utility = .agenda; await snap("b4-agenda-empty", .dashboard)
      d.calendar.events = [ev("Standup", day.addingTimeInterval(86400 + 9 * 3600), zoom)]; await snap("b5-agenda-tomorrow", .dashboard)
      d.calendar.preview = false; d.calendar.authorization = .notDetermined; d.calendar.events = []; await snap("b6-agenda-connect", .dashboard); d.calendar.preview = true
      let ma = ev("Design review", nw.addingTimeInterval(55), zoom), mb = ev("Customer call: Northwind renewal", nw.addingTimeInterval(55), tm), mc = ev("Standup", nw.addingTimeInterval(-200), mt)
      reset(); d.calendar.meetings = [ma, mb]; await snap("b7-overlap", .dashboard); d.alerts.current = .meeting(ma); await snap("b8-overlap-alert", .alert)
      reset(); d.calendar.meetings = [mc]; d.alerts.current = .meeting(mc); await snap("b9-late-alert", .alert); d.alerts.current = nil; d.presentation.urgent = .meeting; await snap("ba-late-bar", .compact)
      reset(); let sn = ev("meeting test", nw.addingTimeInterval(200), zoom), l2 = ev("meeting test 2", later(1), zoom), l3 = ev("Quarterly planning with the platform team", later(2), tm)
      d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g2]; d.calendar.events=[sn,l2,l3]; d.calendar.meetings=[sn]; await snap("c0-soon-closed", .dashboard); d.presentation.utility = .agenda; await snap("c1-soon-open", .dashboard)
      let on = ev("1:1 with Sam", nw.addingTimeInterval(-900), mt); d.calendar.events=[on,mc,sn,l2]; d.calendar.meetings=[mc,sn]; await snap("c2-mixed", .dashboard); reset(); @MainActor func gu(_ n: String, _ r: MeetingGuest.Reply = .accepted, _ o: Bool = false) -> MeetingGuest { .init(name: n, reply: r, isOrganizer: o) }
      let base = day.addingTimeInterval(9 * 3600)
      @MainActor func at(_ h: Double, _ len: Double, _ t: String, _ link: String? = nil, _ loc: String? = nil) -> UpcomingMeeting { .init(id: t, title: t, start: base.addingTimeInterval(h * 3600), location: loc, joinURL: link.flatMap(URL.init), end: base.addingTimeInterval((h + len) * 3600)) }
      var full = ev("Design review", nw.addingTimeInterval(260), zoom); full.end = nw.addingTimeInterval(260 + 2700); full.guests = [gu("Maya Chen", .accepted, true), gu("Sam Ortiz"), gu("Priya Nair"), gu("Leo Park", .maybe), gu("Ana Silva", .declined), gu("Tom Reed")]
      full.notes = "Review the new onboarding flow and decide on the final layout.\n\n• Walk through the three options\n• Pick one to test next week\n• Agree on who writes the copy"; full.links = [.init(title: "Onboarding spec", url: URL(string: "https://docs.google.com/document/d/1")!), .init(title: "Figma", url: URL(string: "https://figma.com/file/1")!)]
      let past = [at(0, 0.5, "Standup", mt), at(1.5, 1, "Hiring sync", zoom), at(4, 1.5, "Planning", tm)]
      let tmr = [ev("Standup", day.addingTimeInterval(86400 + 9 * 3600), mt), ev("Coffee with Ana", day.addingTimeInterval(86400 + 11 * 3600), nil, "Blue Bottle"), ev("Roadmap", day.addingTimeInterval(86400 + 14.5 * 3600), zoom)]
      d.calendar.events = past + [full, l2, l3] + tmr; d.calendar.meetings = [full]; d.presentation.utility = .agenda; await snap("d0-day", .dashboard)
      d.presentation.agendaDay = .tomorrow; await snap("d1-tomorrow", .dashboard); d.presentation.agendaDay = .today
      d.presentation.openEvent = full.key; d.spotify.track=track; d.spotify.artwork=art; d.sports.liveGames=[g2]; d.presentation.utility = nil; d.presentation.openEvent = nil; await snap("d2a-row", .dashboard); d.presentation.openEvent = full.key; await snap("d2b-unfolded", .dashboard); d.presentation.utility = .agenda; await snap("d2c-day", .dashboard); d.calendar.setOpensGoogle(true); await snap("d2g-google", .dashboard); d.calendar.setOpensGoogle(false); do { let u = d.presentation.utility, e = d.presentation.openEvent; d.presentation.utility = nil; d.presentation.openEvent = nil; var pd = BluetoothDevice(name: "AirPods Pro", address: "1", product: 0x2014, type: "Headphones", battery: 82, left: 82, right: 84); d.devices.set(BatteryItem(id: "u", name: "AirPods Pro", headphones: pd), for: "u"); await snap("e1-pods", .dashboard); pd.caseBattery = 60; d.devices.set(BatteryItem(id: "u", name: "AirPods Pro", headphones: pd), for: "u"); d.devices.set(BatteryItem(macLevel: 18, onBattery: true, minutesLeft: 70), for: "mac"); await snap("e2-both", .dashboard); pd.right = 45; d.devices.set(BatteryItem(id: "u", name: "AirPods Pro", headphones: pd), for: "u"); await snap("e3-uneven", .dashboard); d.devices.set(nil, for: "u"); d.devices.set(nil, for: "mac"); d.presentation.utility = u; d.presentation.openEvent = e }; d.sports.liveGames=[]; d.spotify.track=nil
      var plain = ev("Dentist", later(2), nil, "450 Sutter Street, San Francisco, CA 94108"); plain.isAddress = true; plain.hasGuests = false; d.calendar.events.append(plain); d.presentation.openEvent = plain.key; await snap("d3-details-address", .dashboard)
      var longer = full; longer = UpcomingMeeting(id: "L", title: "Quarterly planning with the platform and infrastructure teams", start: later(1), location: nil, joinURL: URL(string: tm), end: later(1).addingTimeInterval(3600), guests: Array(full.guests.prefix(1)), notes: String(repeating: "A long agenda that keeps going, with plenty to read before the meeting starts. ", count: 9), links: full.links + [.init(title: "Q1 budget and headcount plan", url: URL(string: "https://a.com")!), .init(title: "Notion", url: URL(string: "https://notion.so")!)]); d.calendar.events.append(longer); d.presentation.openEvent = longer.key; await snap("d4-details-long", .dashboard)
      reset(); var cur = full; cur = UpcomingMeeting(id: "C", title: "Design review", start: nw.addingTimeInterval(-1200), location: nil, joinURL: URL(string: zoom), end: nw.addingTimeInterval(1440)); d.calendar.events = [cur, l2]; d.calendar.current = cur; await snap("d5-in-meeting-bar", .compact); await snap("d6-in-meeting", .dashboard); d.presentation.utility = .agenda; await snap("d7-in-meeting-day", .dashboard); d.presentation.utility = nil
      let endc = UpcomingMeeting(id: "C", title: "Design review", start: nw.addingTimeInterval(-1200), location: nil, joinURL: URL(string: zoom), end: Date().addingTimeInterval(299)); d.calendar.current = endc; d.alerts.current = .ending(endc, next: l2); await snap("d8-ending", .alert); reset(); d.calendar.current = nil
      // one to five games, and one game on the bar either way
      let g4 = game("eng.1","4","55′",tot,0,ars,0,[]), g5 = game("nba","5","0:42 - 3rd",min,77,gsw,81)
      for n in 1...5 { reset(); d.sports.liveGames = Array([g1,g2,g3,g4,g5].prefix(n)); d.sports.latestPlays = [g1.id: playA]; d.presentation.showsAll = false; await snap("ga-games-\(n)", .dashboard) }
      reset(); d.sports.liveGames = [g1,g2,g3]; d.sports.latestPlays = [g1.id: playA, g2.id: ScoringPlay(player: "Anthony Edwards", description: "Edwards makes 26-foot three point pullup jump shot"), g3.id: ScoringPlay(player: "Jalen Hurts", description: "1 yard run · PHI · 2:00")]; await snap("gb-plays", .dashboard); d.presentation.lifted = .game(g2.id); await snap("gc-scored", .dashboard)
      d.presentation.lifted = nil; d.sports.liveGames = [g2,g1]; d.presentation.catchUpGameID = g1.id; await snap("gd-catchup", .dashboard)
      reset(); d.sports.liveGames = [g1]; await snap("ge-bar-together", .compact); d.presentation.splitsSingleGame = true; await snap("gf-bar-split", .compact); d.presentation.splitsSingleGame = false; d.sports.liveGames = [g1,g2]; await snap("gg-bar-two", .compact)
      exit(0)
    }
    app.run()
  }
}
