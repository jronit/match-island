import SwiftUI

@MainActor
final class IslandPresentation: ObservableObject {
    enum Mode {
        case compact, alert, dashboard
    }

    enum Utility { case shelf, agenda, mirror }

    struct Layout: Equatable {
        var mode: Mode
        var frame: CGRect
        var leadingWing: CGFloat
        var trailingWing: CGFloat
        var cameraWidth: CGFloat
        var barHeight: CGFloat
        var scoreEdgeInset: CGFloat
        var sportsHeight: CGFloat
        var contentHeight: CGFloat
        /// What the bar shows on each side of the camera, left to right.
        var leading: [CompactItem] = []
        var trailing: [CompactItem] = []
        var bareNotch = false
        var idle: Bool { mode == .compact && leading.isEmpty && trailing.isEmpty }

        var barFrame: CGRect {
            CGRect(x: frame.minX, y: frame.maxY - barHeight, width: frame.width, height: barHeight)
        }

        var musicControlsFrame: CGRect {
            if let index = trailing.firstIndex(of: .transport) {
                return CGRect(x: frame.maxX - scoreEdgeInset - IslandPresentation.width(of: trailing[index...]) + 8,
                              y: barFrame.minY, width: CompactItem.transport.width - 8, height: barHeight)
            }
            guard leading.contains(.music) else { return .null }
            return CGRect(x: frame.minX + leadingWing - CompactItem.music.width, y: barFrame.minY,
                          width: IslandPresentation.musicControlsWidth, height: barHeight)
        }

        var artworkFrame: CGRect {
            guard leading.contains(.artwork) else { return .null }
            return CGRect(x: frame.minX + leadingWing - CompactItem.artwork.width, y: barFrame.minY,
                          width: CompactItem.artwork.width - 10, height: barHeight)
        }

        var alertCloseFrame: CGRect {
            CGRect(x: frame.maxX - scoreEdgeInset - 30, y: barFrame.minY, width: 32, height: barHeight)
        }

        var timerControlFrame: CGRect {
            let x: CGFloat, item: CompactItem
            if let index = trailing.firstIndex(where: \.isTimer) {
                item = trailing[index]
                x = frame.maxX - scoreEdgeInset - IslandPresentation.width(of: trailing[index...])
            } else if let index = leading.firstIndex(where: \.isTimer) {
                item = leading[index]
                x = frame.minX + leadingWing - IslandPresentation.width(of: leading[index...])
            } else {
                return .null
            }
            return CGRect(x: x, y: barFrame.minY, width: item.width, height: barHeight)
        }
    }

    static let visibilityKey = "island.visible"
    static let indentKey = "island.showIdleIndent"
    static let pauseKey = "spotify.pauseMinutes"
    static let splitKey = "island.splitsSingleGame"
    static let transitionDuration = 0.3
    static let motion = Animation.timingCurve(0.22, 1, 0.36, 1, duration: transitionDuration)
    nonisolated static let musicControlsWidth: CGFloat = 78
    nonisolated static let musicWingWidth: CGFloat = 108
    nonisolated static let itemSpacing: CGFloat = 10

    nonisolated static func width(of items: some Collection<CompactItem>) -> CGFloat {
        items.reduce(0) { $0 + $1.width } + itemSpacing * CGFloat(max(0, items.count - 1))
    }

    /// The bar's width on one side of the camera, including its outer margin.
    nonisolated static func wingWidth(_ items: [CompactItem], margin: CGFloat) -> CGFloat {
        items.isEmpty ? 12 : width(of: items) + margin
    }

    @Published var isVisible = UserDefaults.standard.object(forKey: visibilityKey) as? Bool ?? true
    @Published var showIdleIndent = UserDefaults.standard.object(forKey: indentKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showIdleIndent, forKey: Self.indentKey) }
    }
    @Published var pauseMinutes = UserDefaults.standard.object(forKey: pauseKey) as? Int ?? Spotify.neverHides {
        didSet { UserDefaults.standard.set(pauseMinutes, forKey: Self.pauseKey) }
    }
    /// Puts each team of a single game on its own side of the camera, instead of the whole score on the left.
    @Published var splitsSingleGame = UserDefaults.standard.object(forKey: splitKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(splitsSingleGame, forKey: Self.splitKey) }
    }
    @Published var powerOptionsOpen = false
    @Published var timerSetupOpen = false
    enum Feature: String, CaseIterable { case games, music, timers, shelf, mirror, jobs }
    private static let disabledKey = "island.disabledFeatures"
    @Published private var disabled = Set((UserDefaults.standard.stringArray(forKey: disabledKey) ?? [])
        .compactMap(Feature.init(rawValue:)))
    var featureChanged: (Feature, Bool) -> Void = { _, _ in }

    func enabled(_ feature: Feature) -> Bool { !disabled.contains(feature) }

    func binding(for feature: Feature) -> Binding<Bool> {
        Binding(get: { self.enabled(feature) }, set: { on in
            if on { self.disabled.remove(feature) } else { self.disabled.insert(feature) }
            UserDefaults.standard.set(self.disabled.map(\.rawValue), forKey: Self.disabledKey)
            self.featureChanged(feature, on)
        })
    }

    @Published var gamesPage: IslandSettings.GamesPage = .board
    @Published var settingsSection: IslandSettings.Section = .general
    @Published var followingPath: [FollowingRoute] = []
    @Published var gamesPath: [FollowingRoute] = []
    @Published var catchUpGameID: SportsGame.ID?
    // Alerts and drag-to-shelf can temporarily reveal more without changing the user's choice.
    private static let detailsKey = "dashboard.showAll"
    @Published private var detailsVisible = UserDefaults.standard.bool(forKey: IslandPresentation.detailsKey)
    @Published private(set) var requiresFullDashboard = false
    var showsAll: Bool {
        get { requiresFullDashboard || detailsVisible }
        set { detailsVisible = newValue }
    }

    func updateDashboardActivity(playing: Bool, sports: LiveSports, calendar: MeetingCalendar,
                                 timers: IslandTimers, jobs: IslandJobs) {
        let empty = !playing && !sports.liveGames.contains(where: \.isLive)
            && calendar.rows.isEmpty && !jobs.shown.contains(where: { !$0.finished })
            && !(enabled(.timers) && timers.session?.finished == false)
        guard empty != requiresFullDashboard else { return }
        // Don't hide an in-progress interaction when an activity begins.
        if !empty && (isTyping || timerSetupOpen || utility != nil || hiddenOpen || powerOptionsOpen
                      || ask.busy || !ask.question.isEmpty || !ask.answer.isEmpty) {
            detailsVisible = true
        }
        requiresFullDashboard = empty
    }

    func toggleDetailsPreference() {
        guard !requiresFullDashboard else { return }
        showsAll.toggle()
        UserDefaults.standard.set(showsAll, forKey: Self.detailsKey)
    }

    func restoreDetailsPreference() {
        requiresFullDashboard = false
        showsAll = UserDefaults.standard.bool(forKey: Self.detailsKey)
    }
    @Published var utility: Utility?

    // Anything the bar can show is also in the smaller dashboard, so hovering never hides it.
    func showsTimer(_ timers: IslandTimers) -> Bool {
        enabled(.timers) && (timerSetupOpen || timers.session != nil)
    }
    @Published var agendaDay = AgendaDay.today
    /// The event whose details are unfolded in the calendar.
    @Published var openEvent: String?
    /// Keeps the dashboard open after the pointer leaves.
    @Published var pinned = false
    /// A time is being typed, so the island holds still and has the keyboard.
    let ask = QuickAsk()
    @Published var editingQuestion = false
    var askSpace: CGFloat { showsAll && ask.enabled && utility != .mirror ? ask.height + Self.sectionSpacing : 0 }
    @Published var isTyping = false
    /// The choices for how long Do Not Disturb lasts are open, right under the moon.
    @Published var quietSetupOpen = false
    /// How far down that row moves everything else.
    var quietSetupSpace: CGFloat { quietSetupOpen ? Self.quietSetupHeight + Self.sectionSpacing : 0 }
    /// The list of closed things is open beneath the controls.
    @Published var hiddenOpen = false
    /// The Shelf was opened by hovering, so it closes when the pointer moves off it.
    @Published var shelfPeeking = false
    @Published var showsClipboard = false
    @Published var shelfReceiving = false
    /// What needs attention now. Emphasized in the compact bar, or in place while the dashboard is open.
    @Published var urgent: UrgentItem?
    /// Chosen when the dashboard opens and fixed until it closes, so nothing moves under the pointer.
    @Published var lifted: UrgentItem?
    /// The main game when the dashboard opened. It stays first until the dashboard closes, for the same reason.
    var leadGameID: SportsGame.ID?
    @Published var layout: Layout
    @Published var canvasFrame: CGRect
    private(set) var animation: Animation?

    init() {
        let frame = CGRect(x: 0, y: 0, width: 52, height: 35)
        layout = Layout(mode: .compact, frame: frame, leadingWing: 12, trailingWing: 12,
                        cameraWidth: 28, barHeight: 30, scoreEdgeInset: 14, sportsHeight: 0, contentHeight: 0)
        canvasFrame = frame
    }

    func updateLayout(_ layout: Layout, animated: Bool) {
        animation = animated ? Self.motion : nil
        self.layout = layout
    }

    /// Clears the shell's curved shoulders and leaves an even margin inside them.
    static let contentInset: CGFloat = 29
    static let dashboardWidth: CGFloat = 454
    static let alertWidth: CGFloat = 407
    static let sectionSpacing: CGFloat = 16
    static let musicHeight: CGFloat = 96
    static let controlsHeight: CGFloat = 28
    static let bottomPadding: CGFloat = 14
    static let activityHeight: CGFloat = 36
    static let timerSetupHeight: CGFloat = 60
    static let quietSetupHeight: CGFloat = 28
    static let shelfHeight: CGFloat = 108
    static let mirrorHeight: CGFloat = 270
    static let gameHeight: CGFloat = 42
    static let playHeight: CGFloat = 22
    static let nextGameHeight: CGFloat = 22
    static let hiddenRowHeight: CGFloat = 22
    static let hiddenSpacing: CGFloat = 6

    /// The list beneath the controls: its rows, with room above for the rule.
    static func hiddenListHeight(_ count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * hiddenRowHeight + CGFloat(count - 1) * hiddenSpacing + sectionSpacing
    }
    static let gameSpacing: CGFloat = 17
    static let alertPlaySize: CGFloat = 12
    static let jobDetailSize: CGFloat = 11
    static let jobSpacing: CGFloat = 10

    /// Fits the alert to a one- or two-line request or result.
    static func jobAlertHeight(for detail: String?) -> CGFloat {
        let width = ((detail ?? "") as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: jobDetailSize)
        ]).width
        // Leaves out the icon.
        return width > alertWidth - contentInset * 2 - 40 ? 50 : activityHeight
    }

    static func jobsHeight(_ count: Int) -> CGFloat {
        CGFloat(count) * activityHeight + CGFloat(max(0, count - 1)) * jobSpacing
    }

    /// Two games to a row. With an odd number, the first gets a whole row, so no space is left empty.
    /// Layout and drawing must pair the same games when a recent score moves to the front.
    func gameRows(_ sports: LiveSports) -> [[SportsGame]] {
        var games = sports.expandedGames
        var lead = leadGameID
        if case .game(let id) = lifted { lead = id }
        if let index = games.firstIndex(where: { $0.id == lead }) {
            games.insert(games.remove(at: index), at: 0)
        }
        let alone = games.count % 2
        return (alone == 1 ? [[games[0]]] : [])
            + stride(from: alone, to: games.count, by: 2).map { Array(games[$0...].prefix(2)) }
    }

    static func gameHeight(hasPlay: Bool, catchUpCount: Int?) -> CGFloat {
        if let catchUpCount { return gameHeight + playHeight * CGFloat(max(1, catchUpCount)) }
        return gameHeight + (hasPlay ? playHeight : 0)
    }

    /// Fits the alert to a one- or two-line description.
    static func goalHeight(for description: String) -> CGFloat {
        let width = (description as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: alertPlaySize)
        ]).width
        return width > alertWidth - contentInset * 2 - 4 ? 122 : 107
    }
}

/// Something the compact island can show beside the camera.
enum CompactItem: Hashable {
    case music, artwork, transport, game(SportsGame.ID), team(SportsGame.ID, home: Bool), job, meeting, timer(paused: Bool)
    /// Shown for a moment in place of the right side.
    case level, device(wide: Bool)
    /// Do Not Disturb is on.
    case quiet

    static let endButtonWidth: CGFloat = 24

    var isTimer: Bool {
        if case .timer = self { return true }
        return false
    }

    var isLevel: Bool { self == .level }

    /// These can tighten up to clear the menu bar icon.
    var isFlexible: Bool {
        if case .game = self { return true }
        return isLevel
    }

    /// Pausing changes a timer's width but not its identity.
    var slot: CompactItem { isTimer ? .timer(paused: false) : self }

    var width: CGFloat {
        switch self {
        case .music: 88
        case .artwork: 51
        case .transport: 64
        case .game: 110
        case .team: 64
        case .job: 94
        case .meeting: 78
        case .level: 104
        case .quiet: 14
        case .device(let wide): wide ? 94 : 62
        case .timer(let paused): 62 + (paused ? Self.endButtonWidth : 0)
        }
    }
}

struct IslandView: View {
    @ObservedObject var spotify: Spotify
    @ObservedObject var sports: LiveSports
    @ObservedObject var calendar: MeetingCalendar
    @ObservedObject var timers: IslandTimers
    @ObservedObject var jobs: IslandJobs
    @ObservedObject var shelf: IslandShelf
    let clipboard: ClipboardHistory
    @ObservedObject var mirror: IslandMirror
    @ObservedObject var alerts: AlertCenter
    @ObservedObject var quiet: DoNotDisturb
    @ObservedObject var glances: SystemGlances
    @ObservedObject var devices: DeviceMonitor
    @ObservedObject var presentation: IslandPresentation
    let openSettings: () -> Void
    let openSports: () -> Void
    let openGame: (SportsGame, GamePage.Page) -> Void
    var toggleDashboardDetails: () -> Void = {}
    let setDashboardExpanded: (Bool) -> Void
    let setTimerSetup: (Bool) -> Void
    let setTyping: (Bool) -> Void
    let setUtility: (IslandPresentation.Utility?) -> Void
    let peekShelf: () -> Void
    let showDay: (AgendaDay) -> Void
    /// Unfolds an event's details in the calendar, or folds them.
    let toggleEvent: (String) -> Void
    let setCatchUpGame: (SportsGame.ID?) -> Void
    let togglePowerOptions: () -> Void
    let toggleQuiet: () -> Void
    let startQuiet: (DoNotDisturb.Length) -> Void
    let toggleHidden: () -> Void
    let dismissAlert: () -> Void
    let endTimer: () -> Void
    let hideIsland: () -> Void
    let quit: () -> Void
    @State private var shelfHover: Task<Void, Never>?
    @State private var hoveredGameID: SportsGame.ID?
    @State private var catchUpHover: Task<Void, Never>?
    /// Where the pointer was when a game last opened or closed.
    @State private var catchUpPointer = CGPoint.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum DashboardSection { case music, shelf, calendar, jobs, timer, games, nextGame, batteries, mirror }

    /// Spotify first, then the item that was urgent on opening, then the usual order.
    private var sections: [DashboardSection] {
        if presentation.utility == .mirror { return calendar.rows.isEmpty ? [.mirror] : [.calendar, .mirror] }
        var sections: [DashboardSection] = []
        if spotify.track != nil { sections.append(.music) }
        // Always in this one place: the nearest meeting or next event, or the whole day.
        if presentation.showsAll ? (!calendar.rows.isEmpty || calendar.next != nil || presentation.utility == .agenda) : !calendar.rows.isEmpty { sections.append(.calendar) }
        if !jobs.shown.isEmpty { sections.append(.jobs) }
        if presentation.showsTimer(timers) { sections.append(.timer) }
        if !sports.expandedGames.isEmpty { sections.append(.games) }
        let first: DashboardSection? = switch presentation.lifted {
        case .meeting: .calendar
        case .timer: .timer
        case .job: .jobs
        case .game: .games
        case nil: nil
        }
        if let first, let index = sections.firstIndex(of: first) {
            let section = sections.remove(at: index)
            sections.insert(section, at: sections.first == .music ? 1 : 0)
        }
        if presentation.showsAll, sports.nextGame != nil { sections.append(.nextGame) }
        if presentation.showsAll, glances.showsDevices, !devices.visible.isEmpty { sections.append(.batteries) }
        // Opens right above its icon, so it appears under the pointer and nothing above it moves.
        if presentation.utility == .shelf { sections.append(.shelf) }
        return sections
    }

    private func isHighlighted(_ item: UrgentItem) -> Bool {
        presentation.urgent == item && presentation.lifted != item && presentation.utility != .mirror
    }

    /// Everything is white until something on the bar is urgent; then the rest steps back.
    private func compactColor(_ item: CompactItem) -> Color {
        let urgent = (layout.leading + layout.trailing).first(where: isUrgent)
        return urgent == nil || urgent == item ? IslandStyle.text : IslandStyle.muted
    }

    private func isUrgent(_ item: CompactItem) -> Bool {
        switch (item, presentation.urgent) {
        case (.meeting, .meeting), (.timer, .timer): true
        case (.job, .job(let id)): jobs.foremost?.id == id
        case (.game(let shown), .game(let id)), (.team(let shown, _), .game(let id)): shown == id
        default: false
        }
    }

    private var layout: IslandPresentation.Layout { presentation.layout }
    private var compactMode: Bool { layout.mode == .compact }

    var body: some View {
        VStack(spacing: 0) {
            if layout.mode == .dashboard {
                HStack {
                    if presentation.utility != .mirror && !presentation.requiresFullDashboard {
                        CornerButton(icon: presentation.showsAll ? "chevron.up" : "chevron.down", isOn: false,
                                     label: presentation.showsAll ? "Show less" : "Show more",
                                     help: presentation.showsAll ? "Show active items only" : "Show all features",
                                     action: toggleDashboardDetails)
                            .frame(width: 36, height: layout.barHeight)
                            .padding(.leading, IslandPresentation.contentInset - 10)
                    }
                    if glances.showing == .level {
                        LevelGauge(level: glances.level)
                            .frame(width: CompactItem.level.width)
                            .padding(.leading, presentation.requiresFullDashboard ? IslandPresentation.contentInset : 0)
                            .transition(.opacity)
                    }
                    Spacer()
                    // Mirror already stays open until it's closed.
                    if presentation.utility != .mirror {
                        // Directly above the last two buttons in the bottom row.
                        HStack(spacing: 0) {
                            CornerButton(icon: "moon", isOn: quiet.isOn, isOpen: presentation.quietSetupOpen, label: "Do Not Disturb",
                                         help: quiet.isOn ? "\(quiet.summary). Click to turn it off." : quiet.summary,
                                         action: toggleQuiet)
                                .frame(width: 36, height: layout.barHeight)
                            CornerButton(icon: "pin", isOn: presentation.pinned, label: "Keep open",
                                         help: presentation.pinned ? "Unpin" : "Keep open") { presentation.pinned.toggle() }
                                .frame(width: 36, height: layout.barHeight)
                        }
                        .padding(.trailing, IslandPresentation.contentInset - 10)
                    }
                }
                .frame(height: layout.barHeight)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: glances.showing)
            } else {
                compactBar
            }
            if layout.idle && !layout.bareNotch {
                Capsule().fill(.white.opacity(0.24))
                    .frame(width: 18, height: 2)
                    .frame(height: 5)
                    .accessibilityHidden(true)
            }
            Group {
                switch layout.mode {
                case .compact:
                    EmptyView()
                case .alert:
                    if let alert = alerts.current {
                        alertContent(alert)
                            .id(alert.id)
                            .transition(.opacity.combined(with: .offset(y: -5)))
                    }
                case .dashboard:
                    VStack(spacing: IslandPresentation.sectionSpacing) {
                        if presentation.quietSetupOpen {
                            QuietSetup(start: startQuiet).transition(.opacity)
                        }
                        ForEach(sections, id: \.self) { section in
                            sectionContent(section)
                                .modifier(SectionRule(visible: (section != sections.first || presentation.quietSetupOpen)
                                    && section != .mirror))
                        }
                        if presentation.showsAll {
                            controls
                        }
                        if presentation.showsAll, presentation.hiddenOpen, presentation.utility != .mirror, !hiddenItems.isEmpty {
                            hiddenList
                        }
                        if presentation.showsAll && presentation.utility != .mirror {
                            QuickAskBar(ask: presentation.ask, editing: presentation.editingQuestion) { editing in
                                presentation.editingQuestion = editing
                                setTyping(editing)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .offset(y: -5)))
                }
            }
            .padding(.horizontal, IslandPresentation.contentInset)
            .padding(.bottom, IslandPresentation.bottomPadding)
            .frame(height: compactMode ? 0 : layout.contentHeight, alignment: .top)
            .clipped()
            .accessibilityHidden(compactMode)
            .allowsHitTesting(!compactMode)
        }
        .background {
            // Solid black in every state, so the open island still reads as part of the camera notch.
            let shell = NotchShell(shoulder: compactMode ? 9 : 13, radius: compactMode ? 13 : 25)
            shell.fill(layout.bareNotch ? Color.clear : Color.black)
                .overlay(alignment: .topLeading) { albumGlow }
                .clipShape(shell)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(width: layout.frame.width, height: layout.frame.height, alignment: .top)
        .offset(x: layout.frame.minX)
        .animation(presentation.animation, value: layout)
        // The backing window can grow or shrink without moving the notch on screen.
        .offset(x: -presentation.canvasFrame.minX)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(IslandStyle.text)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Match Island")
        .accessibilityAction(named: Text(layout.mode == .dashboard ? "Collapse dashboard" : "Expand dashboard")) {
            setDashboardExpanded(layout.mode != .dashboard)
        }
    }

    private var albumTint: Color { spotify.light?.tint ?? IslandStyle.text }

    /// Lights the player from its cover.
    @ViewBuilder private var albumGlow: some View {
        if let light = spotify.light, layout.mode == .dashboard, sections.first == .music {
            AlbumGlow(light: light)
                .id(ObjectIdentifier(light.glow))
                .opacity(spotify.track?.playing == true ? 0.62 : 0.28)
                // Centers the light on the cover.
                .offset(x: IslandPresentation.contentInset + IslandPresentation.musicHeight / 2 - 64,
                        y: layout.barHeight + presentation.quietSetupSpace + (IslandPresentation.musicHeight - AlbumGlow.size.height) / 2)
                .transition(.opacity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: spotify.track?.playing)
        }
    }

    private var compactBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: IslandPresentation.itemSpacing) {
                Spacer(minLength: 0)
                ForEach(layout.leading, id: \.slot) { item in
                    // In an alert, a level lines up with the content below it.
                    compactItem(item)
                        .frame(width: item.isLevel ? layout.leadingWing - IslandPresentation.contentInset : item.width)
                        .transition(.opacity)
                }
            }
            .frame(width: layout.leadingWing)

            Color.clear.frame(width: layout.cameraWidth)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            HStack(spacing: IslandPresentation.itemSpacing) {
                ForEach(layout.trailing, id: \.slot) { item in
                    // A score or level gives up space first, to clear the menu bar icon.
                    if item.isFlexible {
                        compactItem(item).frame(maxWidth: .infinity).transition(.opacity)
                    } else {
                        compactItem(item).frame(width: item.width).transition(.opacity)
                    }
                }
                // A finished timer has its own Dismiss button.
                if layout.mode == .alert, alerts.current?.kind != .timer {
                    Spacer(minLength: 0)
                    CloseButton(label: "Dismiss", action: dismissAlert).frame(width: 26, height: 26)
                }
            }
            .padding(.trailing, layout.trailingWing > 12 ? layout.scoreEdgeInset : 0)
            .frame(width: layout.trailingWing)
        }
        .frame(height: layout.barHeight)
    }

    @ViewBuilder private func compactItem(_ item: CompactItem) -> some View {
        switch item {
        case .music, .artwork:
            if let track = spotify.track {
                HStack(spacing: 4) {
                    compactArtwork(track)
                    if item == .music { compactPlayPause(track) }
                }
                .padding(.trailing, 10)
            }
        case .transport:
            if let track = spotify.track {
                HStack(spacing: 4) {
                    compactPlayPause(track)
                    compactPlaybackButton(.next, icon: "forward.fill", label: "Next track")
                }
                .padding(.leading, 8)
            }
        case .team(let id, let home):
            if let game = sports.barGames.first(where: { $0.id == id }) {
                let side = home ? game.home : game.away
                let score = side.score.map(String.init) ?? "–"
                HStack(spacing: 6) {
                    if home { TeamMark(team: side.team, size: 20) }
                    Text(score)
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isUrgent(item) ? IslandStyle.text : compactColor(item))
                        .contentTransition(.numericText())
                    if !home { TeamMark(team: side.team, size: 20) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(side.team.displayName), \(score)")
            }
        case .game(let id):
            if let game = sports.barGames.first(where: { $0.id == id }) {
                ViewThatFits(in: .horizontal) {
                    scoreStrip(game, crestSize: 20, scoreSize: 15)
                    scoreStrip(game, crestSize: 18, scoreSize: 14)
                    scoreStrip(game, crestSize: 16, scoreSize: 13)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(game.matchup), \(game.score)")
            }
        case .quiet:
            Image(systemName: "moon.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(IslandStyle.muted)
                .accessibilityLabel(quiet.summary)
        case .level:
            // Keeps the line clear of the bar's rounded corner.
            LevelGauge(level: glances.level).padding(.trailing, compactMode ? 9 : 0)
        case .device:
            let device = glances.device
            compactBadge(device.icon, device.text, color: device.isLow ? IslandStyle.live : IslandStyle.text)
                .lineLimit(1)
                .accessibilityLabel(device.label)
        case .job:
            if let job = jobs.foremost {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    compactBadge(job.icon, jobBadge(job, at: context.date), color: compactColor(item))
                        .lineLimit(1)
                        .accessibilityLabel("\(job.title), \(job.status(at: context.date))")
                }
            }
        case .meeting:
            if let meeting = calendar.meeting {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    compactBadge("calendar", meeting.countdown(at: context.date), color: compactColor(item))
                        .accessibilityLabel("\(meeting.title), \(meeting.timing(at: context.date))")
                }
            } else if let current = calendar.current {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    compactBadge("calendar", current.timeLeft(at: context.date), color: compactColor(item))
                        .lineLimit(1)
                        .accessibilityLabel("\(current.title), \(current.remaining(at: context.date))")
                }
            }
        case .timer(let paused):
            if let session = timers.session {
                // The end button goes on the outside, so the time stays under the pointer.
                let onLeft = layout.leading.contains(item)
                HStack(spacing: 0) {
                    if paused, onLeft { endTimerButton(session) }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if session.finished {
                            compactBadge("checkmark.circle", "Done", color: compactColor(item))
                                .accessibilityLabel("\(session.kind.rawValue) complete")
                        } else {
                            Button(action: timers.togglePause) {
                                compactBadge(session.paused ? "play.fill" : session.kind.icon,
                                             session.countdown(at: context.date), color: compactColor(item))
                                    .frame(maxWidth: .infinity, minHeight: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(IslandIconButtonStyle())
                            .accessibilityLabel(session.paused ? "Resume \(session.kind.rawValue)" : "Pause \(session.kind.rawValue)")
                            .accessibilityValue(session.countdown(at: context.date))
                        }
                    }
                    if paused, !onLeft { endTimerButton(session) }
                }
            }
        }
    }

    private func endTimerButton(_ session: TimerSession) -> some View {
        CloseButton(label: "End \(session.kind.rawValue)", action: endTimer)
            .frame(width: CompactItem.endButtonWidth, height: 24)
            .transition(.opacity)
    }

    private func compactArtwork(_ track: Track) -> some View {
        Button(action: spotify.open) {
            HStack(spacing: 7) {
                cover(20)
                PlaybackBars(color: track.playing ? albumTint : IslandStyle.muted,
                             moving: track.playing && !reduceMotion)
                    .frame(width: PlaybackBars.size.width, height: PlaybackBars.size.height)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open Spotify, \(track.title)")
        .help("Open Spotify")
    }

    private func compactPlayPause(_ track: Track) -> some View {
        compactPlaybackButton(.toggle, icon: track.playing ? "pause.fill" : "play.fill",
                              label: track.playing ? "Pause Spotify" : "Play Spotify")
    }

    private func compactPlaybackButton(_ command: PlaybackCommand, icon: String, label: String) -> some View {
        Button { spotify.send(command) } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 27)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private func compactBadge(_ icon: String, _ text: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(color)
    }

    private func jobBadge(_ job: Job, at now: Date) -> String {
        if job.state == .working, jobs.shown.count > 1 { return "\(jobs.shown.count) running" }
        return job.source == .note ? "New" : job.status(at: now)
    }

    private func jobRow(_ job: Job, detailLines: Int = 1) -> some View {
        let choices = decisionChoices(for: job)
        return JobRow(job: job, open: choices == nil && jobs.canOpen(job) ? { jobs.open(job) } : nil,
                      detailLines: detailLines, choices: choices)
    }

    /// Allow and refuse for a tool asking to show jobs, or Allow and Deny for a permission request on the notch.
    private func decisionChoices(for job: Job) -> JobRow.Choices? {
        if let tool = job.approvalTool {
            return .init(allow: "Allow", refuse: "Don’t allow") { jobs.decide(tool, allow: $0) }
        }
        guard job.answerable else { return nil }
        return .init(allow: "Allow", refuse: "Deny") { jobs.answer(job, allow: $0) }
    }

    /// An urgent job goes first when the dashboard opens. The rest stay in the order they started.
    private var jobList: some View {
        var list = jobs.visible
        if case .job(let id) = presentation.lifted, let index = list.firstIndex(where: { $0.id == id }) {
            list.insert(list.remove(at: index), at: 0)
        }
        return VStack(spacing: IslandPresentation.jobSpacing) {
            ForEach(list) { job in
                jobRow(job)
                    .modifier(Highlight(active: isHighlighted(.job(job.id))))
                    .modifier(Closable(label: job.finished ? "Clear \(job.title)" : "Hide \(job.title). It keeps running.") {
                        jobs.hide(job)
                    })
            }
        }
    }

    private func meetingRow(_ meeting: UpcomingMeeting) -> some View {
        MeetingRow(meeting: meeting, isCurrent: calendar.current?.key == meeting.key, join: { calendar.join(meeting) },
                   open: { toggleEvent(meeting.key) })
    }

    private func timerRow(_ session: TimerSession) -> some View {
        TimerRow(session: session, pause: timers.togglePause,
                 extend: { timers.start(session.kind, minutes: 5) }, dismiss: timers.dismiss)
    }

    private func scoreStrip(_ game: SportsGame, crestSize: CGFloat, scoreSize: CGFloat) -> some View {
        HStack(spacing: 5) {
            TeamMark(team: game.home.team, size: crestSize)
            Text(game.score)
                .font(.system(size: scoreSize, weight: .semibold))
                .tracking(-0.4)
                .monospacedDigit()
                .foregroundStyle(compactColor(.game(game.id)))
                .contentTransition(.numericText())
                .fixedSize()
            TeamMark(team: game.away.team, size: crestSize)
        }
    }

    @ViewBuilder private func sectionContent(_ section: DashboardSection) -> some View {
        switch section {
        case .music:
            if let track = spotify.track { player(track) }
        case .shelf:
            ShelfPane(shelf: shelf, clipboard: clipboard, showsClipboard: $presentation.showsClipboard,
                      isReceiving: presentation.shelfReceiving)
        case .calendar:
            CalendarPane(calendar: calendar, activeOnly: !presentation.showsAll, isOpen: presentation.utility == .agenda, day: presentation.agendaDay,
                         expanded: presentation.openEvent, highlighted: isHighlighted(.meeting) ? calendar.rows.last?.key : nil,
                         showDay: showDay, toggle: toggleEvent)
        case .timer:
            if presentation.timerSetupOpen {
                TimerSetup(isTyping: presentation.isTyping && !presentation.editingQuestion, setTyping: { typing in
                    presentation.editingQuestion = false
                    setTyping(typing)
                }) { kind, minutes in
                    timers.start(kind, minutes: minutes)
                    setTimerSetup(false)
                }
            } else if let session = timers.session {
                timerRow(session).modifier(Highlight(active: isHighlighted(.timer)))
            }
        case .jobs: jobList
        case .games: scoreGrid
        case .nextGame:
            if let game = sports.nextGame {
                NextGameRow(game: game) { openGame(game, .summary) }
                    .modifier(Closable(label: "Hide \(game.matchup)", rowHeight: IslandPresentation.nextGameHeight) {
                        sports.dismissNextGame(game)
                    })
            }
        case .batteries:
            BatteryStrip(gauges: BatteryItem.gauges(for: devices.visible))
                .modifier(Closable(label: "Hide batteries", rowHeight: BatteryStrip.height, close: devices.hideVisible))
        case .mirror: MirrorPane(mirror: mirror, close: { setUtility(nil) })
        }
    }

    private var scoreGrid: some View {
        let rows = presentation.gameRows(sports)
        // Keeps the scroll bar at the edge, clear of the close buttons.
        let scrollBar: CGFloat = 12
        return ScrollView {
            VStack(spacing: IslandPresentation.gameSpacing) {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    HStack(alignment: .top, spacing: 2 * Closable.margin + 8) {
                        ForEach(row) { game in
                            gameCard(game, wide: row.count == 1)
                                .frame(maxWidth: .infinity)
                                .modifier(Highlight(active: isHighlighted(.game(game.id))))
                        }
                    }
                    .overlay {
                        if row.count == 2 {
                            IslandStyle.rule.frame(width: 1).padding(.vertical, 4).allowsHitTesting(false)
                        }
                    }
                    .modifier(SectionRule(visible: index > 0, spacing: IslandPresentation.gameSpacing))
                }
            }
            // Room for a highlight's edges and the close buttons, which the scroll view would otherwise clip.
            .padding(.horizontal, Closable.margin + Closable.outside)
            .padding(.trailing, scrollBar - Closable.outside)
            .padding(.vertical, Highlight.outset.height)
        }
        .scrollIndicators(.automatic)
        .frame(height: layout.sportsHeight + Highlight.outset.height * 2)
        .padding(.horizontal, -Closable.margin - Closable.outside)
        .padding(.trailing, -scrollBar + Closable.outside)
        .padding(.vertical, -Highlight.outset.height)
        .onDisappear {
            catchUpHover?.cancel()
            hoveredGameID = nil
        }
    }

    /// Shows recent plays once the pointer rests on a game. Passing over games changes nothing,
    /// and an open one stays open for the same moment, so rows don't shift along the way.
    private func gameHovered(_ game: SportsGame, _ hovering: Bool) {
        if hovering {
            hoveredGameID = game.id
        } else {
            // The next game may have reported the pointer first.
            guard hoveredGameID == game.id else { return }
            hoveredGameID = nil
        }
        let target = hovering && game.isLive ? game.id : nil
        catchUpHover?.cancel()
        guard target != presentation.catchUpGameID else { return }
        catchUpHover = Task {
            try? await Task.sleep(for: .seconds(0.6))
            // A row that slid under a still pointer wasn't chosen.
            while !Task.isCancelled, NSEvent.mouseLocation == catchUpPointer { try? await Task.sleep(for: .seconds(0.1)) }
            guard !Task.isCancelled else { return }
            catchUpPointer = NSEvent.mouseLocation
            setCatchUpGame(target)
        }
    }

    /// A game with a row to itself has room for team names and the whole play.
    private func gameCard(_ game: SportsGame, wide: Bool) -> some View {
        let play = sports.play(for: game)
        let hovering = presentation.catchUpGameID == game.id && game.isLive
        let recent = hovering ? sports.recentPlays(for: game) : nil
        let card = VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: wide ? 8 : 4) {
                TeamMark(team: game.home.team, size: 22)
                if wide { teamName(game.home, alignment: .leading) }
                teamScore(game.home)
                gameStatus(game)
                    .frame(maxWidth: wide ? 64 : .infinity)
                teamScore(game.away)
                if wide { teamName(game.away, alignment: .trailing) }
                TeamMark(team: game.away.team, size: 22)
            }
            .frame(height: IslandPresentation.gameHeight)
            if let recent {
                catchUp(recent, for: game, wide: wide)
            } else if let play {
                Group {
                    if wide { playLine(play.player, play.description) } else { shortPlayLine(play) }
                }
                    .help("\(play.player)\n\(play.description)")
            }
        }
        .frame(height: IslandPresentation.gameHeight(hasPlay: play != nil, catchUpCount: recent?.count), alignment: .top)
        .contentShape(Rectangle())

        return Button { if !game.isReplay { openGame(game, .summary) } } label: { card }
            .buttonStyle(CardButtonStyle())
            .accessibilityLabel("\(game.matchup), \(game.score), \(game.clock)")
            .accessibilityHint("Shows the box score and more")
            .accessibilityAction(named: Text(recent == nil ? "Show recent scoring plays" : "Hide recent scoring plays")) {
                if game.isLive { setCatchUpGame(recent == nil ? game.id : nil) }
            }
            .modifier(Closable(label: game.isReplay ? "Close this replay" : "Stop following this game", inside: 6,
                               rowHeight: IslandPresentation.gameHeight, hoverChanged: { hovering in
                gameHovered(game, hovering)
            }, starred: game.isLive && !game.isReplay ? sports.isStarred(game) : nil,
               toggleStar: { sports.toggleStar(game) }) { sports.hide(game) })
    }

    private func teamName(_ side: GameSide, alignment: Alignment) -> some View {
        Text(side.team.scoreName)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: alignment)
    }

    private func teamScore(_ side: GameSide) -> some View {
        Text(side.score.map(String.init) ?? "–")
            .font(.system(size: 18, weight: .bold, design: .rounded))
            .monospacedDigit()
            .minimumScaleFactor(0.8)
            .lineLimit(1)
            .frame(width: 34)
            .contentTransition(.numericText())
    }

    private func gameStatus(_ game: SportsGame) -> some View {
        let delayed = sports.unavailableLeagues.contains(game.league.id)
        let clock = game.clock.isEmpty ? (game.isLive ? "Live" : "Final") : game.clock
        let status = game.isReplay ? "Replay" : (delayed ? "Feed delayed" : clock)
        return Text(status.replacingOccurrences(of: " - ", with: "\n"))
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .foregroundStyle(game.isLive && !delayed ? IslandStyle.live : IslandStyle.muted)
            .frame(maxWidth: .infinity)
            .help(game.league.name + " · " + clock)
    }

    private func playLine(_ player: String, _ detail: String, trailing: String? = nil) -> some View {
        HStack(spacing: 6) {
            Text(player).fontWeight(.medium).foregroundStyle(IslandStyle.text).layoutPriority(1)
            Text(detail).foregroundStyle(IslandStyle.muted).truncationMode(.tail)
            if let trailing {
                Spacer(minLength: 6)
                Text(trailing).foregroundStyle(IslandStyle.muted).fixedSize()
            }
        }
        .font(IslandStyle.caption)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: IslandPresentation.playHeight, alignment: .bottom)
        .accessibilityElement(children: .combine)
    }

    /// Half a row rarely fits a whole play, so it keeps the scorer and the time rather than cutting it off.
    private func shortPlayLine(_ play: ScoringPlay) -> some View {
        let time = play.description.components(separatedBy: " · ").last.flatMap { last in
            last.count <= 12 && last.first?.isNumber == true && last != play.description ? last : nil
        }
        return ViewThatFits(in: .horizontal) {
            playLine(play.player, play.description)
            playLine(play.player, time ?? "")
        }
    }

    private func catchUp(_ plays: [TimedScoringPlay], for game: SportsGame, wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if plays.isEmpty {
                let hasScore = (game.home.score ?? 0) + (game.away.score ?? 0) > 0
                playLine("", hasScore ? "Play details aren’t available yet." : "No scoring plays yet.")
            }
            ForEach(plays.indices, id: \.self) { index in
                let play = plays[index]
                let trailing = [play.team, play.time].filter { !$0.isEmpty }.joined(separator: "  ")
                if wide {
                    playLine(play.player, play.action, trailing: trailing)
                } else {
                    ViewThatFits(in: .horizontal) {
                        playLine(play.player, play.action, trailing: trailing)
                        playLine(play.player, "", trailing: trailing)
                    }
                    .help("\(play.player)\n\(play.action)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent scoring plays")
    }

    @ViewBuilder private func alertContent(_ alert: IslandAlert) -> some View {
        switch alert {
        case .meeting(let meeting):
            VStack(spacing: IslandPresentation.jobSpacing) {
                ForEach(calendar.startingWith(meeting), id: \.key) { meeting in
                    meetingRow(meeting)
                }
            }
        case .ending(let meeting, let next): EndingRow(meeting: meeting, next: next) { showDay(.today) }
        case .timer(let session): timerRow(session)
        case .job(let job): jobRow(job, detailLines: 2)
        case .goal(let moment):
            Button { if !moment.game.isReplay { openGame(moment.game, .summary) } } label: {
                scoreAlert(moment).contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityHint("Shows the box score and more")
        case .pregame(let notice):
            Button { openGame(notice.game, notice.kind == .lineups ? .lineups : .summary) } label: {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    matchAlert(notice.game, center: notice.game.startsAt.formatted(date: .omitted, time: .shortened),
                               caption: notice.game.league.name, title: notice.title(at: context.date),
                               detail: notice.detail(at: context.date))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityHint(notice.kind == .lineups ? "Shows the lineups" : "Shows more about the game")
        }
    }

    private func scoreAlert(_ moment: ScoreMoment) -> some View {
        matchAlert(moment.game, center: moment.game.score, caption: moment.game.isReplay ? "Replay" : moment.game.league.name,
                   title: moment.title, detail: moment.alertDetail)
    }

    private func matchAlert(_ game: SportsGame, center: String, caption: String, title: String, detail: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    TeamMark(team: game.home.team, size: 30)
                    alertName(game.home.team)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 0) {
                    Text(center)
                        // A start time is longer than a score.
                        .font(.system(size: game.state == "pre" ? 21 : 26, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .fixedSize()
                    Text(caption)
                        .font(IslandStyle.caption)
                        .foregroundStyle(IslandStyle.muted)
                        .fixedSize()
                }
                HStack(spacing: 7) {
                    alertName(game.away.team)
                    TeamMark(team: game.away.team, size: 30)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: 52)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(game.matchup), \(center)")
            VStack(spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: IslandPresentation.alertPlaySize))
                    .foregroundStyle(IslandStyle.muted)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 14)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: IslandPresentation.goalHeight(for: detail), alignment: .top)
    }

    private func alertName(_ team: SportsTeam) -> some View {
        Text(team.scoreName)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func player(_ track: Track) -> some View {
        HStack(spacing: 16) {
            Button(action: spotify.open) {
                cover(IslandPresentation.musicHeight)
                    .scaleEffect(track.playing ? 1 : 0.93)
                    .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.2), value: track.playing)
            }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Spotify, \(track.title)")
                .help("Open Spotify")

            VStack(alignment: .leading, spacing: 4) {
                Button(action: spotify.open) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 13))
                            .foregroundStyle(IslandStyle.muted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Spotify")

                SpotifyTimeline(track: track, tint: albumTint) { position in
                    spotify.seek(to: position, trackID: track.id)
                }
                .id(track.id)

                HStack(spacing: 18) {
                    playbackButton(.previous, icon: "backward.fill", label: "Previous track")
                    playbackButton(.toggle, icon: track.playing ? "pause.fill" : "play.fill",
                                   label: track.playing ? "Pause" : "Play")
                    playbackButton(.next, icon: "forward.fill", label: "Next track")
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: IslandPresentation.musicHeight)
    }

    private func cover(_ size: CGFloat) -> some View {
        Group {
            if let artwork = spotify.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
                    .id(ObjectIdentifier(artwork))
                    .transition(.opacity)
            } else {
                ZStack {
                    IslandStyle.fill
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.35, weight: .medium))
                        .foregroundStyle(IslandStyle.muted)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 40 ? 9 : 5))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: spotify.artwork)
        .accessibilityHidden(true)
    }

    private func playbackButton(_ command: PlaybackCommand, icon: String, label: String) -> some View {
        let primary = command == .toggle
        return Button { spotify.send(command) } label: {
            Image(systemName: icon)
                .font(.system(size: primary ? 22 : 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .iconButton(outset: CGSize(width: 9, height: 4))
        .accessibilityLabel(label)
        .help(label)
    }

    /// Tools on the left, app controls on the right.
    private var controls: some View {
        HStack(spacing: 4) {
            if presentation.enabled(.shelf) {
                quietButton(label: shelf.items.isEmpty ? "Shelf" : "Shelf, \(shelf.items.count) items",
                            active: presentation.utility == .shelf) {
                    shelfHover?.cancel()
                    if presentation.shelfPeeking {
                        presentation.shelfPeeking = false
                    } else {
                        setUtility(presentation.utility == .shelf ? nil : .shelf)
                    }
                } icon: {
                    Image(systemName: shelf.items.isEmpty ? "tray.and.arrow.down" : "tray.and.arrow.down.fill")
                }
                .onHover(perform: shelfIconHovered)
                .onDisappear { shelfHover?.cancel() }
            }
            if presentation.enabled(.mirror) {
                quietButton(label: "Mirror", active: presentation.utility == .mirror) {
                    setUtility(presentation.utility == .mirror ? nil : .mirror)
                } icon: {
                    MirrorIcon()
                }
            }
            if calendar.enabled {
                quietIcon("calendar", label: presentation.utility == .agenda ? "Close today’s schedule" : "Today’s schedule",
                          active: presentation.utility == .agenda) {
                    if presentation.utility == .agenda {
                        setUtility(nil)
                    } else {
                        // Once today is done, tomorrow is what's worth seeing.
                        let done = calendar.events(on: .today).isEmpty && !calendar.events(on: .tomorrow).isEmpty
                        showDay(done ? .tomorrow : .today)
                    }
                }
            }
            if presentation.enabled(.games) {
                quietIcon("sportscourt", label: "Sports", action: openSports)
            }
            // Last in its group, so the other tools stay put while a timer is running.
            if presentation.enabled(.timers) && timers.session == nil && presentation.utility != .mirror {
                quietIcon("timer", label: presentation.timerSetupOpen ? "Close timer setup" : "Start a timer",
                          active: presentation.timerSetupOpen) {
                    setTimerSetup(!presentation.timerSetupOpen)
                }
            }
            Spacer()
            if !hiddenItems.isEmpty, !presentation.powerOptionsOpen, presentation.utility != .mirror {
                Button(action: toggleHidden) {
                    HStack(spacing: 4) {
                        Text("Show \(hiddenItems.count) hidden")
                        Image(systemName: presentation.hiddenOpen ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(IslandStyle.muted)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IslandIconButtonStyle())
                .help(presentation.hiddenOpen ? "Close the list" : "See what’s hidden and restore it")
                Spacer()
            }
            if presentation.powerOptionsOpen {
                compactAction("Hide", label: "Hide Island", action: hideIsland)
                compactAction("Quit", label: "Quit Match Island", action: quit)
            } else {
                quietIcon("gearshape", label: "General Settings", action: openSettings)
            }
            quietIcon("power", label: presentation.powerOptionsOpen ? "Close power options" : "Power options",
                      active: presentation.powerOptionsOpen, action: togglePowerOptions)
        }
        // Lines up the icons, rather than their hover areas, with the content above.
        .padding(.horizontal, -7)
        .frame(height: IslandPresentation.controlsHeight)
    }

    private var hiddenItems: [HiddenItem] {
        HiddenItems.all(calendar: calendar, jobs: jobs, sports: sports, devices: devices, glances: glances)
    }

    /// Expands downward from the controls. Each closed thing has its own quiet way back.
    private var hiddenList: some View {
        let items = hiddenItems
        return VStack(spacing: IslandPresentation.hiddenSpacing) {
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 12))
                        .foregroundStyle(IslandStyle.muted)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    QuietTextButton(title: "Restore", small: true) {
                        // Restoring the last one closes the list, so it doesn't reopen by itself later.
                        if items.count == 1 { presentation.hiddenOpen = false }
                        item.restore()
                    }
                    .help("Restore \(item.title)")
                }
                .frame(height: IslandPresentation.hiddenRowHeight)
            }
        }
        .modifier(SectionRule(visible: true))
        .transition(.opacity)
    }

    /// Opens the Shelf once the pointer rests on its icon. Passing over it does nothing,
    /// and Mirror stays open until it's closed on purpose.
    private func shelfIconHovered(_ hovering: Bool) {
        shelfHover?.cancel()
        guard hovering, presentation.utility == nil else { return }
        shelfHover = Task {
            try? await Task.sleep(for: .seconds(0.2))
            if !Task.isCancelled, layout.mode == .dashboard, presentation.utility == nil { peekShelf() }
        }
    }

    private func compactAction(_ title: String, label: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(UtilityButtonStyle())
            .accessibilityLabel(label)
            .help(label)
    }

    private func quietIcon(_ icon: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        quietButton(label: label, active: active, action: action) { Image(systemName: icon) }
    }

    private func quietButton(label: String, active: Bool, action: @escaping () -> Void,
                             @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            icon()
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? IslandStyle.text : IslandStyle.muted)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        // Meets its neighbors, and reaches into the gaps above and below.
        .iconButton(active: active, outset: CGSize(width: 2, height: 7))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .help(label)
    }
}

/// Something closed from the island, with the way to bring it back.
struct HiddenItem: Identifiable {
    let id: String
    let title: String
    let restore: () -> Void
}

/// Everything closed from the island, in the order the list shows it.
@MainActor
enum HiddenItems {
    static func all(calendar: MeetingCalendar, jobs: IslandJobs, sports: LiveSports,
                    devices: DeviceMonitor, glances: SystemGlances) -> [HiddenItem] {
        var items: [HiddenItem] = []
        for meeting in calendar.hiddenMeetings {
            items.append(HiddenItem(id: "meeting:\(meeting.key)", title: meeting.title) { calendar.showHidden(meeting) })
        }
        for job in jobs.hiddenJobs {
            items.append(HiddenItem(id: "job:\(job.id)", title: job.title) { jobs.showHidden(job) })
        }
        for game in sports.hiddenGames {
            items.append(HiddenItem(id: "game:\(game.id)", title: game.matchup) { sports.showHidden(game) })
        }
        if let game = sports.closedNext {
            items.append(HiddenItem(id: "next:\(game.id)", title: game.matchup) { sports.reopenClosedNext() })
        }
        // Batteries close together, so they come back together.
        if glances.showsDevices, !devices.hiddenItems.isEmpty {
            items.append(HiddenItem(id: "batteries", title: "Batteries") { devices.showHiddenItems() })
        }
        return items
    }
}

/// Marks something that became urgent while the dashboard was open, without moving it.
private struct CloseButton: View {
    let label: String
    /// Extra room to click on either side of the icon.
    var reach = EdgeInsets()
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(hovering ? IslandStyle.text : IslandStyle.faint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(reach)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct StarButton: View {
    let starred: Bool
    var reach = EdgeInsets()
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: starred ? "star.fill" : "star")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(hovering ? IslandStyle.text : (starred ? IslandStyle.muted : IslandStyle.faint))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(reach)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Show in the small island")
        .accessibilityAddTraits(starred ? .isSelected : [])
        .help(starred ? "Remove from the small island" : "Show in the small island")
    }
}

/// How long to stay quiet. The buttons end under the moon that opened them.
private struct QuietSetup: View {
    let start: (DoNotDisturb.Length) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text("Do Not Disturb").fixedSize()
            Spacer(minLength: 0)
            ForEach(DoNotDisturb.Length.allCases, id: \.self) { length in
                Button(length.title) { start(length) }.fixedSize()
            }
        }
        .font(.system(size: 12, weight: .medium))
        .buttonStyle(UtilityButtonStyle())
        .frame(height: IslandPresentation.quietSetupHeight)
    }
}

/// A switch in the top corner that fills in while it's on.
private struct CornerButton: View {
    let icon: String
    let isOn: Bool
    var isOpen = false
    let label: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isOn ? "\(icon).fill" : icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isOn || isOpen || hovering ? IslandStyle.text : IslandStyle.faint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.001))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(help)
    }
}

/// Shows a small close button in the margin while the pointer is on a row, so nothing in the row moves.
struct Closable: ViewModifier {
    static let margin: CGFloat = 16
    /// How far past the margin the buttons can be clicked. Two of these fill the gap between paired games.
    static let outside: CGFloat = 4
    let label: String
    /// How far into the row they can be clicked. Only for rows without a button of their own there.
    var inside: CGFloat = 0
    var rowHeight = IslandPresentation.activityHeight
    var hoverChanged: (Bool) -> Void = { _ in }
    /// Whether the row is starred, if it can be.
    var starred: Bool?
    var toggleStar: () -> Void = {}
    let close: () -> Void
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, Self.margin + Self.outside)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if hovering {
                    CloseButton(label: label, reach: EdgeInsets(top: 0, leading: inside, bottom: 0, trailing: Self.outside), action: close)
                        .frame(width: inside + Self.margin + Self.outside, height: rowHeight)
                }
            }
            .overlay(alignment: .topLeading) {
                // A chosen game keeps its star, so it's clear which ones the small island shows.
                if let starred, starred || hovering {
                    StarButton(starred: starred, reach: EdgeInsets(top: 0, leading: Self.outside, bottom: 0, trailing: inside), action: toggleStar)
                        .frame(width: Self.outside + Self.margin + inside, height: rowHeight)
                }
            }
            .onHover {
                hovering = $0
                hoverChanged($0)
            }
            .padding(.horizontal, -Self.margin - Self.outside)
            .accessibilityAction(named: Text(label), close)
    }
}

struct Highlight: ViewModifier {
    static let outset = CGSize(width: 9, height: 5)
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 9)
                    .fill(.white.opacity(active ? 0.14 : 0))
                    .padding(.horizontal, -Self.outset.width)
                    .padding(.vertical, -Self.outset.height)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: active)
    }
}

/// A hairline centered in the gap above a section.
private struct SectionRule: ViewModifier {
    let visible: Bool
    var spacing = IslandPresentation.sectionSpacing

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if visible {
                IslandStyle.rule.frame(height: 1).offset(y: -(spacing + 1) / 2)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Track the mouse in the nonactivating panel without taking keyboard focus.
struct SpotifyScrubber: NSViewRepresentable {
    static let targetHeight: CGFloat = 24
    let duration: TimeInterval
    let hover: (Bool) -> Void
    let preview: (TimeInterval?) -> Void
    let seek: (TimeInterval) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.control = self }

    final class Surface: NSView {
        var control: SpotifyScrubber?
        private var active: SpotifyScrubber?

        private var hoverArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            guard hoverArea?.rect != bounds else { return }
            if let hoverArea { removeTrackingArea(hoverArea) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            hoverArea = area
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard bounds.contains(convert(point, from: superview)) else { return nil }
            return super.hitTest(point)
        }

        override func mouseEntered(with event: NSEvent) { control?.hover(true) }
        override func mouseExited(with event: NSEvent) { control?.hover(false) }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func position(_ event: NSEvent, in control: SpotifyScrubber) -> TimeInterval {
            let point = convert(event.locationInWindow, from: nil)
            let fraction = (point.x - bounds.minX) / max(1, bounds.width)
            return min(1, max(0, fraction)) * control.duration
        }

        override func mouseDown(with event: NSEvent) {
            guard let control, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            active = control
            control.preview(position(event, in: control))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let active else { return }
            active.preview(position(event, in: active))
        }

        override func mouseUp(with event: NSEvent) {
            guard let active else { return }
            self.active = nil
            active.seek(position(event, in: active))
            active.preview(nil)
        }
    }
}

private struct SpotifyTimeline: View {
    let track: Track
    let tint: Color
    let seek: (TimeInterval) -> Void
    @State private var dragPosition: TimeInterval?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Thickens under the pointer to show it can be dragged.
    private var barHeight: CGFloat { hovering || dragPosition != nil ? 6 : 3 }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !track.playing || dragPosition != nil)) { _ in
            let elapsed = dragPosition ?? track.elapsed
            VStack(spacing: 1) {
                GeometryReader { geometry in
                    let inset: CGFloat = 0
                    let width = max(1, geometry.size.width - inset * 2)
                    let fill = track.duration > 0 ? width * elapsed / track.duration : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.17))
                            .frame(width: width, height: barHeight)
                        Capsule().fill(track.playing || dragPosition != nil ? tint : IslandStyle.muted)
                            .frame(width: fill, height: barHeight)
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: barHeight)
                    .padding(.horizontal, inset)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .overlay {
                        if track.duration > 0 {
                            SpotifyScrubber(duration: track.duration, hover: { hovering = $0 },
                                            preview: { dragPosition = $0 }, seek: seek)
                        }
                    }
                }
                .frame(height: SpotifyScrubber.targetHeight)
                // Keep the bar centered and the time labels in their original positions.
                .padding(.vertical, (16 - SpotifyScrubber.targetHeight) / 2)

                HStack {
                    Text(timestamp(elapsed))
                    Spacer()
                    Text(timestamp(track.duration))
                }
                .font(.system(size: 10)).monospacedDigit()
                .foregroundStyle(IslandStyle.muted)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Spotify playback position")
            .accessibilityValue("\(timestamp(elapsed)) of \(timestamp(track.duration))")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: seek(elapsed + 10)
                case .decrement: seek(elapsed - 10)
                @unknown default: break
                }
            }
        }
    }

    private func timestamp(_ seconds: TimeInterval) -> String {
        let seconds = Int(max(0, seconds))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct NotchShell: Shape, Equatable {
    var shoulder: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(shoulder, radius) }
        set { shoulder = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let inset = min(shoulder, w / 4)
        let r = min(radius, (w - 2 * inset) / 2, max(0, h - inset))
        return Path { path in
            path.move(to: .zero)
            path.addLine(to: CGPoint(x: w, y: 0))
            path.addQuadCurve(to: CGPoint(x: w - inset, y: inset), control: CGPoint(x: w - inset, y: 0))
            path.addLine(to: CGPoint(x: w - inset, y: h - r))
            path.addQuadCurve(to: CGPoint(x: w - inset - r, y: h), control: CGPoint(x: w - inset, y: h))
            path.addLine(to: CGPoint(x: inset + r, y: h))
            path.addQuadCurve(to: CGPoint(x: inset, y: h - r), control: CGPoint(x: inset, y: h))
            path.addLine(to: CGPoint(x: inset, y: inset))
            path.addQuadCurve(to: .zero, control: CGPoint(x: inset, y: 0))
            path.closeSubpath()
        }
    }
}
