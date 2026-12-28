import Combine
import Foundation

/// A game you follow is about to start, or its lineups are out.
struct PregameNotice: Equatable, Sendable {
    enum Kind: String, Sendable { case starting, lineups }

    let game: SportsGame
    let kind: Kind
    var channels: [String] = []
    var venue: String?

    func title(at now: Date) -> String {
        kind == .lineups ? "Lineups are out" : "Starts \(countdown(at: now))"
    }

    func detail(at now: Date) -> String {
        if kind == .lineups { return "Kickoff \(countdown(at: now))" }
        return channels.isEmpty ? venue ?? "" : "On \(channels.prefix(2).formatted(.list(type: .and)))"
    }

    private func countdown(at now: Date) -> String {
        let minutes = Int(ceil(game.startsAt.timeIntervalSince(now) / 60))
        return minutes <= 0 ? "now" : "in \(minutes) \(minutes == 1 ? "minute" : "minutes")"
    }
}

extension SportsGame {
    /// "in 25 min", "7:30 PM", "Tomorrow, 7:30 PM", "Sat, 7:30 PM"
    func startLabel(at now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: startsAt)).day ?? 0
        let day = days == 1 ? "Tomorrow" : startsAt.formatted(.dateTime.weekday(.abbreviated))
        if timeUnknown { return days <= 0 ? "Today" : day }
        let seconds = startsAt.timeIntervalSince(now)
        if seconds <= 0 { return "Starting" }
        if seconds < 3_600 { return "in \(Int(ceil(seconds / 60))) min" }
        let time = startsAt.formatted(date: .omitted, time: .shortened)
        return days <= 0 ? time : "\(day), \(time)"
    }
}

/// Knows what's coming up for everything you follow, and says when a game is close.
@MainActor
final class UpcomingGames {
    /// The next game worth showing. A team or game you follow comes before the rest of a league.
    @Published private(set) var next: SportsGame?
    let alerts = PassthroughSubject<PregameNotice, Never>()

    private static let startNotice: TimeInterval = 10 * 60
    private static let lineupWindow: TimeInterval = 75 * 60
    private static let lineupInterval: TimeInterval = 120
    private static let announcedKey = "sports.announced"

    private unowned let sports: LiveSports
    private let defaults: UserDefaults
    private var schedules: [String: [SportsGame]] = [:]
    private var loading: Task<Void, Never>?
    private var ticking: Task<Void, Never>?
    private var lineupChecks: [SportsGame.ID: Date] = [:]
    /// Saved, so reopening the app doesn't repeat an alert.
    private var announced: [String]
    /// The card that was closed today, and the game it showed. A closed card comes back the next morning.
    @Published private(set) var closed: SportsGame?
    private static let closedKey = "sports.closedNext"
    private var closedAt: [SportsGame.ID: Date]

    init(sports: LiveSports, defaults: UserDefaults) {
        self.sports = sports
        self.defaults = defaults
        announced = defaults.stringArray(forKey: Self.announcedKey) ?? []
        closedAt = (defaults.dictionary(forKey: Self.closedKey) as? [String: Date] ?? [:])
            .filter { Calendar.current.isDateInToday($0.value) }
    }

    /// Closes the card for today. Its alerts still come.
    func dismissNext(_ game: SportsGame) {
        closedAt[game.id] = .now
        save()
        update(at: .now)
    }

    /// Brings a closed card back now.
    func reopenClosed() {
        guard let closed else { return }
        closedAt[closed.id] = nil
        save()
        update(at: .now)
    }

    private func save() {
        defaults.set(closedAt, forKey: Self.closedKey)
    }

    func stop() {
        loading?.cancel()
        ticking?.cancel()
        ticking = nil
        next = nil
        closed = nil
    }

    /// Reloads schedules now and every half hour.
    func refresh() {
        loading?.cancel()
        loading = Task { [weak self] in
            while !Task.isCancelled {
                await self?.load()
                try? await Task.sleep(for: .seconds(1_800))
            }
        }
        if ticking == nil {
            ticking = Task { [weak self] in
                while !Task.isCancelled {
                    self?.update(at: .now)
                    try? await Task.sleep(for: .seconds(20))
                }
            }
        }
    }

    private func load() async {
        let preferences = sports.preferences, feed = sports.feed
        let teams = preferences.teams
        let leagues = League.catalog.filter { preferences.leagues.contains($0.id) || preferences.sports.contains($0.sport) }
        let sources = Set(teams.map(\.id) + leagues.map(\.id))
        schedules = schedules.filter { sources.contains($0.key) }
        await withTaskGroup(of: (String, [SportsGame]?).self) { group in
            for team in teams { group.addTask { (team.id, try? await feed.fixtures(for: team)) } }
            for league in leagues { group.addTask { (league.id, try? await feed.fixtures(in: league)) } }
            // Keep the last schedule if one fails to load.
            for await (source, games) in group where !Task.isCancelled {
                if let games { schedules[source] = games }
            }
        }
        if !Task.isCancelled { update(at: .now) }
    }

    func update(at now: Date) {
        guard sports.enabled else { return }
        let games = upcoming(at: now)
        let chosen = games.filter { isChosen($0) }
        let soon = chosen.first { $0.startsAt.timeIntervalSince(now) < 2 * 86_400 }
        let candidate = soon ?? games.first { $0.startsAt.timeIntervalSince(now) < 7 * 86_400 }
        // A closed card stays closed rather than handing its place to the next game.
        let isClosed = candidate.map { closedAt[$0.id].map(Calendar.current.isDateInToday) == true } ?? false
        let next = isClosed ? nil : candidate
        if self.next != next { self.next = next }
        let closedGame = isClosed ? candidate : nil
        if closed != closedGame { closed = closedGame }
        guard sports.preferences.pregameAlerts else { return }
        for game in chosen where !game.timeUnknown {
            let wait = game.startsAt.timeIntervalSince(now)
            if wait <= 0 { continue }
            if wait <= Self.startNotice {
                if announce(.starting, game) { Task { await sendStart(game) } }
            } else if wait <= Self.lineupWindow, game.league.sport == .soccer,
                      !announced.contains(Self.key(.lineups, game)),
                      now.timeIntervalSince(lineupChecks[game.id] ?? .distantPast) >= Self.lineupInterval {
                lineupChecks[game.id] = now
                Task { await checkLineups(game) }
            }
        }
    }

    private func upcoming(at now: Date) -> [SportsGame] {
        let known = schedules.values.flatMap { $0 } + sports.preferences.individualGames.values.map(\.fixture)
        var seen: Set<SportsGame.ID> = []
        return known.filter { seen.insert($0.id).inserted }.map(sports.latest)
            // A late start stays for a few minutes until it's live.
            .filter { $0.state == "pre" && $0.startsAt.timeIntervalSince(now) > -600 && sports.preferences.includes($0) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }

    /// Alerts are only for teams and games you picked, not everything in a league.
    private func isChosen(_ game: SportsGame) -> Bool {
        sports.preferences.isFollowingIndividually(game) || sports.preferences.followsTeam(in: game)
    }

    private func sendStart(_ game: SportsGame) async {
        let details = try? await sports.feed.details(for: game)
        // Postponed, or already under way.
        if let details, details.game.state != "pre" { return }
        guard sports.preferences.includes(game) else { return }
        alerts.send(PregameNotice(game: game, kind: .starting, channels: details?.channels ?? [], venue: details?.venue))
    }

    private func checkLineups(_ game: SportsGame) async {
        guard let details = try? await sports.feed.details(for: game), details.game.state == "pre",
              details.home.lineup != nil, details.away.lineup != nil,
              sports.preferences.includes(game), announce(.lineups, game) else { return }
        alerts.send(PregameNotice(game: game, kind: .lineups))
    }

    private static func key(_ kind: PregameNotice.Kind, _ game: SportsGame) -> String { "\(kind.rawValue):\(game.id)" }

    /// False if it was already announced.
    private func announce(_ kind: PregameNotice.Kind, _ game: SportsGame) -> Bool {
        let key = Self.key(kind, game)
        guard !announced.contains(key) else { return false }
        announced = Array((announced + [key]).suffix(60))
        defaults.set(announced, forKey: Self.announcedKey)
        return true
    }
}
