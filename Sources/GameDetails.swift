import Foundation

/// Everything the game page shows, trimmed from ESPN's summary to what's worth reading for each sport.
struct GameDetails: Sendable {
    struct LineScore: Sendable {
        let columns: [String]
        let home: [String]
        let away: [String]
    }

    struct Moment: Identifiable, Sendable {
        enum Kind: Sendable { case goal, yellow, red }
        let id: Int
        let kind: Kind
        let isHome: Bool
        let time: String
        let player: String
        let note: String?
    }

    struct Lineup: Sendable {
        struct Player: Identifiable, Sendable {
            let id: String
            let name: String
            let number: String
            let position: String
            let starter: Bool
            var goals = 0
            var yellow = false
            var red = false
            /// When they came on, or went off if they started.
            var changed: String?
        }

        let formation: String?
        let players: [Player]

        var starters: [Player] { players.filter(\.starter) }
        var bench: [Player] {
            players.filter { !$0.starter && $0.changed != nil } + players.filter { !$0.starter && $0.changed == nil }
        }

        /// Starters by line, goalkeeper first, each from the team's own left to right.
        /// Nil when the feed's formation and positions don't add up.
        var lines: [[Player]]? {
            let counts = (formation ?? "").split(separator: "-").compactMap { Int($0) }
            let starters = starters
            guard starters.count == 11, counts.count >= 3, counts.reduce(0, +) == 10 else { return nil }
            var outfield = starters.enumerated().sorted {
                (Self.depth($0.element.position), $0.offset) < (Self.depth($1.element.position), $1.offset)
            }.map(\.element)
            guard outfield.removeFirst().position == "G" else { return nil }
            var lines = [starters.filter { $0.position == "G" }]
            for count in counts {
                let line = outfield.prefix(count).enumerated().sorted {
                    (Self.side($0.element.position), $0.offset) < (Self.side($1.element.position), $1.offset)
                }.map(\.element)
                lines.append(line)
                outfield.removeFirst(count)
            }
            return lines
        }

        private static func depth(_ position: String) -> Double {
            let base = position.split(separator: "-").first.map(String.init) ?? position
            switch base {
            case "G": return 0
            case "CD", "CB", "LB", "RB", "D", "SW": return 1
            case "LWB", "RWB": return 1.5
            case "DM": return 2
            case "AM": return 4
            case "LW", "RW": return 4.5
            // Paired forwards can sit behind a lone striker.
            case "CF" where position.contains("-"): return 4.6
            case "F", "CF", "S", "ST": return 5
            default: return 3
            }
        }

        private static func side(_ position: String) -> Int {
            if position.hasSuffix("-L") { return -1 }
            if position.hasSuffix("-R") { return 1 }
            if position.hasPrefix("L") { return -2 }
            return position.hasPrefix("R") ? 2 : 0
        }
    }

    struct Table: Identifiable, Sendable {
        struct Row: Identifiable, Sendable {
            let id: String
            let name: String
            let position: String?
            let values: [String]
        }

        let id: String
        let title: String
        let columns: [String]
        /// The column people look for first.
        let key: Int
        let rows: [Row]
    }

    struct Comparison: Identifiable, Sendable {
        var id: String { label }
        let label: String
        let home: String
        let away: String
        var homeNote: String?
        var awayNote: String?
        /// The home side's part of the total. Nil when there's nothing to compare.
        let share: Double?
    }

    struct Side: Sendable {
        var record: String?
        /// Recent results, newest first, as W, D, or L.
        var form: [String] = []
        var lineup: Lineup?
        var box: [Table] = []
    }

    /// The game with this summary's own score and clock.
    let game: SportsGame
    let home: Side
    let away: Side
    let lineScore: LineScore?
    let moments: [Moment]
    let scoring: [ScoredPlay]
    let leaders: [Comparison]
    let stats: [Comparison]
    /// Newest first.
    let plays: [MatchPlay]
    let venue: String?
    let attendance: Int?
    let channels: [String]
}

extension GameDetails {
    static func decode(_ data: Data, for game: SportsGame) throws -> GameDetails {
        let summary = try JSONDecoder().decode(Summary.self, from: data)
        guard let competition = summary.header?.competitions?.first else { throw ESPNFeed.FeedError.unavailable }
        let sport = game.league.sport
        let updated = updated(game, from: competition)
        let started = updated.state != "pre"
        let events = summary.keyEvents ?? []

        func side(_ name: String, _ team: SportsTeam) -> Side {
            let header = competition.competitors?.first { $0.homeAway == name }
            let recent = summary.lastFiveGames?.first { $0.team?.id == team.id }?.events ?? []
            let players = summary.boxscore?.players?.first { $0.team?.id == team.id }
            return Side(record: header?.record?.first { $0.type == "total" }?.summary,
                        form: recent.sorted { ($0.gameDate ?? "") > ($1.gameDate ?? "") }.compactMap(\.gameResult),
                        lineup: sport == .soccer ? lineup(summary.rosters?.first { $0.homeAway == name }, events: events) : nil,
                        box: started ? tables(players?.statistics ?? [], sport: sport) : [])
        }
        let home = side("home", game.home.team), away = side("away", game.away.team)
        let teams = summary.boxscore?.teams ?? []
        // Baskets come too often to list. Leaders say more.
        let scoring = started && ![.soccer, .basketball].contains(sport)
            ? (try? ScoringDetails.plays(in: data, for: game)) ?? [] : []

        return GameDetails(
            game: updated, home: home, away: away,
            lineScore: started ? lineScore(competition, game: updated) : nil,
            moments: sport == .soccer ? moments(events, game: game) : [],
            scoring: scoring,
            leaders: sport == .basketball ? leaders(home.box, away.box) : [],
            stats: started ? comparisons(home: teams.first { $0.homeAway == "home" }?.values ?? [:],
                                         away: teams.first { $0.homeAway == "away" }?.values ?? [:], sport: sport) : [],
            plays: started ? MatchPlay.all(in: data, for: updated) : [],
            venue: summary.gameInfo?.venue?.fullName, attendance: summary.gameInfo?.attendance.flatMap { $0 > 0 ? $0 : nil },
            channels: (summary.broadcasts ?? []).compactMap { $0.media?.shortName }
        )
    }

    private static func updated(_ game: SportsGame, from competition: Summary.Competition) -> SportsGame {
        func score(_ side: String, _ old: GameSide) -> GameSide {
            let value = competition.competitors?.first { $0.homeAway == side }?.score.flatMap(Int.init)
            return GameSide(team: old.team, score: value ?? old.score)
        }
        let status = competition.status
        let playing = game.league.sport == .soccer && status?.type?.name == "STATUS_IN_PROGRESS"
        let clock = playing ? status?.displayClock ?? status?.type?.shortDetail : status?.type?.shortDetail
        return SportsGame(eventID: game.eventID, league: game.league, startsAt: game.startsAt,
                          state: status?.type?.state ?? game.state, clock: clock ?? game.clock,
                          home: score("home", game.home), away: score("away", game.away), scoringPlays: game.scoringPlays)
    }

    private static func lineScore(_ competition: Summary.Competition, game: SportsGame) -> LineScore? {
        let sport = game.league.sport
        guard sport != .soccer,
              let home = competition.competitors?.first(where: { $0.homeAway == "home" }),
              let away = competition.competitors?.first(where: { $0.homeAway == "away" }) else { return nil }
        let played = max(home.linescores?.count ?? 0, away.linescores?.count ?? 0)
        guard played > 0 else { return nil }
        let regular = switch sport {
        case .baseball: 9
        case .hockey: 3
        default: 4
        }
        var columns = (1...max(played, regular)).map { period in
            if sport == .baseball || period <= regular { return "\(period)" }
            if sport == .hockey, period == 5 { return "SO" }
            return period == regular + 1 ? "OT" : "\(period - regular)OT"
        }
        func values(_ side: Summary.Competitor, total: Int?) -> [String] {
            var values = columns.indices.map { index -> String in
                guard let scores = side.linescores, index < scores.count else { return "" }
                return scores[index].displayValue ?? ""
            }
            values.append(total.map(String.init) ?? "")
            if sport == .baseball { values += [side.hits, side.errors].map { $0.map(String.init) ?? "" } }
            return values
        }
        let homeValues = values(home, total: game.home.score), awayValues = values(away, total: game.away.score)
        columns += sport == .baseball ? ["R", "H", "E"] : ["T"]
        return LineScore(columns: columns, home: homeValues, away: awayValues)
    }

    private static func moments(_ events: [Summary.Event], game: SportsGame) -> [Moment] {
        events.enumerated().compactMap { index, event in
            guard let team = game.team(withID: event.team?.id), event.shootout != true, let type = event.type?.type,
                  let player = event.participants?.first?.athlete?.displayName else { return nil }
            let kind: Moment.Kind
            var note: String?
            if event.scoringPlay == true {
                kind = .goal
                if type.contains("own") {
                    note = "Own goal"
                } else if type.contains("penalty") {
                    note = "Penalty"
                } else {
                    note = event.participants?.dropFirst().first?.athlete?.displayName.map { "Assist: \($0)" }
                }
            } else if type.contains("red") {
                kind = .red
            } else if type.contains("yellow") {
                kind = .yellow
            } else {
                return nil
            }
            return Moment(id: index, kind: kind, isHome: team.id == game.home.team.id,
                          time: event.clock?.displayValue ?? "", player: player, note: note)
        }
    }

    private static func lineup(_ roster: Summary.Roster?, events: [Summary.Event]) -> Lineup? {
        guard let roster, let entries = roster.roster, entries.contains(where: { $0.starter == true }) else { return nil }
        var players = entries.compactMap { entry -> Lineup.Player? in
            guard let athlete = entry.athlete, let id = athlete.id, let name = athlete.shortName ?? athlete.displayName else { return nil }
            return Lineup.Player(id: id, name: name, number: entry.jersey ?? "",
                                 position: entry.position?.abbreviation ?? "", starter: entry.starter == true)
        }
        func change(_ id: String?, _ edit: (inout Lineup.Player) -> Void) {
            if let index = players.firstIndex(where: { $0.id == id }) { edit(&players[index]) }
        }
        for event in events where event.shootout != true {
            let type = event.type?.type ?? "", people = event.participants?.map { $0.athlete?.id } ?? []
            guard let first = people.first else { continue }
            if type == "substitution" {
                // The player coming on is listed first.
                for id in people.prefix(2) { change(id) { $0.changed = event.clock?.displayValue ?? "" } }
            } else if event.scoringPlay == true {
                if !type.contains("own") { change(first) { $0.goals += 1 } }
            } else if type.contains("red") {
                change(first) { $0.red = true }
            } else if type.contains("yellow") {
                change(first) { $0.yellow = true }
            }
        }
        return Lineup(formation: roster.formation, players: players)
    }

    // MARK: Box score

    private struct Layout {
        let group: String
        let title: String
        let columns: [String]
        let key: String
    }

    private static func layouts(for sport: Sport) -> [Layout] {
        switch sport {
        case .basketball:
            [Layout(group: "", title: "", columns: ["MIN", "PTS", "REB", "AST", "FG", "3PT", "FT", "+/-"], key: "PTS")]
        case .football:
            [Layout(group: "passing", title: "Passing", columns: ["C/ATT", "YDS", "TD", "INT", "RTG"], key: "YDS"),
             Layout(group: "rushing", title: "Rushing", columns: ["CAR", "YDS", "AVG", "TD", "LONG"], key: "YDS"),
             Layout(group: "receiving", title: "Receiving", columns: ["REC", "TGTS", "YDS", "AVG", "TD"], key: "YDS"),
             Layout(group: "defensive", title: "Defense", columns: ["TOT", "SOLO", "SACKS", "TFL", "PD"], key: "TOT"),
             Layout(group: "interceptions", title: "Interceptions", columns: ["INT", "YDS", "TD"], key: "INT"),
             Layout(group: "kicking", title: "Kicking", columns: ["FG", "LONG", "XP", "PTS"], key: "PTS")]
        case .hockey:
            [Layout(group: "forwards", title: "Forwards", columns: ["G", "A", "S", "+/-", "HT", "PIM", "TOI"], key: "G"),
             Layout(group: "defenses", title: "Defense", columns: ["G", "A", "S", "+/-", "HT", "PIM", "TOI"], key: "G"),
             Layout(group: "goalies", title: "Goalies", columns: ["SV", "SA", "GA", "SV%", "TOI"], key: "SV")]
        case .baseball:
            [Layout(group: "batting", title: "Batting", columns: ["AB", "R", "H", "RBI", "HR", "BB", "K", "AVG"], key: "H"),
             Layout(group: "pitching", title: "Pitching", columns: ["IP", "H", "R", "ER", "BB", "K", "ERA"], key: "IP")]
        case .soccer:
            []
        }
    }

    private static func tables(_ groups: [Summary.Group], sport: Sport) -> [Table] {
        layouts(for: sport).flatMap { layout -> [Table] in
            guard let group = layout.group.isEmpty ? groups.first : groups.first(where: { ($0.name ?? $0.type) == layout.group }),
                  let labels = group.labels ?? group.names else { return [] }
            let picked = layout.columns.compactMap { column in labels.firstIndex(of: column).map { (column, $0) } }
            func rows(_ athletes: [Summary.PlayerLine]) -> [Table.Row] {
                athletes.enumerated().compactMap { index, line in
                    guard line.didNotPlay != true, let stats = line.stats, stats.count == labels.count,
                          let name = line.athlete?.displayName else { return nil }
                    return Table.Row(id: line.athlete?.id ?? "\(index)", name: name,
                                     position: sport == .football ? nil : (line.position ?? line.athlete?.position)?.abbreviation,
                                     values: picked.map { stats[$0.1] })
                }
            }
            func table(_ title: String, _ athletes: [Summary.PlayerLine]) -> Table? {
                let rows = rows(athletes)
                guard !rows.isEmpty else { return nil }
                return Table(id: title, title: title, columns: picked.map(\.0),
                             key: picked.firstIndex { $0.0 == layout.key } ?? 0, rows: rows)
            }
            let athletes = group.athletes ?? []
            guard sport == .basketball else { return [table(layout.title, athletes)].compactMap { $0 } }
            return [table("Starters", athletes.filter { $0.starter == true }),
                    table("Bench", athletes.filter { $0.starter != true })].compactMap { $0 }
        }
    }

    // MARK: Comparisons

    private static func share(_ home: Double?, _ away: Double?) -> Double? {
        guard let home, let away, home >= 0, away >= 0, home + away > 0 else { return nil }
        return home / (home + away)
    }

    /// Reads "46-89" as a rate, "21:53" as a time, and anything else as a number.
    private static func number(_ text: String, rate: Bool) -> Double? {
        if text.contains(":") {
            let parts = text.split(separator: ":").compactMap { Double($0) }
            return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
        }
        let parts = text.split(whereSeparator: { $0 == "-" || $0 == "/" }).compactMap { Double($0) }
        guard parts.count == 2 else { return parts.first }
        return rate ? (parts[1] > 0 ? parts[0] / parts[1] : 0) : parts[0]
    }

    private static func comparisons(home: [String: String], away: [String: String], sport: Sport) -> [Comparison] {
        func row(_ label: String, _ key: String, suffix: String = "", rate: Bool = false) -> Comparison? {
            guard let left = home[key], let right = away[key] else { return nil }
            return Comparison(label: label, home: left + suffix, away: right + suffix,
                              share: share(number(left, rate: rate), number(right, rate: rate)))
        }
        /// Combines two counts, such as accurate and total passes, that the feed only sends separately.
        func ratio(_ label: String, _ part: String, _ whole: String, percent: Bool) -> Comparison? {
            func value(_ side: [String: String]) -> (text: String, rate: Double)? {
                guard let made = side[part].flatMap(Double.init), let all = side[whole].flatMap(Double.init) else { return nil }
                let rate = all > 0 ? made / all : 0
                return (percent ? "\(Int((rate * 100).rounded()))%" : "\(Int(made))/\(Int(all))", rate)
            }
            guard let left = value(home), let right = value(away) else { return nil }
            return Comparison(label: label, home: left.text, away: right.text, share: share(left.rate, right.rate))
        }
        let rows: [Comparison?] = switch sport {
        case .soccer:
            [row("Possession", "possessionPct", suffix: "%"), row("Shots", "totalShots"), row("Shots on target", "shotsOnTarget"),
             ratio("Pass accuracy", "accuratePasses", "totalPasses", percent: true), row("Corners", "wonCorners"),
             row("Fouls", "foulsCommitted"), row("Offsides", "offsides"), row("Saves", "saves")]
        case .basketball:
            [row("Field goals", "fieldGoalsMade-fieldGoalsAttempted", rate: true),
             row("Three-pointers", "threePointFieldGoalsMade-threePointFieldGoalsAttempted", rate: true),
             row("Free throws", "freeThrowsMade-freeThrowsAttempted", rate: true),
             row("Rebounds", "totalRebounds"), row("Assists", "assists"), row("Steals", "steals"), row("Blocks", "blocks"),
             row("Turnovers", "totalTurnovers"), row("Points in the paint", "pointsInPaint"),
             row("Fast break points", "fastBreakPoints"), row("Largest lead", "largestLead")]
        case .football:
            [row("Total yards", "totalYards"), row("Passing yards", "netPassingYards"), row("Rushing yards", "rushingYards"),
             row("First downs", "firstDowns"), row("Third downs", "thirdDownEff", rate: true), row("Turnovers", "turnovers"),
             row("Sacks allowed", "sacksYardsLost"), row("Penalties", "totalPenaltiesYards"), row("Possession", "possessionTime")]
        case .hockey:
            [row("Shots", "shotsTotal"), ratio("Power plays", "powerPlayGoals", "powerPlayOpportunities", percent: false),
             row("Faceoffs won", "faceoffPercent", suffix: "%"), row("Hits", "hits"), row("Blocked shots", "blockedShots"),
             row("Takeaways", "takeaways"), row("Giveaways", "giveaways"), row("Penalty minutes", "penaltyMinutes")]
        case .baseball:
            [row("Hits", "batting.hits"), row("Home runs", "batting.homeRuns"), row("Extra-base hits", "batting.extraBaseHits"),
             row("Walks", "batting.walks"), row("Strikeouts", "batting.strikeouts"), row("Stolen bases", "batting.stolenBases"),
             row("Left on base", "batting.runnersLeftOnBase"), row("Errors", "fielding.errors")]
        }
        return rows.compactMap { $0 }
    }

    /// Each side's best in points, rebounds, and assists.
    private static func leaders(_ home: [Table], _ away: [Table]) -> [Comparison] {
        func best(_ tables: [Table], _ column: String) -> (name: String, value: Int)? {
            tables.flatMap { table -> [(name: String, value: Int)] in
                guard let index = table.columns.firstIndex(of: column) else { return [] }
                return table.rows.compactMap { row in Int(row.values[index]).map { (row.name, $0) } }
            }.max { $0.value < $1.value }
        }
        return [("Points", "PTS"), ("Rebounds", "REB"), ("Assists", "AST")].compactMap { label, column in
            guard let left = best(home, column), let right = best(away, column) else { return nil }
            return Comparison(label: label, home: "\(left.value)", away: "\(right.value)",
                              homeNote: left.name, awayNote: right.name, share: nil)
        }
    }
}

/// Only the parts of the summary that the page uses. Each is read separately, so one that's
/// missing or changes shape hides its own section instead of the whole page.
private struct Summary: Decodable {
    struct Header: Decodable { let competitions: [Competition]? }
    struct Competition: Decodable {
        let competitors: [Competitor]?
        let status: Status?
    }
    struct Status: Decodable {
        struct Kind: Decodable { let name: String?; let state: String?; let shortDetail: String? }
        let displayClock: String?
        let type: Kind?
    }
    struct Competitor: Decodable {
        struct Period: Decodable { let displayValue: String? }
        struct Record: Decodable { let type: String?; let summary: String? }
        let homeAway: String?
        let score: String?
        let linescores: [Period]?
        let record: [Record]?
        let hits: Int?
        let errors: Int?
    }
    struct TeamID: Decodable { let id: String? }
    struct Position: Decodable { let abbreviation: String? }
    struct Athlete: Decodable {
        let id: String?
        let displayName: String?
        let shortName: String?
        let position: Position?
    }

    struct Boxscore: Decodable {
        let teams: [TeamStats]?
        let players: [TeamPlayers]?

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            teams = try? values.decode([TeamStats].self, forKey: .teams)
            players = try? values.decode([TeamPlayers].self, forKey: .players)
        }

        enum CodingKeys: CodingKey { case teams, players }
    }
    struct TeamStats: Decodable {
        struct Stat: Decodable {
            let name: String?
            let displayValue: String?
            let stats: [Stat]?
        }
        let homeAway: String?
        let statistics: [Stat]?

        /// By name, with baseball's nested groups as "batting.hits".
        var values: [String: String] {
            var values: [String: String] = [:]
            for stat in statistics ?? [] {
                guard let name = stat.name else { continue }
                if let value = stat.displayValue { values[name] = value }
                for nested in stat.stats ?? [] {
                    if let key = nested.name, let value = nested.displayValue { values["\(name).\(key)"] = value }
                }
            }
            return values
        }
    }
    struct TeamPlayers: Decodable {
        let team: TeamID?
        let statistics: [Group]?
    }
    struct Group: Decodable {
        let name: String?
        let type: String?
        let labels: [String]?
        let names: [String]?
        let athletes: [PlayerLine]?
    }
    struct PlayerLine: Decodable {
        let athlete: Athlete?
        let position: Position?
        let starter: Bool?
        let didNotPlay: Bool?
        let stats: [String]?
    }
    struct Roster: Decodable {
        struct Entry: Decodable {
            let starter: Bool?
            let jersey: String?
            let position: Position?
            let athlete: Athlete?
        }
        let homeAway: String?
        let formation: String?
        let roster: [Entry]?
    }
    struct Event: Decodable {
        struct Kind: Decodable { let type: String? }
        struct Clock: Decodable { let displayValue: String? }
        struct Participant: Decodable { let athlete: Athlete? }
        let type: Kind?
        let clock: Clock?
        let team: TeamID?
        let participants: [Participant]?
        let scoringPlay: Bool?
        let shootout: Bool?
    }
    struct Recent: Decodable {
        struct Result: Decodable { let gameDate: String?; let gameResult: String? }
        let team: TeamID?
        let events: [Result]?
    }
    struct Info: Decodable {
        struct Venue: Decodable { let fullName: String? }
        let venue: Venue?
        let attendance: Int?
    }
    struct Broadcast: Decodable {
        struct Media: Decodable { let shortName: String? }
        let media: Media?
    }

    let header: Header?
    let boxscore: Boxscore?
    let rosters: [Roster]?
    let keyEvents: [Event]?
    let lastFiveGames: [Recent]?
    let gameInfo: Info?
    let broadcasts: [Broadcast]?

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        header = try? values.decode(Header.self, forKey: .header)
        boxscore = try? values.decode(Boxscore.self, forKey: .boxscore)
        rosters = try? values.decode([Roster].self, forKey: .rosters)
        keyEvents = try? values.decode([Event].self, forKey: .keyEvents)
        lastFiveGames = try? values.decode([Recent].self, forKey: .lastFiveGames)
        gameInfo = try? values.decode(Info.self, forKey: .gameInfo)
        broadcasts = try? values.decode([Broadcast].self, forKey: .broadcasts)
    }

    enum CodingKeys: CodingKey { case header, boxscore, rosters, keyEvents, lastFiveGames, gameInfo, broadcasts }
}
