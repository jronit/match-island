import SwiftUI

enum FollowingRoute: Hashable {
    case league(League)
    case team(id: FollowedTeam.ID)
    case game(SportsGame, page: GamePage.Page = .summary)
}

/// Team lists load once per league and are shared by browsing, search, and logos.
@MainActor
final class TeamLists: ObservableObject {
    @Published private(set) var teams: [League.ID: [SportsTeam]] = [:]
    @Published private(set) var failed: Set<League.ID> = []
    private var loading: Set<League.ID> = []

    func load(_ leagues: [League], from feed: ESPNFeed) async {
        let missing = leagues.filter { teams[$0.id] == nil && !loading.contains($0.id) }
        guard !missing.isEmpty else { return }
        loading.formUnion(missing.map(\.id))
        failed.subtract(missing.map(\.id))
        await withTaskGroup(of: (League.ID, [SportsTeam]?).self) { group in
            for league in missing {
                // Finish loads even if the page that asked for them has closed.
                group.addTask { (league.id, await Task.detached { try? await feed.teams(in: league) }.value) }
            }
            for await (id, result) in group {
                loading.remove(id)
                if let result { teams[id] = result } else { failed.insert(id) }
            }
        }
    }

    func team(for followed: FollowedTeam) -> SportsTeam {
        if let league = followed.league,
           let match = teams[league.id]?.first(where: { $0.id == followed.providerID }) { return match }
        return SportsTeam(id: followed.providerID, displayName: followed.name,
                          abbreviation: String(followed.name.prefix(3)).uppercased())
    }

    /// Clubs that play in several competitions appear once, under the first league listed.
    func matches(_ term: String) -> [FollowedTeam] {
        var seen: Set<FollowedTeam.ID> = []
        return League.catalog.flatMap { league in
            (teams[league.id] ?? []).filter {
                $0.displayName.localizedCaseInsensitiveContains(term) ||
                    $0.abbreviation.localizedCaseInsensitiveContains(term)
            }.map { FollowedTeam($0, in: league) }
        }.filter { seen.insert($0.id).inserted }
    }

    func followedTeam(_ id: FollowedTeam.ID, in preferences: SportsPreferences) -> FollowedTeam? {
        if let saved = preferences.teams.first(where: { $0.id == id }) { return saved }
        for league in League.catalog {
            if let team = teams[league.id]?.first(where: { $0.followID(in: league) == id }) {
                return FollowedTeam(team, in: league)
            }
        }
        return nil
    }
}

struct FollowingPage: View {
    @ObservedObject var sports: LiveSports
    @ObservedObject var directory: TeamLists
    @Binding var path: [FollowingRoute]
    @State private var search = ""

    private var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var followedLeagues: [League] {
        League.catalog.filter { sports.preferences.leagues.contains($0.id) }
    }
    private var followsNothing: Bool {
        sports.preferences.sports.isEmpty && sports.preferences.leagues.isEmpty &&
            sports.preferences.teams.isEmpty && sports.preferences.individualGames.isEmpty
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                searchField
                Form {
                    if term.isEmpty {
                        followed
                        browse
                    } else {
                        results
                    }
                }
                .formStyle(.grouped)
                FeedStatusBar(sports: sports)
            }
            .navigationTitle("Following")
            .navigationDestination(for: FollowingRoute.self) { route in
                switch route {
                case .league(let league):
                    LeaguePage(sports: sports, directory: directory, league: league, path: $path)
                case .team(let id):
                    if let team = directory.followedTeam(id, in: sports.preferences) {
                        TeamPage(sports: sports, team: team)
                    }
                case .game(let game, let page):
                    GamePage(sports: sports, game: game, page: page)
                }
            }
        }
        .environment(\.openGame) { path.append(.game($0)) }
        .task(id: sports.preferences.teams.map(\.id)) {
            await directory.load(sports.preferences.teams.compactMap(\.league), from: sports.feed)
        }
        .task(id: term.isEmpty) {
            if !term.isEmpty { await directory.load(League.catalog, from: sports.feed) }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search teams, leagues, and sports", text: $search)
                .textFieldStyle(.plain)
                .onExitCommand { search = "" }
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .formAligned()
        .padding(.top, 8)
    }

    @ViewBuilder private var followed: some View {
        if followsNothing {
            Section {
                Text("Follow a team, league, or sport and its live games appear on the island.")
                    .foregroundStyle(.secondary)
            }
        }
        if !sports.liveGames.isEmpty {
            Section("Live now") {
                ForEach(sports.liveGames) { GameRow(sports: sports, game: $0, showsLeague: true) }
            }
        }
        if !sports.upcomingIndividualGames.isEmpty {
            Section("Upcoming games") {
                ForEach(sports.upcomingIndividualGames) {
                    GameRow(sports: sports, game: $0, showsLeague: true, showsDate: true)
                }
            }
        }
        if !sports.preferences.teams.isEmpty {
            Section("Your teams") {
                ForEach(sports.preferences.teams) { teamRow($0) }
            }
        }
        if !followedLeagues.isEmpty {
            Section("Your leagues") {
                ForEach(followedLeagues) { leagueRow($0) }
            }
        }
    }

    private var browse: some View {
        ForEach(Sport.allCases) { sport in
            Section(sport.title) {
                sportRow(sport)
                ForEach(League.catalog.filter { $0.sport == sport }) { leagueRow($0) }
            }
        }
    }

    @ViewBuilder private var results: some View {
        let teams = directory.matches(term)
        let leagues = League.catalog.filter { $0.name.localizedCaseInsensitiveContains(term) }
        let matchingSports = Sport.allCases.filter { $0.title.localizedCaseInsensitiveContains(term) }
        let answered = League.catalog.allSatisfy { directory.teams[$0.id] != nil || directory.failed.contains($0.id) }
        if !matchingSports.isEmpty {
            Section("Sports") { ForEach(matchingSports) { sportRow($0) } }
        }
        if !leagues.isEmpty {
            Section("Leagues") { ForEach(leagues) { leagueRow($0) } }
        }
        if !teams.isEmpty {
            Section("Teams") { ForEach(teams) { teamRow($0) } }
        }
        if !answered {
            Section { LoadingLabel("Loading teams…") }
        } else if !directory.failed.isEmpty {
            Section {
                HStack {
                    Text("Some teams couldn’t be loaded from ESPN.").foregroundStyle(.secondary)
                    Spacer()
                    Button("Try Again") {
                        Task { await directory.load(League.catalog, from: sports.feed) }
                    }
                }
            }
        } else if teams.isEmpty && leagues.isEmpty && matchingSports.isEmpty {
            Section { Text("No results for “\(term)”.").foregroundStyle(.secondary) }
        }
    }

    private func sportRow(_ sport: Sport) -> some View {
        HStack(spacing: 10) {
            Image(systemName: sport.icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text("All \(sport.title.lowercased())")
            Spacer()
            FollowButton(name: "all \(sport.title.lowercased())",
                         following: sports.preferences.sports.contains(sport)) { sports.toggle(sport) }
            DisclosureSpace()
        }
    }

    private func leagueRow(_ league: League) -> some View {
        BrowseRow(name: league.name, open: { path.append(.league(league)) }) {
            Text(league.name)
        } trailing: {
            LeagueFollowButton(sports: sports, league: league)
        }
    }

    private func teamRow(_ team: FollowedTeam) -> some View {
        TeamRow(sports: sports, team: team, mark: directory.team(for: team),
                detail: team.league?.name) { path.append(.team(id: team.id)) }
    }
}

private struct LeaguePage: View {
    @ObservedObject var sports: LiveSports
    @ObservedObject var directory: TeamLists
    let league: League
    @Binding var path: [FollowingRoute]
    @State private var page: Page = .games

    private enum Page: String, CaseIterable { case games = "Games", standings = "Standings", teams = "Teams" }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Show", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                LeagueFollowButton(sports: sports, league: league)
            }
            .formAligned()
            .padding(.vertical, 8)

            switch page {
            case .games:
                FixtureList(sports: sports, groupsByDay: true) { try await sports.feed.fixtures(in: league) }
            case .standings:
                StandingsList(sports: sports, league: league) { team in
                    path.append(.team(id: team.followID(in: league)))
                }
                // Team pages look their team up here.
                .task { await directory.load([league], from: sports.feed) }
            case .teams:
                teams
            }
        }
        .navigationTitle(league.name)
    }

    @ViewBuilder private var teams: some View {
        Group {
            if let teams = directory.teams[league.id] {
                Form {
                    ForEach(teams, id: \.id) { team in
                        let followed = FollowedTeam(team, in: league)
                        TeamRow(sports: sports, team: followed, mark: team, detail: nil) {
                            path.append(.team(id: followed.id))
                        }
                    }
                }
                .formStyle(.grouped)
            } else if directory.failed.contains(league.id) {
                FeedMessage(title: "Couldn’t load teams from ESPN") {
                    Task { await directory.load([league], from: sports.feed) }
                }
            } else {
                LoadingLabel("Loading teams…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await directory.load([league], from: sports.feed) }
    }
}

private struct TeamPage: View {
    @ObservedObject var sports: LiveSports
    let team: FollowedTeam

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(team.league?.sport == .soccer ? "All competitions" : team.league?.name ?? "Schedule")
                    .foregroundStyle(.secondary)
                Spacer()
                FollowButton(name: team.name, following: sports.preferences.teams.contains { $0.id == team.id }) {
                    sports.toggle(team)
                }
            }
            .formAligned()
            .padding(.vertical, 8)
            FixtureList(sports: sports, showsLeague: team.league?.sport == .soccer) {
                try await sports.feed.fixtures(for: team)
            }
        }
        .navigationTitle(team.name)
    }
}

private struct TeamRow: View {
    @ObservedObject var sports: LiveSports
    let team: FollowedTeam
    let mark: SportsTeam
    let detail: String?
    let open: () -> Void

    var body: some View {
        BrowseRow(name: team.name, open: open) {
            HStack(spacing: 10) {
                TeamMark(team: mark, size: 20)
                Text(team.name).lineLimit(1)
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        } trailing: {
            FollowButton(name: team.name, following: sports.preferences.teams.contains { $0.id == team.id }) {
                sports.toggle(team)
            }
        }
    }
}

private struct BrowseRow<Label: View, Trailing: View>: View {
    let name: String
    let open: () -> Void
    @ViewBuilder let label: Label
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Button(action: open) {
                label
                    .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Browse \(name)")
            trailing
            Button(action: open) {
                DisclosureArrow()
                    .frame(height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityHidden(true)
        }
    }
}

/// Marks a row that opens another page.
struct DisclosureArrow: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.tertiary)
            .frame(width: DisclosureSpace.width)
            .accessibilityHidden(true)
    }
}

/// Keeps follow buttons aligned in rows that don't open another page.
struct DisclosureSpace: View {
    static let width: CGFloat = 10
    var body: some View { Color.clear.frame(width: Self.width, height: 1) }
}

private struct LeagueFollowButton: View {
    @ObservedObject var sports: LiveSports
    let league: League

    var body: some View {
        if sports.preferences.sports.contains(league.sport) {
            Text("Included")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: FollowButton.width)
                .help("Included with all \(league.sport.title.lowercased())")
        } else {
            FollowButton(name: league.name, following: sports.preferences.leagues.contains(league.id)) {
                sports.toggle(league)
            }
        }
    }
}

/// One width in every state, so rows stay aligned. Quieter once followed.
struct FollowButton: View {
    static let width: CGFloat = 82
    let name: String
    let following: Bool
    var hint: String? = nil
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if following && !hovering {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                }
                Text(following ? (hovering ? "Unfollow" : "Following") : "Follow")
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(following && !hovering ? .secondary : .primary)
            .frame(width: Self.width, height: 22)
            .background(.primary.opacity(hovering ? 0.16 : (following ? 0 : 0.09)),
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: following)
        .accessibilityLabel("\(following ? "Unfollow" : "Follow") \(name)")
        .help(hint ?? "")
    }
}

extension View {
    /// Matches the width and margins of a grouped Form, so headers line up with the lists below.
    func formAligned() -> some View {
        frame(maxWidth: 600).padding(.horizontal, 20).frame(maxWidth: .infinity)
    }
}

struct LoadingLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(title).foregroundStyle(.secondary)
        }
    }
}

struct FeedMessage: View {
    let title: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Text(title).foregroundStyle(.secondary)
            if let retry { Button("Try Again", action: retry) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FeedStatusBar: View {
    @ObservedObject var sports: LiveSports

    private var status: String {
        let missing = sports.unavailableLeagues.count
        let live = sports.liveGames.count
        if sports.preferences.trackedLeagues.isEmpty { return "" }
        if missing > 0 { return "Scores unavailable for \(missing) \(missing == 1 ? "league" : "leagues")" }
        if live == 0 { return "No followed games live" }
        return "\(live) followed \(live == 1 ? "game" : "games") live"
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Text(status)
                Spacer()
                Link("Scores by ESPN", destination: URL(string: "https://www.espn.com/")!)
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .frame(height: 28)
        }
    }
}
