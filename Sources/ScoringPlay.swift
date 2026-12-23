import Foundation

struct ScoringPlay: Equatable, Sendable {
    let player: String
    let description: String
}

struct TimedScoringPlay: Equatable, Sendable {
    let player: String
    let action: String
    let team: String
    let time: String

    var summary: ScoringPlay {
        ScoringPlay(player: player, description: [action, team, time].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

struct ScoredPlay: Sendable {
    let play: TimedScoringPlay
    let home: Int
    let away: Int
}

struct ScoringDetails: Sendable {
    static let historyLimit = 3
    let matching: ScoringPlay?
    let recent: [TimedScoringPlay]

    static func decode(_ data: Data, game: SportsGame, previous: SportsGame?) throws -> ScoringDetails {
        let entries = try plays(in: data, for: game)
        var touchdown: TimedScoringPlay?
        if game.league.sport == .football {
            let summary = try JSONDecoder().decode(ScoringSummary.self, from: data)
            // The summary can include the conversion before it appears on the scoreboard.
            touchdown = summary.scoringPlays?.last { $0.matchesTouchdown(game, previous: previous) }
                .flatMap { describe($0, for: game, summary: summary) }
        }

        // Do not show plays from beyond the visible score when the two feeds are out of sync.
        let visible = entries.filter { $0.home <= (game.home.score ?? 0) && $0.away <= (game.away.score ?? 0) }
        let exact = visible.last { $0.home == game.home.score && $0.away == game.away.score }?.play
        var recent = Array(visible.suffix(historyLimit).reversed().map(\.play))
        if exact == nil, let touchdown, !recent.contains(touchdown) {
            recent.insert(touchdown, at: 0)
        }
        return ScoringDetails(matching: (exact ?? touchdown)?.summary, recent: Array(recent.prefix(historyLimit)))
    }

    /// Every score in the game, in order, with the score after each.
    static func plays(in data: Data, for game: SportsGame) throws -> [ScoredPlay] {
        if game.league.sport == .basketball {
            return try BasketballBasket.scoringPlays(in: data).compactMap { basket in
                guard let team = game.team(withID: basket.teamID) else { return nil }
                let play = TimedScoringPlay(player: basket.player, action: basket.shot,
                                            team: team.abbreviation, time: basket.time)
                return ScoredPlay(play: play, home: basket.homeScore, away: basket.awayScore)
            }
        }
        let summary = try JSONDecoder().decode(ScoringSummary.self, from: data)
        if game.league.sport == .soccer { return soccerGoals(game, plays: summary.keyEvents ?? []) }
        let plays = game.league.sport == .football ? summary.scoringPlays ?? []
            : (summary.plays ?? []).filter { $0.scoringPlay == true }
        return plays.compactMap { play in
            guard let home = play.homeScore, let away = play.awayScore,
                  let detail = describe(play, for: game, summary: summary) else { return nil }
            return ScoredPlay(play: detail, home: home, away: away)
        }
    }

    private static func describe(_ play: ScoringSummary.Play, for game: SportsGame,
                                 summary: ScoringSummary) -> TimedScoringPlay? {
        guard let team = game.team(withID: play.team?.id),
              let text = play.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        switch game.league.sport {
        case .football:
            let clean = text.components(separatedBy: " (").first ?? text
            let yards = clean.range(of: #"\s+\d+\s+Yd\b"#, options: [.regularExpression, .caseInsensitive])
            let player = yards.map { String(clean[..<$0.lowerBound]) } ?? team.displayName
            var action = yards.map { String(clean[$0.lowerBound...]).trimmingCharacters(in: .whitespaces) } ?? clean
            action = action.replacingOccurrences(of: " Yd ", with: "-yard ", options: .caseInsensitive)
            if play.scoringType?.name == "touchdown" {
                if action.range(of: " pass from ", options: .caseInsensitive) != nil {
                    action = action.replacingOccurrences(of: " pass from ", with: " touchdown catch from ", options: .caseInsensitive)
                } else if action.lowercased().hasSuffix(" rush") {
                    action = String(action.dropLast(5)) + " touchdown run"
                } else if !action.localizedCaseInsensitiveContains("touchdown") {
                    action += " touchdown"
                }
            }
            return .init(player: player, action: action, team: team.abbreviation, time: play.time)
        case .hockey:
            let player = play.participants?.first { $0.type == "scorer" }?.athlete?.displayName ??
                play.participants?.first?.athlete?.displayName
            guard let player else { return .init(player: team.displayName, action: text, team: team.abbreviation, time: play.time) }
            let shot = text.range(of: #"Goal\s*\(\d+\)\s*"#, options: .regularExpression)
                .map { String(text[$0.upperBound...]).components(separatedBy: ",").first ?? "" }
            let action = shot.flatMap { $0.isEmpty ? nil : "\($0.prefix(1).uppercased())\($0.dropFirst().lowercased()) goal" } ?? "Goal"
            return .init(player: player, action: action, team: team.abbreviation, time: play.time)
        case .baseball:
            let batter = play.participants?.first { $0.type == "batter" }?.athlete?.id
            let player = summary.boxscore?.name(for: batter)
            return .init(player: player ?? team.displayName, action: text, team: team.abbreviation, time: play.time)
        case .basketball, .soccer:
            return nil
        }
    }

    private static func soccerGoals(_ game: SportsGame, plays: [ScoringSummary.Play]) -> [ScoredPlay] {
        var homeGoals = 0
        var awayGoals = 0
        return plays.compactMap { play in
            guard play.scoringPlay == true, play.shootout != true,
                  let team = game.team(withID: play.team?.id) else { return nil }
            if team.id == game.home.team.id { homeGoals += 1 } else { awayGoals += 1 }
            let player = play.participants?.first?.athlete?.displayName ?? team.displayName
            let action = play.text?.range(of: "(\(team.displayName)) ").flatMap { marker in
                play.text.map { String($0[marker.upperBound...]).components(separatedBy: ".").first ?? "" }
            }
            let kind = play.type?.text?.replacingOccurrences(of: "Goal - ", with: "") ?? "Goal"
            let detail = action.flatMap { $0.isEmpty ? nil : $0.prefix(1).uppercased() + $0.dropFirst() } ?? kind
            let goal = TimedScoringPlay(player: player, action: detail, team: team.abbreviation,
                                        time: play.clock?.displayValue ?? "")
            return ScoredPlay(play: goal, home: homeGoals, away: awayGoals)
        }
    }
}

extension SportsGame {
    func team(withID id: String?) -> SportsTeam? {
        if home.team.id == id { return home.team }
        if away.team.id == id { return away.team }
        return nil
    }
}

private struct ScoringSummary: Decodable {
    struct Boxscore: Decodable {
        struct Roster: Decodable {
            struct Group: Decodable { let athletes: [Play.Participant]? }
            let statistics: [Group]?
        }
        let players: [Roster]?

        func name(for id: String?) -> String? {
            guard let id else { return nil }
            return (players ?? []).flatMap { $0.statistics ?? [] }.flatMap { $0.athletes ?? [] }
                .first { $0.athlete?.id == id }?.athlete?.displayName
        }
    }

    struct Play: Decodable {
        struct Kind: Decodable { let text: String? }
        struct Team: Decodable { let id: String? }
        struct Clock: Decodable { let displayValue: String? }
        struct Period: Decodable {
            let number: Int?
            let displayValue: String?
            let type: String?
        }
        struct ScoringType: Decodable { let name: String? }
        struct Participant: Decodable {
            struct Athlete: Decodable { let id: String?; let displayName: String? }
            let type: String?
            let athlete: Athlete?
        }

        let text: String?
        let type: Kind?
        let team: Team?
        let clock: Clock?
        let period: Period?
        let scoringType: ScoringType?
        let participants: [Participant]?
        let homeScore: Int?
        let awayScore: Int?
        let scoringPlay: Bool?
        let shootout: Bool?

        var time: String {
            let inning = period?.type.flatMap { half in
                period?.number.map { "\(half) \($0)" }
            }
            let periodText = inning ?? period?.displayValue ?? period?.number.map { "Q\($0)" }
            return [clock?.displayValue, periodText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }

        func matchesTouchdown(_ game: SportsGame, previous: SportsGame?) -> Bool {
            guard scoringType?.name == "touchdown", let previous, let team = game.team(withID: team?.id),
                  let home = game.home.score, let away = game.away.score, let homeScore, let awayScore else { return false }
            if team.id == game.home.team.id {
                return home - (previous.home.score ?? 0) >= 6 && awayScore == away && abs(homeScore - home) <= 2
            }
            return away - (previous.away.score ?? 0) >= 6 && homeScore == home && abs(awayScore - away) <= 2
        }
    }

    let plays: [Play]?
    let scoringPlays: [Play]?
    let keyEvents: [Play]?
    let boxscore: Boxscore?
}
