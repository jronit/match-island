import AppKit
import Combine
import ServiceManagement
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

final class IslandHost: NSHostingView<IslandView> {
    var shelfDragChanged: ((Bool) -> Void)?
    var receiveShelfURLs: (([URL]) -> Void)?
    private var draggedURLs: [URL] = []

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // The Shelf's own items are already here.
        if sender.draggingSource is ShelfTracker.TrackingView { return [] }
        draggedURLs = IslandShelf.urls(from: sender.draggingPasteboard)
        let operation = draggingUpdated(sender)
        if !operation.isEmpty { shelfDragChanged?(true) }
        return operation
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !draggedURLs.isEmpty else { return [] }
        if sender.draggingSourceOperationMask.contains(.copy) { return .copy }
        if sender.draggingSourceOperationMask.contains(.link) { return .link }
        return []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        finishShelfDrag()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !draggingUpdated(sender).isEmpty
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let accepted = !draggingUpdated(sender).isEmpty
        if accepted { receiveShelfURLs?(draggedURLs) }
        finishShelfDrag()
        return accepted
    }

    private func finishShelfDrag() {
        draggedURLs = []
        shelfDragChanged?(false)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let spotify = Spotify()
    private let sports = LiveSports()
    private let calendar = MeetingCalendar()
    private let timers = IslandTimers()
    private let jobs = IslandJobs()
    private let shelf = IslandShelf()
    private let mirror = IslandMirror()
    private let alerts = AlertCenter()
    private let presentation = IslandPresentation()
    private var panel: IslandPanel?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let retry = NSMenuItem(title: "Retry Spotify Access", action: #selector(retrySpotify), keyEquivalent: "")
    private let visibilityItem = NSMenuItem(title: "", action: #selector(toggleIsland), keyEquivalent: "")
    private var subscriptions: Set<AnyCancellable> = []
    private var pointerTimer: Timer?
    private var pointerChangedAt: TimeInterval = 0
    private var pointerWantsDashboard = false
    private var dashboardOpen = false
    private var dashboardOpenedByAccessibility = false
    private var previousDashboardFrame: CGRect?
    private var resizeTask: Task<Void, Never>?
    private var shownAlertID: String?
    private var pointerAtAlert: CGPoint?
    private var jobsWereShown = false
    private var urgencyCheckedAt: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let isLoginLaunch = launchEvent?.eventID == kAEOpenApplication &&
            launchEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        // Some login launches have no open event to inspect.
        let isUnmarkedLoginLaunch = launchEvent == nil && SMAppService.mainApp.status == .enabled
        let arguments = ProcessInfo.processInfo.arguments
        let isPreview = arguments.contains("--preview-spotify")
        let startsQuietly = isLoginLaunch || isUnmarkedLoginLaunch || arguments.contains("--background")

        createMenu()
        createPanel()

        spotify.$track
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateMenu()
                self.syncPanel()
            }
            .store(in: &subscriptions)

        spotify.$permissionDenied
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateMenu() }
            .store(in: &subscriptions)

        sports.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshGoalAlerts()
                self?.syncPanel()
            }
            .store(in: &subscriptions)

        calendar.$meeting
            .combineLatest(timers.$session, calendar.$joined, alerts.$current)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncPanel() }
            .store(in: &subscriptions)

        jobs.$jobs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] jobs in
                self?.alerts.refresh(jobs)
                self?.syncPanel()
            }
            .store(in: &subscriptions)

        connectAlerts()
        jobs.listen()
        Task.detached(priority: .background) { ShelfTools.removeOldResults() }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.sessionDidResignActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.presentation.utility == .mirror else { return }
                self.setUtility(nil)
            }
            .store(in: &subscriptions)

        calendar.start(preview: arguments.contains("--preview-meeting"))
        spotify.start(preview: isPreview)
        sports.refreshNow()
        if arguments.contains("--settings") || (!startsQuietly && !isPreview) { showSettings() }
        if isPreview { sports.replayGoal() }
        syncPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        mirror.close()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        syncPanel(animate: false)
    }

    private func connectAlerts() {
        sports.alerts
            .sink { [weak self] in self?.alert(.goal($0)) }
            .store(in: &subscriptions)

        jobs.alerts
            .sink { [weak self] in self?.alert(.job($0)) }
            .store(in: &subscriptions)

        timers.$justFinished
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] finished in
                guard let self else { return }
                if finished, let session = self.timers.session, session.finished {
                    self.alert(.timer(session))
                } else {
                    self.alerts.withdraw(.timer)
                }
            }
            .store(in: &subscriptions)

        calendar.$alertingMeeting
            .compactMap { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.alert(.meeting($0)) }
            .store(in: &subscriptions)

        calendar.$meeting
            .combineLatest(calendar.$joined)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] meeting, joined in
                guard let self else { return }
                if let meeting, !joined.contains(meeting.key) {
                    self.alerts.update(.meeting(meeting))
                } else {
                    self.alerts.withdraw(.meeting)
                }
            }
            .store(in: &subscriptions)
    }

    private func alert(_ alert: IslandAlert) {
        guard presentation.isVisible else { return }
        alerts.add(alert)
    }

    private func refreshGoalAlerts() {
        for recent in sports.recentMoments.values { alerts.update(.goal(recent.moment)) }
        alerts.withdrawWaitingGoals(except: Set(sports.recentMoments.keys))
    }

    private var mostUrgent: UrgentItem? {
        if let meeting = calendar.meeting, !calendar.joined.contains(meeting.key) { return .meeting }
        if let job = jobs.jobs.first(where: { $0.state == .needsYou }) { return .job(job.id) }
        if let session = timers.session, session.isUrgent(at: .now) { return .timer }
        if let job = jobs.jobs.last(where: { $0.isUrgent(at: .now) }) { return .job(job.id) }
        return sports.recentMoments.max { $0.value.at < $1.value.at }.map { .game($0.key) }
    }

    private func updateUrgency() {
        let urgent = mostUrgent
        if presentation.urgent != urgent { presentation.urgent = urgent }
    }

    private func createMenu() {
        let item = NSStatusBar.system.statusItem(withLength: 22)
        item.autosaveName = "MatchIsland"
        item.isVisible = true
        let symbol = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: "Match Island")
        item.button?.image = symbol?.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        item.button?.image?.isTemplate = true
        item.button?.setAccessibilityLabel("Match Island")
        item.button?.toolTip = "Match Island"
        statusItem = item

        let menu = NSMenu()
        menu.addItem(status)
        menu.addItem(.separator())
        let settings = menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        let scores = menu.addItem(withTitle: "Sports…", action: #selector(showSports), keyEquivalent: "")
        scores.target = self
        visibilityItem.target = self
        menu.addItem(visibilityItem)
        let replay = menu.addItem(withTitle: "Replay Arsenal Goal", action: #selector(replayGoal), keyEquivalent: "r")
        replay.target = self
        let open = menu.addItem(withTitle: "Open Spotify", action: #selector(openSpotify), keyEquivalent: "")
        open.target = self
        retry.target = self
        menu.addItem(retry)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Match Island", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        updateMenu()
    }

    private func updateMenu() {
        visibilityItem.title = presentation.isVisible ? "Hide Island" : "Show Island"
        statusItem?.button?.toolTip = presentation.isVisible ? "Match Island" : "Match Island — Island hidden"
        retry.isHidden = !spotify.permissionDenied
        if !presentation.isVisible {
            status.title = "Island is hidden"
        } else if spotify.permissionDenied {
            status.title = "Spotify access blocked in Privacy & Security › Automation"
        } else if let track = spotify.track {
            status.title = "\(track.playing ? "Playing" : "Paused") · \(track.title)"
        } else {
            status.title = "Waiting for Spotify playback"
        }
    }

    @objc private func replayGoal() { sports.replayGoal() }

    @objc private func showSettings() { openSettingsWindow(section: .general) }
    @objc private func showSports() { openSettingsWindow(section: .games) }

    private func openSettingsWindow(section: IslandSettings.Section) {
        presentation.settingsSection = section
        if presentation.utility == .mirror { setUtility(nil) }
        if dashboardOpenedByAccessibility { setDashboardExpanded(false) }
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 814, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Match Island Settings"
            window.contentMinSize = NSSize(width: 690, height: 455)
            window.toolbarStyle = .unified
            window.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: IslandSettings(
                sports: sports, calendar: calendar, presentation: presentation,
                setVisibility: { [weak self] visible in self?.setVisibility(visible) },
                quit: { NSApp.terminate(nil) }
            ))
            // Puts the page title and its controls in the window's own toolbar.
            host.sceneBridgingOptions = [.title, .toolbars]
            window.contentView = host
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
    @objc private func openSpotify() { spotify.open() }
    @objc private func retrySpotify() { spotify.retryPermission() }

    @objc private func toggleIsland() {
        setVisibility(!presentation.isVisible)
    }

    private func setVisibility(_ visible: Bool) {
        presentation.isVisible = visible
        UserDefaults.standard.set(visible, forKey: IslandPresentation.visibilityKey)
        updateMenu()
        syncPanel()
    }

    private func createPanel() {
        let panel = IslandPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none

        let host = IslandHost(rootView: IslandView(
            spotify: spotify, sports: sports, calendar: calendar, timers: timers, jobs: jobs,
            shelf: shelf, mirror: mirror, alerts: alerts, presentation: presentation,
            openSettings: { [weak self] in self?.showSettings() },
            openSports: { [weak self] in self?.showSports() },
            setDashboardExpanded: { [weak self] expanded in self?.setDashboardExpanded(expanded) },
            setTimerSetup: { [weak self] open in
                self?.presentation.timerSetupOpen = open
                self?.syncPanel()
            },
            setUtility: { [weak self] tool in self?.setUtility(tool) },
            setCatchUpGame: { [weak self] id in
                guard let self, self.presentation.layout.mode == .dashboard,
                      self.presentation.catchUpGameID != id else { return }
                self.presentation.catchUpGameID = id
                self.syncPanel()
            },
            togglePowerOptions: { [weak self] in
                self?.presentation.powerOptionsOpen.toggle()
                self?.syncPanel()
            },
            hideIsland: { [weak self] in self?.setVisibility(false) },
            quit: { NSApp.terminate(nil) }
        ))
        host.shelfDragChanged = { [weak self] active in self?.updateShelfDrag(active) }
        host.receiveShelfURLs = { [weak self] urls in self?.shelf.add(urls) }
        host.registerForDraggedTypes(IslandShelf.pasteboardTypes)
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel

        // Reading the pointer location works across apps without an event tap or Input Monitoring.
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func setDashboardExpanded(_ expanded: Bool) {
        dashboardOpenedByAccessibility = expanded
        dashboardOpen = expanded
        if !expanded { closeDashboardOptions() }
        syncPanel()
    }

    private func closeDashboardOptions() {
        presentation.powerOptionsOpen = false
        presentation.timerSetupOpen = false
        presentation.catchUpGameID = nil
        presentation.utility = nil
        presentation.shelfReceiving = false
        mirror.close()
        previousDashboardFrame = nil
    }

    private func setUtility(_ tool: IslandPresentation.Utility?) {
        guard presentation.utility != tool else { return }
        if presentation.utility == .mirror { mirror.close() }
        presentation.utility = tool
        if tool == .mirror { mirror.open() }
        syncPanel()
    }

    private func updateShelfDrag(_ active: Bool) {
        guard presentation.isVisible, presentation.shelfReceiving != active else { return }
        presentation.shelfReceiving = active
        pointerChangedAt = ProcessInfo.processInfo.systemUptime
        if active {
            dashboardOpen = true
            presentation.powerOptionsOpen = false
            setUtility(.shelf)
            syncPanel()
        }
    }

    private func updatePointer() {
        guard let panel, panel.isVisible else { return }
        let layout = presentation.layout
        let pointer = NSEvent.mouseLocation
        let dashboard = layout.mode == .dashboard
        let triggerArea = layout.mode == .compact ? layout.frame : layout.barFrame
        let overMusic = !dashboard && spotify.track != nil &&
            layout.musicControlsFrame.insetBy(dx: -5, dy: 0).contains(pointer)
        let overTimer = layout.mode == .compact && timers.session?.finished == false && layout.timerControlFrame.contains(pointer)

        // Use the visible layout, not the temporary window bounds used during animation.
        // Give the open island a little slack so incidental edge crossings don't close it.
        let insideDashboard = dashboard && layout.frame.insetBy(dx: -5, dy: -5).contains(pointer)
        if insideDashboard || previousDashboardFrame?.contains(pointer) == false {
            previousDashboardFrame = nil
        }
        // An alert can open beneath a resting pointer. That shouldn't hold it open or expand it.
        if let start = pointerAtAlert, hypot(pointer.x - start.x, pointer.y - start.y) > 4 { pointerAtAlert = nil }
        let resting = layout.mode == .alert && pointerAtAlert != nil
        let wantsDashboard = dashboard
            ? insideDashboard || previousDashboardFrame != nil
            : triggerArea.contains(pointer) && !overMusic && !overTimer && !resting
        let now = ProcessInfo.processInfo.systemUptime
        if now - urgencyCheckedAt > 0.5 {
            urgencyCheckedAt = now
            updateUrgency()
        }
        if pointerWantsDashboard != wantsDashboard || NSEvent.pressedMouseButtons != 0 {
            pointerWantsDashboard = wantsDashboard
            pointerChangedAt = now
        }

        alerts.controlsInUse = layout.mode == .compact && (overMusic || overTimer)
        alerts.held = layout.mode == .alert && !resting && layout.frame.contains(pointer)
        guard !dashboardOpenedByAccessibility, !presentation.shelfReceiving, presentation.utility != .mirror else { return }
        let dwell = wantsDashboard ? 0.15 : 0.23
        guard wantsDashboard != dashboardOpen, now - pointerChangedAt >= dwell else { return }
        dashboardOpen = wantsDashboard
        if !wantsDashboard { closeDashboardOptions() }
        syncPanel()
    }

    private func syncPanel(animate: Bool = true) {
        if !animate { previousDashboardFrame = nil }
        guard let panel else { return }
        guard presentation.isVisible else {
            panel.orderOut(nil)
            resizeTask?.cancel()
            resizeTask = nil
            dashboardOpen = false
            dashboardOpenedByAccessibility = false
            closeDashboardOptions()
            presentation.lifted = nil
            alerts.reset()
            jobsWereShown = false
            pointerWantsDashboard = false
            return
        }
        updateUrgency()
        let showsDashboard = dashboardOpen || presentation.powerOptionsOpen
        if !showsDashboard {
            if presentation.lifted != nil { presentation.lifted = nil }
        } else if presentation.layout.mode != .dashboard {
            presentation.lifted = presentation.urgent
        }
        if showsDashboard {
            if presentation.utility != .mirror { jobsWereShown = true }
        } else if jobsWereShown {
            jobsWereShown = false
            jobs.clearFinished()
        }
        // Mirror only leaves room for a meeting, so other alerts wait until it closes.
        alerts.dashboardChanged(open: showsDashboard, showing: !showsDashboard ? []
            : (presentation.utility == .mirror ? [.meeting] : Set(IslandAlert.Kind.allCases)))
        if shownAlertID != alerts.current?.id {
            shownAlertID = alerts.current?.id
            pointerAtAlert = shownAlertID == nil ? nil : NSEvent.mouseLocation
        }
        let mode: IslandPresentation.Mode = showsDashboard ? .dashboard : (alerts.current == nil ? .compact : .alert)

        guard let layout = panelLayout(for: mode) else { return }
        let visible = panel.isVisible
        let previousLayout = presentation.layout
        if layout != previousLayout || !visible {
            let animated = animate && visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if mode != previousLayout.mode {
                pointerChangedAt = ProcessInfo.processInfo.systemUptime
            }
            // Closing a row can move the controls above a stationary pointer.
            // Keep its old hover area until the pointer reaches the new panel or leaves.
            if animate, mode == .dashboard, previousLayout.mode == .dashboard {
                let pointer = NSEvent.mouseLocation
                if previousLayout.frame.contains(pointer), !layout.frame.insetBy(dx: -5, dy: -5).contains(pointer) {
                    previousDashboardFrame = previousLayout.frame
                }
            }
            resizeTask?.cancel()
            resizeTask = nil
            // Leave space to draw both endpoints. SwiftUI animates the camera-aligned
            // shape and its contents together within this window, without clipping.
            let canvas = animated ? panel.frame.union(layout.frame) : layout.frame
            setCanvas(canvas, on: panel)
            presentation.updateLayout(layout, animated: animated)
            if canvas != layout.frame {
                resizeTask = Task { [weak self, weak panel] in
                    try? await Task.sleep(for: .seconds(IslandPresentation.transitionDuration + 0.05))
                    guard !Task.isCancelled, let self, let panel else { return }
                    self.setCanvas(layout.frame, on: panel)
                    self.resizeTask = nil
                }
            }
        }
        if !visible { panel.orderFrontRegardless() }
    }

    private func setCanvas(_ frame: CGRect, on panel: IslandPanel) {
        presentation.canvasFrame = frame
        if panel.frame != frame { panel.setFrame(frame, display: false) }
    }

    private func panelLayout(for mode: IslandPresentation.Mode) -> IslandPresentation.Layout? {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        else { return nil }

        let top = screen.frame.maxY
        let center: CGFloat
        let cameraWidth: CGFloat
        let barHeight: CGFloat
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           right.minX > left.maxX {
            cameraWidth = right.minX - left.maxX + 4
            center = (right.minX + left.maxX) / 2
            barHeight = max(25, screen.safeAreaInsets.top)
        } else {
            cameraWidth = 28
            center = screen.frame.midX
            barHeight = 30
        }

        let hasMusic = spotify.track != nil
        let activityCount = (calendar.meeting == nil ? 0 : 1) + (timers.session == nil ? 0 : 1)
        let scoreWidth: CGFloat = sports.displayedGame == nil ? 0 : 124
        // A job that's simply running gives up its place when the bar is already full.
        let showsJobs = jobs.foremost.map { $0.state != .working || activityCount < 2 } ?? false
        let badgesWidth = CGFloat(activityCount) * IslandPresentation.badgeWidth
            + (showsJobs ? IslandPresentation.jobBadgeWidth : 0)
        let activityWidth = badgesWidth == 0 ? 0 : badgesWidth + 14
        let compactTrailingWing = max(12, scoreWidth + activityWidth)
        let leadingWing: CGFloat
        let trailingWing: CGFloat
        if mode == .compact {
            leadingWing = hasMusic ? IslandPresentation.musicWingWidth : 12
            trailingWing = compactTrailingWing
        } else {
            // Alerts carry one message, so the bar's score and badges step aside and both wings match.
            let panelWidth = mode == .dashboard ? IslandPresentation.dashboardWidth : IslandPresentation.alertWidth
            leadingWing = max(IslandPresentation.musicWingWidth, (panelWidth - cameraWidth) / 2)
            trailingWing = leadingWing
        }

        let width = cameraWidth + leadingWing + trailingWing
        let x = center - cameraWidth / 2 - leadingWing
        var scoreEdgeInset: CGFloat = 14
        if let button = statusItem?.button, let statusWindow = button.window, statusWindow.isVisible {
            let statusBounds = statusWindow.convertToScreen(button.convert(button.bounds, to: nil))
            if statusBounds.maxY >= top - barHeight, statusBounds.minX >= center + cameraWidth / 2 {
                let clearance = x + width - statusBounds.minX + 6
                scoreEdgeInset = min(max(14, clearance),
                                     max(14, trailingWing - (scoreWidth == 0 ? 0 : 89) - activityWidth))
            }
        }

        let sportsHeight: CGFloat
        let contentHeight: CGFloat
        switch mode {
        case .compact:
            sportsHeight = 0
            contentHeight = 0
        case .alert:
            sportsHeight = 0
            let height = switch alerts.current {
            case .goal(let moment): IslandPresentation.goalHeight(for: moment.alertDetail)
            case .job(let job): IslandPresentation.jobAlertHeight(for: job.detail)
            default: IslandPresentation.activityHeight
            }
            contentHeight = height + IslandPresentation.bottomPadding
        case .dashboard:
            let available = top - screen.visibleFrame.minY - barHeight - 12
            (sportsHeight, contentHeight) = dashboardSize(available: available, hasMusic: hasMusic)
        }
        let grip: CGFloat = mode == .compact && !hasMusic && scoreWidth == 0 && activityWidth == 0 ? 5 : 0
        let height = barHeight + contentHeight + grip
        return IslandPresentation.Layout(
            mode: mode, frame: CGRect(x: x, y: top - height, width: width, height: height),
            leadingWing: leadingWing, trailingWing: trailingWing, cameraWidth: cameraWidth,
            barHeight: barHeight, scoreEdgeInset: scoreEdgeInset,
            sportsHeight: sportsHeight, contentHeight: contentHeight, showsJobs: showsJobs
        )
    }

    private func dashboardSize(available: CGFloat, hasMusic: Bool) -> (CGFloat, CGFloat) {
        let spacing = IslandPresentation.sectionSpacing
        if presentation.utility == .mirror {
            let meetingHeight = calendar.meeting == nil ? 0 : IslandPresentation.activityHeight + spacing
            return (0, meetingHeight + IslandPresentation.mirrorHeight + IslandPresentation.controlsHeight
                + IslandPresentation.bottomPadding + spacing)
        }
        let games = sports.expandedGames
        let rows = games.reduce(CGFloat.zero) { height, game in
            let showCatchUp = presentation.catchUpGameID == game.id && game.isLive
            return height + IslandPresentation.gameHeight(
                hasPlay: sports.play(for: game) != nil,
                catchUpCount: showCatchUp ? sports.recentPlays(for: game).count : nil
            )
        } + IslandPresentation.gameSpacing * CGFloat(max(0, games.count - 1))
        let timerHeight = presentation.timerSetupOpen ? IslandPresentation.timerSetupHeight
            : (timers.session == nil ? 0 : IslandPresentation.activityHeight)
        let fixedHeight = IslandPresentation.controlsHeight + IslandPresentation.bottomPadding
            + (hasMusic ? IslandPresentation.musicHeight + spacing : 0)
            + (calendar.meeting == nil ? 0 : IslandPresentation.activityHeight + spacing)
            + (jobs.jobs.isEmpty ? 0 : IslandPresentation.jobsHeight(jobs.visible.count) + spacing)
            + (timerHeight == 0 ? 0 : timerHeight + spacing)
            + (presentation.utility == .shelf ? IslandPresentation.shelfHeight + spacing : 0)
            + (games.isEmpty ? 0 : spacing)
        let sportsHeight = min(rows, max(0, available - fixedHeight))
        return (sportsHeight, fixedHeight + sportsHeight)
    }

}

@main
enum MatchIsland {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
