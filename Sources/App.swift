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
    private let shelf = IslandShelf()
    private let mirror = IslandMirror()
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
            .sink { [weak self] in self?.syncPanel() }
            .store(in: &subscriptions)

        calendar.$meeting
            .combineLatest(timers.$session, timers.$completionVisible)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncPanel() }
            .store(in: &subscriptions)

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
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = NSHostingView(rootView: IslandSettings(
                sports: sports, calendar: calendar, presentation: presentation,
                setVisibility: { [weak self] visible in self?.setVisibility(visible) },
                quit: { NSApp.terminate(nil) }
            ))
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
            spotify: spotify, sports: sports, calendar: calendar, timers: timers,
            shelf: shelf, mirror: mirror, presentation: presentation,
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
        let overTimer = !dashboard && timers.session?.finished == false && layout.timerControlFrame.contains(pointer)

        // Use the visible layout, not the temporary window bounds used during animation.
        // Give the open island a little slack so incidental edge crossings don't close it.
        let insideDashboard = dashboard && layout.frame.insetBy(dx: -5, dy: -5).contains(pointer)
        if insideDashboard || previousDashboardFrame?.contains(pointer) == false {
            previousDashboardFrame = nil
        }
        let wantsDashboard = dashboard
            ? insideDashboard || previousDashboardFrame != nil
            : triggerArea.contains(pointer) && !overMusic && !overTimer
        let now = ProcessInfo.processInfo.systemUptime
        if pointerWantsDashboard != wantsDashboard || NSEvent.pressedMouseButtons != 0 {
            pointerWantsDashboard = wantsDashboard
            pointerChangedAt = now
        }

        sports.isInteracting = dashboard || overMusic || overTimer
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
            sports.isInteracting = false
            pointerWantsDashboard = false
            return
        }
        let mode: IslandPresentation.Mode
        if dashboardOpen || presentation.powerOptionsOpen {
            mode = .dashboard
        } else if sports.moment != nil {
            mode = .alert
        } else if timers.completionVisible {
            mode = .timerAlert
        } else {
            mode = .compact
        }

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
        let activityWidth = activityCount == 0 ? 0 : CGFloat(activityCount) * IslandPresentation.badgeWidth + 14
        let compactTrailingWing = max(12, scoreWidth + activityWidth)
        let leadingWing: CGFloat
        let trailingWing: CGFloat
        if mode == .compact {
            leadingWing = hasMusic ? IslandPresentation.musicWingWidth : 12
            trailingWing = compactTrailingWing
        } else {
            let panelWidth: CGFloat = mode == .dashboard ? 454 : 407
            let wing = max(124, (panelWidth - cameraWidth) / 2)
            leadingWing = wing
            trailingWing = mode == .dashboard ? wing : max(wing, compactTrailingWing)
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
            contentHeight = IslandPresentation.alertHeight + IslandPresentation.bottomPadding
        case .timerAlert:
            sportsHeight = 0
            contentHeight = IslandPresentation.activityHeight + IslandPresentation.bottomPadding
        case .dashboard:
            let available = top - screen.visibleFrame.minY - barHeight - 12
            (sportsHeight, contentHeight) = dashboardSize(available: available, hasMusic: hasMusic)
        }
        let grip: CGFloat = mode == .compact && !hasMusic && scoreWidth == 0 && activityCount == 0 ? 5 : 0
        let height = barHeight + contentHeight + grip
        return IslandPresentation.Layout(
            mode: mode, frame: CGRect(x: x, y: top - height, width: width, height: height),
            leadingWing: leadingWing, trailingWing: trailingWing, cameraWidth: cameraWidth,
            barHeight: barHeight, scoreEdgeInset: scoreEdgeInset,
            sportsHeight: sportsHeight, contentHeight: contentHeight
        )
    }

    private func dashboardSize(available: CGFloat, hasMusic: Bool) -> (CGFloat, CGFloat) {
        let spacing = IslandPresentation.sectionSpacing
        if presentation.utility == .mirror {
            return (0, IslandPresentation.mirrorHeight + IslandPresentation.controlsHeight + IslandPresentation.bottomPadding + spacing)
        }
        let games = sports.expandedGames
        let rows = games.reduce(CGFloat.zero) { height, game in
            let showCatchUp = presentation.catchUpGameID == game.id && game.isLive
            return height + IslandPresentation.scoreHeight(
                hasPlay: sports.play(for: game) != nil,
                catchUpCount: showCatchUp ? sports.recentPlays(for: game).count : nil
            )
        } + IslandPresentation.rowSpacing * CGFloat(max(0, games.count - 1))
        let timerHeight = presentation.timerSetupOpen ? IslandPresentation.timerSetupHeight
            : (timers.session == nil ? 0 : IslandPresentation.activityHeight)
        let fixedHeight = IslandPresentation.controlsHeight + IslandPresentation.bottomPadding
            + (hasMusic ? IslandPresentation.musicHeight + spacing : 0)
            + (calendar.meeting == nil ? 0 : IslandPresentation.activityHeight + spacing)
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
