import AppKit
import SwiftUI
@MainActor var testPage: String? = nil
@main enum GameTests {
  @MainActor static func main() {
    let espn = CommandLine.arguments[1], out = CommandLine.arguments[2], part = Int(CommandLine.arguments[3])!
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    var fails = 0
    @MainActor func ok(_ c: Bool, _ n: String) { print(c ? "pass" : "FAIL", n); if !c { fails += 1 } }
    let leagues = ["epl":"eng.1","epl_pre":"eng.1","ucl":"uefa.champions","nba":"nba","nba_live":"nba","nba_pre":"nba","nfl":"nfl","nfl_pre":"nfl","nhl":"nhl","nhl_live":"nhl","mlb":"mlb"]
    func load(_ f: String) -> (SportsGame, Data) {
      let data = try! Data(contentsOf: URL(fileURLWithPath: "\(espn)/\(f).json"))
      let j = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
      let h = j["header"] as! [String: Any], c = (h["competitions"] as! [[String: Any]])[0]
      let sides = c["competitors"] as! [[String: Any]]
      func side(_ w: String) -> GameSide {
        let t = sides.first { $0["homeAway"] as? String == w }!["team"] as! [String: Any]
        let logo = ((t["logos"] as? [[String: Any]])?.first?["href"] as? String).flatMap(URL.init(string:))
        return GameSide(team: SportsTeam(id: t["id"] as! String, displayName: t["displayName"] as! String, abbreviation: t["abbreviation"] as! String, shortDisplayName: t["name"] as? String ?? t["shortDisplayName"] as? String, logo: logo), score: nil) }
      let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
      let date = iso.date(from: (c["date"] as! String).replacingOccurrences(of: "Z", with: ":00Z")) ?? .now
      let st = ((c["status"] as! [String: Any])["type"] as! [String: Any])["state"] as! String
      return (SportsGame(eventID: f, league: League.catalog.first { $0.id == leagues[f] }!, startsAt: date, state: st, clock: "", home: side("home"), away: side("away"), scoringPlays: []), data)
    }
    func details(_ f: String) -> GameDetails { let (g, d) = load(f); return try! GameDetails.decode(d, for: g) }
    if part == 0 {
      let e = details("epl")
      ok(e.game.score == "4–0" || (e.game.home.score == 4 && e.game.away.score == 0), "soccer score \(e.game.score)")
      ok(e.moments.filter { $0.kind == .goal }.count == 4 && e.moments.filter { $0.kind == .yellow }.count == 3, "goals and cards")
      ok(e.moments.first { $0.time == "59'" }?.note == "Assist: Chema Andrés", "assist")
      let l = e.home.lineup!, names = l.lines!.map { $0.map(\.name) }; print(names); print(e.away.lineup!.lines!.map { $0.map(\.name) })
      ok(names.map(\.count) == [1,4,2,3,1] && names[4] == ["C. Kostoulas"], "4-2-3-1 lines")
      ok(names[1].first == "O. Boscagli" && names[1].last == "F. Kadioglu", "left back to right back")
      ok(e.away.lineup!.lines!.map(\.count) == [1,3,4,2,1] && e.away.lineup!.lines![4].first!.name == "Z. Flemming", "3-4-2-1 lines")
      ok(l.players.first { $0.name == "D. Gómez" }.map { $0.goals == 2 && $0.changed == "80'" } == true, "scorer and change")
      ok(l.bench.prefix(5).allSatisfy { $0.changed != nil } && l.bench.count == 9, "used subs first")
      ok(e.stats.first?.label == "Possession" && e.stats.first?.home == "66.2%", "possession"); ok(e.stats.count == 8, "soccer stats")
      let u = details("ucl"); ok(u.home.lineup?.lines != nil && u.away.lineup?.lines != nil, "ucl lineups"); ok(u.game.home.score == 0, "nil-nil")
      let n = details("nba"); ok(n.lineScore!.columns == ["1","2","3","4","T"] && n.lineScore!.away == ["32","29","33","32","126"], "nba line score")
      ok(n.away.box.map(\.title) == ["Starters","Bench"] && n.away.box[0].rows.count == 5 && n.away.box[0].rows[0].values.count == 8, "nba box")
      ok(n.leaders.map(\.label) == ["Points","Rebounds","Assists"], "leaders"); print(n.leaders); ok(n.scoring.isEmpty, "no list of baskets")
      ok(n.stats.count == 11, "nba stats"); let nl = details("nba_live"); ok(nl.game.isLive && nl.game.clock.hasPrefix("7:25"), "live clock \(nl.game.clock)")
      let f = details("nfl"); ok(f.scoring.count == 5, "nfl scoring \(f.scoring.count)"); ok(f.stats.count == 9, "nfl stats \(f.stats.count)"); ok(f.away.box.first?.title == "Passing", "nfl tables \(f.away.box.map(\.title))")
      ok(f.lineScore!.home.last == "28", "nfl total")
      let h = details("nhl"); ok(h.scoring.count == 3 && h.stats.count == 8, "nhl \(h.scoring.count) \(h.stats.count)"); ok(h.home.box.map(\.title) == ["Forwards","Defense","Goalies"], "nhl tables")
      let m = details("mlb"); ok(m.lineScore!.columns.count == 12 && m.lineScore!.home.suffix(3) == ["3","6","0"] && m.lineScore!.home[8] == "", "mlb line score"); ok(m.stats.count == 8 && m.scoring.count == 3, "mlb \(m.stats.count) \(m.scoring.count)")
      for p in ["epl_pre","nba_pre","nfl_pre"] { let d = details(p); ok(d.lineScore == nil && d.stats.isEmpty && d.home.box.isEmpty && d.scoring.isEmpty && d.home.lineup == nil, "\(p) shows no numbers yet"); ok(!d.home.form.isEmpty && d.home.record != nil && d.venue != nil, "\(p) form \(d.home.form) \(d.home.record ?? "")") }
      // basketball alerts
      let nba = League.catalog.first { $0.id == "nba" }!, base = load("nba").0
      func at(_ q: Int, _ s: Double, _ h: Int, _ a: Int, brk: Bool = false, _ st: String = "in") -> SportsGame { SportsGame(eventID: "b", league: nba, startsAt: .now, state: st, clock: st == "post" ? "Final" : "x", home: .init(team: base.home.team, score: h), away: .init(team: base.away.team, score: a), scoringPlays: [], period: q, secondsLeft: s, betweenPeriods: brk, isFinal: st == "post") }
      func mo(_ o: SportsGame, _ n: SportsGame) -> String? { ScoreMoment(from: o, to: n, alerts: .keyMoments).map { "\($0.title): \($0.detail)" } }
      func eq(_ v: String?, _ e: String?, _ n: String) { ok(v == e, "\(n) (\(v ?? "nothing"))") }
      eq(mo(at(1,300,10,9), at(1,280,10,12)), nil, "early lead change"); eq(mo(at(4,130,90,91), at(4,125,93,91)), nil, "lead change before the last two minutes")
      eq(mo(at(1,4,30,28), at(1,0,30,28,brk:true)), "End of 1st quarter: Clippers lead by 2", "end of 1st, no new points"); eq(mo(at(1,0,30,28,brk:true), at(2,720,30,28)), nil, "not again when the 2nd starts")
      eq(mo(at(1,4,30,28), at(2,715,30,31)), "End of 1st quarter: Nuggets lead by 1", "a missed break still counts"); eq(mo(at(2,4,50,50), at(2,0,50,50,brk:true)), "Halftime: Tied at 50", "halftime")
      eq(mo(at(4,130,100,97), at(4,115,100,97)), "Close finish: Clippers lead by 3, 1:55 left", "close at two minutes"); eq(mo(at(4,115,100,97), at(4,100,102,97)), nil, "same leader, still close"); eq(mo(at(4,130,110,97), at(4,115,110,97)), nil, "a blowout")
      eq(mo(at(4,60,104,97), at(4,45,104,100)), "Close finish: Clippers lead by 4, 0:45 left", "it becomes close"); ok(mo(at(4,45,100,99), at(4,30,100,101)) != nil && mo(at(4,45,100,99), at(4,30,100,100)) != nil, "late lead change and late tie")
      eq(mo(at(4,5,100,98), at(4,0,100,98,brk:true)), nil, "end of 4th waits for the final"); eq(mo(at(4,0,100,98,brk:true), at(4,0,100,98,"post")), "Final: Clippers win by 2", "final"); eq(mo(at(4,5,100,98), at(4,0,100,101,"post")), "Final: Nuggets win by 1", "a winner at the buzzer")
      eq(mo(at(4,5,100,100), at(4,0,100,100,brk:true)), "Going to overtime: Tied at 100", "overtime"); eq(mo(at(4,0,100,100,brk:true), at(5,300,100,100)), nil, "not again when it starts"); eq(mo(at(5,3,110,108), at(5,0,110,108,"post")), "Final in overtime: Clippers win by 2", "final in overtime")
      ok(ScoreMoment(from: at(1,300,10,9), to: at(1,280,12,9), alerts: .everyScore) != nil && ScoreMoment(from: at(1,4,30,28), to: at(1,0,30,28,brk:true), alerts: .off) == nil, "the other two settings are unchanged")
      let sb = try! ESPNFeed.decodeGames(Data(contentsOf: URL(fileURLWithPath: espn + "/sb-nba.json")), league: nba).first { $0.isLive }; ok(sb?.period == 1 && sb?.secondsLeft == 487 && sb?.betweenPeriods == false, "reads ESPN's quarter and clock")
      // other sports
      func side(_ g: SportsGame, _ sport: String, _ h: Int, _ a: Int, q: Int? = nil, s: Double? = nil, st: String = "in", brk: Bool = false, win: String? = nil, reds: [GamePlay] = [], id: String = "o", at start: Date = .now) -> SportsGame { SportsGame(eventID: id, league: League.catalog.first { $0.id == sport }!, startsAt: start, state: st, clock: st == "post" ? "Final" : "60'", home: .init(team: g.home.team, score: h), away: .init(team: g.away.team, score: a), scoringPlays: [], period: q, secondsLeft: s, betweenPeriods: brk, isFinal: st == "post", winnerID: win, redCards: reds) }
      let sg = load("epl").0; func so(_ h: Int, _ a: Int, st: String = "in", brk: Bool = false, win: String? = nil, reds: [GamePlay] = []) -> SportsGame { side(sg, "eng.1", h, a, q: 2, st: st, brk: brk, win: win, reds: reds) }
      let red = GamePlay(teamID: sg.away.team.id, player: "João Gomes", clock: "55'", seconds: 3300)
      eq(mo(so(1,0), so(1,0,reds:[red])), "João Gomes: Red card for Ipswich Town, 55'", "red card"); eq(mo(so(1,0,reds:[red]), so(1,0,reds:[red])), nil, "not twice")
      eq(mo(so(1,0), so(1,0,brk:true)), "Halftime: Brighton & Hove Albion lead", "soccer halftime"); eq(mo(so(1,1), so(1,1,brk:true)), "Halftime: All level", "level at halftime"); eq(mo(so(1,0,brk:true), so(1,0)), nil, "second half starts")
      ok(mo(so(1,0), so(2,0,brk:true))?.contains("goal") == true, "a goal beats halftime"); eq(mo(so(1,1), so(1,2,st:"post")), "Full time: Ipswich Town win", "full time"); eq(mo(so(1,1), so(1,1,st:"post")), "Full time: It ends in a draw", "draw"); eq(mo(so(1,1), so(1,1,st:"post",win:sg.home.team.id)), "Full time: Brighton & Hove Albion win on penalties", "penalties")
      var off = so(1,1,st:"post"); off.isFinal = false; eq(mo(so(1,1), off), nil, "abandoned isn't full time")
      let fg = load("nfl").0; func fb(_ h: Int, _ a: Int, _ q: Int, _ s: Double, st: String = "in", brk: Bool = false) -> SportsGame { side(fg, "nfl", h, a, q: q, s: s, st: st, brk: brk) }
      eq(mo(fb(20,14,4,130), fb(20,14,4,118)), "Close finish: Packers lead by 6, 1:58 left", "NFL close finish"); eq(mo(fb(24,14,4,130), fb(24,14,4,118)), nil, "two scores isn't close"); ok(mo(fb(20,21,4,40), fb(23,21,4,3)) != nil, "late go-ahead field goal"); eq(mo(fb(3,0,1,300), fb(3,3,1,200)), nil, "early field goal"); ok(mo(fb(7,0,1,300), fb(14,0,1,200)) != nil, "any touchdown")
      eq(mo(fb(7,0,1,2), fb(7,0,1,0,brk:true)), nil, "NFL quarters are quiet"); eq(mo(fb(23,21,4,3), fb(23,21,4,0,st:"post")), "Final: Packers win by 2", "NFL close final"); eq(mo(fb(40,21,4,3), fb(40,21,4,0,st:"post")), nil, "NFL blowout final"); eq(mo(fb(20,20,4,3), fb(20,20,4,0,brk:true)), "Going to overtime: Tied at 20", "NFL overtime")
      let bg = load("mlb").0; func bb(_ h: Int, _ a: Int, _ q: Int, st: String = "in") -> SportsGame { side(bg, "mlb", h, a, q: q, s: 0, st: st) }
      eq(mo(bb(1,0,3), bb(1,2,3)), nil, "early baseball lead change"); ok(mo(bb(1,0,8), bb(1,2,8)) != nil && mo(bb(1,0,7), bb(1,1,7)) != nil, "late lead change and tie"); eq(mo(bb(3,2,9), bb(3,2,9,st:"post")), "Final: Guardians win by 1", "baseball final"); eq(mo(bb(3,3,11), bb(4,3,11,st:"post")), "Final in 11 innings: Guardians win by 1", "extra innings")
      let hg = load("nhl").0; ok(mo(side(hg,"nhl",1,0,q:1), side(hg,"nhl",2,0,q:1)) != nil && mo(side(hg,"nhl",2,0,q:3), side(hg,"nhl",2,0,q:3,st:"post")) == nil, "hockey is unchanged")
      let realReds = try! ESPNFeed.decodeGames(Data(contentsOf: URL(fileURLWithPath: espn + "/sb-eng.1.json")), league: .catalog[0]); let reds = ["20261213","20261220","20261221"].flatMap { try! ESPNFeed.decodeGames(Data(contentsOf: URL(fileURLWithPath: espn + "/up/epl-\($0).json")), league: .catalog[0]) }; ok(reds.flatMap(\.redCards).contains { $0.player == "João Gomes" && $0.clock == "55'" } && realReds.allSatisfy(\.isFinal) && reds.contains { $0.winnerID != nil }, "reads ESPN's red cards and results")
      // standings
      func table(_ l: String) -> Standings { try! Standings.decode(Data(contentsOf: URL(fileURLWithPath: espn + "/st-\(l).json")), league: League.catalog.first { $0.id == l }!) }
      do { func plays(_ f: String) -> [MatchPlay] { let (g, d) = load(f); return (try? GameDetails.decode(d, for: g))?.plays ?? [] }
        let nba = plays("nba_live"), nfl = plays("nfl"), mlb = plays("mlb"), epl = plays("epl"), nhl = plays("nhl_live"), all = [nba, nfl, mlb, epl, nhl]
        ok(all.allSatisfy { $0.count > 40 && Set($0.map(\.id)).count == $0.count && !$0.contains { $0.text.isEmpty } }, "every sport has plays"); ok(plays("nba_pre").isEmpty && plays("epl_pre").isEmpty, "none before the start")
        ok(nba[0].text == "Kevin Huerter offensive rebound" && nba[0].period == "4th quarter" && nba[0].time == "7:32", "newest first"); ok(nba.first { $0.score != nil }.map { $0.score!.home == 106 && $0.score!.away == 108 } == true, "score after a basket"); ok(!nba.contains { $0.text.contains("[") || $0.text.contains("enters the game") }, "no shorthand or substitutions"); ok(nba.contains { $0.text == "End of the 3rd quarter" && $0.isHome == nil }, "quarter breaks have no team")
        ok(nfl.contains { $0.detail == "3rd & 11 at GB 36" } && !nfl.contains { $0.text.hasPrefix("(") || $0.text.hasPrefix("Official") }, "downs, without formations"); ok(nfl[0].text == "End of the game" && nfl[1].text.hasPrefix("T.\u{a0}Taylor kneels"), "football's shorthand is spelled out"); ok(epl.contains { $0.text.hasPrefix("Christian Walton (Ipswich Town) wins a free kick") && $0.isHome == false }, "a free kick belongs to the fouled side"); ok(nfl.filter { $0.score != nil }.count == (try? ScoringDetails.plays(in: load("nfl").1, for: load("nfl").0))?.count, "every score is marked")
        ok(mlb.count == 73 && mlb[0].period == "Top 9th" && mlb[0].time.isEmpty, "at-bat results, by half inning"); ok(mlb.contains { $0.text.hasPrefix("Halpin homered") && $0.isHome == true && $0.score?.home == 3 }, "home run"); ok(!nhl.contains { $0.text.contains("faceoff") }, "no face-offs")
        ok(epl.filter { $0.score != nil }.map { $0.score!.home } == [4, 3, 2, 1] && epl.contains { $0.text.hasPrefix("Second Half begins") && $0.period == "Second half" }, "goals and halves")
        let (g, d) = load("mlb"); if var j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let p = j["plays"] as? [[String: Any]] { j["plays"] = Array(p.prefix(9)); let live = SportsGame(eventID: g.eventID, league: g.league, startsAt: g.startsAt, state: "in", clock: "", home: g.home, away: g.away, scoringPlays: []); let now = MatchPlay.all(in: try! JSONSerialization.data(withJSONObject: j), for: live); ok(now[0].text == "Gavin Williams pitches to Jonathan Aranda" && now[0].detail == "1 ball, 2 strikes", "the at-bat in progress shows its count") }
        ok([4, 5, 6].map { MatchPlay.title(ofPeriod: $0, in: .basketball) } == ["4th quarter", "Overtime", "2nd overtime"], "overtime") }
      let e1 = table("eng.1"); ok(e1.groups.count == 1 && e1.groups[0].rows.count == 20 && e1.groups[0].rows[0].team.displayName == "Arsenal" && e1.groups[0].rows[0].values == ["16","11","4","1","+14","37"], "Premier League table");
      ok(table("nba").groups.map(\.rows.count) == [15,15] && table("nba").groups[0].rows.map(\.rank) == (1...15).map { $0 }, "NBA table in order"); for l in ["nfl","mlb","nhl","wnba","usa.1","uefa.champions"] { let t = table(l); ok(!t.groups.isEmpty && t.groups.allSatisfy { $0.rows.allSatisfy { $0.values.count == t.columns.count && !$0.values.contains("–") } }, "\(l) table is complete") }
      // broken pieces
      let (g, _) = load("epl")
      let bare = try? GameDetails.decode(Data(#"{"header":{"competitions":[{"competitors":[]}]},"rosters":"x","keyEvents":{"a":1},"boxscore":[]}"#.utf8), for: g)
      ok(bare != nil && bare!.moments.isEmpty && bare!.stats.isEmpty, "changed shapes only hide sections")
      ok((try? GameDetails.decode(Data("{}".utf8), for: g)) == nil, "no game at all is an error")
    }
    let shots: [(String, String?, CGFloat, CGFloat)] = [
      ("epl","summary",814,560),("epl","lineups",814,980),("epl","stats",814,560),("nba","summary",814,560),("nba","box",814,980),("nba_live","stats",814,700),("nba_live","play",814,700),("nfl","play",690,700),("mlb","play",814,700),("epl","play",814,700),("nhl_live","play",690,560),
      ("nfl","summary",814,760),("nfl","box",814,980),("nhl_live","summary",814,620),("nhl_live","box",690,900),("mlb","summary",814,620),("mlb","box",690,800),
      ("epl_pre","summary",814,560),("nba_pre","summary",690,455),("epl","lineups",690,900),("epl","summary",690,455),("nba","board",814,560),("epl","table",814,700),("nba","table",690,455),("nfl","table",814,560),("nhl","table",690,560),("epl","alerts",814,560),("epl","general",814,700),("epl","general",690,700),("epl","meetings",814,800),("epl","meetings",690,455)]
    Task { @MainActor in
      if part == 1 {
        // pregame
        let suite = UserDefaults(suiteName: "matchisland.harness.pre")!; suite.removePersistentDomain(forName: "matchisland.harness.pre")
        let s = LiveSports(defaults: suite), u = s.upcoming; var sent: [PregameNotice] = []; let sub = u.alerts.sink { sent.append($0) }; let now = Date()
        @MainActor func pre(_ f: String, _ l: String, _ id: String, _ mins: Double) -> SportsGame { let g = load(f).0; return SportsGame(eventID: id, league: League.catalog.first { $0.id == l }!, startsAt: now.addingTimeInterval(mins * 60), state: "pre", clock: "", home: .init(team: g.home.team, score: nil), away: .init(team: g.away.team, score: nil), scoringPlays: []) }
        let mine = pre("nba_pre","nba","nba_pre",300), other = pre("nba","nba","x1",60), far = pre("nfl_pre","nfl","nfl_pre",60*24*9)
        s.preferences.leagues = ["nba"]; u.schedules = ["a": [mine, other]]; u.update(at: now); ok(s.nextGame?.eventID == "x1", "league follow: the earliest game is next")
        s.preferences.teams = [FollowedTeam(mine.home.team, in: mine.league)]; u.update(at: now); ok(s.nextGame?.eventID == "nba_pre", "a followed team comes first")
        u.update(at: now.addingTimeInterval(51*60)); try? await Task.sleep(for: .milliseconds(400)); ok(sent.isEmpty, "no alert for the rest of the league")
        u.update(at: now.addingTimeInterval(289*60)); try? await Task.sleep(for: .milliseconds(400)); ok(sent.isEmpty, "not 11 minutes before")
        let ten = now.addingTimeInterval(290*60); u.update(at: ten); u.update(at: ten.addingTimeInterval(20)); try? await Task.sleep(for: .milliseconds(600)); ok(sent.count == 1 && sent.first?.kind == .starting, "one alert ten minutes before (\(sent.count))"); print(sent.first?.title(at: ten) ?? "", "|", sent.first?.detail(at: ten) ?? ""); ok(sent.first?.title(at: ten) == "Starts in 10 minutes", "says how long")
        let again = LiveSports(defaults: suite); again.preferences = s.preferences; again.upcoming.schedules = u.schedules; let sub2 = again.upcoming.alerts.sink { sent.append($0) }; again.upcoming.update(at: ten); try? await Task.sleep(for: .milliseconds(400)); ok(sent.count == 1, "reopening doesn't repeat it")
        // lineups come from a finished game's file, reported as not started
        sent = []; let soccer = pre("epl","eng.1","epl_lineups",60), none = pre("epl_pre","eng.1","epl_pre",60); s.preferences.leagues = []; s.preferences.teams = [FollowedTeam(soccer.home.team, in: soccer.league), FollowedTeam(none.home.team, in: none.league)]; u.schedules = ["b": [soccer, none, far]]
        u.update(at: now); try? await Task.sleep(for: .milliseconds(900)); ok(sent.map(\.kind) == [.lineups] && sent[0].game.eventID == "epl_lineups", "lineups alert, only for the game that has them"); ok(sent.first?.detail(at: now) == "Kickoff in 60 minutes", "with the kickoff")
        u.update(at: now.addingTimeInterval(130)); try? await Task.sleep(for: .milliseconds(600)); ok(sent.count == 1, "lineups once")
        s.setPregameAlerts(false); u.update(at: now.addingTimeInterval(55*60)); try? await Task.sleep(for: .milliseconds(400)); ok(sent.count == 1, "turned off"); ok((try? JSONDecoder().decode(SportsPreferences.self, from: Data(#"{"sports":[],"leagues":["nba"],"teams":[],"alerts":"keyMoments"}"#.utf8)))?.pregameAlerts == true, "older settings still load, with it on")
        u.schedules = ["b": [far]]; s.preferences.teams = [FollowedTeam(far.home.team, in: far.league)]; u.update(at: now); ok(s.nextGame == nil, "nothing more than a week out")
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: now)!; @MainActor func lab(_ h: Double) -> String { SportsGame(eventID: "l", league: far.league, startsAt: noon.addingTimeInterval(h*3600), state: "pre", clock: "", home: far.home, away: far.away, scoringPlays: []).startLabel(at: noon).replacingOccurrences(of: "\u{202F}", with: " ") }
        print(lab(0.4), "|", lab(7.5), "|", lab(31.5), "|", lab(24*3+1)); ok(lab(0.4) == "in 24 min" && lab(7.5) == "7:30 PM" && lab(31.5) == "Tomorrow, 7:30 PM", "start labels"); _ = (sub, sub2)
      }
      if part == 0 {
        testPage = "summary"; let d = AppDelegate(); let (g, _) = load("epl"); d.dashboardOpen = true; d.presentation.settingsSection = .general
        d.showGame(g); ok(d.presentation.settingsSection == .games && d.presentation.gamesPath == [.game(g)] && d.settingsWindow?.isVisible == true, "opening a game shows its page in the sports window"); ok(!d.dashboardOpen, "the island closes behind it")
        d.presentation.followingPath = [.league(g.league), .game(g)]; d.settingsWindow?.close(); try? await Task.sleep(for: .milliseconds(100))
        ok(d.presentation.gamesPath.isEmpty && d.presentation.followingPath == [.league(g.league)], "closing the window closes the game")
        d.presentation.pinned = true; d.dashboardOpen = true; d.showGame(g); ok(d.dashboardOpen, "a pinned island stays open"); d.presentation.pinned = false; d.settingsWindow?.close()
      }
      for (i, (f, page, w, h)) in shots.enumerated() where i % 4 == part {
        let (g, _) = load(f); testPage = page
        let d = AppDelegate(); d.presentation.gamesPath = page == "board" ? [] : [.game(g)]; d.presentation.settingsSection = .games
        if page == "meetings" { d.presentation.settingsSection = .meetings; if w > 700 { d.calendar.authorization = .fullAccess; d.calendar.sources = [.init(id: "1", title: "Personal", account: "Google"), .init(id: "2", title: "Family", account: "Google"), .init(id: "3", title: "Work", account: "Exchange"), .init(id: "4", title: "US Holidays", account: "Other")]; d.calendar.skippedCalendars = ["4"] } else { d.calendar.authorization = .notDetermined } }
        if page == "general" { d.presentation.settingsSection = .general; d.keys.allowed = w > 700 }
        if page == "alerts" { d.presentation.settingsSection = .alerts }
        if page == "table" { d.sports.preferences.teams = [FollowedTeam(g.home.team, in: g.league)]; d.presentation.settingsSection = .following; d.presentation.followingPath = [.league(g.league)] }
        let win = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: w, height: h), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua); win.toolbarStyle = .unified
        let host = NSHostingView(rootView: IslandSettings(sports: d.sports, calendar: d.calendar, quiet: d.quiet, clipboard: d.clipboard, keys: d.keys, glances: d.glances, presentation: d.presentation, setVisibility: { _ in }, quit: {}))
        host.sceneBridgingOptions = [.title, .toolbars]; win.contentView = host; win.setContentSize(NSSize(width: w, height: h)); win.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(4))
        let v = win.contentView!.superview!; let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
        if page == "board" {
          @MainActor func tap(_ p: CGPoint) async { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { win.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!); try? await Task.sleep(for: .milliseconds(80)) } }
          for (x, n) in [(300.0, "name"), (762.0, "arrow")] { await tap(CGPoint(x: x, y: h - 185)); try? await Task.sleep(for: .milliseconds(500))
            ok(d.presentation.gamesPath.count == 1, "clicking a listed game's \(n) opens it (\(d.presentation.gamesPath.count))"); d.presentation.gamesPath = []; try? await Task.sleep(for: .seconds(1)) }
        }
        try? r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(String(format: "%02d", i))-\(f)-\(page!)-\(Int(w)).png")); win.orderOut(nil)
      }
      if part == 0 { print("game failures", fails) }; exit(fails == 0 ? 0 : 1)
    }
    app.run()
  }
}
