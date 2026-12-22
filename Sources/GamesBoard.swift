import SwiftUI

struct GamesBoard<Following: View>: View {
    @ObservedObject var sports: LiveSports
    let following: Following

    @State private var page: Page = .schedule
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var sport: Sport?
    @State private var calendarAnchor = Calendar.current.startOfDay(for: .now)
    @State private var results: [SportsGame] = []
    @State private var unavailableCount = 0
    @State private var loading = true
    @State private var refreshID = 0

    private enum Page: String, CaseIterable { case schedule = "Schedule", followed = "Following" }

    private enum Phase: String, CaseIterable {
        case live = "Live", upcoming = "Upcoming", final = "Final"
        func matches(_ game: SportsGame) -> Bool {
            switch self {
            case .live: game.isLive
            case .upcoming: game.state == "pre"
            case .final: game.state == "post"
            }
        }
    }

    private var leagues: [League] {
        if let sport { return League.catalog.filter { $0.sport == sport } }
        return sports.scheduleLeagues
    }

    private var request: String {
        "\(day.timeIntervalSince1970):\(leagues.map(\.id).joined(separator: ",")):\(refreshID)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                HStack(spacing: 1) {
                    ForEach(Page.allCases, id: \.self) { choice in
                        Button { page = choice } label: {
                            Text(choice.rawValue)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(page == choice ? .white : IslandStyle.muted)
                                .padding(.horizontal, 14)
                                .frame(height: 30)
                                .background(page == choice ? .white.opacity(0.11) : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(page == choice ? [.isSelected] : [])
                    }
                }
                .padding(3)
                .background(.black.opacity(0.25), in: Capsule())

                Spacer()
                if page == .schedule {
                    Menu {
                        Button("Your leagues") { sport = nil }
                        Divider()
                        ForEach(Sport.allCases) { option in
                            Button(option.title) { sport = option }
                        }
                    } label: {
                        Label(sport?.title ?? "Your leagues", systemImage: "line.3.horizontal.decrease")
                    }
                    .fixedSize()
                    .accessibilityLabel("Filter schedule, \(sport?.title ?? "Your leagues")")
                }
            }

            if page == .schedule {
                dateStrip
                schedule
                    .task(id: request) { await refreshSchedule() }
            } else {
                following
            }
        }
    }

    private var dateStrip: some View {
        let calendar = Calendar.current
        return HStack(spacing: 5) {
            dateArrow(-1)
            ForEach(-2...2, id: \.self) { offset in
                if let date = calendar.date(byAdding: .day, value: offset, to: calendarAnchor) {
                    let selected = calendar.isDate(date, inSameDayAs: day)
                    Button { day = calendar.startOfDay(for: date) } label: {
                        VStack(spacing: 4) {
                            Text(dayLabel(date))
                                .font(.system(size: 10.5, weight: .semibold))
                                .lineLimit(1)
                            Text(date, format: .dateTime.month(.abbreviated).day())
                                .font(.system(size: 10))
                                .foregroundStyle(selected ? IslandStyle.signal : IslandStyle.faint)
                        }
                        .foregroundStyle(selected ? .white : IslandStyle.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 45)
                        .background(selected ? IslandStyle.signal.opacity(0.12) : .clear,
                                    in: RoundedRectangle(cornerRadius: 9))
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 9).strokeBorder(IslandStyle.signal.opacity(0.25))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(dayLabel(date)), \(date.formatted(.dateTime.month(.abbreviated).day()))")
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            dateArrow(1)
        }
    }

    private var schedule: some View {
        Group {
            if loading {
                ProgressView("Loading scores…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                VStack(spacing: 9) {
                    Text(unavailableCount == leagues.count ? "Scores unavailable" : "No games on this date")
                        .font(.system(size: 16, weight: .semibold))
                    if unavailableCount > 0 {
                        Button("Try Again") { refreshID += 1 }.buttonStyle(UtilityButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Phase.allCases, id: \.self) { phase in
                            let games = results.filter { phase.matches($0) }
                            if !games.isEmpty {
                                Text(phase.rawValue.uppercased())
                                    .font(IslandStyle.measure)
                                    .tracking(1.1)
                                    .foregroundStyle(phase == .live ? IslandStyle.signal : IslandStyle.muted)
                                    .padding(.top, 12)
                                    .padding(.bottom, 5)
                                ForEach(games) { game in
                                    GameFollowRow(sports: sports, game: game)
                                }
                            }
                        }
                        if unavailableCount > 0 {
                            Button("Retry unavailable leagues") { refreshID += 1 }
                                .buttonStyle(UtilityButtonStyle()).padding(.vertical, 10)
                        }
                    }
                }
                .defaultScrollAnchor(.top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dateArrow(_ direction: Int) -> some View {
        Button {
            let calendar = Calendar.current
            guard let next = calendar.date(byAdding: .day, value: direction, to: day) else { return }
            day = next
            if abs(calendar.dateComponents([.day], from: calendarAnchor, to: day).day ?? 0) > 2 {
                calendarAnchor = day
            }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 25, height: 38)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconButtonStyle())
        .accessibilityLabel(direction < 0 ? "Previous day" : "Next day")
    }

    private func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }

    private func refreshSchedule() async {
        let selectedDay = day
        let selectedLeagues = leagues
        let feed = sports.feed
        loading = true
        repeat {
            let fetched = await withTaskGroup(of: [SportsGame]?.self) { group in
                for league in selectedLeagues {
                    group.addTask { try? await feed.games(in: league, on: selectedDay) }
                }
                var games: [SportsGame] = []
                var failures = 0
                for await result in group {
                    if let result { games.append(contentsOf: result) } else { failures += 1 }
                }
                return (games, failures)
            }
            guard !Task.isCancelled else { return }
            results = fetched.0.sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
            unavailableCount = fetched.1
            loading = false
            guard Calendar.current.isDateInToday(selectedDay) else { return }
            try? await Task.sleep(for: .seconds(40))
        } while !Task.isCancelled
    }
}
