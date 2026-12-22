import SwiftUI

struct FixtureList: View {
    @ObservedObject var sports: LiveSports
    let load: () async throws -> [SportsGame]
    @State private var games: [SportsGame] = []
    @State private var loading = true
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        Group {
            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading games…").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed {
                VStack(spacing: 8) {
                    Text("Couldn’t load games from ESPN.").foregroundStyle(.secondary)
                    Button("Try Again") { retry += 1 }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if games.isEmpty {
                Text("No live or upcoming games in the feed.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(games) { game in
                            GameFollowRow(sports: sports, game: game)
                        }
                    }
                }
                .defaultScrollAnchor(.top)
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
                    return $0.startsAt < $1.startsAt
                }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
    }

}

struct GameFollowRow: View {
    @ObservedObject var sports: LiveSports
    let game: SportsGame

    var body: some View {
        let match = sports.liveGames.first { $0.id == game.id } ?? game
        let following = sports.preferences.includes(match)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 3) {
                    TeamMark(team: match.home.team, size: 22)
                    TeamMark(team: match.away.team, size: 22)
                }
                .padding(6)
                .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))

                VStack(alignment: .leading, spacing: 4) {
                    Text(match.matchup)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Text(following && !sports.preferences.isFollowingIndividually(match)
                         ? "\(match.league.name) · Auto-followed" : match.league.name)
                        .font(.system(size: 10.5)).foregroundStyle(IslandStyle.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 5)
                VStack(alignment: .trailing, spacing: 4) {
                    if match.isLive || match.state == "post" {
                        if match.home.score != nil && match.away.score != nil {
                            Text(match.score)
                                .font(.system(size: 22, weight: .semibold)).monospacedDigit().tracking(-0.6)
                        }
                        Text(match.state == "post" && match.clock.isEmpty ? "Final" :
                             (match.clock.isEmpty ? "Live" : match.clock))
                            .font(IslandStyle.measure)
                            .foregroundStyle(match.isLive ? IslandStyle.signal : IslandStyle.muted)
                    } else {
                        Text(match.startsAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .font(.system(size: 11, weight: .medium))
                        Text(match.startsAt, style: .time)
                            .font(IslandStyle.measure).foregroundStyle(IslandStyle.muted)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                if match.state != "post" {
                    Button(following ? "Stop Following" : "Follow Game") { sports.toggle(match) }
                        .buttonStyle(UtilityButtonStyle())
                        .fixedSize()
                        .accessibilityLabel("\(following ? "Stop following" : "Follow game") \(match.matchup)")
                }
            }
            .padding(.vertical, 10)
            Rectangle().fill(IslandStyle.rule).frame(height: 1)
        }
    }
}
