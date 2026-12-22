import Foundation

struct BasketballBasket: Equatable, Sendable {
    let player: String
    let shot: String
    let time: String
    let teamID: String
    let homeScore: Int
    let awayScore: Int

    static func matching(_ game: SportsGame, in data: Data) throws -> BasketballBasket? {
        let summary = try JSONDecoder().decode(BasketballSummary.self, from: data)
        let players = (summary.boxscore?.players ?? []).flatMap(\.statistics).flatMap(\.athletes).map(\.athlete)
        let names = Dictionary(players.compactMap { athlete in
            athlete.displayName.map { (athlete.id, $0) }
        }, uniquingKeysWith: { first, _ in first })

        // Match the full score because the scoreboard and play-by-play can be a play apart.
        guard let play = summary.plays?.last(where: {
            $0.scoringPlay == true && ($0.scoreValue ?? 0) > 0 &&
                $0.homeScore == game.home.score && $0.awayScore == game.away.score
        }), let home = play.homeScore, let away = play.awayScore, let teamID = play.team?.id else { return nil }

        let madeShot = play.text?.range(of: " makes ", options: .caseInsensitive)
        let participantName = play.participants?.first.flatMap { names[$0.athlete.id] }
        let nameFromText = madeShot.flatMap { range in play.text.map { String($0[..<range.lowerBound]) } }
        guard let player = participantName ?? nameFromText, !player.isEmpty else { return nil }

        let description = madeShot.flatMap { range in
            play.text.map { String($0[range.upperBound...]).components(separatedBy: " (").first ?? "" }
        }
        let shot = shotLabel(points: play.scoreValue, type: play.type?.text ?? "", description: description)
        let time = [play.clock?.displayValue, play.period?.displayValue].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return BasketballBasket(player: player, shot: shot, time: time, teamID: teamID,
                                homeScore: home, awayScore: away)
    }

    private static func shotLabel(points: Int?, type: String, description: String?) -> String {
        if points == 3 { return "Three-pointer" }
        let words = [type, description ?? ""].joined(separator: " ").lowercased()
        if words.contains("dunk") { return "Dunk" }
        if words.contains("layup") || words.contains("lay-up") { return "Layup" }
        if words.contains("free throw") { return "Free throw" }
        if let description, !description.isEmpty {
            return description.prefix(1).uppercased() + description.dropFirst()
        }
        return type.isEmpty ? "Made basket" : type
    }
}

private struct BasketballSummary: Decodable {
    struct Boxscore: Decodable {
        struct TeamPlayers: Decodable {
            struct Statistics: Decodable { let athletes: [Participant] }
            let statistics: [Statistics]
        }
        let players: [TeamPlayers]?
    }

    struct Participant: Decodable {
        struct Athlete: Decodable {
            let id: String
            let displayName: String?
        }
        let athlete: Athlete
    }

    struct Play: Decodable {
        struct Kind: Decodable { let text: String? }
        struct Team: Decodable { let id: String }
        struct DisplayValue: Decodable { let displayValue: String? }

        let type: Kind?
        let text: String?
        let homeScore: Int?
        let awayScore: Int?
        let scoreValue: Int?
        let scoringPlay: Bool?
        let team: Team?
        let participants: [Participant]?
        let clock: DisplayValue?
        let period: DisplayValue?
    }

    let boxscore: Boxscore?
    let plays: [Play]?
}
