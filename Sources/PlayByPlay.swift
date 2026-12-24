import Foundation

/// One line of the play by play.
struct MatchPlay: Identifiable, Equatable, Sendable {
    let id: String
    /// The part of the game it's in, such as "4th quarter" or "Top 7th".
    let period: String
    /// The game clock. Empty in baseball.
    let time: String
    let text: String
    /// The down and distance, or the count.
    var detail: String?
    /// Nil for things like the end of a quarter.
    var isHome: Bool?
    /// The score after it, if it changed the score.
    var score: Score?

    struct Score: Equatable, Sendable {
        let home: Int
        let away: Int
        let homeScored: Bool
    }
}

extension MatchPlay {
    /// Every play worth reading, newest first.
    static func all(in data: Data, for game: SportsGame) -> [MatchPlay] {
        guard let feed = try? JSONDecoder().decode(Feed.self, from: data) else { return [] }
        let plays = switch game.league.sport {
        case .soccer: commentary(feed.commentary, game: game)
        case .football: listed(feed.drives, game: game)
        case .baseball: innings(feed.plays, game: game)
        case .basketball, .hockey: listed(feed.plays, game: game)
        }
        // A football drive in progress can also be among the finished ones.
        var seen: Set<String> = []
        return plays.filter { !$0.text.isEmpty && seen.insert($0.id).inserted }.reversed()
    }

    /// Too frequent, and nothing happens in them.
    private static let skipped: Set<String> = ["Substitution", "Official Timeout", "Face Off", "Stoppage"]
    private static let ends: Set<String> = ["End Period", "End of Half", "Period End"]
    private static let breaks = ["End of Game": "End of the game", "Two-minute warning": "Two-minute warning"]

    private static func listed(_ plays: [Feed.Play], game: SportsGame) -> [MatchPlay] {
        var score = (home: 0, away: 0)
        return plays.enumerated().compactMap { index, play in
            let kind = play.type?.text ?? ""
            guard !skipped.contains(kind) else { return nil }
            let period = title(ofPeriod: play.period?.number ?? 1, in: game.league.sport)
            let team = play.team?.id ?? play.start?.team?.id
            let isBreak = ends.contains(kind) || breaks[kind] != nil
            return MatchPlay(
                id: play.id ?? "\(index)", period: period, time: play.clock?.displayValue ?? "",
                text: ends.contains(kind) ? "End of the \(period)" : (breaks[kind] ?? tidy(play.text ?? "")),
                detail: isBreak || kind == "Timeout" || play.start?.down ?? 0 < 1 ? nil : play.start?.downDistanceText,
                isHome: isBreak ? nil : side(of: team, in: game), score: change(play, from: &score)
            )
        }
    }

    /// The result of each at-bat, and the count in one that's still going, rather than every pitch.
    private static func innings(_ plays: [Feed.Play], game: SportsGame) -> [MatchPlay] {
        var score = (home: 0, away: 0)
        func line(_ play: Feed.Play, id: String, detail: String? = nil) -> MatchPlay {
            let half = play.period?.type == "Bottom" ? "Bottom" : "Top"
            return MatchPlay(id: id, period: "\(half) \(ordinal(play.period?.number ?? 1))", time: "", text: tidy(play.text ?? ""),
                            detail: detail, isHome: half == "Bottom", score: change(play, from: &score))
        }
        var lines = plays.enumerated().compactMap { index, play in
            play.type?.text == "Play Result" ? line(play, id: play.id ?? "\(index)") : nil
        }
        if game.state != "post", let start = plays.lastIndex(where: { $0.type?.text == "Start Batter/Pitcher" }) {
            let atBat = plays[start...]
            if !atBat.contains(where: { $0.type?.text == "End Batter/Pitcher" }) {
                let count = atBat.last { $0.resultCount != nil }?.resultCount
                let balls = count?.balls ?? 0, strikes = count?.strikes ?? 0
                lines.append(line(plays[start], id: plays[start].id ?? "at-bat", detail:
                    "\(balls) \(balls == 1 ? "ball" : "balls"), \(strikes) \(strikes == 1 ? "strike" : "strikes")"))
            }
        }
        return lines
    }

    private static func commentary(_ entries: [Feed.Comment], game: SportsGame) -> [MatchPlay] {
        var period = 1
        return entries.enumerated().map { index, entry in
            let text = tidy(entry.text ?? "")
            // Some lines, such as added time, don't say which half they're in.
            if let number = entry.play?.period?.number {
                period = number
            } else if text.hasPrefix("Second Half begins") {
                period = 2
            }
            let kind = entry.play?.type?.type ?? "", team = entry.play?.team?.displayName
            var isHome = team == game.home.team.displayName ? true : (team == game.away.team.displayName ? false : nil)
            // The feed names the team that fouled, though the line is about the one that was fouled.
            if text.contains(" wins a free kick") { isHome?.toggle() }
            var score: Score?
            if kind.hasPrefix("goal") || kind.hasPrefix("own-goal") || kind == "penalty---scored",
               let match = text.firstMatch(of: #/(\d+), [^.]*? (\d+)\./#), let home = Int(match.1), let away = Int(match.2) {
                score = Score(home: home, away: away, homeScored: isHome ?? true)
            }
            return MatchPlay(id: "\(entry.sequence ?? index)", period: title(ofPeriod: period, in: .soccer),
                            time: entry.time?.displayValue ?? "", text: text, isHome: isHome, score: score)
        }
    }

    private static func change(_ play: Feed.Play, from score: inout (home: Int, away: Int)) -> Score? {
        guard let home = play.homeScore, let away = play.awayScore else { return nil }
        defer { score = (home, away) }
        guard play.scoringPlay == true, home > score.home || away > score.away else { return nil }
        return Score(home: home, away: away, homeScored: home > score.home)
    }

    private static func side(of team: String?, in game: SportsGame) -> Bool? {
        game.team(withID: team).map { $0.id == game.home.team.id }
    }

    /// Removes the feed's shorthand: formations, clocks, and capitals.
    private static func tidy(_ text: String) -> String {
        var text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if let review = text.wholeMatch(of: #/\([\d:.]+\) \[(.+?)\] (.+?)( \[.*)?/#) { text = "\(review.1) \(review.2.lowercased())" }
        text = text.replacing(#/^\([^)]*(Shotgun|Huddle|Formation)[^)]*\) /#, with: "")
            .replacing(#/\b([A-Z])\.([A-Z][a-z])/#) { "\($0.1).\u{a0}\($0.2)" }
            .replacingOccurrences(of: " Full timeout", with: " timeout")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func title(ofPeriod number: Int, in sport: Sport) -> String {
        switch sport {
        case .soccer:
            return number == 1 ? "First half" : (number == 2 ? "Second half" : (number == 5 ? "Penalties" : "Extra time"))
        case .hockey:
            if number <= 3 { return "\(ordinal(number)) period" }
            return number == 4 ? "Overtime" : (number == 5 ? "Shootout" : "\(ordinal(number - 3)) overtime")
        case .baseball: return "\(ordinal(number)) inning"
        case .basketball, .football:
            if number <= 4 { return "\(ordinal(number)) quarter" }
            return number == 5 ? "Overtime" : "\(ordinal(number - 4)) overtime"
        }
    }

    private static func ordinal(_ number: Int) -> String {
        if (11...13).contains(number % 100) { return "\(number)th" }
        return "\(number)" + ([1: "st", 2: "nd", 3: "rd"][number % 10] ?? "th")
    }
}

/// Only what the play by play uses. A play that can't be read is left out, not the whole list.
private struct Feed: Decodable {
    struct TeamID: Decodable { let id: String?; let displayName: String? }
    struct Kind: Decodable { let text: String?; let type: String? }
    struct Period: Decodable { let type: String?; let number: Int? }
    struct Clock: Decodable { let displayValue: String? }
    struct Count: Decodable { let balls: Int?; let strikes: Int? }
    struct Start: Decodable {
        let down: Int?
        let downDistanceText: String?
        let team: TeamID?
    }
    struct Play: Decodable {
        let id: String?
        let type: Kind?
        let text: String?
        let period: Period?
        let clock: Clock?
        let team: TeamID?
        let start: Start?
        let homeScore: Int?
        let awayScore: Int?
        let scoringPlay: Bool?
        let resultCount: Count?
    }
    struct Comment: Decodable {
        let sequence: Int?
        let time: Clock?
        let text: String?
        let play: Play?
    }
    struct Readable<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }
    struct Drive: Decodable { let plays: [Readable<Play>]? }
    struct Drives: Decodable {
        let previous: [Readable<Drive>]?
        let current: Drive?
    }

    let plays: [Play]
    let commentary: [Comment]
    let drives: [Play]

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        plays = ((try? values.decode([Readable<Play>].self, forKey: .plays)) ?? []).compactMap(\.value)
        commentary = ((try? values.decode([Readable<Comment>].self, forKey: .commentary)) ?? []).compactMap(\.value)
        let all = try? values.decode(Drives.self, forKey: .drives)
        drives = ((all?.previous ?? []).compactMap(\.value) + [all?.current].compactMap { $0 })
            .flatMap { ($0.plays ?? []).compactMap(\.value) }
    }

    enum CodingKeys: CodingKey { case plays, commentary, drives }
}
