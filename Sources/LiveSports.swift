import Combine
import SwiftUI

@MainActor
final class LiveSports: ObservableObject {
    @Published private(set) var preferences: SportsPreferences
    @Published private(set) var liveGames: [SportsGame] = []
    @Published private(set) var upcomingIndividualGames: [SportsGame] = []
    /// Score changes from the past minute, by game.
    @Published private(set) var recentMoments: [SportsGame.ID: RecentMoment] = [:]
    @Published private(set) var latestPlays: [SportsGame.ID: ScoringPlay] = [:]
    @Published private(set) var scoringHistory: [SportsGame.ID: [TimedScoringPlay]] = [:]
    @Published private(set) var isRefreshing = false
    @Published private(set) var unavailableLeagues: Set<String> = []

    let feed = ESPNFeed()
    /// Shown in the island when nothing is live.
    @Published private(set) var nextGame: SportsGame?
    private(set) lazy var upcoming = UpcomingGames(sports: self, defaults: defaults)
    /// Each period's close finish is announced once, even if the margin moves in and out of range.
    private var closeFinishes: Set<String> = []
    /// Sends each score change that should alert.
    let alerts = PassthroughSubject<ScoreMoment, Never>()

    struct RecentMoment: Equatable {
        var moment: ScoreMoment
        let at: Date
    }

    var scheduleLeagues: [League] {
        let favorites = preferences.teams.compactMap(\.league) +
            preferences.individualGames.values.map(\.league)
        let explicit = League.catalog.filter {
            preferences.leagues.contains($0.id) || preferences.sports.contains($0.sport)
        }
        let known = favorites + explicit + clubCompetitions.values.flatMap { $0 }
        let ids = Set(known.map(\.id))
        if ids.isEmpty {
            let defaults = ["nba", "nfl", "nhl", "eng.1", "uefa.champions"]
            return League.catalog.filter { defaults.contains($0.id) }
        }
        let catalog = League.catalog.filter { ids.contains($0.id) }
        let catalogIDs = Set(catalog.map(\.id))
        let extra = Dictionary(known.filter { !catalogIDs.contains($0.id) }.map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        return catalog + extra.values.sorted { $0.id < $1.id }
    }

    private struct Snapshot {
        let games: [SportsGame]
        let fetchedAt: Date
    }

    private struct FeedResult: Sendable {
        let league: League
        let games: [SportsGame]?
    }

    private let defaults: UserDefaults
    private let preferencesKey = "sports.preferences.v1"
    private let starsKey = "sports.starred"
    private let unstarredKey = "sports.unstarred"
    private let passedOverKey = "sports.passedOver"
    private var snapshots: [String: Snapshot] = [:]
    private var nextFetch: [String: Date] = [:]
    private var polling: Task<Void, Never>?
    private var discovery: Task<Void, Never>?
    private var clubCompetitions: [FollowedTeam.ID: Set<League>] = [:]
    private var playRequests: [SportsGame.ID: Task<Void, Never>] = [:]
    private var requestedScores: [SportsGame.ID: String] = [:]
    private var nextPlayRetry: [SportsGame.ID: Date] = [:]
    private var replay: Task<Void, Never>?
    @Published private(set) var replayGame: SportsGame?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        preferences = defaults.data(forKey: preferencesKey)
            .flatMap { try? JSONDecoder().decode(SportsPreferences.self, from: $0) } ?? .init()
        starred = defaults.stringArray(forKey: starsKey) ?? []
        unstarred = defaults.stringArray(forKey: unstarredKey) ?? []
        passedOver = defaults.stringArray(forKey: passedOverKey) ?? []
        updateLiveGames(at: .now)
        upcoming.$next.assign(to: &$nextGame)
        upcoming.$closed.assign(to: &$closedNext)
    }

    /// The scoreboard's version of a game from a schedule, if it has one.
    func latest(_ game: SportsGame) -> SportsGame {
        snapshots[game.league.id]?.games.first { $0.id == game.id } ?? game
    }

    /// Games chosen for the compact island, first choice first. Kept on this Mac until they end.
    @Published private(set) var starred: [SportsGame.ID]
    /// Games whose star was removed. They stay off the compact island until they're starred again.
    @Published private(set) var unstarred: [SportsGame.ID]
    /// Games that were waiting when a star was removed. They don't take its place, unless another game ends.
    @Published private(set) var passedOver: [SportsGame.ID]
    static let starLimit = 2

    /// The live games with a star: the chosen ones, then the first of the rest while there's room.
    private var starredGames: [SportsGame] {
        let chosen = starred.compactMap { id in liveGames.first { $0.id == id } }
        let others = liveGames.filter { !starred.contains($0.id) && !unstarred.contains($0.id) && !passedOver.contains($0.id) }
        let slots = max(0, Self.starLimit - chosen.count)
        let ranked = others.count > slots ? others.sorted { $0.progress > $1.progress } : others
        return chosen + ranked.prefix(slots)
    }

    /// Live games in the order the compact island should show them.
    var barGames: [SportsGame] { (replayGame.map { [$0] } ?? []) + starredGames }

    func isStarred(_ game: SportsGame) -> Bool { starredGames.contains { $0.id == game.id } }

    /// A star past the limit replaces the oldest one.
    func toggleStar(_ game: SportsGame) {
        let stars = starredGames.map(\.id)
        if stars.contains(game.id) {
            setStars(stars.filter { $0 != game.id }, unstarred: unstarred + [game.id],
                     passedOver: liveGames.map(\.id).filter { !stars.contains($0) })
        } else {
            setStars(Array((stars + [game.id]).suffix(Self.starLimit)), unstarred: unstarred.filter { $0 != game.id },
                     passedOver: passedOver.filter { $0 != game.id })
        }
    }

    private func setStars(_ stars: [SportsGame.ID], unstarred removed: [SportsGame.ID], passedOver waiting: [SportsGame.ID]) {
        // Ending clears these, but a game can also drop out of the feed unfinished.
        let removed = Array(removed.suffix(30))
        if stars != starred { starred = stars; defaults.set(stars, forKey: starsKey) }
        if removed != unstarred { unstarred = removed; defaults.set(removed, forKey: unstarredKey) }
        if waiting != passedOver { passedOver = waiting; defaults.set(waiting, forKey: passedOverKey) }
    }

    var expandedGames: [SportsGame] {
        var games = liveGames
        if let replayGame { games.insert(replayGame, at: 0) }
        // Keep a game that ended on a score in view for its last moment.
        let ended = recentMoments.values.sorted { $0.at < $1.at }.map(\.moment.game)
        for game in ended where !games.contains(where: { $0.id == game.id }) { games.insert(game, at: 0) }
        return games
    }

    func play(for game: SportsGame) -> ScoringPlay? {
        latestPlays[game.id] ?? recentMoments[game.id].map {
            ScoringPlay(player: $0.moment.title, description: $0.moment.detail)
        }
    }

    func recentPlays(for game: SportsGame) -> [TimedScoringPlay] {
        if let history = scoringHistory[game.id] { return history }
        return Array(game.scoringPlays.reversed().compactMap { play -> TimedScoringPlay? in
            guard let team = game.team(withID: play.teamID) else { return nil }
            return TimedScoringPlay(player: play.player ?? team.displayName, action: play.kind ?? "Goal",
                                    team: team.abbreviation, time: play.clock ?? "")
        }.prefix(ScoringDetails.historyLimit))
    }

    func toggle(_ sport: Sport) {
        var updated = preferences
        if updated.sports.remove(sport) == nil { updated.sports.insert(sport) }
        save(updated)
    }

    func toggle(_ league: League) {
        var updated = preferences
        if updated.leagues.remove(league.id) == nil { updated.leagues.insert(league.id) }
        save(updated)
    }

    func toggle(_ game: SportsGame) {
        if preferences.includes(game) {
            stopFollowing(game)
        } else {
            var updated = preferences
            updated.follow(game)
            save(updated)
        }
    }

    func stopFollowing(_ game: SportsGame) {
        var updated = preferences
        updated.stopFollowing(game)
        save(updated)
    }

    private struct HiddenGame {
        let game: SportsGame
        let followedIndividually: Bool
    }

    @Published private var hidden: [HiddenGame] = []

    /// Games closed from the island that could still be on.
    var hiddenGames: [SportsGame] {
        guard enabled else { return [] }
        return hidden.map(\.game).filter { game in
            let latest = snapshots[game.league.id]?.games.first { $0.id == game.id } ?? game
            return latest.isLive && game.startsAt.timeIntervalSinceNow > -5 * 3_600 && !preferences.includes(game)
        }
    }

    /// Stops following a game from the island, where it can be brought back.
    func hide(_ game: SportsGame) {
        recentMoments[game.id] = nil
        guard !game.isReplay else {
            replay?.cancel()
            replayGame = nil
            return
        }
        hidden.removeAll { $0.game.id == game.id }
        hidden.append(HiddenGame(game: game, followedIndividually: preferences.isFollowingIndividually(game)))
        stopFollowing(game)
    }

    func showHidden(_ game: SportsGame) {
        guard let item = hidden.first(where: { $0.game.id == game.id }) else { return }
        var updated = preferences
        if item.followedIndividually { updated.follow(item.game) } else { updated.stopSkipping(item.game) }
        hidden.removeAll { $0.game.id == game.id }
        save(updated)
    }

    func toggle(_ team: SportsTeam, in league: League) {
        toggle(FollowedTeam(team, in: league))
    }

    func toggle(_ team: FollowedTeam) {
        if preferences.teams.contains(where: { $0.id == team.id }) {
            unfollowTeam(team.id)
        } else {
            var updated = preferences
            updated.teams.append(team)
            save(updated)
        }
    }

    func unfollowTeam(_ id: FollowedTeam.ID) {
        var updated = preferences
        updated.teams.removeAll { $0.id == id }
        save(updated)
    }

    func setAlerts(_ alerts: ScoreAlerts) {
        var updated = preferences
        updated.alerts = alerts
        if alerts == .off { recentMoments = [:] }
        save(updated)
    }

    func setPregameAlerts(_ on: Bool) {
        var updated = preferences
        updated.pregameAlerts = on
        save(updated)
    }

    func dismissNextGame(_ game: SportsGame) {
        upcoming.dismissNext(game)
    }

    /// The next-game card, closed today. Shown under "Show hidden" so it can come back early.
    @Published private(set) var closedNext: SportsGame?

    func reopenClosedNext() {
        upcoming.reopenClosed()
    }

    @Published private(set) var enabled = true

    func setEnabled(_ on: Bool) {
        enabled = on
        if on {
            refreshNow()
            return
        }
        polling?.cancel()
        discovery?.cancel()
        replay?.cancel()
        upcoming.stop()
        for request in playRequests.values { request.cancel() }
        playRequests.removeAll()
        requestedScores.removeAll()
        recentMoments.removeAll()
        liveGames = []
        replayGame = nil
        isRefreshing = false
    }

    func refreshNow() {
        guard enabled else { return }
        upcoming.refresh()
        discoverClubCompetitions()
        startPolling()
    }

    private var trackedLeagues: [League] {
        let leagues = preferences.trackedLeagues
        let known = Set(leagues.map(\.id))
        let extra = clubCompetitions.values.flatMap { $0 }.filter { !known.contains($0.id) }
        let unique = Dictionary(extra.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return leagues + unique.values.sorted { $0.id < $1.id }
    }

    private func discoverClubCompetitions() {
        discovery?.cancel()
        let clubs = preferences.teams.filter { $0.league?.sport == .soccer }
        let ids = Set(clubs.map(\.id))
        clubCompetitions = clubCompetitions.filter { ids.contains($0.key) }
        guard !clubs.isEmpty else { return }

        let feed = self.feed
        discovery = Task { [weak self] in
            while !Task.isCancelled {
                let competitions = await withTaskGroup(of: (String, Set<League>).self) { group in
                    for club in clubs {
                        group.addTask { (club.id, await feed.soccerCompetitions(for: club)) }
                    }
                    var found: [String: Set<League>] = [:]
                    for await (id, leagues) in group where !leagues.isEmpty { found[id] = leagues }
                    return found
                }
                guard !Task.isCancelled, let self else { return }
                let before = self.trackedLeagues
                self.clubCompetitions.merge(competitions) { earlier, latest in earlier.union(latest) }
                if before != self.trackedLeagues { self.startPolling() }
                try? await Task.sleep(for: .seconds(1_800))
            }
        }
    }

    private func startPolling() {
        guard enabled else { return }
        polling?.cancel()
        let leagues = trackedLeagues
        let ids = Set(leagues.map(\.id))
        snapshots = snapshots.filter { ids.contains($0.key) }
        unavailableLeagues.formIntersection(ids)
        updateLiveGames(at: .now)
        guard !leagues.isEmpty else {
            isRefreshing = false
            return
        }
        nextFetch.removeAll()

        polling = Task { [weak self] in
            while !Task.isCancelled, let self {
                let now = Date()
                let due = leagues.filter { (self.nextFetch[$0.id] ?? .distantPast) <= now }
                if !due.isEmpty {
                    await self.refresh(due)
                }
                guard !Task.isCancelled else { return }
                let next = self.nextFetch.values.min() ?? now
                try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow)))
            }
        }
    }

    func replayGoal() {
        guard enabled else { return }
        replay?.cancel()
        recentMoments = recentMoments.filter { !$0.value.moment.game.isReplay }
        let previous = Self.sampleGame(scored: false)
        replayGame = previous
        replay = Task {
            do {
                try await Task.sleep(for: .seconds(3))
                let scored = Self.sampleGame(scored: true)
                replayGame = scored
                if let moment = ScoreMoment(from: previous, to: scored, alerts: .everyScore) {
                    record(.init(replay: moment))
                    alerts.send(.init(replay: moment))
                }
                try await Task.sleep(for: .seconds(8))
                replayGame = nil
                recentMoments[scored.id] = nil
            } catch {}
        }
    }

    private func save(_ updated: SportsPreferences) {
        guard updated != preferences else { return }
        let previous = preferences
        preferences = updated
        if let data = try? JSONEncoder().encode(updated) { defaults.set(data, forKey: preferencesKey) }
        let kept = recentMoments.filter { $0.value.moment.game.isReplay || updated.includes($0.value.moment.game) }
        if kept != recentMoments { recentMoments = kept }
        if previous.sports != updated.sports || previous.leagues != updated.leagues || previous.teams != updated.teams {
            refreshNow()
        } else if previous.trackedLeagues != updated.trackedLeagues {
            startPolling()
        } else {
            updateLiveGames(at: .now)
        }
        upcoming.update(at: .now)
    }

    private func refresh(_ leagues: [League]) async {
        isRefreshing = true
        let feed = self.feed
        let results = await withTaskGroup(of: FeedResult.self, returning: [FeedResult].self) { group in
            for league in leagues {
                group.addTask { FeedResult(league: league, games: try? await feed.games(in: league)) }
            }
            var responses: [FeedResult] = []
            for await response in group { responses.append(response) }
            return responses
        }
        guard !Task.isCancelled else { return }

        let now = Date()
        var moments: [ScoreMoment] = []
        for result in results {
            let id = result.league.id
            guard let games = result.games else {
                unavailableLeagues.insert(id)
                nextFetch[id] = now.addingTimeInterval(30)
                continue
            }
            let snapshot = snapshots[id]
            let fresh = snapshot.map { now.timeIntervalSince($0.fetchedAt) <= 45 } ?? false
            let previousGames = Dictionary((snapshot?.games ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for game in games where preferences.includes(game) {
                let old = previousGames[game.id]
                let change = old.flatMap {
                    ScoreMoment(from: $0, to: game, alerts: preferences.alerts == .everyScore ? .everyScore : .keyMoments)
                }
                let alert = old.flatMap { fresh ? ScoreMoment(from: $0, to: game, alerts: preferences.alerts) : nil }
                if let alert, alert.kind != .closeFinish || closeFinishes.insert("\(game.id):\(game.period ?? 0)").inserted {
                    moments.append(alert)
                }
                if let change, change.kind == .play {
                    latestPlays[game.id] = ScoringPlay(player: change.title, description: change.detail)
                }
                if game.isLive || old?.isLive == true {
                    requestPlay(for: game, previous: old)
                }
            }
            unavailableLeagues.remove(id)
            snapshots[id] = Snapshot(games: games, fetchedAt: now)
            let live = games.contains { $0.isLive && preferences.includes($0) }
            nextFetch[id] = now.addingTimeInterval(live ? 15 : 60)
        }

        updateLiveGames(at: now)
        isRefreshing = false
        moments.forEach(record)
        // Scores go before breaks and finals. More than two at once would be a parade.
        let ordered = moments.sorted {
            ($0.kind == .play) != ($1.kind == .play) ? $0.kind == .play : precedes($0.game, $1.game)
        }
        ordered.prefix(2).forEach(alerts.send)
    }

    private func updateLiveGames(at now: Date) {
        guard enabled else { return }
        let games = snapshots.values.filter { now.timeIntervalSince($0.fetchedAt) < 120 }
            .flatMap(\.games).filter { $0.isLive && preferences.includes($0) }.sorted(by: precedes)
        let wasLive = Set(liveGames.map(\.id))
        if liveGames != games { liveGames = games }
        let ended = Set(snapshots.values.flatMap(\.games).filter { $0.state == "post" }.map(\.id))
        setStars(starred.filter { !ended.contains($0) }, unstarred: unstarred.filter { !ended.contains($0) },
                 passedOver: wasLive.isDisjoint(with: ended) ? passedOver.filter { !ended.contains($0) } : [])
        let known = Dictionary(snapshots.values.flatMap(\.games).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        let upcoming = preferences.individualGames.compactMap { id, followed -> SportsGame? in
            let game = known[id] ?? followed.fixture
            return game.state == "pre" && game.startsAt.timeIntervalSince(now) > -6 * 3_600 ? game : nil
        }.sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
        if upcomingIndividualGames != upcoming { upcomingIndividualGames = upcoming }
        // Retain a just-finished game's description while it remains in the feed.
        let retained = Set(snapshots.values.flatMap(\.games).filter(preferences.includes).map(\.id))
        let expired = requestedScores.keys.filter { !retained.contains($0) && recentMoments[$0] == nil }
        for id in expired {
            playRequests.removeValue(forKey: id)?.cancel()
            requestedScores.removeValue(forKey: id)
            nextPlayRetry.removeValue(forKey: id)
            latestPlays.removeValue(forKey: id)
            scoringHistory.removeValue(forKey: id)
        }
    }

    private func precedes(_ lhs: SportsGame, _ rhs: SportsGame) -> Bool {
        let leftGame = preferences.isFollowingIndividually(lhs)
        let rightGame = preferences.isFollowingIndividually(rhs)
        if leftGame != rightGame { return leftGame }
        let leftTeam = preferences.followsTeam(in: lhs)
        let rightTeam = preferences.followsTeam(in: rhs)
        if leftTeam != rightTeam { return leftTeam }
        if lhs.startsAt != rhs.startsAt { return lhs.startsAt < rhs.startsAt }
        return lhs.id < rhs.id
    }

    private func record(_ moment: ScoreMoment) {
        let id = moment.game.id
        let recent = RecentMoment(moment: moment, at: .now)
        recentMoments[id] = recent
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            if self?.recentMoments[id]?.at == recent.at { self?.recentMoments[id] = nil }
        }
    }

    private func requestPlay(for game: SportsGame, previous: SportsGame?) {
        let id = game.id
        guard (game.home.score ?? 0) + (game.away.score ?? 0) > 0 else {
            if requestedScores.removeValue(forKey: id) != nil {
                playRequests.removeValue(forKey: id)?.cancel()
                nextPlayRetry.removeValue(forKey: id)
                latestPlays.removeValue(forKey: id)
                scoringHistory.removeValue(forKey: id)
            }
            return
        }
        guard requestedScores[id] != game.score || (nextPlayRetry[id].map { $0 <= Date() } == true) else { return }
        playRequests[id]?.cancel()
        nextPlayRetry.removeValue(forKey: id)
        requestedScores[id] = game.score
        let feed = self.feed
        playRequests[id] = Task { [weak self] in
            for retry in 0..<3 {
                if retry > 0 { try? await Task.sleep(for: .seconds(retry)) }
                guard !Task.isCancelled else { return }
                let details = try? await feed.scoringDetails(for: game, previous: previous)
                guard !Task.isCancelled, let self, self.requestedScores[id] == game.score else { return }
                if let details, !details.recent.isEmpty, self.scoringHistory[id] != details.recent {
                    self.scoringHistory[id] = details.recent
                }
                guard let play = details?.matching else { continue }
                self.latestPlays[id] = play
                if let moment = self.recentMoments[id]?.moment, moment.kind == .play, moment.game.score == game.score {
                    self.recentMoments[id]?.moment = ScoreMoment(game: game, play: play)
                }
                self.playRequests.removeValue(forKey: id)
                return
            }
            if !Task.isCancelled {
                self?.nextPlayRetry[id] = Date().addingTimeInterval(45)
                self?.playRequests.removeValue(forKey: id)
            }
        }
    }

    private static func sampleGame(scored: Bool) -> SportsGame {
        SportsGame(
            eventID: "replay", league: League.catalog[0], startsAt: .now,
            state: "in", clock: scored ? "78′" : "77′",
            home: .init(team: .init(id: "359", displayName: "Arsenal", abbreviation: "ARS",
                                    logo: URL(string: "https://a.espncdn.com/i/teamlogos/soccer/500/359.png")),
                        score: scored ? 2 : 1),
            away: .init(team: .init(id: "363", displayName: "Chelsea", abbreviation: "CHE",
                                    logo: URL(string: "https://a.espncdn.com/i/teamlogos/soccer/500/363.png")),
                        score: 1),
            scoringPlays: [
                .init(teamID: "359", player: "Leandro Trossard", clock: "35′", seconds: 2_100, kind: "Close-range finish"),
                .init(teamID: "363", player: "Cole Palmer", clock: "61′", seconds: 3_660, kind: "Penalty")
            ] + (scored ? [.init(teamID: "359", player: "Bukayo Saka", clock: "78′", seconds: 4_680,
                                 kind: "Left-footed shot")] : [])
        )
    }
}
