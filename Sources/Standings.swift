import SwiftUI

struct Standings: Sendable {
    struct Row: Identifiable, Sendable {
        var id: String { team.id }
        let team: SportsTeam
        let rank: Int?
        let values: [String]
        /// What this place earns, such as a Champions League spot.
        let zone: String?
    }

    struct Group: Identifiable, Sendable {
        var id: String { name }
        let name: String
        let rows: [Row]
    }

    let columns: [String]
    /// The column that decides the order.
    let key: Int
    let groups: [Group]

    static func decode(_ data: Data, league: League) throws -> Standings {
        let layout = layout(for: league.sport)
        var groups: [Group] = []
        func collect(_ node: Node) {
            let rows = (node.standings?.entries ?? []).map { entry in
                // Some names repeat, so the first one wins.
                let stats = Dictionary((entry.stats ?? []).compactMap { stat in
                    stat.name.map { ($0, stat.displayValue ?? "") }
                }, uniquingKeysWith: { first, _ in first })
                return Row(team: entry.team, rank: (stats["rank"] ?? stats["playoffSeed"]).flatMap(Int.init),
                           values: layout.map { stats[$0.stat].flatMap { $0.isEmpty ? nil : $0 } ?? "–" },
                           zone: entry.note?.description)
            }
            if !rows.isEmpty {
                let sorted = rows.enumerated().sorted {
                    ($0.element.rank ?? .max, $0.offset) < ($1.element.rank ?? .max, $1.offset)
                }.map(\.element)
                groups.append(Group(name: node.name ?? league.name, rows: sorted))
            }
            (node.children ?? []).forEach(collect)
        }
        collect(try JSONDecoder().decode(Node.self, from: data))
        return Standings(columns: layout.map(\.title), key: layout.firstIndex(where: \.key) ?? 0, groups: groups)
    }

    private static func layout(for sport: Sport) -> [(title: String, stat: String, key: Bool)] {
        switch sport {
        case .soccer:
            [("GP", "gamesPlayed", false), ("W", "wins", false), ("D", "ties", false), ("L", "losses", false),
             ("GD", "pointDifferential", false), ("PTS", "points", true)]
        case .basketball, .baseball:
            [("W", "wins", false), ("L", "losses", false), ("PCT", "winPercent", true), ("GB", "gamesBehind", false),
             ("STRK", "streak", false)]
        case .football:
            [("W", "wins", false), ("L", "losses", false), ("T", "ties", false), ("PCT", "winPercent", true),
             ("DIFF", "pointDifferential", false), ("STRK", "streak", false)]
        case .hockey:
            [("GP", "gamesPlayed", false), ("W", "wins", false), ("L", "losses", false), ("OTL", "otLosses", false),
             ("DIFF", "pointDifferential", false), ("PTS", "points", true)]
        }
    }

    private struct Node: Decodable {
        struct Table: Decodable { let entries: [Entry]? }
        struct Entry: Decodable {
            struct Stat: Decodable { let name: String?; let displayValue: String? }
            struct Note: Decodable { let description: String? }
            let team: SportsTeam
            let stats: [Stat]?
            let note: Note?
        }
        let name: String?
        let standings: Table?
        let children: [Node]?
    }
}

struct StandingsList: View {
    @ObservedObject var sports: LiveSports
    let league: League
    let open: (SportsTeam) -> Void
    @State private var standings: Standings?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        SwiftUI.Group {
            if let standings {
                if standings.groups.isEmpty {
                    FeedMessage(title: "No standings yet this season")
                } else {
                    Form {
                        ForEach(standings.groups) { group in
                            Section {
                                table(group, in: standings).padding(.vertical, 4)
                            } header: {
                                if standings.groups.count > 1 { Text(group.name) }
                            }
                        }
                    }
                    .formStyle(.grouped)
                }
            } else if failed {
                FeedMessage(title: "Couldn’t load standings from ESPN") { retry += 1 }
            } else {
                LoadingLabel("Loading standings…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: retry) {
            failed = false
            do {
                standings = try await sports.feed.standings(in: league)
            } catch {
                if !Task.isCancelled { failed = standings == nil }
            }
        }
    }

    private func table(_ group: Standings.Group, in standings: Standings) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer()
                ForEach(standings.columns, id: \.self) { cell($0) }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.bottom, 4)
            .accessibilityHidden(true)
            ForEach(group.rows.indices, id: \.self) { index in
                let row = group.rows[index]
                // A line where the next place earns something different.
                if index > 0, group.rows[index - 1].zone != row.zone { Divider().padding(.vertical, 3) }
                self.row(row, in: standings)
            }
        }
        .monospacedDigit()
    }

    private func row(_ row: Standings.Row, in standings: Standings) -> some View {
        let followed = sports.preferences.teams.contains { $0.id == row.team.followID(in: league) }
        return Button { open(row.team) } label: {
            HStack(spacing: 0) {
                HStack(spacing: 9) {
                    Text(row.rank.map(String.init) ?? "").foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
                    TeamMark(team: row.team, size: 18)
                    Text(row.team.displayName).fontWeight(followed ? .semibold : .regular).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(row.values.indices, id: \.self) { index in
                    cell(row.values[index])
                        .fontWeight(index == standings.key ? .semibold : .regular)
                        .foregroundStyle(index == standings.key ? .primary : .secondary)
                }
            }
            .font(.system(size: 12))
            .frame(height: 26)
            .background {
                if followed {
                    RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.09)).padding(.horizontal, -6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(row.zone ?? "")
        .accessibilityLabel([row.rank.map { "\($0)" }, row.team.displayName, followed ? "following" : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(zip(standings.columns, row.values).map { "\($0) \($1)" }.joined(separator: ", "))
    }

    private func cell(_ text: String) -> some View {
        Text(text).lineLimit(1).frame(width: 42, alignment: .trailing)
    }
}
