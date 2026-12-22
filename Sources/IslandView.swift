import SwiftUI

@MainActor
final class IslandPresentation: ObservableObject {
    enum Mode {
        case compact, alert, timerAlert, dashboard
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
    static let transitionDuration = 0.23
    nonisolated static let musicControlsWidth: CGFloat = 78
    nonisolated static let musicWingWidth: CGFloat = 108
    nonisolated static let badgeWidth: CGFloat = 62
    @Published var isVisible = UserDefaults.standard.object(forKey: visibilityKey) as? Bool ?? true
    @Published var powerOptionsOpen = false
    @Published var timerSetupOpen = false
    @Published var settingsSection: IslandSettings.Section = .general
    @Published var catchUpGameID: SportsGame.ID?
    @Published var utility: Utility?
    @Published var shelfReceiving = false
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
        animation = animated ? .easeInOut(duration: Self.transitionDuration) : nil
        self.layout = layout
    }

    static let rowSpacing: CGFloat = 0
    static let sectionSpacing: CGFloat = 10
    static let musicHeight: CGFloat = 108
    static let controlsHeight: CGFloat = 32
    static let bottomPadding: CGFloat = 10
    static let alertHeight: CGFloat = 147
    static let activityHeight: CGFloat = 49
    static let timerSetupHeight: CGFloat = 78
    static let shelfHeight: CGFloat = 123
    static let mirrorHeight: CGFloat = 270

    static let catchUpPlayHeight: CGFloat = 40

    static func scoreHeight(hasPlay: Bool, catchUpCount: Int?) -> CGFloat {
        if let catchUpCount {
            return 77 + catchUpPlayHeight * CGFloat(max(1, catchUpCount))
        }
        return hasPlay ? 100 : 60
    }
}

struct IslandView: View {
    @ObservedObject var spotify: Spotify
    @ObservedObject var sports: LiveSports
    @ObservedObject var calendar: MeetingCalendar
    @ObservedObject var timers: IslandTimers
    @ObservedObject var shelf: IslandShelf
    @ObservedObject var mirror: IslandMirror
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
                    if let game = sports.moment?.game {
                        scoreAlert(game)
                            .transition(.opacity.combined(with: .offset(y: -5)))
                    }
                case .timerAlert:
                    if let session = timers.session {
                        timerRow(session)
                            .transition(.opacity.combined(with: .offset(y: -5)))
                    }
                case .dashboard:
                    VStack(spacing: IslandPresentation.sectionSpacing) {
                        if presentation.utility == .mirror {
                            MirrorPane(mirror: mirror, close: { setUtility(nil) })
                        } else {
                            if let track = spotify.track { player(track) }
                            if presentation.utility == .shelf {
                                ShelfPane(shelf: shelf, isReceiving: presentation.shelfReceiving, close: { setUtility(nil) })
                            }
                            if let meeting = calendar.meeting { MeetingRow(meeting: meeting) }
                            if presentation.timerSetupOpen {
                                TimerSetup { kind, minutes in
                                    timers.start(kind, minutes: minutes)
                                    setTimerSetup(false)
                                }
                            } else if let session = timers.session {
                                timerRow(session)
                            }
                            if !sports.expandedGames.isEmpty { scoreStack }
                        }
                        controls
                    }
                    .transition(.opacity.combined(with: .offset(y: -5)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, IslandPresentation.bottomPadding)
            .frame(height: compactMode ? 0 : layout.contentHeight, alignment: .top)
            .clipped()
            .accessibilityHidden(compactMode)
            .allowsHitTesting(!compactMode)
        }
        .background {
            NotchGlass(
                shape: NotchShell(shoulder: compactMode ? 9 : 13, radius: compactMode ? 13 : 25),
                isCompact: compactMode
            )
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
                if let meeting = calendar.meeting {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        compactBadge("calendar", meeting.countdown(at: context.date))
                            .accessibilityLabel("\(meeting.title), \(meeting.countdown(at: context.date))")
                    }
                    .frame(width: IslandPresentation.badgeWidth)
                }
                if let session = timers.session {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if session.finished {
                            compactBadge("checkmark.circle", "Done")
                                .accessibilityLabel("\(session.kind.rawValue) complete")
                        } else {
                            Button(action: timers.togglePause) {
                                compactBadge(session.paused ? "pause.fill" : session.kind.icon,
                                             session.countdown(at: context.date))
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
            .padding(.trailing, layout.trailingWing > 12 ? layout.scoreEdgeInset : 0)
            .frame(width: layout.trailingWing)
        }
        .frame(height: layout.barHeight)
    }

    private func compactBadge(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(IslandStyle.signal)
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
                .foregroundStyle(sports.moment == nil ? IslandStyle.text : IslandStyle.signal)
                .contentTransition(.numericText())
                .fixedSize()
            TeamMark(team: game.away.team, size: crestSize)
        }
    }

    private var scoreStack: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: IslandPresentation.rowSpacing) {
                    ForEach(sports.expandedGames) { game in
                        gameRow(game).id(game.id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .scrollIndicators(.automatic)
            .frame(height: layout.sportsHeight)
            .background(.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 15))
            .onChange(of: sports.moment?.game.id, initial: true) { _, id in
                if let id { reader.scrollTo(id, anchor: .top) }
            }
        }
    }

    private func gameRow(_ game: SportsGame) -> some View {
        let play = sports.play(for: game)
        let isReplay = sports.replayGame?.id == game.id
        let recent = presentation.catchUpGameID == game.id && game.isLive ? sports.recentPlays(for: game) : nil
        let card = VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(IslandStyle.rule).frame(height: 1)
                .opacity(sports.expandedGames.first?.id == game.id ? 0 : 1)
            HStack(spacing: 8) {
                teamsAndClock(game)
                Spacer(minLength: 4)
                score(game, size: 25)
                if game.isLive && !isReplay {
                    Button { sports.stopFollowing(game) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(IslandStyle.faint)
                            .frame(width: 21, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IslandIconButtonStyle())
                    .accessibilityLabel("Stop following \(game.matchup)")
                    .help("Stop following this game")
                }
            }
            if let recent {
                catchUp(recent, for: game)
            } else if let play {
                HStack(alignment: .top, spacing: 9) {
                    Circle()
                        .fill(IslandStyle.signal)
                        .frame(width: 4, height: 4)
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(play.player)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                        Text(play.description)
                            .font(.system(size: 10.5))
                            .foregroundStyle(IslandStyle.muted)
                            .lineLimit(2)
                    }
                }
                .padding(.leading, 1)
            }
        }
        .padding(.horizontal, 1)
        .padding(.bottom, 7)
        .frame(height: IslandPresentation.scoreHeight(hasPlay: play != nil, catchUpCount: recent?.count), alignment: .top)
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
            } else {
                card
            }
        }
    }

    private func catchUp(_ plays: [TimedScoringPlay], for game: SportsGame) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent scoring plays")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(IslandStyle.muted)
                .frame(height: 21)
                .accessibilityAddTraits(.isHeader)

            if plays.isEmpty {
                let hasScore = (game.home.score ?? 0) + (game.away.score ?? 0) > 0
                Text(hasScore ? "Play details aren’t available yet." : "No scoring plays yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(IslandStyle.muted)
                    .frame(height: IslandPresentation.catchUpPlayHeight, alignment: .topLeading)
            }
            ForEach(plays.indices, id: \.self) { index in
                let play = plays[index]
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(play.player)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(play.time)
                            .font(IslandStyle.measure)
                            .foregroundStyle(IslandStyle.signal)
                    }
                    Text("\(play.team) · \(play.action)")
                        .font(.system(size: 11))
                        .foregroundStyle(IslandStyle.muted)
                        .lineLimit(2)
                }
                .padding(.top, 3)
                .frame(height: IslandPresentation.catchUpPlayHeight, alignment: .topLeading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
    }

    private func scoreAlert(_ game: SportsGame) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                alertTeam(game.home.team)
                Spacer(minLength: 2)
                VStack(spacing: 2) {
                    score(game, size: 38, accent: true)
                    Text(sports.replayGame?.id == game.id ? "Replay" : game.league.name)
                        .font(IslandStyle.measure)
                        .foregroundStyle(IslandStyle.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                alertTeam(game.away.team)
            }
            if let play = sports.play(for: game) {
                HStack(alignment: .top, spacing: 9) {
                    Capsule().fill(IslandStyle.signal)
                        .frame(width: 2, height: 27)
                        .padding(.top, 3)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(play.player)
                            .font(.system(size: 16, weight: .semibold))
                            .tracking(-0.35)
                            .lineLimit(1)
                        Text(sports.replayGame?.id == game.id
                             ? play.description.replacingOccurrences(of: " · Replay", with: "") : play.description)
                            .font(.system(size: 11.5))
                            .foregroundStyle(IslandStyle.muted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: IslandPresentation.alertHeight, alignment: .top)
        .background { GlassSurface(radius: 17, tint: IslandStyle.signal, luminous: true) }
    }

    private func alertTeam(_ team: SportsTeam) -> some View {
        VStack(spacing: 4) {
            TeamMark(team: team, size: 29)
                .frame(width: 40, height: 40)
                .background { GlassSurface(radius: 20) }
            Text(team.scoreName)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .frame(width: 75)
    }

    private func teamsAndClock(_ game: SportsGame, accent: Bool = false) -> some View {
        HStack(spacing: 9) {
            HStack(spacing: 2) {
                TeamMark(team: game.home.team, size: 21)
                TeamMark(team: game.away.team, size: 21)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(game.home.team.scoreName)  /  \(game.away.team.scoreName)")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityLabel(game.matchup)
                let league = sports.replayGame?.id == game.id ? "Replay" :
                    (sports.unavailableLeagues.contains(game.league.id) ? "Feed delayed" : game.league.name)
                Text((accent ? [league] : [league, game.clock]).filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(accent ? IslandStyle.signal : IslandStyle.muted)
                    .lineLimit(1)
            }
        }
    }

    private func score(_ game: SportsGame, size: CGFloat, accent: Bool = false) -> some View {
        Text(game.score)
            .font(.system(size: size, weight: .semibold))
            .fontWidth(.condensed)
            .tracking(-0.045 * size)
            .monospacedDigit()
            .contentTransition(.numericText())
            .foregroundStyle(accent ? IslandStyle.signal : IslandStyle.text)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func player(_ track: Track) -> some View {
        HStack(spacing: 17) {
            Button(action: spotify.open) { cover(91) }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Spotify, \(track.title)")
                .help("Open Spotify")

            VStack(alignment: .leading, spacing: 7) {
                Button(action: spotify.open) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.artist)
                            .font(.system(size: 12, weight: .medium))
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

                HStack(spacing: 13) {
                    playbackButton(.previous, icon: "backward.fill", label: "Previous track")
                    playbackButton(.toggle, icon: track.playing ? "pause.fill" : "play.fill",
                                   label: track.playing ? "Pause" : "Play")
                    playbackButton(.next, icon: "forward.fill", label: "Next track")
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: IslandPresentation.musicHeight)
        .background(alignment: .leading) {
            if let artwork = spotify.artwork {
                Image(nsImage: artwork)
                    .resizable().scaledToFill()
                    .frame(width: 146, height: IslandPresentation.musicHeight)
                    .clipped().blur(radius: 32).opacity(0.13)
                    .mask { LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing) }
                    .allowsHitTesting(false)
            }
        }
    }

    private func cover(_ size: CGFloat) -> some View {
        Group {
            if let artwork = spotify.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                ZStack {
                    IslandStyle.surface
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.35, weight: .medium))
                        .foregroundStyle(IslandStyle.signal)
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
                .font(.system(size: primary ? 14 : 11, weight: .semibold))
                .foregroundStyle(primary ? .black : .white)
                .frame(width: primary ? 31 : 25, height: 29)
                .background {
                    if primary { Circle().fill(.white).frame(width: 29, height: 29) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            if !sports.liveGames.isEmpty {
                Circle().fill(IslandStyle.signal).frame(width: 5, height: 5)
                    .padding(.trailing, 3)
                Text("\(sports.liveGames.count) live")
                    .font(IslandStyle.measure)
                    .foregroundStyle(IslandStyle.muted)
            }
            Spacer()
            if presentation.powerOptionsOpen {
                compactAction("Hide Island", icon: "eye.slash", action: hideIsland)
                compactAction("Quit Match Island", icon: "power", action: quit)
            } else {
                if timers.session == nil && presentation.utility != .mirror {
                    quietIcon(presentation.timerSetupOpen ? "xmark" : "timer",
                              label: presentation.timerSetupOpen ? "Close timer setup" : "Start a timer") {
                        setTimerSetup(!presentation.timerSetupOpen)
                    }
                }
                quietIcon(shelf.items.isEmpty ? "tray" : "tray.fill",
                          label: shelf.items.isEmpty ? "Shelf" : "Shelf, \(shelf.items.count) items") {
                    setUtility(presentation.utility == .shelf ? nil : .shelf)
                }
                quietIcon(presentation.utility == .mirror ? "camera.fill" : "camera", label: "Mirror") {
                    setUtility(presentation.utility == .mirror ? nil : .mirror)
                }
                quietIcon("sportscourt", label: "Sports", action: openSports)
                quietIcon("gearshape", label: "General Settings", action: openSettings)
            }
            quietIcon(presentation.powerOptionsOpen ? "xmark" : "power",
                      label: presentation.powerOptionsOpen ? "Close power options" : "Power options",
                      action: togglePowerOptions)
        }
        .frame(height: IslandPresentation.controlsHeight)
    }

    private func compactAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).padding(.horizontal, 7).frame(height: 27) }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(IslandStyle.muted)
            .buttonStyle(IslandIconButtonStyle())
    }

    private func quietIcon(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(IslandStyle.muted)
                .frame(width: 30, height: 29)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    private func progress(_ track: Track, height: CGFloat) -> some View {
        GeometryReader { geometry in
            let fraction = track.duration > 0 ? track.elapsed / track.duration : 0
            Capsule().fill(.white.opacity(0.17))
                .overlay(alignment: .leading) {
                    Capsule().fill(track.playing ? IslandStyle.signal : IslandStyle.muted)
                        .frame(width: geometry.size.width * fraction)
                }
        }
        .frame(height: height)
        .accessibilityHidden(true)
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
                    let inset: CGFloat = 4
                    let width = max(1, geometry.size.width - inset * 2)
                    let fill = track.duration > 0 ? width * elapsed / track.duration : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.17))
                            .frame(width: width, height: 2.5)
                        Capsule().fill(track.playing || dragPosition != nil ? IslandStyle.signal : IslandStyle.muted)
                            .frame(width: fill, height: 2.5)
                        if hovering || dragPosition != nil {
                            Circle().fill(.white)
                                .frame(width: 8, height: 8)
                                .offset(x: fill - inset)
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
                .frame(height: 16)

                HStack {
                    Text(timestamp(elapsed))
                    Spacer()
                    Text(timestamp(track.duration))
                }
                .font(.system(size: 9, weight: .medium, design: .monospaced))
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
