import ServiceManagement
import SwiftUI

struct IslandSettings: View {
    @ObservedObject var sports: LiveSports
    @ObservedObject var calendar: MeetingCalendar
    @ObservedObject var presentation: IslandPresentation
    let setVisibility: (Bool) -> Void
    let quit: () -> Void
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var league = League.catalog[0]
    @State private var browsedLeague: League?
    @State private var leaguePage: LeaguePage = .games
    @State private var teamSchedule: FollowedTeam?
    @State private var search = ""
    @State private var directory: [SportsTeam] = []
    @State private var directoryLoading = false
    @State private var directoryFailed = false
    @State private var retryCount = 0
    @State private var cachedDirectories: [League.ID: [SportsTeam]] = [:]

    private enum LeaguePage: String, CaseIterable {
        case games = "Games", teams = "Teams"
    }

    enum Section: String, CaseIterable, Identifiable {
        case general = "General", games = "Games", teams = "Teams", leagues = "Leagues", sports = "Sports", alerts = "Score Alerts"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .games: "calendar"
            case .teams: "star"
            case .leagues: "trophy"
            case .sports: "sportscourt"
            case .alerts: "bell"
            }
        }
    }

    private var selection: Section { presentation.settingsSection }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                if selection != .leagues || browsedLeague == nil {
                    pageHeader(selection.rawValue)
                }
                switch selection {
                case .general: general
                case .games: GamesBoard(sports: sports, following: followedGames)
                    .padding(.horizontal, 32)
                case .teams: teams
                case .leagues: leagues
                case .sports: sportList
                case .alerts: alerts
                }
                Spacer(minLength: 0)
                if selection != .general { footer }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 690, minHeight: 455)
        .background { SettingsGlass() }
        .foregroundStyle(IslandStyle.text)
        .tint(IslandStyle.signal)
        .preferredColorScheme(.dark)
        .onChange(of: selection) { _, _ in search = "" }
        .sheet(item: $teamSchedule) { team in
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(team.name).font(.system(size: 30, weight: .semibold)).tracking(-0.9)
                        Text(team.league?.sport == .soccer ? "All competitions" : "Team schedule")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    followButton(team.name, kind: "Team", following: sports.preferences.teams.contains {
                        $0.id == team.id
                    }) { sports.toggle(team) }
                }
                FixtureList(sports: sports) { try await sports.feed.fixtures(for: team) }
                HStack {
                    Spacer()
                    Button("Done") { teamSchedule = nil }
                        .buttonStyle(UtilityButtonStyle(prominent: true)).keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .frame(width: 590, height: 460)
            .background { SettingsGlass() }
        }
    }

    private func pageHeader(_ title: String) -> some View {
        HStack(alignment: .center) {
            Text(title).font(IslandStyle.pageTitle).tracking(-1.45)
            Spacer()
            if selection == .games && !sports.liveGames.isEmpty {
                HStack(spacing: 6) {
                    Circle().fill(IslandStyle.signal).frame(width: 5, height: 5)
                    Text("\(sports.liveGames.count) LIVE")
                        .font(IslandStyle.measure)
                        .tracking(0.65)
                }
                .foregroundStyle(IslandStyle.signal)
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 30)
        .padding(.bottom, 23)
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 0) {
                settingLine("Show Island", icon: "rectangle.topthird.inset.filled",
                            detail: "Show activities at the camera notch.") {
                    Toggle("Show island", isOn: Binding(
                        get: { presentation.isVisible }, set: setVisibility
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                Rectangle().fill(IslandStyle.rule).frame(height: 1)
                settingLine("Launch at Login", icon: "power",
                            detail: "Start quietly in the menu bar when you sign in.") {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                        set: setLaunchAtLogin
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                if loginStatus == .requiresApproval {
                    HStack {
                        Text("Allow Match Island in Login Items to finish enabling it.")
                            .foregroundStyle(IslandStyle.muted)
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                            .buttonStyle(UtilityButtonStyle())
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                if let loginError {
                    Text(loginError).foregroundStyle(IslandStyle.muted).padding(12)
                }
                Rectangle().fill(IslandStyle.rule).frame(height: 1)
                settingLine("Upcoming Meetings", icon: "calendar",
                            detail: "Show meetings \(MeetingCalendar.leadMinutes) minutes before they start.") {
                    if calendar.hasAccess {
                        Toggle("Upcoming Meetings", isOn: Binding(get: { calendar.enabled }, set: calendar.setEnabled))
                            .labelsHidden()
                            .toggleStyle(.switch)
                    } else {
                        Button(calendar.needsSystemSettings ? "Calendar Access…" : "Connect Calendar", action: calendar.connect)
                            .buttonStyle(UtilityButtonStyle())
                            .disabled(calendar.requestingAccess)
                    }
                }
            }
            .background { GlassSurface(radius: 17) }

            HStack(spacing: 8) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                .help("Reveal Match Island in Finder")
                Button("Quit Match Island", action: quit)
            }
            .buttonStyle(UtilityButtonStyle())

            if !presentation.isVisible {
                Text("Open Match Island from Spotlight or the menu bar to show it again.")
                    .font(.system(size: 11))
                    .foregroundStyle(IslandStyle.muted)
            }
        }
        .padding(.horizontal, 32)
        .onAppear { loginStatus = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
            calendar.refresh()
        }
    }

    private func settingLine<Control: View>(_ title: String, icon: String, detail: String,
                                           @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(IslandStyle.signal)
                .frame(width: 33, height: 33)
                .background { GlassSurface(radius: 9, tint: IslandStyle.signal) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(IslandStyle.muted)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginError = nil
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = service.status
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 9) {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(IslandStyle.rail)
                    .frame(width: 26, height: 26)
                    .background {
                        Circle().fill(IslandStyle.signal)
                            .overlay { Circle().strokeBorder(.white.opacity(0.74)) }
                    }
                    .accessibilityHidden(true)
                Text("Match Island")
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.45)
                    .fixedSize()
            }
            .padding(.horizontal, 9)
            .padding(.bottom, 25)

            ForEach([Section.games, .teams, .leagues, .sports]) { navigationRow($0) }
            Rectangle().fill(IslandStyle.rule).frame(height: 1)
                .padding(.horizontal, 10)
                .padding(.vertical, 11)
            ForEach([Section.general, .alerts]) { navigationRow($0) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 19)
        .frame(width: 158, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background { GlassSurface(radius: 18) }
        .padding(.leading, 15)
        .padding(.vertical, 13)
    }

    private func navigationRow(_ section: Section) -> some View {
        let selected = selection == section
        return Button {
            if selection == section && section == .leagues { browsedLeague = nil }
            presentation.settingsSection = section
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? IslandStyle.signal : IslandStyle.faint)
                    .frame(width: 18)
                Text(section.rawValue)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? IslandStyle.text : IslandStyle.muted)
            .padding(.horizontal, 9)
            .frame(height: 34)
            .contentShape(Rectangle())
            .background {
                if selected { GlassSurface(radius: 10, tint: IslandStyle.signal, luminous: true) }
            }
        }
        .buttonStyle(IslandIconButtonStyle())
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var teams: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Follow a team to see its live games across competitions.")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Picker("League", selection: $league) {
                    ForEach(Sport.allCases) { sport in
                        SectionHeaderPicker(sport: sport)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("League")
                .fixedSize()

                searchTeams
            }
            teamDirectory(in: league, showFollowing: true)
        }
        .padding(.horizontal, 32)
    }

    private var searchTeams: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(IslandStyle.faint)
            TextField("Search teams", text: $search).textFieldStyle(.plain)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .frame(height: 31)
        .background { GlassSurface(radius: 9) }
    }

    private func teamDirectory(in selected: League, showFollowing: Bool) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if showFollowing && !sports.preferences.teams.isEmpty && search.isEmpty {
                    groupLabel("Following")
                    ForEach(sports.preferences.teams) { team in
                        teamRow(team, detail: team.league?.name)
                    }
                    groupLabel(selected.name)
                        .padding(.top, 8)
                }
                if directoryLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading teams…").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 12)
                } else if directoryFailed {
                    HStack {
                        Text("Couldn’t load teams from ESPN.").foregroundStyle(.secondary)
                        Button("Try Again") { retryCount += 1 }
                    }
                    .padding(.vertical, 8)
                } else if matchingTeams.isEmpty {
                    Text("No matching teams.").foregroundStyle(.secondary).padding(.vertical, 12)
                } else {
                    ForEach(matchingTeams, id: \.id) { team in
                        teamRow(FollowedTeam(team, in: selected), detail: team.abbreviation)
                    }
                }
            }
        }
        .defaultScrollAnchor(.top)
        .task(id: "\(selected.id):\(retryCount)") { await loadTeams(in: selected) }
    }

    private var matchingTeams: [SportsTeam] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return directory }
        return directory.filter {
            $0.displayName.localizedCaseInsensitiveContains(term) || $0.abbreviation.localizedCaseInsensitiveContains(term)
        }
    }

    private var leagues: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let competition = browsedLeague {
                Button {
                    browsedLeague = nil
                } label: {
                    Label("All Leagues", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .padding(.top, 18)

                HStack {
                    Text(competition.name)
                        .font(IslandStyle.pageTitle).tracking(-1.45).lineLimit(1).minimumScaleFactor(0.72)
                    Spacer()
                    leagueFollowButton(competition)
                }
                Picker("Browse league", selection: $leaguePage) {
                    ForEach(LeaguePage.allCases, id: \.self) { page in Text(page.rawValue).tag(page) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if leaguePage == .games {
                    FixtureList(sports: sports) { try await sports.feed.fixtures(in: competition) }.id(competition.id)
                } else {
                    searchTeams
                    teamDirectory(in: competition, showFollowing: false)
                }
            } else {
                Text("Follow a league to get every live game. Open a league to browse its games and teams.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Sport.allCases) { sport in
                            groupLabel(sport.title)
                            ForEach(League.catalog.filter { $0.sport == sport }) { competition in
                                HStack {
                                    browseButton(competition.name) {
                                        search = ""
                                        leaguePage = .games
                                        browsedLeague = competition
                                    }
                                    leagueFollowButton(competition)
                                }
                                .frame(minHeight: 47)
                                Rectangle().fill(IslandStyle.rule).frame(height: 1)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 32)
    }

    private func groupLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(IslandStyle.measure)
            .tracking(1.0)
            .foregroundStyle(IslandStyle.faint)
            .padding(.top, 18)
            .padding(.bottom, 8)
    }

    private var followedGames: some View {
        VStack(alignment: .leading, spacing: 12) {
            if sports.liveGames.isEmpty && sports.upcomingIndividualGames.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "calendar")
                        .font(.system(size: 23, weight: .light))
                        .foregroundStyle(IslandStyle.signal)
                    Text("No games on the island").font(.system(size: 18, weight: .semibold)).tracking(-0.4)
                    Text("Browse a league to follow a matchup.")
                        .font(.system(size: 12)).foregroundStyle(IslandStyle.muted)
                    Button("Browse Leagues") { presentation.settingsSection = .leagues; browsedLeague = nil }
                        .buttonStyle(UtilityButtonStyle(prominent: true))
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { GlassSurface(radius: 17) }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !sports.liveGames.isEmpty {
                            ForEach(sports.liveGames) { game in
                                GameFollowRow(sports: sports, game: game)
                            }
                        }
                        if !sports.upcomingIndividualGames.isEmpty {
                            groupLabel("Upcoming")
                            ForEach(sports.upcomingIndividualGames) { game in
                                GameFollowRow(sports: sports, game: game)
                            }
                        }
                    }
                }
            }
        }
    }

    private func browseButton(_ title: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Browse \(title)")
    }

    private func leagueFollowButton(_ league: League) -> some View {
        followButton(league.name, kind: "League", following: sports.preferences.leagues.contains(league.id)) {
            sports.toggle(league)
        }
    }

    private func teamRow(_ team: FollowedTeam, detail: String?) -> some View {
        VStack(spacing: 0) {
            HStack {
                browseButton(team.name, detail: detail) { teamSchedule = team }
                followButton(team.name, kind: "Team", following: sports.preferences.teams.contains {
                    $0.id == team.id
                }) { sports.toggle(team) }
            }
            .frame(minHeight: 44)
            Rectangle().fill(IslandStyle.rule).frame(height: 1)
        }
    }

    private func followButton(_ title: String, kind: String, following: Bool, action: @escaping () -> Void) -> some View {
        Button(following ? "Following \(kind)" : "Follow \(kind)", action: action)
            .buttonStyle(UtilityButtonStyle())
            .accessibilityLabel("\(following ? "Unfollow" : "Follow") \(title)")
    }

    private var sportList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Follow a sport to see live games from its supported leagues.")
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(Sport.allCases) { sport in
                    followRow(sport.title, icon: sport.icon, following: sports.preferences.sports.contains(sport)) {
                        sports.toggle(sport)
                    }
                }
            }
        }
        .padding(.horizontal, 32)
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 0) {
                ForEach(ScoreAlerts.allCases) { option in
                    let selected = sports.preferences.alerts == option
                    Button {
                        sports.setAlerts(option)
                    } label: {
                        HStack(spacing: 13) {
                            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 16))
                                .foregroundStyle(selected ? IslandStyle.signal : IslandStyle.faint)
                            Text(option.title).font(.system(size: 13, weight: .medium))
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 47)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandIconButtonStyle())
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    if option != .off { Rectangle().fill(IslandStyle.rule).frame(height: 1) }
                }
            }
            .background { GlassSurface(radius: 17) }

            Text("Key moments include goals, touchdowns, and lead changes or ties in basketball and baseball.")
                .font(.system(size: 12)).foregroundStyle(IslandStyle.muted)
                .fixedSize(horizontal: false, vertical: true)

            Button { sports.replayGoal() } label: {
                Label("Replay Arsenal Goal", systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(UtilityButtonStyle())
        }
        .padding(.horizontal, 32)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle().fill(IslandStyle.rule).frame(height: 1)
            HStack(spacing: 8) {
                if !sports.preferences.trackedLeagues.isEmpty {
                    if sports.isRefreshing {
                        ProgressView().controlSize(.small)
                        Text("Refreshing scores…")
                    } else if !sports.unavailableLeagues.isEmpty {
                        Text("Scores unavailable for \(sports.unavailableLeagues.count) \(sports.unavailableLeagues.count == 1 ? "league" : "leagues")")
                    } else if sports.liveGames.isEmpty {
                        Text("No followed games live")
                    } else if selection != .games {
                        Text("\(sports.liveGames.count) live \(sports.liveGames.count == 1 ? "game" : "games")")
                    }
                } else {
                    Text("Follow a team, league, or sport to start")
                }
                Spacer()
                Link("Scores by ESPN", destination: URL(string: "https://www.espn.com/")!)
                if !sports.preferences.trackedLeagues.isEmpty {
                    Button { sports.refreshNow() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh scores")
                    .disabled(sports.isRefreshing)
                }
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(IslandStyle.muted)
            .padding(.horizontal, 32)
            .frame(height: 42)
        }
    }

    private func followRow(_ title: String, detail: String? = nil, icon: String? = nil,
                           following: Bool, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                if let icon {
                    Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
                }
                Text(title).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button(following ? "Following" : "Follow", action: action)
                    .buttonStyle(UtilityButtonStyle())
                    .frame(minWidth: 77, alignment: .trailing)
                    .accessibilityLabel("\(following ? "Unfollow" : "Follow") \(title)")
            }
            .frame(minHeight: 44)
            Rectangle().fill(IslandStyle.rule).frame(height: 1)
        }
    }

    private func loadTeams(in selected: League) async {
        directoryFailed = false
        if let cached = cachedDirectories[selected.id] {
            directory = cached
            directoryLoading = false
            return
        }
        directory = []
        directoryLoading = true
        do {
            let entries = try await sports.feed.teams(in: selected)
            guard !Task.isCancelled else { return }
            cachedDirectories[selected.id] = entries
            directory = entries
        } catch {
            guard !Task.isCancelled else { return }
            directoryFailed = true
        }
        directoryLoading = false
    }
}

private struct SectionHeaderPicker: View {
    let sport: Sport

    var body: some View {
        Section(sport.title) {
            ForEach(League.catalog.filter { $0.sport == sport }) { league in
                Text(league.name).tag(league)
            }
        }
    }
}
