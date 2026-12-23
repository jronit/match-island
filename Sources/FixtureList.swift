import SwiftUI

struct FixtureList: View {
    @ObservedObject var sports: LiveSports
    var groupsByDay = false
    var showsLeague = false
    let load: () async throws -> [SportsGame]
    @State private var games: [SportsGame] = []
    @State private var loading = true
    @State private var failed = false
    @State private var retry = 0

    private var days: [(day: Date, games: [SportsGame])] {
        Dictionary(grouping: games) { Calendar.current.startOfDay(for: $0.startsAt) }
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value) }
    }

    var body: some View {
        Group {
            if loading {
                LoadingLabel("Loading games…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed {
                FeedMessage(title: "Couldn’t load games from ESPN") { retry += 1 }
            } else if games.isEmpty {
                FeedMessage(title: "No live or upcoming games")
            } else {
                Form {
                    if groupsByDay {
                        ForEach(days, id: \.day) { group in
                            Section(group.day.formatted(.dateTime.weekday(.wide).month(.wide).day())) {
                                ForEach(group.games) { GameRow(sports: sports, game: $0) }
                            }
                        }
                    } else {
                        ForEach(games) {
                            GameRow(sports: sports, game: $0, showsLeague: showsLeague, showsDate: true)
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        .task(id: retry) {
            loading = true
            failed = false
            do {
                let results = try await load()
                guard !Task.isCancelled else { return }
                games = results.sorted {
                    if $0.isLive != $1.isLive { return $0.isLive }
                    return ($0.startsAt, $0.id) < ($1.startsAt, $1.id)
                }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
    }
}

private struct OpenGameKey: EnvironmentKey {
    static let defaultValue: @MainActor (SportsGame) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Opens a game's page on the stack that a row is in.
    var openGame: @MainActor (SportsGame) -> Void {
        get { self[OpenGameKey.self] }
        set { self[OpenGameKey.self] = newValue }
    }
}

struct GameRow: View {
    @Environment(\.openGame) private var openGame
    @ObservedObject var sports: LiveSports
    let game: SportsGame
    var showsLeague = false
    var showsDate = false

    var body: some View {
        let match = sports.liveGames.first { $0.id == game.id } ?? game
        HStack(spacing: 14) {
            Button { openGame(match) } label: {
                summary(match).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the box score and more")
            follow(match).frame(width: FollowButton.width)
            Button { openGame(match) } label: { DisclosureArrow().frame(height: 22).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
    }

    private func summary(_ match: SportsGame) -> some View {
        HStack(spacing: 14) {
            VStack(spacing: 5) {
                side(match.home, against: match.away, in: match)
                side(match.away, against: match.home, in: match)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(match.state == "pre" ? match.matchup : "\(match.matchup), \(match.score)")
            if showsLeague {
                Text(match.league.name)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: 110, alignment: .trailing)
            }
            status(match).frame(width: 74, alignment: .trailing)
        }
    }

    private func side(_ side: GameSide, against other: GameSide, in match: SportsGame) -> some View {
        let lost = match.state == "post" && (side.score ?? 0) < (other.score ?? 0)
        return HStack(spacing: 9) {
            TeamMark(team: side.team, size: 18)
            Text(side.team.displayName).lineLimit(1)
            Spacer(minLength: 8)
            if match.state != "pre", let score = side.score {
                Text(score, format: .number)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
        .foregroundStyle(lost ? .secondary : .primary)
    }

    @ViewBuilder private func status(_ match: SportsGame) -> some View {
        if match.isLive {
            Text(match.clock.isEmpty ? "Live" : match.clock)
                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                .foregroundStyle(.red)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        } else if match.state == "post" {
            Text(match.clock.isEmpty ? "Final" : match.clock)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
        } else {
            VStack(alignment: .trailing, spacing: 5) {
                if showsDate {
                    Text(match.startsAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        .foregroundStyle(.secondary)
                }
                Text(match.startsAt, style: .time).monospacedDigit()
            }
            .font(.system(size: 12))
            .lineLimit(1)
        }
    }

    @ViewBuilder private func follow(_ match: SportsGame) -> some View {
        if match.state == "post" {
            Color.clear.frame(height: 1)
        } else {
            let following = sports.preferences.includes(match)
            let automatic = following && !sports.preferences.isFollowingIndividually(match)
            FollowButton(name: match.matchup, following: following,
                         hint: automatic ? "Included with a team, league, or sport you follow" : nil) {
                sports.toggle(match)
            }
        }
    }
}
