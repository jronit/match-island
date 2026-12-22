import Foundation

struct ScoringPlay: Equatable, Sendable {
    let player: String
    let description: String

    static func matching(_ game: SportsGame, previous: SportsGame?, in data: Data) throws -> ScoringPlay? {
        if game.league.sport == .basketball {
            return try BasketballBasket.matching(game, in: data).flatMap { basket in
                guard let team = game.team(withID: basket.teamID) else { return nil }
                return ScoringPlay(player: basket.player, description: line(basket.shot, team.abbreviation, basket.time))
            }
        }

        let summary = try JSONDecoder().decode(ScoringSummary.self, from: data)
        if game.league.sport == .soccer {
            return soccerGoal(game, plays: summary.keyEvents ?? [])
        }

        let plays = game.league.sport == .football ? summary.scoringPlays ?? [] : summary.plays ?? []
        let matching = plays.last { play in
            let isScoring = game.league.sport == .football || play.scoringPlay == true
            return isScoring && play.homeScore == game.home.score && play.awayScore == game.away.score
        }
        // ESPN sometimes publishes a touchdown in the summary with the conversion already added.
        let play = matching ?? (game.league.sport == .football
            ? plays.last { $0.matchesTouchdown(game, previous: previous) } : nil)
        guard let play, let team = game.team(withID: play.team?.id),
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
            return ScoringPlay(player: player, description: line(action, team.abbreviation, play.time))
        case .hockey:
            let player = play.participants?.first { $0.type == "scorer" }?.athlete?.displayName ??
                play.participants?.first?.athlete?.displayName
            guard let player else { return .init(player: team.displayName, description: line(text, play.time)) }
            let shot = text.range(of: #"Goal\s*\(\d+\)\s*"#, options: .regularExpression)
                .map { String(text[$0.upperBound...]).components(separatedBy: ",").first ?? "" }
            let action = shot.flatMap { $0.isEmpty ? nil : "\($0) goal" } ?? "Goal"
            return .init(player: player, description: line(action, team.abbreviation, play.time))
        case .baseball:
            let batter = play.participants?.first { $0.type == "batter" }?.athlete?.id
            let player = summary.boxscore?.name(for: batter)
            return ScoringPlay(player: player ?? team.displayName, description: line(text, team.abbreviation, play.time))
        case .basketball, .soccer:
            return nil
        }
    }

    private static func soccerGoal(_ game: SportsGame, plays: [ScoringSummary.Play]) -> ScoringPlay? {
        var homeGoals = 0
        var awayGoals = 0
        for play in plays where play.scoringPlay == true && play.shootout != true {
            guard let team = game.team(withID: play.team?.id) else { continue }
            if team.id == game.home.team.id { homeGoals += 1 } else { awayGoals += 1 }
            guard homeGoals == game.home.score, awayGoals == game.away.score,
                  let player = play.participants?.first?.athlete?.displayName else { continue }
            let action = play.text?.range(of: "(\(team.displayName)) ").flatMap { marker in
                play.text.map { String($0[marker.upperBound...]).components(separatedBy: ".").first ?? "" }
            }
            let kind = play.type?.text?.replacingOccurrences(of: "Goal - ", with: "") ?? "Goal"
            let detail = action.flatMap { $0.isEmpty ? nil : $0.prefix(1).uppercased() + $0.dropFirst() } ?? kind
            return .init(player: player, description: line(detail, team.abbreviation, play.clock?.displayValue))
        }
        return nil
    }

    private static func line(_ parts: String?...) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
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
        struct Period: Decodable { let number: Int?; let displayValue: String? }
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
            let periodText = period?.displayValue ?? period?.number.map { "Q\($0)" }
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
