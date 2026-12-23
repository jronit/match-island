import Foundation

enum Sport: String, CaseIterable, Identifiable, Codable {
    case soccer, basketball, football, baseball, hockey
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var icon: String {
        switch self {
        case .soccer: "soccerball"
        case .basketball: "basketball"
        case .football: "football"
        case .baseball: "baseball"
        case .hockey: "hockey.puck"
        }
    }
}

struct League: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let name: String
    let sport: Sport

    static let catalog: [League] = [
        .init(id: "eng.1", name: "Premier League", sport: .soccer),
        .init(id: "esp.1", name: "La Liga", sport: .soccer),
        .init(id: "ger.1", name: "Bundesliga", sport: .soccer),
        .init(id: "ita.1", name: "Serie A", sport: .soccer),
        .init(id: "fra.1", name: "Ligue 1", sport: .soccer),
        .init(id: "uefa.champions", name: "Champions League", sport: .soccer),
        .init(id: "usa.1", name: "MLS", sport: .soccer),
        .init(id: "nba", name: "NBA", sport: .basketball),
        .init(id: "wnba", name: "WNBA", sport: .basketball),
        .init(id: "nfl", name: "NFL", sport: .football),
        .init(id: "mlb", name: "MLB", sport: .baseball),
        .init(id: "nhl", name: "NHL", sport: .hockey)
    ]

    var teamScope: String { sport == .soccer ? sport.id : id }
}

struct SportsTeam: Codable, Hashable, Sendable {
    struct Logo: Codable, Hashable, Sendable {
        let href: URL
    }

    let id: String
    let displayName: String
    let abbreviation: String
    var shortDisplayName: String? = nil
    var logo: URL? = nil
    var logos: [Logo]? = nil

    var scoreName: String { shortDisplayName ?? displayName }

    var markURL: URL? {
        ([logo] + (logos ?? []).map { $0.href }).compactMap { $0 }.first { $0.scheme == "https" }
    }

    func followID(in league: League) -> String {
        "\(league.teamScope):\(id)"
    }
}

struct FollowedTeam: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let leagueID: String

    var providerID: String { String(id.split(separator: ":", maxSplits: 1).last ?? "") }

    var league: League? { League.catalog.first { $0.id == leagueID } }

    init(_ team: SportsTeam, in league: League) {
        id = team.followID(in: league)
        name = team.displayName
        leagueID = league.id
    }
}

enum ScoreAlerts: String, Codable, CaseIterable, Identifiable {
    case keyMoments, everyScore, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .keyMoments: "Goals and key score changes"
        case .everyScore: "Every score change"
        case .off: "Off"
        }
    }
}

struct FollowedGame: Codable, Equatable {
    let eventID: String
    let league: League
    let startsAt: Date
    let home: SportsTeam
    let away: SportsTeam

    init(_ game: SportsGame) {
        eventID = game.eventID
        league = game.league
        startsAt = game.startsAt
        home = game.home.team
        away = game.away.team
    }

    var fixture: SportsGame {
        SportsGame(eventID: eventID, league: league, startsAt: startsAt, state: "pre", clock: "",
                   home: .init(team: home, score: nil), away: .init(team: away, score: nil), scoringPlays: [])
    }
}

struct GameFollows: Codable, Equatable {
    var followed: [SportsGame.ID: FollowedGame] = [:]
    var skipped: Set<SportsGame.ID> = []
}

struct SportsPreferences: Codable, Equatable {
    var sports: Set<Sport> = []
    var leagues: Set<String> = []
    var teams: [FollowedTeam] = []
    var alerts: ScoreAlerts = .keyMoments
    // Optional so existing settings written before game follows still decode.
    private var gameFollows: GameFollows?

    var individualGames: [SportsGame.ID: FollowedGame] { gameFollows?.followed ?? [:] }

    var trackedLeagues: [League] {
        let automatic = League.catalog.filter { league in
            sports.contains(league.sport) || leagues.contains(league.id) ||
                teams.contains { $0.id.hasPrefix(league.teamScope + ":") }
        }
        let individual = individualGames.values.map(\.league).sorted { $0.id < $1.id }
        var seen: Set<League.ID> = []
        return (automatic + individual).filter { seen.insert($0.id).inserted }
    }

    func followsTeam(in game: SportsGame) -> Bool {
        let home = game.home.team.followID(in: game.league)
        let away = game.away.team.followID(in: game.league)
        return teams.contains { $0.id == home || $0.id == away }
    }

    func includes(_ game: SportsGame) -> Bool {
        guard gameFollows?.skipped.contains(game.id) != true else { return false }
        return isFollowingIndividually(game) || followsAutomatically(game)
    }

    func isFollowingIndividually(_ game: SportsGame) -> Bool {
        gameFollows?.followed[game.id] != nil
    }

    mutating func follow(_ game: SportsGame) {
        var choices = gameFollows ?? .init()
        choices.skipped.remove(game.id)
        choices.followed[game.id] = FollowedGame(game)
        gameFollows = choices
    }

    mutating func stopFollowing(_ game: SportsGame) {
        var choices = gameFollows ?? .init()
        choices.followed.removeValue(forKey: game.id)
        if followsAutomatically(game) { choices.skipped.insert(game.id) }
        gameFollows = choices.followed.isEmpty && choices.skipped.isEmpty ? nil : choices
    }

    /// Undoes `stopFollowing` for a game that a followed team, league, or sport brings in.
    mutating func stopSkipping(_ game: SportsGame) {
        gameFollows?.skipped.remove(game.id)
    }

    private func followsAutomatically(_ game: SportsGame) -> Bool {
        sports.contains(game.league.sport) || leagues.contains(game.league.id) || followsTeam(in: game)
    }
}

struct GameSide: Hashable, Sendable {
    let team: SportsTeam
    let score: Int?
}

struct GamePlay: Hashable, Sendable {
    let teamID: String?
    let player: String?
    let clock: String?
    let seconds: Double?
    var kind: String? = nil
}

struct SportsGame: Identifiable, Hashable, Sendable {
    let eventID: String
    let league: League
    let startsAt: Date
    let state: String
    let clock: String
    let home: GameSide
    let away: GameSide
    let scoringPlays: [GamePlay]

    var id: String { "\(league.id):\(eventID)" }
    var isLive: Bool { state == "in" }
    var isReplay: Bool { eventID == "replay" }
    var score: String { "\(home.score.map(String.init) ?? "–")–\(away.score.map(String.init) ?? "–")" }
    var matchup: String { "\(home.team.displayName) vs \(away.team.displayName)" }
}

struct ScoreMoment: Equatable {
    let game: SportsGame
    let title: String
    let detail: String

    init(replay: ScoreMoment) {
        game = replay.game
        title = replay.title
        detail = replay.detail.replacingOccurrences(of: replay.game.league.name, with: "Replay")
    }

    init(game: SportsGame, play: ScoringPlay) {
        self.game = game
        title = play.player
        detail = play.description
    }

    init?(from old: SportsGame, to new: SportsGame, alerts: ScoreAlerts) {
        guard alerts != .off, (old.isLive || old.state == "pre"),
              (new.isLive || (old.isLive && new.state == "post")),
              let home = new.home.score, let away = new.away.score else { return nil }
        let previousHome = old.home.score ?? 0
        let previousAway = old.away.score ?? 0
        guard home >= previousHome, away >= previousAway,
              home > previousHome || away > previousAway else { return nil }

        if alerts == .keyMoments {
            switch new.league.sport {
            case .basketball, .baseball:
                let before = previousHome.signCompared(to: previousAway)
                let after = home.signCompared(to: away)
                guard before != after, previousHome + previousAway > 0 else { return nil }
            case .football:
                guard (home - previousHome) >= 6 || (away - previousAway) >= 6 else { return nil }
            case .soccer, .hockey:
                break
            }
        }

        game = new
        let bothScored = home > previousHome && away > previousAway
        if bothScored {
            title = "Score update"
            detail = [new.clock, new.league.name].filter { !$0.isEmpty }.joined(separator: " · ")
            return
        }
        let side = home > previousHome ? new.home : new.away
        let isGoal = new.league.sport == .soccer || new.league.sport == .hockey
        let scoringTitle: String
        if new.league.sport == .basketball {
            let points = home > previousHome ? home - previousHome : away - previousAway
            scoringTitle = "\(side.team.displayName) +\(points)"
        } else if new.league.sport == .football && (home - previousHome >= 6 || away - previousAway >= 6) {
            scoringTitle = "\(side.team.displayName) touchdown"
        } else {
            scoringTitle = isGoal ? "\(side.team.displayName) goal" : "\(side.team.displayName) scores"
        }

        let teamPlays = new.scoringPlays.filter { $0.teamID == side.team.id }
        let previousPlays = old.scoringPlays.filter { $0.teamID == side.team.id }
        let newest = teamPlays.max { ($0.seconds ?? 0) < ($1.seconds ?? 0) }
        // A feed can update the score before its play details. Avoid naming a previous scorer.
        let play = isGoal && teamPlays.count >= (side.score ?? 0) && teamPlays.count > previousPlays.count ? newest : nil
        title = play?.player ?? scoringTitle
        detail = [play?.player == nil ? nil : (play?.kind ?? "Goal"), play?.clock ?? new.clock, new.league.name]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private extension Int {
    func signCompared(to other: Int) -> Int { (self - other).signum() }
}

struct ESPNFeed: Sendable {
    enum FeedError: Error { case unavailable }

    func fixtures(for team: FollowedTeam) async throws -> [SportsGame] {
        guard let league = team.league else { throw FeedError.unavailable }
        if league.sport == .soccer {
            return try await soccerSchedule(for: team, upcoming: true)
                .filter { $0.state == "pre" || $0.isLive }
                .sorted { $0.startsAt < $1.startsAt }
        }
        let data = try await get("teams/\(team.providerID)/schedule", in: league)
        return try Self.decodeGames(data, league: league)
            .filter { $0.state == "pre" || $0.isLive }
            .sorted { $0.startsAt < $1.startsAt }
    }

    func soccerCompetitions(for club: FollowedTeam) async -> Set<League> {
        async let upcoming = try? soccerSchedule(for: club, upcoming: true)
        async let recent = try? soccerSchedule(for: club, upcoming: false)
        let (future, past) = await (upcoming, recent)
        return Set(((future ?? []) + (past ?? [])).map(\.league))
    }

    private func soccerSchedule(for team: FollowedTeam, upcoming: Bool) async throws -> [SportsGame] {
        let allSoccer = League(id: "all", name: "Soccer", sport: .soccer)
        let query: [URLQueryItem] = upcoming ? [.init(name: "fixture", value: "true")] : []
        let data = try await get("teams/\(team.providerID)/schedule", in: allSoccer, query: query)
        return try Self.decodeGames(data, league: allSoccer)
    }

    func fixtures(in league: League) async throws -> [SportsGame] {
        let data = try await get("scoreboard", in: league)
        let scoreboard = try JSONDecoder().decode(Scoreboard.self, from: data)
        let calendar = (scoreboard.leagues ?? []).flatMap { $0.calendar ?? [] }
        let days = Self.upcomingMatchDays(calendar: calendar, from: .now)
        let future = await withTaskGroup(of: [SportsGame]?.self, returning: [[SportsGame]].self) { group in
            for day in days {
                group.addTask {
                    guard let data = try? await get("scoreboard", in: league, query: [
                        .init(name: "dates", value: day.replacingOccurrences(of: "-", with: ""))
                    ]) else { return nil }
                    return try? Self.decodeGames(data, league: league)
                }
            }
            var results: [[SportsGame]] = []
            for await games in group {
                if let games { results.append(games) }
            }
            return results
        }
        let games = Self.games(from: scoreboard, league: league) + future.flatMap { $0 }
        let distinct = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return distinct.values.filter { $0.state == "pre" || $0.isLive }.sorted { $0.startsAt < $1.startsAt }
    }

    private static func upcomingMatchDays(calendar: [String], from date: Date) -> [String] {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: date)
        let dates = Set(calendar.map { String($0.prefix(10)) }).filter { $0 >= today }.sorted()
        if !dates.isEmpty { return Array(dates.prefix(5)) }
        return (0..<7).compactMap {
            formatter.calendar.date(byAdding: .day, value: $0, to: date).map { formatter.string(from: $0) }
        }
    }

    func teams(in league: League) async throws -> [SportsTeam] {
        let data = try await get("teams", in: league, query: [.init(name: "limit", value: "500")])
        return try Self.decodeTeams(data, league: league)
    }

    func games(in league: League) async throws -> [SportsGame] {
        let data = try await get("scoreboard", in: league)
        return try Self.decodeGames(data, league: league)
    }

    func games(in league: League, on day: Date, calendar: Calendar = .current) async throws -> [SportsGame] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "America/Los_Angeles")
        formatter.dateFormat = "yyyyMMdd"
        let dates = Set([formatter.string(from: start), formatter.string(from: end.addingTimeInterval(-1))])
        var byID: [SportsGame.ID: SportsGame] = [:]
        for date in dates.sorted() {
            let data = try await get("scoreboard", in: league, query: [
                .init(name: "dates", value: date)
            ])
            for game in try Self.decodeGames(data, league: league) where calendar.isDate(game.startsAt, inSameDayAs: day) {
                byID[game.id] = game
            }
        }
        return byID.values.sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    func scoringDetails(for game: SportsGame, previous: SportsGame?) async throws -> ScoringDetails {
        let data = try await get("summary", in: game.league,
                                 query: [.init(name: "event", value: game.eventID)], timeout: 3)
        return try ScoringDetails.decode(data, game: game, previous: previous)
    }

    func details(for game: SportsGame) async throws -> GameDetails {
        let data = try await get("summary", in: game.league, query: [.init(name: "event", value: game.eventID)])
        return try GameDetails.decode(data, for: game)
    }

    static func decodeTeams(_ data: Data, league: League) throws -> [SportsTeam] {
        let envelope = try JSONDecoder().decode(TeamDirectory.self, from: data)
        let teams = envelope.sports.flatMap(\.leagues).flatMap(\.teams).map(\.team)
        guard !teams.isEmpty else { throw FeedError.unavailable }
        var seen: Set<String> = []
        return teams.filter { seen.insert($0.followID(in: league)).inserted }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    static func decodeGames(_ data: Data, league: League) throws -> [SportsGame] {
        let envelope = try JSONDecoder().decode(Scoreboard.self, from: data)
        return games(from: envelope, league: league)
    }

    private static func games(from envelope: Scoreboard, league defaultLeague: League) -> [SportsGame] {
        return envelope.events.compactMap { event in
            guard let competition = event.competitions.first,
                  let home = competition.competitors.first(where: { $0.homeAway == "home" }),
                  let away = competition.competitors.first(where: { $0.homeAway == "away" }),
                  let status = competition.status ?? event.status,
                  let startsAt = parseDate(event.date) else { return nil }
            let league = event.league.flatMap { entry -> League? in
                guard let slug = entry.slug, !slug.isEmpty, let name = entry.name else { return nil }
                return League.catalog.first { $0.id == slug } ??
                    League(id: slug, name: name, sport: defaultLeague.sport)
            } ?? defaultLeague
            guard league.id != "all" else { return nil }
            let clock = league.sport == .soccer && status.type.state == "in" && status.type.name == "STATUS_IN_PROGRESS"
                ? status.displayClock ?? status.type.shortDetail : status.type.shortDetail ?? status.displayClock
            return SportsGame(
                eventID: event.id, league: league, startsAt: startsAt,
                state: status.type.state, clock: clock ?? "",
                home: .init(team: home.team, score: home.score), away: .init(team: away.team, score: away.score),
                scoringPlays: (competition.details ?? []).filter { $0.scoringPlay == true && $0.shootout != true }.map {
                    .init(teamID: $0.team?.id, player: $0.athletesInvolved?.first?.displayName,
                          clock: $0.clock?.displayValue, seconds: $0.clock?.value, kind: $0.type?.text)
                }
            )
        }
    }

    private func get(_ resource: String, in league: League, query: [URLQueryItem] = [],
                     timeout: TimeInterval = 12) async throws -> Data {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "site.api.espn.com"
        components.path = "/apis/site/v2/sports/\(league.sport.id)/\(league.id)/\(resource)"
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw FeedError.unavailable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FeedError.unavailable }
        return data
    }

    private static func parseDate(_ value: String) -> Date? {
        // ESPN date fields can omit seconds.
        try? Date.ISO8601FormatStyle().parse(value.count == 17 ? String(value.dropLast()) + ":00Z" : value)
    }
}

private struct TeamDirectory: Decodable {
    struct SportDirectory: Decodable { let leagues: [LeagueDirectory] }
    struct LeagueDirectory: Decodable { let teams: [Entry] }
    struct Entry: Decodable { let team: SportsTeam }
    let sports: [SportDirectory]
}

private struct Scoreboard: Decodable {
    struct CompetitionInfo: Decodable {
        let slug: String?
        let name: String?
    }

    struct CalendarInfo: Decodable {
        let calendar: [String]?

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            calendar = try? values.decode([String].self, forKey: .calendar)
        }

        enum CodingKeys: CodingKey { case calendar }
    }

    struct Event: Decodable {
        let id: String
        let date: String
        let competitions: [Competition]
        let status: Status?
        let league: CompetitionInfo?
    }

    struct Status: Decodable {
        struct Kind: Decodable {
            let state: String
            let name: String?
            let shortDetail: String?
        }

        let displayClock: String?
        let type: Kind
    }

    struct Competition: Decodable {
        let status: Status?
        let competitors: [Competitor]
        let details: [Detail]?
    }

    struct Competitor: Decodable {
        struct StructuredScore: Decodable { let value: Int }
        let homeAway: String
        let team: SportsTeam
        let score: Int?

        enum CodingKeys: CodingKey { case homeAway, team, score }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            homeAway = try values.decode(String.self, forKey: .homeAway)
            team = try values.decode(SportsTeam.self, forKey: .team)
            score = (try? values.decode(Int.self, forKey: .score)) ??
                (try? values.decode(String.self, forKey: .score)).flatMap(Int.init) ??
                (try? values.decode(StructuredScore.self, forKey: .score))?.value
        }
    }

    struct Detail: Decodable {
        struct Kind: Decodable { let text: String? }
        struct Team: Decodable { let id: String }
        struct Athlete: Decodable { let displayName: String? }
        struct Clock: Decodable {
            let value: Double?
            let displayValue: String?
        }
        let team: Team?
        let type: Kind?
        let clock: Clock?
        let scoringPlay: Bool?
        let shootout: Bool?
        let athletesInvolved: [Athlete]?
    }

    let events: [Event]
    let leagues: [CalendarInfo]?
}
