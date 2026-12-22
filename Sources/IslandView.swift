import SwiftUI

@MainActor
final class IslandPresentation: ObservableObject {
    enum Mode {
        case compact, alert, dashboard
    }

    enum Utility { case shelf, mirror }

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
        var showsJobs = false

        var barFrame: CGRect {
            CGRect(x: frame.minX, y: frame.maxY - barHeight, width: frame.width, height: barHeight)
        }

        var musicControlsCenter: CGFloat {
            leadingWing - IslandPresentation.musicWingWidth / 2 + 5
        }

        var musicControlsFrame: CGRect {
            CGRect(x: frame.minX + musicControlsCenter - IslandPresentation.musicControlsWidth / 2,
                   y: barFrame.minY, width: IslandPresentation.musicControlsWidth, height: barHeight)
        }

        var timerControlFrame: CGRect {
            CGRect(x: frame.maxX - scoreEdgeInset - IslandPresentation.badgeWidth,
                   y: barFrame.minY, width: IslandPresentation.badgeWidth, height: barHeight)
        }
    }

    static let visibilityKey = "island.visible"
    static let transitionDuration = 0.3
    nonisolated static let musicControlsWidth: CGFloat = 78
    nonisolated static let musicWingWidth: CGFloat = 108
    nonisolated static let badgeWidth: CGFloat = 62
    nonisolated static let jobBadgeWidth: CGFloat = 94
    @Published var isVisible = UserDefaults.standard.object(forKey: visibilityKey) as? Bool ?? true
    @Published var powerOptionsOpen = false
    @Published var timerSetupOpen = false
    @Published var settingsSection: IslandSettings.Section = .general
    @Published var followingPath: [FollowingRoute] = []
    @Published var catchUpGameID: SportsGame.ID?
    @Published var utility: Utility?
    @Published var shelfReceiving = false
    /// What needs attention now. Emphasized in the compact bar, or in place while the dashboard is open.
    @Published var urgent: UrgentItem?
    /// Chosen when the dashboard opens and fixed until it closes, so nothing moves under the pointer.
    @Published var lifted: UrgentItem?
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
        animation = animated ? .timingCurve(0.22, 1, 0.36, 1, duration: Self.transitionDuration) : nil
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
    static let shelfHeight: CGFloat = 108
    static let mirrorHeight: CGFloat = 270
    static let gameHeight: CGFloat = 42
    static let playHeight: CGFloat = 22
    static let gameSpacing: CGFloat = 17
    static let alertPlaySize: CGFloat = 12
    static let jobDetailSize: CGFloat = 11
    static let jobSpacing: CGFloat = 10

    /// Fits the alert to a one- or two-line request or result.
    static func jobAlertHeight(for detail: String?) -> CGFloat {
        let width = ((detail ?? "") as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: jobDetailSize)
        ]).width
        // Leaves out the icon and the Open button.
        return width > alertWidth - contentInset * 2 - 98 ? 50 : activityHeight
    }

    static func jobsHeight(_ count: Int) -> CGFloat {
        CGFloat(count) * activityHeight + CGFloat(max(0, count - 1)) * jobSpacing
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

struct IslandView: View {
    @ObservedObject var spotify: Spotify
    @ObservedObject var sports: LiveSports
    @ObservedObject var calendar: MeetingCalendar
    @ObservedObject var timers: IslandTimers
    @ObservedObject var jobs: IslandJobs
    @ObservedObject var shelf: IslandShelf
    @ObservedObject var mirror: IslandMirror
    @ObservedObject var alerts: AlertCenter
    @ObservedObject var presentation: IslandPresentation
    let openSettings: () -> Void
    let openSports: () -> Void
    let setDashboardExpanded: (Bool) -> Void
    let setTimerSetup: (Bool) -> Void
    let setUtility: (IslandPresentation.Utility?) -> Void
    let setCatchUpGame: (SportsGame.ID?) -> Void
    let togglePowerOptions: () -> Void
    let hideIsland: () -> Void
    let quit: () -> Void

    private var idle: Bool {
        spotify.track == nil && sports.displayedGame == nil && calendar.meeting == nil && timers.session == nil
            && jobs.jobs.isEmpty
    }

    private enum DashboardSection { case music, shelf, meeting, jobs, timer, games, mirror }

    /// The usual order, with the item that was urgent on opening moved to the top.
    private var sections: [DashboardSection] {
        if presentation.utility == .mirror { return calendar.meeting == nil ? [.mirror] : [.meeting, .mirror] }
        var sections: [DashboardSection] = []
        if spotify.track != nil { sections.append(.music) }
        if presentation.utility == .shelf { sections.append(.shelf) }
        if calendar.meeting != nil { sections.append(.meeting) }
        if !jobs.jobs.isEmpty { sections.append(.jobs) }
        if presentation.timerSetupOpen || timers.session != nil { sections.append(.timer) }
        if !sports.expandedGames.isEmpty { sections.append(.games) }
        let first: DashboardSection? = switch presentation.lifted {
        case .meeting: .meeting
        case .timer: .timer
        case .job: .jobs
        case .game: .games
        case nil: nil
        }
        if let first, let index = sections.firstIndex(of: first) {
            sections.insert(sections.remove(at: index), at: 0)
        }
        return sections
    }

    private func isHighlighted(_ item: UrgentItem) -> Bool {
        presentation.urgent == item && presentation.lifted != item && presentation.utility != .mirror
    }

    /// Everything is white until something is urgent; then the rest steps back.
    private func compactColor(_ item: UrgentItem) -> Color {
        presentation.urgent == nil || presentation.urgent == item ? IslandStyle.text : IslandStyle.muted
    }
    private var layout: IslandPresentation.Layout { presentation.layout }
    private var compactMode: Bool { layout.mode == .compact }

    var body: some View {
        VStack(spacing: 0) {
            if layout.mode == .dashboard {
                Color.clear.frame(height: layout.barHeight).accessibilityHidden(true)
            } else {
                compactBar
            }
            if idle && compactMode {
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
                        ForEach(sections, id: \.self) { section in
                            sectionContent(section)
                                .modifier(SectionRule(visible: section != sections.first && section != .mirror))
                        }
                        controls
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
            NotchShell(shoulder: compactMode ? 9 : 13, radius: compactMode ? 13 : 25)
                .fill(.black)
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

    private var compactBar: some View {
        HStack(spacing: 0) {
            Group {
                if let track = spotify.track {
                    HStack(spacing: 4) {
                        Button(action: spotify.open) {
                            HStack(spacing: 5) {
                                cover(20)
                                TimelineView(.animation(minimumInterval: 0.25, paused: !track.playing)) { _ in
                                    progress(track, height: 2)
                                }
                                .frame(width: 15)
                            }
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open Spotify, \(track.title)")
                        .help("Open Spotify")

                        Button { spotify.send(.toggle) } label: {
                            Image(systemName: track.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 27)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(IslandIconButtonStyle())
                        .accessibilityLabel(track.playing ? "Pause Spotify" : "Play Spotify")
                    }
                    .frame(width: IslandPresentation.musicControlsWidth)
                    .offset(x: layout.musicControlsCenter - layout.leadingWing / 2)
                }
            }
            .frame(width: layout.leadingWing)

            Color.clear.frame(width: layout.cameraWidth)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            HStack(spacing: 0) {
                if compactMode {
                    if let game = sports.displayedGame {
                        ViewThatFits(in: .horizontal) {
                            scoreStrip(game, crestSize: 20, scoreSize: 15)
                            scoreStrip(game, crestSize: 18, scoreSize: 14)
                            scoreStrip(game, crestSize: 16, scoreSize: 13)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(game.matchup), \(game.score)")
                    }
                    if layout.showsJobs, let job = jobs.foremost {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            compactBadge(job.icon, jobBadge(job, at: context.date), color: compactColor(.job(job.id)))
                                .lineLimit(1)
                                .accessibilityLabel("\(job.title), \(job.status(at: context.date))")
                        }
                        .frame(width: IslandPresentation.jobBadgeWidth)
                    }
                    if let meeting = calendar.meeting {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            compactBadge("calendar", meeting.countdown(at: context.date), color: compactColor(.meeting))
                                .accessibilityLabel("\(meeting.title), \(meeting.countdown(at: context.date))")
                        }
                        .frame(width: IslandPresentation.badgeWidth)
                    }
                    if let session = timers.session {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            if session.finished {
                                compactBadge("checkmark.circle", "Done", color: compactColor(.timer))
                                    .accessibilityLabel("\(session.kind.rawValue) complete")
                            } else {
                                Button(action: timers.togglePause) {
                                    compactBadge(session.paused ? "pause.fill" : session.kind.icon,
                                                 session.countdown(at: context.date), color: compactColor(.timer))
                                        .frame(maxWidth: .infinity, minHeight: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(IslandIconButtonStyle())
                                .accessibilityLabel(session.paused ? "Resume \(session.kind.rawValue)" : "Pause \(session.kind.rawValue)")
                                .accessibilityValue(session.countdown(at: context.date))
                            }
                        }
                        .frame(width: IslandPresentation.badgeWidth)
                    }
                }
            }
            .padding(.trailing, layout.trailingWing > 12 ? layout.scoreEdgeInset : 0)
            .frame(width: layout.trailingWing)
        }
        .frame(height: layout.barHeight)
    }

    private func compactBadge(_ icon: String, _ text: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(color)
    }

    private func jobBadge(_ job: Job, at now: Date) -> String {
        if job.state == .working, jobs.jobs.count > 1 { return "\(jobs.jobs.count) running" }
        return job.source == .note ? "New" : job.status(at: now)
    }

    private func jobRow(_ job: Job, detailLines: Int = 1) -> some View {
        JobRow(job: job, open: jobs.canOpen(job) ? { jobs.open(job) } : nil, detailLines: detailLines)
    }

    /// An urgent job goes first when the dashboard opens. The rest stay in the order they started.
    private var jobList: some View {
        var list = jobs.visible
        if case .job(let id) = presentation.lifted, let index = list.firstIndex(where: { $0.id == id }) {
            list.insert(list.remove(at: index), at: 0)
        }
        return VStack(spacing: IslandPresentation.jobSpacing) {
            ForEach(list) { job in
                jobRow(job).modifier(Highlight(active: isHighlighted(.job(job.id))))
            }
        }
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
            ShelfPane(shelf: shelf, isReceiving: presentation.shelfReceiving)
        case .meeting:
            if let meeting = calendar.meeting {
                MeetingRow(meeting: meeting) { calendar.join(meeting) }
                    .modifier(Highlight(active: isHighlighted(.meeting)))
            }
        case .timer:
            if presentation.timerSetupOpen {
                TimerSetup { kind, minutes in
                    timers.start(kind, minutes: minutes)
                    setTimerSetup(false)
                }
            } else if let session = timers.session {
                timerRow(session).modifier(Highlight(active: isHighlighted(.timer)))
            }
        case .jobs: jobList
        case .games: scoreStack
        case .mirror: MirrorPane(mirror: mirror, close: { setUtility(nil) })
        }
    }

    /// A game that scored just before the dashboard opened goes first.
    private var orderedGames: [SportsGame] {
        var games = sports.expandedGames
        if case .game(let id) = presentation.lifted, let index = games.firstIndex(where: { $0.id == id }) {
            games.insert(games.remove(at: index), at: 0)
        }
        return games
    }

    private var scoreStack: some View {
        let games = orderedGames
        return ScrollView {
            VStack(spacing: IslandPresentation.gameSpacing) {
                ForEach(games) { game in
                    gameRow(game)
                        .modifier(Highlight(active: isHighlighted(.game(game.id))))
                        .modifier(SectionRule(visible: games.first?.id != game.id,
                                              spacing: IslandPresentation.gameSpacing))
                }
            }
            // Room for a highlight's edges, which the scroll view would otherwise clip.
            .padding(.horizontal, Highlight.outset.width)
            .padding(.vertical, Highlight.outset.height)
        }
        .scrollIndicators(.automatic)
        .frame(height: layout.sportsHeight + Highlight.outset.height * 2)
        .padding(.horizontal, -Highlight.outset.width)
        .padding(.vertical, -Highlight.outset.height)
    }

    private func gameRow(_ game: SportsGame) -> some View {
        let play = sports.play(for: game)
        let hovering = presentation.catchUpGameID == game.id && game.isLive
        let recent = hovering ? sports.recentPlays(for: game) : nil
        let card = VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                VStack(spacing: 4) {
                    teamLine(game.home)
                    teamLine(game.away)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(game.matchup), \(game.score)")
                gameStatus(game, hovering: hovering)
                    .frame(width: 96, alignment: .trailing)
            }
            .frame(height: IslandPresentation.gameHeight)
            if let recent {
                catchUp(recent, for: game)
            } else if let play {
                playLine(play.player, play.description)
                    .help("\(play.player)\n\(play.description)")
            }
        }
        .frame(height: IslandPresentation.gameHeight(hasPlay: play != nil, catchUpCount: recent?.count), alignment: .top)
        .contentShape(Rectangle())

        return Group {
            if game.isLive {
                card
                    .onHover { hovering in
                        if hovering {
                            setCatchUpGame(game.id)
                        } else if presentation.catchUpGameID == game.id {
                            setCatchUpGame(nil)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(game.matchup)
                    .accessibilityAction(named: Text(recent == nil ? "Show recent scoring plays" : "Hide recent scoring plays")) {
                        setCatchUpGame(recent == nil ? game.id : nil)
                    }
                    .accessibilityAction(named: Text("Stop following")) {
                        if !game.isReplay { sports.stopFollowing(game) }
                    }
            } else {
                card
            }
        }
    }

    private func teamLine(_ side: GameSide) -> some View {
        HStack(spacing: 8) {
            TeamMark(team: side.team, size: 18)
            Text(side.team.scoreName)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(side.score.map(String.init) ?? "–")
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .frame(height: 19)
    }

    /// The clock, with the league below it. Hovering swaps the league for Unfollow.
    private func gameStatus(_ game: SportsGame, hovering: Bool) -> some View {
        let delayed = sports.unavailableLeagues.contains(game.league.id)
        return VStack(alignment: .trailing, spacing: 4) {
            Text(game.clock.isEmpty ? (game.isLive ? "Live" : "Final") : game.clock)
                .foregroundStyle(game.isLive && !delayed ? IslandStyle.live : IslandStyle.muted)
                .frame(height: 19)
            if hovering && !game.isReplay {
                Button("Unfollow") { sports.stopFollowing(game) }
                    .buttonStyle(.plain)
                    .foregroundStyle(IslandStyle.text)
                    .underline()
                    .frame(height: 19)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Stop following \(game.matchup)")
                    .help("Stop following this game")
            } else {
                Text(game.isReplay ? "Replay" : (delayed ? "Feed delayed" : game.league.name))
                    .foregroundStyle(IslandStyle.muted)
                    .frame(height: 19)
            }
        }
        .font(IslandStyle.caption)
        .lineLimit(1)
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
        // Lines up with the team names above.
        .padding(.leading, 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: IslandPresentation.playHeight, alignment: .bottom)
        .accessibilityElement(children: .combine)
    }

    private func catchUp(_ plays: [TimedScoringPlay], for game: SportsGame) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if plays.isEmpty {
                let hasScore = (game.home.score ?? 0) + (game.away.score ?? 0) > 0
                playLine("", hasScore ? "Play details aren’t available yet." : "No scoring plays yet.")
            }
            ForEach(plays.indices, id: \.self) { index in
                let play = plays[index]
                playLine(play.player, play.action,
                         trailing: [play.team, play.time].filter { !$0.isEmpty }.joined(separator: "  "))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent scoring plays")
    }

    @ViewBuilder private func alertContent(_ alert: IslandAlert) -> some View {
        switch alert {
        case .meeting(let meeting): MeetingRow(meeting: meeting) { calendar.join(meeting) }
        case .timer(let session): timerRow(session)
        case .job(let job): jobRow(job, detailLines: 2)
        case .goal(let moment): scoreAlert(moment)
        }
    }

    private func scoreAlert(_ moment: ScoreMoment) -> some View {
        let game = moment.game
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    TeamMark(team: game.home.team, size: 30)
                    alertName(game.home.team)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 0) {
                    Text(game.score)
                        .font(.system(size: 26, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .fixedSize()
                    Text(game.isReplay ? "Replay" : game.league.name)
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
            .accessibilityLabel("\(game.matchup), \(game.score)")
            VStack(spacing: 2) {
                Text(moment.title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(moment.alertDetail)
                    .font(.system(size: IslandPresentation.alertPlaySize))
                    .foregroundStyle(IslandStyle.muted)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.center)
            .padding(.top, 14)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .frame(height: IslandPresentation.goalHeight(for: moment.alertDetail), alignment: .top)
    }

    private func alertName(_ team: SportsTeam) -> some View {
        Text(team.scoreName)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func player(_ track: Track) -> some View {
        HStack(spacing: 16) {
            Button(action: spotify.open) { cover(IslandPresentation.musicHeight) }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Spotify, \(track.title)")
                .help("Open Spotify")

            VStack(alignment: .leading, spacing: 4) {
                Button(action: spotify.open) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12))
                            .foregroundStyle(IslandStyle.muted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Spotify")

                SpotifyTimeline(track: track) { position in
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
        .clipShape(RoundedRectangle(cornerRadius: size > 18 ? 9 : 4))
        .accessibilityHidden(true)
    }

    private func playbackButton(_ command: PlaybackCommand, icon: String, label: String) -> some View {
        let primary = command == .toggle
        return Button { spotify.send(command) } label: {
            Image(systemName: icon)
                .font(.system(size: primary ? 20 : 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    /// Tools on the left, app controls on the right.
    private var controls: some View {
        HStack(spacing: 4) {
            quietIcon(shelf.items.isEmpty ? "tray" : "tray.fill",
                      label: shelf.items.isEmpty ? "Shelf" : "Shelf, \(shelf.items.count) items",
                      active: presentation.utility == .shelf) {
                setUtility(presentation.utility == .shelf ? nil : .shelf)
            }
            quietIcon("camera", label: "Mirror", active: presentation.utility == .mirror) {
                setUtility(presentation.utility == .mirror ? nil : .mirror)
            }
            // Last in its group, so the other tools stay put while a timer is running.
            if timers.session == nil && presentation.utility != .mirror {
                quietIcon("timer", label: presentation.timerSetupOpen ? "Close timer setup" : "Start a timer",
                          active: presentation.timerSetupOpen) {
                    setTimerSetup(!presentation.timerSetupOpen)
                }
            }
            Spacer()
            if presentation.powerOptionsOpen {
                compactAction("Hide", label: "Hide Island", action: hideIsland)
                compactAction("Quit", label: "Quit Match Island", action: quit)
            } else {
                quietIcon("sportscourt", label: "Sports", action: openSports)
                quietIcon("gearshape", label: "General Settings", action: openSettings)
            }
            quietIcon("power", label: presentation.powerOptionsOpen ? "Close power options" : "Power options",
                      active: presentation.powerOptionsOpen, action: togglePowerOptions)
        }
        // Lines up the icons, rather than their hover areas, with the content above.
        .padding(.horizontal, -7)
        .frame(height: IslandPresentation.controlsHeight)
    }

    private func compactAction(_ title: String, label: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(UtilityButtonStyle())
            .accessibilityLabel(label)
            .help(label)
    }

    private func quietIcon(_ icon: String, label: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? IslandStyle.text : IslandStyle.muted)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconButtonStyle(active: active))
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? [.isSelected] : [])
        .help(label)
    }

    private func progress(_ track: Track, height: CGFloat) -> some View {
        GeometryReader { geometry in
            let fraction = track.duration > 0 ? track.elapsed / track.duration : 0
            Capsule().fill(.white.opacity(0.17))
                .overlay(alignment: .leading) {
                    Capsule().fill(track.playing ? IslandStyle.text : IslandStyle.muted)
                        .frame(width: geometry.size.width * fraction)
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Marks something that became urgent while the dashboard was open, without moving it.
private struct Highlight: ViewModifier {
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

private struct SpotifyTimeline: View {
    let track: Track
    let seek: (TimeInterval) -> Void
    @GestureState private var isDragging = false
    @State private var dragPosition: TimeInterval?
    @State private var hovering = false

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
                            .frame(width: width, height: 2.5)
                        Capsule().fill(track.playing || dragPosition != nil ? IslandStyle.text : IslandStyle.muted)
                            .frame(width: fill, height: 2.5)
                        if hovering || dragPosition != nil {
                            Circle().fill(.white)
                                .frame(width: 8, height: 8)
                                .offset(x: min(max(fill - 4, 0), width - 8))
                        }
                    }
                    .padding(.horizontal, inset)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hovering = $0 && track.duration > 0 }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .updating($isDragging) { _, dragging, _ in
                                dragging = true
                            }
                            .onChanged { value in
                                dragPosition = seekPosition(at: value.location.x - inset, width: width)
                            }
                            .onEnded { value in
                                seek(seekPosition(at: value.location.x - inset, width: width))
                                dragPosition = nil
                            },
                        including: track.duration > 0 ? .all : .none
                    )
                }
                .frame(height: 12)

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
        .onChange(of: isDragging) { _, dragging in
            if !dragging { dragPosition = nil }
        }
    }

    private func seekPosition(at x: CGFloat, width: CGFloat) -> TimeInterval {
        min(max(x / width, 0), 1) * track.duration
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
