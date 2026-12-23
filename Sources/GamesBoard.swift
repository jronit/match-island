import SwiftUI

struct GamesBoard: View {
    @ObservedObject var sports: LiveSports
    @Binding var path: [FollowingRoute]

    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var weekAnchor = Calendar.current.startOfDay(for: .now)
    @State private var sport: Sport?
    @State private var schedules: [String: Schedule] = [:]
    @State private var refreshID = 0
    @Namespace private var daySelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Schedule {
        var games: [SportsGame]
        var failures: Int

        /// Leagues with live games lead; within each league, live, then upcoming, then final.
        var leagues: [(league: League, games: [SportsGame])] {
            func rank(_ game: SportsGame) -> Int { game.isLive ? 0 : (game.state == "post" ? 2 : 1) }
            let order = Dictionary(League.catalog.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            return Dictionary(grouping: games, by: \.league).map { league, games in
                (league: league, games: games.sorted { (rank($0), $0.startsAt, $0.id) < (rank($1), $1.startsAt, $1.id) })
            }.sorted { lhs, rhs in
                let left = lhs.games.contains(where: \.isLive), right = rhs.games.contains(where: \.isLive)
                if left != right { return left }
                return (order[lhs.league.id] ?? .max, lhs.league.name) < (order[rhs.league.id] ?? .max, rhs.league.name)
            }
        }
    }

    private var leagues: [League] {
        if let sport { return League.catalog.filter { $0.sport == sport } }
        return sports.scheduleLeagues
    }

    private var scheduleKey: String {
        "\(day.timeIntervalSince1970):\(leagues.map(\.id).joined(separator: ","))"
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                dayStrip
                schedule
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: "\(scheduleKey):\(refreshID)") { await refreshSchedule() }
                FeedStatusBar(sports: sports)
            }
            .navigationTitle("Games")
            .navigationDestination(for: FollowingRoute.self) { route in
                if case .game(let game, let page) = route { GamePage(sports: sports, game: game, page: page) }
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Picker("Leagues", selection: $sport) {
                        Text("Your leagues").tag(Sport?.none)
                        Divider()
                        ForEach(Sport.allCases) { Text($0.title).tag(Sport?.some($0)) }
                    }
                    .pickerStyle(.menu)
                    .help("Choose which games to show")
                    Button {
                        refreshID += 1
                        sports.refreshNow()
                    } label: {
                        Label("Refresh scores", systemImage: "arrow.clockwise")
                    }
                    .help("Refresh scores")
                    .disabled(sports.isRefreshing)
                }
            }
        }
        .environment(\.openGame) { path.append(.game($0)) }
    }

    private var dayStrip: some View {
        let calendar = Calendar.current
        return HStack(spacing: 2) {
            dayArrow(-1)
            ForEach(-3...3, id: \.self) { offset in
                if let date = calendar.date(byAdding: .day, value: offset, to: weekAnchor) {
                    dayButton(date)
                }
            }
            dayArrow(1)
        }
        .formAligned()
        .padding(.vertical, 6)
    }

    private func dayButton(_ date: Date) -> some View {
        let calendar = Calendar.current
        let selected = calendar.isDate(date, inSameDayAs: day)
        return Button { select(date) } label: {
            VStack(spacing: 2) {
                Text(dayLabel(date))
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? .primary : .secondary)
                Text(date, format: .dateTime.day())
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(calendar.isDateInToday(date) && !selected ? Color.accentColor : .primary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 42)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.1))
                        .matchedGeometryEffect(id: "day", in: daySelection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(dayLabel(date)), \(date.formatted(.dateTime.month(.wide).day()))")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func dayArrow(_ direction: Int) -> some View {
        Button {
            if let next = Calendar.current.date(byAdding: .day, value: direction, to: day) { select(next) }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction < 0 ? "Previous day" : "Next day")
    }

    private func select(_ date: Date) {
        let calendar = Calendar.current
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            day = calendar.startOfDay(for: date)
            if abs(calendar.dateComponents([.day], from: weekAnchor, to: day).day ?? 0) > 3 { weekAnchor = day }
        }
    }

    private func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }

    @ViewBuilder private var schedule: some View {
        if let schedule = schedules[scheduleKey] {
            if schedule.games.isEmpty {
                if schedule.failures > 0 {
                    FeedMessage(title: schedule.failures == leagues.count
                                ? "Scores unavailable" : "Some leagues couldn’t be loaded") { refreshID += 1 }
                } else {
                    FeedMessage(title: "No games on this date")
                }
            } else {
                Form {
                    ForEach(schedule.leagues, id: \.league.id) { group in
                        Section(group.league.name) {
                            ForEach(group.games) { GameRow(sports: sports, game: $0) }
                        }
                    }
                    if schedule.failures > 0 {
                        Section {
                            HStack {
                                Text("Some leagues couldn’t be loaded.").foregroundStyle(.secondary)
                                Spacer()
                                Button("Try Again") { refreshID += 1 }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .id(scheduleKey)
            }
        } else {
            LoadingLabel("Loading scores…")
        }
    }

    private func refreshSchedule() async {
        let key = scheduleKey
        let selectedDay = day
        let selectedLeagues = leagues
        let feed = sports.feed
        repeat {
            let fetched = await withTaskGroup(of: [SportsGame]?.self) { group in
                for league in selectedLeagues {
                    group.addTask { try? await feed.games(in: league, on: selectedDay) }
                }
                var schedule = Schedule(games: [], failures: 0)
                for await result in group {
                    if let result { schedule.games.append(contentsOf: result) } else { schedule.failures += 1 }
                }
                return schedule
            }
            guard !Task.isCancelled else { return }
            // Keep the last good scores if a refresh fails outright.
            if fetched.failures < selectedLeagues.count || schedules[key]?.games.isEmpty != false {
                schedules[key] = fetched
            }
            guard Calendar.current.isDateInToday(selectedDay) else { return }
            try? await Task.sleep(for: .seconds(40))
        } while !Task.isCancelled
    }
}
