import SwiftUI

/// One game in full: its score, how it unfolded, who played, and the numbers.
struct GamePage: View {
    @ObservedObject var sports: LiveSports
    let game: SportsGame
    @State private var details: GameDetails?
    @State private var failed = false
    @State private var retry = 0
    @State private var page: Page

    enum Page: Hashable {
        case summary, lineups, box, plays, stats

        var title: String {
            switch self {
            case .summary: "Summary"
            case .lineups: "Lineups"
            case .box: "Box Score"
            case .plays: "Play by Play"
            case .stats: "Team Stats"
            }
        }
    }

    init(sports: LiveSports, game: SportsGame, page: Page = .summary) {
        self.sports = sports
        self.game = game
        _page = State(initialValue: page)
    }

    /// Prefers the island's score, so the two never disagree.
    private var match: SportsGame {
        sports.liveGames.first { $0.id == game.id } ?? details?.game ?? game
    }

    private var pages: [Page] {
        guard let details else { return [] }
        var pages: [Page] = [.summary]
        if details.home.lineup != nil || details.away.lineup != nil { pages.append(.lineups) }
        if !details.home.box.isEmpty || !details.away.box.isEmpty { pages.append(.box) }
        if !details.plays.isEmpty { pages.append(.plays) }
        if !details.stats.isEmpty { pages.append(.stats) }
        return pages
    }

    var body: some View {
        VStack(spacing: 0) {
            GameHeader(game: match, home: details?.home.record, away: details?.away.record)
                .formAligned()
                .padding(.top, 12)
                .padding(.bottom, 14)
            HStack {
                if pages.count > 1 {
                    Picker("Show", selection: $page) {
                        ForEach(pages, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                Spacer()
                if match.state != "post" {
                    FollowButton(name: match.matchup, following: sports.preferences.includes(match)) { sports.toggle(match) }
                }
            }
            .frame(minHeight: 24)
            .formAligned()
            .padding(.bottom, 4)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(game.league.name)
        // Opening the play by play gets the latest right away, then checks more often.
        .task(id: [retry, page == .plays ? 1 : 0]) { await refresh() }
    }

    @ViewBuilder private var content: some View {
        if let details {
            Form {
                switch pages.contains(page) ? page : .summary {
                case .summary: SummarySections(details: details, game: match)
                case .lineups: LineupSections(details: details, game: match)
                case .box:
                    BoxSection(team: match.home.team, tables: details.home.box)
                    BoxSection(team: match.away.team, tables: details.away.box)
                case .plays: PlaySections(plays: details.plays, game: match)
                case .stats:
                    Section {
                        VStack(spacing: 14) { ForEach(details.stats) { ComparisonRow(stat: $0) } }
                            .padding(.vertical, 6)
                    }
                }
            }
            .formStyle(.grouped)
        } else if failed {
            FeedMessage(title: "Couldn’t load this game from ESPN") { retry += 1 }
        } else {
            LoadingLabel("Loading game…")
        }
    }

    private func refresh() async {
        failed = false
        if details?.game.state == "post" { return }
        while !Task.isCancelled {
            do {
                let latest = try await sports.feed.details(for: game)
                guard !Task.isCancelled else { return }
                details = latest
            } catch {
                guard !Task.isCancelled else { return }
                // Keep what's already showing if a refresh fails.
                failed = details == nil
                if failed { return }
            }
            if details?.game.state == "post" { return }
            try? await Task.sleep(for: .seconds(match.isLive ? (page == .plays ? 10 : 20) : 120))
        }
    }
}

private struct GameHeader: View {
    let game: SportsGame
    let home: String?
    let away: String?

    var body: some View {
        HStack(spacing: 12) {
            team(game.home, record: home, against: game.away, alignment: .leading)
            VStack(spacing: 3) {
                if game.state == "pre" {
                    Text(game.startsAt, style: .time).font(.system(size: 24, weight: .semibold))
                } else {
                    Text(game.score)
                        .font(.system(size: 34, weight: .semibold))
                        .contentTransition(.numericText())
                }
                status.font(.system(size: 12, weight: .medium))
            }
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            team(game.away, record: away, against: game.home, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var status: some View {
        if game.isLive {
            Text(game.clock.isEmpty ? "Live" : game.clock).foregroundStyle(IslandStyle.live)
        } else if game.state == "post" {
            Text([game.clock.isEmpty ? "Final" : game.clock,
                  game.startsAt.formatted(.dateTime.month(.abbreviated).day())].joined(separator: ", "))
                .foregroundStyle(.secondary)
        } else {
            Text(game.startsAt, format: .dateTime.weekday(.wide).month(.abbreviated).day()).foregroundStyle(.secondary)
        }
    }

    private func team(_ side: GameSide, record: String?, against other: GameSide, alignment: HorizontalAlignment) -> some View {
        let lost = game.state == "post" && (side.score ?? 0) < (other.score ?? 0)
        let name = VStack(alignment: alignment, spacing: 2) {
            Text(side.team.scoreName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(lost ? .secondary : .primary)
                .lineLimit(2)
                .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
            if let record {
                Text(record).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
        return HStack(spacing: 12) {
            if alignment == .leading { TeamMark(team: side.team, size: 44) }
            name
            if alignment == .trailing { TeamMark(team: side.team, size: 44) }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
    }
}

// MARK: Summary

private struct SummarySections: View {
    let details: GameDetails
    let game: SportsGame

    var body: some View {
        if let score = details.lineScore {
            Section { LineScoreTable(score: score, game: game) }
        }
        if !details.leaders.isEmpty {
            Section("Leaders") {
                VStack(spacing: 12) { ForEach(details.leaders) { LeaderRow(leader: $0) } }.padding(.vertical, 6)
            }
        }
        if !details.moments.isEmpty {
            Section {
                VStack(spacing: 14) { ForEach(details.moments) { MomentRow(moment: $0) } }.padding(.vertical, 8)
            }
        }
        if !details.scoring.isEmpty {
            Section("Scoring") {
                VStack(spacing: 13) {
                    ForEach(details.scoring.indices, id: \.self) { ScoringRow(scored: details.scoring[$0], game: game) }
                }
                .padding(.vertical, 6)
            }
        }
        if game.state == "pre", !details.home.form.isEmpty || !details.away.form.isEmpty {
            Section("Last five") {
                FormRow(team: game.home.team, results: details.home.form)
                FormRow(team: game.away.team, results: details.away.form)
            }
        }
        if details.venue != nil || !details.channels.isEmpty {
            Section {
                if let venue = details.venue { LabeledContent("Venue", value: venue) }
                if let attendance = details.attendance { LabeledContent("Attendance", value: attendance.formatted()) }
                if !details.channels.isEmpty, game.state != "post" {
                    LabeledContent("Watch on", value: details.channels.prefix(3).formatted(.list(type: .and)))
                }
            }
        }
    }
}

private struct LineScoreTable: View {
    let score: GameDetails.LineScore
    let game: SportsGame

    /// Where the totals start.
    private var total: Int { score.columns.firstIndex { $0 == "T" || $0 == "R" } ?? score.columns.count }

    var body: some View {
        VStack(spacing: 7) {
            row(nil, score.columns)
            row(game.home.team, score.home)
            row(game.away.team, score.away)
        }
        .padding(.vertical, 4)
    }

    private func row(_ team: SportsTeam?, _ values: [String]) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                if let team {
                    TeamMark(team: team, size: 16)
                    Text(team.scoreName).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(values.indices, id: \.self) { index in
                Text(values[index].isEmpty && team != nil ? "–" : values[index])
                    .fontWeight(index == total && team != nil ? .semibold : .regular)
                    .foregroundStyle(team == nil || index != total ? .secondary : .primary)
                    .frame(width: values.count > 9 ? 27 : 38, alignment: .trailing)
            }
        }
        .font(.system(size: team == nil ? 11 : 13))
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

private struct LeaderRow: View {
    let leader: GameDetails.Comparison

    var body: some View {
        HStack(spacing: 10) {
            Text(leader.home).font(.system(size: 17, weight: .semibold)).frame(width: 30, alignment: .leading)
            Text(leader.homeNote ?? "").frame(maxWidth: .infinity, alignment: .leading)
            Text(leader.label).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(leader.awayNote ?? "").frame(maxWidth: .infinity, alignment: .trailing)
            Text(leader.away).font(.system(size: 17, weight: .semibold)).frame(width: 30, alignment: .trailing)
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Home on the left and away on the right, matching the header, with the clock between them.
private struct MomentRow: View {
    let moment: GameDetails.Moment

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            side(shown: moment.isHome, alignment: .trailing)
            Text(moment.time)
                .font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44)
            side(shown: !moment.isHome, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func side(shown: Bool, alignment: HorizontalAlignment) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if shown {
                if alignment == .leading { MomentMark(kind: moment.kind) }
                VStack(alignment: alignment, spacing: 1) {
                    Text(moment.player).fontWeight(moment.kind == .goal ? .semibold : .regular)
                    if let note = moment.note {
                        Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                if alignment == .trailing { MomentMark(kind: moment.kind) }
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
    }
}

private struct MomentMark: View {
    let kind: GameDetails.Moment.Kind

    var body: some View {
        switch kind {
        case .goal: Image(systemName: "soccerball").font(.system(size: 11)).accessibilityLabel("Goal")
        case .yellow: card(.yellow).accessibilityLabel("Yellow card")
        case .red: card(IslandStyle.live).accessibilityLabel("Red card")
        }
    }

    private func card(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 7, height: 10).padding(.horizontal, 2)
    }
}

private struct ScoringRow: View {
    let scored: ScoredPlay
    let game: SportsGame

    var body: some View {
        let play = scored.play
        let home = play.team == game.home.team.abbreviation
        HStack(alignment: .top, spacing: 10) {
            TeamMark(team: home ? game.home.team : game.away.team, size: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(play.player).fontWeight(.medium)
                Text(play.action).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 0) {
                    Text("\(scored.home)").foregroundStyle(home ? .primary : .secondary)
                    Text("–").foregroundStyle(.secondary)
                    Text("\(scored.away)").foregroundStyle(home ? .secondary : .primary)
                }
                .fontWeight(.semibold)
                Text(play.time.replacingOccurrences(of: " · ", with: " ")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Play by play

/// Newest first, by quarter, half, or inning. Rows match the scoring list on the summary.
private struct PlaySections: View {
    let plays: [MatchPlay]
    let game: SportsGame
    @State private var limit = 60
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Part: Identifiable {
        let id: String
        var plays: [MatchPlay]
    }

    private var parts: [Part] {
        plays.prefix(limit).reduce(into: []) { parts, play in
            if parts.last?.id == play.period {
                parts[parts.count - 1].plays.append(play)
            } else {
                parts.append(Part(id: play.period, plays: [play]))
            }
        }
    }

    var body: some View {
        ForEach(parts) { part in
            Section(part.id) {
                VStack(spacing: 13) { ForEach(part.plays) { PlayRow(play: $0, game: game) } }
                    .padding(.vertical, 6)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: part.plays.first?.id)
            }
        }
        if plays.count > limit {
            Section {
                Button("Show Earlier Plays") { limit += 100 }.frame(maxWidth: .infinity)
            }
        }
    }
}

private struct PlayRow: View {
    let play: MatchPlay
    let game: SportsGame

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Lines about neither team keep the same indent.
            Color.clear.frame(width: 18, height: 18).overlay {
                if let isHome = play.isHome { TeamMark(team: isHome ? game.home.team : game.away.team, size: 18) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(play.text)
                    .fontWeight(play.score == nil ? .regular : .semibold)
                    .foregroundStyle(play.isHome == nil ? .secondary : .primary)
                if let detail = play.detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 1) {
                if let score = play.score {
                    HStack(spacing: 0) {
                        Text("\(score.home)").foregroundStyle(score.homeScored ? .primary : .secondary)
                        Text("–").foregroundStyle(.secondary)
                        Text("\(score.away)").foregroundStyle(score.homeScored ? .secondary : .primary)
                    }
                    .fontWeight(.semibold)
                }
                if !play.time.isEmpty { Text(play.time).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .monospacedDigit()
        }
        .transition(.opacity)
        .accessibilityElement(children: .combine)
    }
}

private struct FormRow: View {
    let team: SportsTeam
    let results: [String]

    var body: some View {
        HStack(spacing: 9) {
            TeamMark(team: team, size: 18)
            Text(team.displayName).lineLimit(1)
            Spacer()
            HStack(spacing: 0) {
                // Oldest first, so the latest result is on the right.
                ForEach(Array(results.reversed().enumerated()), id: \.offset) { _, result in
                    Text(result)
                        .fontWeight(result == "W" ? .semibold : .regular)
                        .foregroundStyle(result == "W" ? .primary : .secondary)
                        .frame(width: 20)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Lineups

private struct LineupSections: View {
    let details: GameDetails
    let game: SportsGame

    var body: some View {
        let home = details.home.lineup, away = details.away.lineup
        if let homeLines = home?.lines, let awayLines = away?.lines {
            Section {
                Pitch(home: homeLines, away: awayLines,
                      homeTitle: title(game.home.team, home), awayTitle: title(game.away.team, away))
                    // The card itself is the pitch.
                    .padding(.horizontal, -10)
                    .padding(.vertical, -9)
            }
        } else {
            Section("Starters") { columns(home?.starters ?? [], away?.starters ?? []) }
        }
        if home?.bench.isEmpty == false || away?.bench.isEmpty == false {
            Section("Substitutes") { columns(home?.bench ?? [], away?.bench ?? []) }
        }
    }

    private func title(_ team: SportsTeam, _ lineup: GameDetails.Lineup?) -> (name: String, formation: String) {
        (team.scoreName, lineup?.formation ?? "")
    }

    private func columns(_ home: [GameDetails.Lineup.Player], _ away: [GameDetails.Lineup.Player]) -> some View {
        HStack(alignment: .top, spacing: 24) {
            column(home)
            column(away)
        }
        .padding(.vertical, 6)
    }

    private func column(_ players: [GameDetails.Lineup.Player]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(players) { player in
                HStack(spacing: 8) {
                    Text(player.number).foregroundStyle(.secondary).frame(width: 20, alignment: .trailing)
                    Text(player.name).foregroundStyle(player.starter || player.changed != nil ? .primary : .secondary)
                    PlayerMarks(player: player)
                    Spacer(minLength: 4)
                    if let time = player.changed {
                        Label(time, systemImage: player.starter ? "arrow.down" : "arrow.up")
                            .labelStyle(ChangeLabel())
                            .accessibilityLabel(player.starter ? "Off at \(time)" : "On at \(time)")
                    }
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private struct ChangeLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 3) {
                configuration.icon.font(.system(size: 8, weight: .bold))
                configuration.title.font(.system(size: 11))
            }
            .foregroundStyle(.secondary)
        }
    }
}

private struct PlayerMarks: View {
    let player: GameDetails.Lineup.Player

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<player.goals, id: \.self) { _ in
                Image(systemName: "soccerball").font(.system(size: 9)).accessibilityLabel("Goal")
            }
            if player.yellow { MomentMark(kind: .yellow).scaleEffect(0.8) }
            if player.red { MomentMark(kind: .red).scaleEffect(0.8) }
        }
    }
}

/// Both teams in formation, facing each other as they lined up.
private struct Pitch: View {
    let home: [[GameDetails.Lineup.Player]]
    let away: [[GameDetails.Lineup.Player]]
    let homeTitle: (name: String, formation: String)
    let awayTitle: (name: String, formation: String)
    private static let height: CGFloat = 580

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                PitchLines().stroke(.white.opacity(0.13), lineWidth: 1)
                // The home side attacks down the page, so its left is on the reader's right.
                team(home.map { $0.reversed() }, filled: true, in: size) { size.height / 2 * $0 }
                team(away, filled: false, in: size) { size.height - size.height / 2 * $0 }
                label(homeTitle, width: size.width * 0.27).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                label(awayTitle, width: size.width * 0.27).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .frame(height: Self.height)
    }

    private func label(_ title: (name: String, formation: String), width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.name).font(.system(size: 12, weight: .semibold))
            Text(title.formation).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func team(_ lines: [[GameDetails.Lineup.Player]], filled: Bool, in size: CGSize,
                      y: @escaping (CGFloat) -> CGFloat) -> some View {
        ForEach(lines.indices, id: \.self) { row in
            let line = lines[row]
            let spacing = min(size.width * 0.27, size.width / CGFloat(line.count))
            ForEach(line.indices, id: \.self) { index in
                PlayerSpot(player: line[index], filled: filled)
                    .frame(width: spacing - 4)
                    .position(x: size.width / 2 + (CGFloat(index) - CGFloat(line.count - 1) / 2) * spacing,
                              y: y((CGFloat(row) + 0.5) / CGFloat(lines.count)))
            }
        }
    }
}

private struct PlayerSpot: View {
    let player: GameDetails.Lineup.Player
    let filled: Bool

    /// "D. Gómez" reads as "Gómez" beside a shirt number.
    private var name: String {
        guard let dot = player.name.range(of: ". "), dot.lowerBound <= player.name.index(player.name.startIndex, offsetBy: 2)
        else { return player.name }
        return String(player.name[dot.upperBound...])
    }

    var body: some View {
        VStack(spacing: 3) {
            Text(player.number)
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(filled ? .black : .white)
                .frame(width: 25, height: 25)
                .background(filled ? Color(white: 0.88) : Color(white: 0.27), in: Circle())
                .overlay(alignment: .topLeading) { PlayerMarks(player: player).fixedSize().offset(x: 24, y: -1) }
            HStack(spacing: 2) {
                Text(name).lineLimit(1)
                if player.changed != nil {
                    Image(systemName: "arrow.down").font(.system(size: 7, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([player.name, player.goals > 0 ? "\(player.goals) goals" : nil, player.yellow ? "yellow card" : nil,
                             player.red ? "red card" : nil, player.changed.map { "off at \($0)" }]
            .compactMap { $0 }.joined(separator: ", "))
        .help(player.changed.map { "\(player.name), off at \($0)" } ?? player.name)
    }
}

private struct PitchLines: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        let radius = rect.width * 0.1
        path.addEllipse(in: CGRect(x: rect.midX - radius, y: rect.midY - radius, width: radius * 2, height: radius * 2))
        for (width, height) in [(0.46, 0.115), (0.2, 0.04)] {
            let box = CGSize(width: rect.width * width, height: rect.height * height)
            path.addRect(CGRect(x: rect.midX - box.width / 2, y: rect.minY, width: box.width, height: box.height))
            path.addRect(CGRect(x: rect.midX - box.width / 2, y: rect.maxY - box.height, width: box.width, height: box.height))
        }
        return path
    }
}

// MARK: Numbers

private struct BoxSection: View {
    let team: SportsTeam
    let tables: [GameDetails.Table]

    var body: some View {
        if !tables.isEmpty {
            Section {
                VStack(spacing: 18) { ForEach(tables) { table($0) } }.padding(.vertical, 4)
            } header: {
                HStack(spacing: 7) {
                    TeamMark(team: team, size: 18)
                    Text(team.displayName)
                }
            }
        }
    }

    private func table(_ table: GameDetails.Table) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Text(table.title).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(table.columns.indices, id: \.self) { cell(table.columns[$0]) }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            ForEach(table.rows) { row in
                HStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(row.name).lineLimit(1)
                        if let position = row.position {
                            Text(position).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(row.values.indices, id: \.self) { index in
                        let stands = index == table.key && row.values[index] != "0"
                        cell(row.values[index])
                            .fontWeight(stands ? .semibold : .regular)
                            .foregroundStyle(stands ? .primary : .secondary)
                    }
                }
                .font(.system(size: 12))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.name)
                .accessibilityValue(zip(table.columns, row.values).map { "\($0) \($1)" }.joined(separator: ", "))
            }
        }
        .monospacedDigit()
    }

    private func cell(_ text: String) -> some View {
        Text(text).lineLimit(1).frame(width: 45, alignment: .trailing)
    }
}

private struct ComparisonRow: View {
    let stat: GameDetails.Comparison

    var body: some View {
        let share = stat.share ?? 0.5
        VStack(spacing: 6) {
            HStack {
                value(stat.home, leads: share >= 0.5).frame(maxWidth: .infinity, alignment: .leading)
                Text(stat.label).foregroundStyle(.secondary)
                value(stat.away, leads: share <= 0.5).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 12))
            GeometryReader { geometry in
                let gap: CGFloat = share > 0 && share < 1 ? 3 : 0
                let width = max(0, geometry.size.width - gap)
                HStack(spacing: gap) {
                    Capsule().fill(.white.opacity(share >= 0.5 ? 0.75 : 0.22)).frame(width: width * share)
                    Capsule().fill(.white.opacity(share <= 0.5 ? 0.75 : 0.22))
                }
            }
            .frame(height: 3)
            .opacity(stat.share == nil ? 0.35 : 1)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func value(_ text: String, leads: Bool) -> some View {
        Text(text).monospacedDigit().fontWeight(leads ? .semibold : .regular).foregroundStyle(leads ? .primary : .secondary)
    }
}
