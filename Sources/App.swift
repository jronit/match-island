import AppKit
import AVFoundation
import Combine
import ServiceManagement
import SwiftUI

final class IslandPanel: NSPanel {
    /// Only while entering a time or a question, so the island never takes the keyboard otherwise.
    var isTyping = false
    var keyboardLost: (() -> Void)?
    override var canBecomeKey: Bool { isTyping }
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        keyboardLost?()
    }
    var mousePressed: (() -> Void)?

    // The nonactivating panel has no Edit menu to route keyboard shortcuts.
    private func handleEdit(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, isTyping, let editor = firstResponder as? NSTextView,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "x" where editor.isEditable: editor.cut(nil)
        case "v" where editor.isEditable: editor.pasteAsPlainText(nil)
        default: return false
        }
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleEdit(event) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if handleEdit(event) { return }
        if event.type == .leftMouseDown || event.type == .rightMouseDown { mousePressed?() }
        super.sendEvent(event)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

final class IslandHost: NSHostingView<IslandView> {
    var shelfDragChanged: ((Bool) -> Void)?
    var receiveShelfContent: ((IslandShelf.Content) -> Void)?
    private var dragged: IslandShelf.Content?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        // The Shelf's own items are already here.
        if sender.draggingSource is ShelfTracker.TrackingView { return [] }
        dragged = IslandShelf.content(of: sender.draggingPasteboard)
        let operation = draggingUpdated(sender)
        if !operation.isEmpty { shelfDragChanged?(true) }
        return operation
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard rootView.presentation.enabled(.shelf), dragged != nil else { return [] }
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
        if accepted, let dragged { receiveShelfContent?(dragged) }
        finishShelfDrag()
        return accepted
    }

    private func finishShelfDrag() {
        dragged = nil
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
    private let clipboard = ClipboardHistory()
    /// The list showing in the Shelf.
    private var openShelf: IslandShelf { clipboard.enabled && presentation.showsClipboard ? clipboard.shelf : shelf }
    private lazy var shelfShortcuts = ShelfShortcuts { [weak self] shortcut in
        guard let self else { return }
        switch shortcut {
        case .paste:
            self.presentation.showsClipboard = false
            self.presentation.shelfPeeking = false
            self.shelf.paste()
        case .copy: self.openShelf.copy(self.openShelf.selectedItems)
        }
    }
    private let mirror = IslandMirror()
    private let alerts = AlertCenter()
    private let quiet = DoNotDisturb()
    private let glances = SystemGlances()
    private let keys = SystemKeys()
    private lazy var devices = DeviceMonitor { [weak self] status in
        guard let self, self.presentation.isVisible else { return }
        self.glances.show(status)
    }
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
    private var lastPointer = CGPoint.zero
    private var pointerMovedAt: TimeInterval = 0
    private var takeKeyboard: (IslandPanel) -> Void = { $0.makeKey() }
    private var pointerWantsDashboard = false
    private var clickMonitors: [Any] = []
    private var dashboardOpen = false
    private var dashboardOpenedByAccessibility = false
    private var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }
    /// The pointer opened the dashboard from beside it and hasn't reached it yet.
    private var approachingDashboard = false
    private var leftShelfAt: TimeInterval?
    private var previousDashboardFrame: CGRect?
    private var resizeTask: Task<Void, Never>?
    private var shownAlertID: String?
    private var pointerAtAlert: CGPoint?
    /// The pointer was on the bar when an alert or timer was closed there. That shouldn't open the dashboard.
    private var closedUnderPointer = false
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

        timers.soundEnabled = presentation.enabled(.timers)
        createMenu()
        createPanel()
        presentation.ask.openSettings = { [weak self] in
            self?.setTyping(false)
            self?.openSettingsWindow(section: .ask)
        }
        presentation.ask.$enabled.combineLatest(presentation.ask.$answer)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, _ in
                guard let self else { return }
                if !enabled && self.presentation.editingQuestion { self.setTyping(false) }
                self.syncPanel()
            }
            .store(in: &subscriptions)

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

        calendar.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.syncPanel() }
            .store(in: &subscriptions)

        timers.$session
            .combineLatest(alerts.$current)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncPanel() }
            .store(in: &subscriptions)

        presentation.$showIdleIndent
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncPanel(animate: false) }
            .store(in: &subscriptions)

        presentation.$splitsSingleGame
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncPanel() }
            .store(in: &subscriptions)

        presentation.$pauseMinutes
            .sink { [weak self] minutes in self?.spotify.pauseMinutes = minutes }
            .store(in: &subscriptions)

        jobs.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.alerts.refresh(self.jobs.shown)
                self.syncPanel()
            }
            .store(in: &subscriptions)

        glances.$showing
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncPanel() }
            .store(in: &subscriptions)
        keys.canShow = { [weak self] in self?.presentation.isVisible == true }
        keys.changed = { [weak self] in self?.glances.show($0) }
        keys.start()
        devices.start()
        devices.objectWillChange
            .merge(with: glances.$showsDevices.map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.syncPanel() }
            .store(in: &subscriptions)

        connectAlerts()
        jobs.setEnabled(presentation.enabled(.jobs))
        clipboard.enteringCredentials = { [weak self] in
            self?.settingsWindow?.isVisible == true && self?.presentation.settingsSection == .ask
        }
        shelf.restore()
        if presentation.enabled(.shelf) { clipboard.start() }
        let kept = shelf.items
        Task.detached(priority: .background) { ShelfTools.removeOldResults(except: kept) }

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
        presentation.featureChanged = { [weak self] feature, on in
            self?.featureChanged(feature, on)
        }
        if presentation.enabled(.music) { spotify.start(preview: isPreview) }
        sports.setEnabled(presentation.enabled(.games))
        if arguments.contains("--settings") || (!startsQuietly && !isPreview) { showSettings() }
        if isPreview { sports.replayGoal() }
        syncPanel()
    }

    private func featureChanged(_ feature: IslandPresentation.Feature, _ on: Bool) {
        switch feature {
        case .games:
            sports.setEnabled(on)
            if !on {
                alerts.withdraw(.goal)
                alerts.withdraw(.pregame)
                presentation.catchUpGameID = nil
            }
        case .music:
            if on { spotify.start(preview: spotify.preview) } else { spotify.stop() }
        case .shelf:
            clipboard.setShelfAvailable(on)
            if !on {
                presentation.shelfReceiving = false
                if presentation.utility == .shelf { setUtility(nil) }
            }
        case .mirror:
            if !on && presentation.utility == .mirror { setUtility(nil) }
        case .timers:
            timers.soundEnabled = on
            if !on {
                presentation.timerSetupOpen = false
                alerts.withdraw(.timer)
            }
        case .jobs:
            jobs.setEnabled(on)
            if !on {
                alerts.withdraw(.request)
                alerts.withdraw(.finished)
            }
        }
        updateMenu()
        syncPanel()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        mirror.close()
        shelf.save()
        clipboard.stop()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        syncPanel(animate: false)
    }

    private func connectAlerts() {
        alerts.muted = quiet.muted
        quiet.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.alerts.muted = self.quiet.muted
                self.syncPanel()
            }
            .store(in: &subscriptions)

        sports.alerts
            .sink { [weak self] in self?.alert(.goal($0)) }
            .store(in: &subscriptions)

        sports.upcoming.alerts
            .sink { [weak self] in self?.alert(.pregame($0)) }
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

        calendar.$enabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                guard let self, !on else { return }
                if self.presentation.utility == .agenda { self.setUtility(nil) }
                self.alerts.withdraw(.meeting)
                self.alerts.withdraw(.ending)
            }
            .store(in: &subscriptions)

        calendar.alerts
            .sink { [weak self] in self?.alert(.meeting($0)) }
            .store(in: &subscriptions)

        calendar.ending
            .sink { [weak self] in
                guard let self else { return }
                self.alert(.ending($0, next: self.calendar.following($0)))
            }
            .store(in: &subscriptions)

        calendar.$current
            .map(\.?.key)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.alerts.withdraw(.ending) }
            .store(in: &subscriptions)

        calendar.$meetings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.alerts.update(meetings: $0) }
            .store(in: &subscriptions)

        // Joining one of two meetings that start together closes the alert for both.
        calendar.$joined
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.alerts.withdraw(.meeting) }
            .store(in: &subscriptions)
    }

    private func alert(_ alert: IslandAlert) {
        guard presentation.isVisible else { return }
        if alert.kind == .timer && !presentation.enabled(.timers) { return }
        if (alert.kind == .goal || alert.kind == .pregame) && !sports.enabled { return }
        alerts.add(alert)
    }

    private func refreshGoalAlerts() {
        for recent in sports.recentMoments.values { alerts.update(.goal(recent.moment)) }
        alerts.withdrawWaitingGoals(except: Set(sports.recentMoments.keys))
    }

    private var mostUrgent: UrgentItem? {
        if !calendar.meetings.isEmpty || isMeetingEnding { return .meeting }
        if let job = jobs.shown.first(where: { $0.state == .needsYou }) { return .job(job.id) }
        if presentation.enabled(.timers), let session = timers.session, session.isUrgent(at: .now) { return .timer }
        if let job = jobs.shown.last(where: { $0.isUrgent(at: .now) }) { return .job(job.id) }
        return sports.recentMoments.max { $0.value.at < $1.value.at }.map { .game($0.key) }
    }

    private var isMeetingEnding: Bool {
        guard let current = calendar.current, current.start <= .now else { return false }
        return current.finish.timeIntervalSinceNow <= MeetingCalendar.endingLead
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
        retry.isHidden = !presentation.enabled(.music) || !spotify.permissionDenied
        if !presentation.isVisible {
            status.title = "Island is hidden"
        } else if !presentation.enabled(.music) {
            status.title = "Music is off"
        } else if spotify.permissionDenied {
            status.title = "Spotify access blocked in Privacy & Security › Automation"
        } else if let track = spotify.track {
            status.title = "\(track.playing ? "Playing" : "Paused") · \(track.title)"
        } else {
            status.title = "Waiting for Spotify playback"
        }
    }

    @objc private func showSettings() { openSettingsWindow(section: .general) }
    @objc private func showSports() {
        presentation.gamesPath = []
        openSettingsWindow(section: .games)
    }

    private func showGame(_ game: SportsGame, page: GamePage.Page = .summary) {
        presentation.gamesPath = [.game(game, page: page)]
        if !presentation.pinned {
            dashboardOpen = false
            closeDashboardOptions()
        }
        alerts.dismiss()
        syncPanel()
        openSettingsWindow(section: .games)
    }

    /// A closed window keeps its pages, and an open game page would keep refreshing.
    private func settingsClosed() {
        presentation.gamesPath = []
        presentation.followingPath.removeAll { if case .game = $0 { true } else { false } }
    }

    private func openSettingsWindow(section: IslandSettings.Section) {
        if section == .games { presentation.gamesPage = .board }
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
                sports: sports, calendar: calendar, quiet: quiet, clipboard: clipboard, keys: keys, glances: glances, presentation: presentation,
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
            NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
                .sink { [weak self] _ in self?.settingsClosed() }
                .store(in: &subscriptions)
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
        // Setting this at all makes the window take every click inside it. Otherwise one on its clear edges, or where
        // it was a moment ago while it shrinks, would land on whatever is behind it, such as a browser tab.
        panel.ignoresMouseEvents = false

        let host = IslandHost(rootView: IslandView(
            spotify: spotify, sports: sports, calendar: calendar, timers: timers, jobs: jobs,
            shelf: shelf, clipboard: clipboard, mirror: mirror, alerts: alerts, quiet: quiet, glances: glances, devices: devices, presentation: presentation,
            openSettings: { [weak self] in self?.showSettings() },
            openSports: { [weak self] in self?.showSports() },
            openGame: { [weak self] game, page in self?.showGame(game, page: page) },
            toggleDashboardDetails: { [weak self] in self?.toggleDashboardDetails() },
            setDashboardExpanded: { [weak self] expanded in self?.setDashboardExpanded(expanded) },
            setTimerSetup: { [weak self] open in
                self?.presentation.timerSetupOpen = open
                if !open && self?.presentation.editingQuestion != true { self?.setTyping(false) }
                self?.syncPanel()
            },
            setTyping: { [weak self] in self?.setTyping($0) },
            setUtility: { [weak self] tool in self?.animateContents { $0.setUtility(tool) } },
            peekShelf: { [weak self] in
                guard let self, self.presentation.layout.mode == .dashboard, self.presentation.utility == nil else { return }
                self.presentation.shelfPeeking = true
                self.setUtility(.shelf)
            },
            showDay: { [weak self] day in
                self?.animateContents { island in
                    // The unfolded event stays that way when the day fills in around it.
                    if island.presentation.utility == .agenda, island.presentation.agendaDay != day { island.presentation.openEvent = nil }
                    island.presentation.agendaDay = day
                    island.openFromAlert()
                    island.presentation.shelfPeeking = false
                    island.setUtility(.agenda)
                    island.syncPanel()
                }
            },
            toggleEvent: { [weak self] key in
                self?.animateContents { island in
                    island.presentation.openEvent = island.presentation.openEvent == key ? nil : key
                    island.openFromAlert()
                    island.syncPanel()
                }
            },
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
            toggleQuiet: { [weak self] in
                self?.animateContents { app in
                    if app.quiet.isOn { app.quiet.turnOff() } else { app.presentation.quietSetupOpen.toggle() }
                    app.syncPanel()
                }
            },
            startQuiet: { [weak self] length in
                self?.animateContents { app in
                    app.quiet.turnOn(length)
                    app.presentation.quietSetupOpen = false
                    app.syncPanel()
                }
            },
            toggleHidden: { [weak self] in
                self?.animateContents { app in
                    app.presentation.hiddenOpen.toggle()
                    app.syncPanel()
                }
            },
            dismissAlert: { [weak self] in
                guard let self else { return }
                self.alerts.dismiss()
                self.syncPanel()
                self.closedUnderPointer = self.presentation.layout.mode == .compact
            },
            endTimer: { [weak self] in
                guard let self else { return }
                self.timers.dismiss()
                self.syncPanel()
                self.closedUnderPointer = true
            },
            hideIsland: { [weak self] in self?.setVisibility(false) },
            quit: { NSApp.terminate(nil) }
        ))
        host.shelfDragChanged = { [weak self] active in self?.updateShelfDrag(active) }
        host.receiveShelfContent = { [weak self] content in self?.shelf.add(content) }
        // Using the Shelf keeps it open. A click anywhere else in the island lets go of its selection.
        panel.mousePressed = { [weak self] in
            guard let self else { return }
            if self.isOverShelf(self.pointerLocation()) {
                self.presentation.shelfPeeking = false
            } else {
                self.openShelf.select([])
            }
        }
        host.registerForDraggedTypes(IslandShelf.pasteboardTypes)
        host.sizingOptions = []
        panel.contentView = host
        panel.keyboardLost = { [weak self] in self?.setTyping(false) }
        self.panel = panel

        // Reading the pointer location works across apps without an event tap or Input Monitoring.
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] timer in
            nonisolated(unsafe) let timer = timer
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updatePointer()
                if let pause = self.pointerPause { timer.fireDate = Date(timeIntervalSinceNow: pause) }
            }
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

    private func toggleDashboardDetails() {
        guard !presentation.requiresFullDashboard else { return }
        animateContents { island in
            let state = island.presentation
            state.toggleDetailsPreference()
            if !state.showsAll {
                island.setTyping(false)
                state.timerSetupOpen = false
                state.powerOptionsOpen = false
                state.hiddenOpen = false
                state.openEvent = nil
                island.setUtility(nil)
            }
            island.syncPanel()
        }
    }

    private func closeDashboardOptions() {
        presentation.restoreDetailsPreference()
        if presentation.ask.busy || !presentation.ask.question.isEmpty || !presentation.ask.answer.isEmpty {
            presentation.ask.clear()
        }
        presentation.powerOptionsOpen = false
        presentation.hiddenOpen = false
        presentation.timerSetupOpen = false
        presentation.quietSetupOpen = false
        setTyping(false)
        presentation.catchUpGameID = nil
        presentation.utility = nil
        presentation.openEvent = nil
        presentation.shelfPeeking = false
        presentation.pinned = false
        presentation.shelfReceiving = false
        mirror.close()
        stopWatchingForClicksAway()
        previousDashboardFrame = nil
    }

    /// Moves what's inside the island together with its edge. Otherwise rows jump to their new places while it's still growing.
    private func animateContents(_ change: (AppDelegate) -> Void) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion ? nil : IslandPresentation.motion) { change(self) }
    }

    /// The island opens around the pointer, which is already on the alert.
    private func openFromAlert() {
        if presentation.layout.mode == .alert {
            presentation.showsAll = true
            dashboardOpen = true
        }
    }

    private func setUtility(_ tool: IslandPresentation.Utility?) {
        if tool == .shelf && !presentation.enabled(.shelf) { return }
        if tool == .mirror && !presentation.enabled(.mirror) { return }
        guard presentation.utility != tool else { return }
        if presentation.utility == .mirror {
            mirror.close()
            stopWatchingForClicksAway()
        }
        if tool != nil { presentation.showsAll = true }
        presentation.utility = tool
        if tool != .agenda {
            presentation.openEvent = nil
            presentation.agendaDay = .today
        }
        leftShelfAt = nil
        if tool != .shelf { presentation.shelfPeeking = false }
        if tool == .mirror {
            if presentation.editingQuestion { setTyping(false) }
            presentation.quietSetupOpen = false
            mirror.open()
            watchForClicksAway()
        }
        syncPanel()
    }

    /// Seeing clicks in other apps needs no permission. The second monitor covers the app's own windows.
    private func watchForClicksAway() {
        stopWatchingForClicksAway()
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        clickMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
                MainActor.assumeIsolated { self?.clickedAway() }
            },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
                MainActor.assumeIsolated { self?.clickedAway() }
                return event
            }
        ].compactMap { $0 }
    }

    private func stopWatchingForClicksAway() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
    }

    /// Closes an alert or Mirror after a click outside the island. Mirror takes the island with it unless it's pinned.
    /// The first time Mirror opens, that click can be the answer to macOS asking about the camera.
    private func clickedAway(undecided: Bool = AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined) {
        guard !presentation.layout.frame.insetBy(dx: -5, dy: -5).contains(pointerLocation()) else { return }
        if presentation.layout.mode == .alert {
            alerts.dismiss()
            syncPanel()
            return
        }
        guard presentation.utility == .mirror, !undecided else { return }
        if presentation.pinned {
            animateContents { $0.setUtility(nil) }
        } else {
            setDashboardExpanded(false)
        }
    }

    private func updateShelfDrag(_ active: Bool) {
        guard presentation.isVisible, presentation.shelfReceiving != active else { return }
        presentation.shelfReceiving = active
        pointerChangedAt = ProcessInfo.processInfo.systemUptime
        if active {
            dashboardOpen = true
            presentation.powerOptionsOpen = false
            presentation.showsClipboard = false
            presentation.shelfPeeking = false
            setUtility(.shelf)
            syncPanel()
        }
    }

    /// A pointer at rest needs fewer looks. It's back to full speed before a moving one can reach the island.
    private var pointerPause: TimeInterval? {
        guard panel?.isVisible == true else { return 0.5 }
        let pointer = pointerLocation(), now = ProcessInfo.processInfo.systemUptime
        if pointer != lastPointer || NSEvent.pressedMouseButtons != 0 {
            lastPointer = pointer
            pointerMovedAt = now
        }
        return now - pointerMovedAt > 1 ? 0.1 : nil
    }

    /// Takes the keyboard for an active field and returns it when editing ends.
    private func setTyping(_ typing: Bool) {
        guard let panel, presentation.isTyping != typing else { return }
        if !typing { presentation.editingQuestion = false }
        presentation.isTyping = typing
        panel.isTyping = typing
        if typing {
            takeKeyboard(panel)
        } else if panel.isKeyWindow {
            // Reordering is what hands the keyboard back to the app that had it.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    private func updatePointer() {
        guard let panel, panel.isVisible else {
            shelfShortcuts.active = []
            return
        }
        let layout = presentation.layout
        var pointer = pointerLocation()
        // At the very top of the screen, the pointer sits exactly on the island's border, which counts as outside.
        if abs(pointer.y - layout.frame.maxY) <= 1 { pointer.y = layout.frame.maxY - 1 }
        let dashboard = layout.mode == .dashboard
        let overMusic = !dashboard && spotify.track != nil &&
            // Above and below the buttons, the bar opens as it does anywhere else.
            [layout.musicControlsFrame, layout.artworkFrame].contains { $0.insetBy(dx: -5, dy: 4).contains(pointer) }
        let overTimer = layout.mode == .compact && timers.session?.finished == false && layout.timerControlFrame.insetBy(dx: 0, dy: 4).contains(pointer)

        // Use the visible layout, not the temporary window bounds used during animation.
        // Give the open island a little slack so incidental edge crossings don't close it.
        let insideDashboard = dashboard && layout.frame.insetBy(dx: -5, dy: -5).contains(pointer)
        // The compact island can be wider than the dashboard. Its area still counts while the dashboard
        // is open; otherwise closing would put it back under the pointer and open it again.
        let besideDashboard = dashboard && !insideDashboard && !presentation.pinned
            && panelLayout(for: .compact).map { opensDashboard(pointer, from: $0) } == true
        if besideDashboard { approachingDashboard = true } else if insideDashboard || !dashboard { approachingDashboard = false }
        shelfShortcuts.active = !insideDashboard || presentation.isTyping || presentation.utility != .shelf ? []
            : (openShelf.selection.isEmpty ? [.paste] : [.paste, .copy])
        if insideDashboard || previousDashboardFrame?.contains(pointer) == false {
            previousDashboardFrame = nil
        }
        // An alert can open beneath a resting pointer. That shouldn't hold it open or expand it.
        if let start = pointerAtAlert, hypot(pointer.x - start.x, pointer.y - start.y) > 4 { pointerAtAlert = nil }
        let resting = layout.mode == .alert && pointerAtAlert != nil
        let wantsDashboard = dashboard
            ? insideDashboard || besideDashboard || previousDashboardFrame != nil
            : opensDashboard(pointer, from: layout) && !overMusic && !overTimer && !resting
                // The bar can grow beneath a resting pointer while a level shows.
                && glances.showing == nil
                && !closedUnderPointer && !(layout.mode == .alert && layout.alertCloseFrame.contains(pointer))
        if closedUnderPointer, layout.mode != .compact || !opensDashboard(pointer, from: layout) { closedUnderPointer = false }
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
        guard !dashboardOpenedByAccessibility, !presentation.shelfReceiving, !openShelf.menuOpen,
              presentation.utility != .mirror else { return }
        closeShelfPeek(pointer: pointer, now: now)
        // Allows time to come down to the dashboard from beside it.
        let dwell = wantsDashboard ? 0.1 : (approachingDashboard ? 0.5 : 0.23)
        if presentation.pinned || presentation.isTyping, !wantsDashboard { return }
        guard wantsDashboard != dashboardOpen, now - pointerChangedAt >= dwell else { return }
        dashboardOpen = wantsDashboard
        if !wantsDashboard { closeDashboardOptions() }
        syncPanel()
    }

    /// The bar and a little space around it, so a quick move toward the camera doesn't need exact aim.
    private func opensDashboard(_ pointer: CGPoint, from layout: IslandPresentation.Layout) -> Bool {
        let bar = layout.mode == .compact ? layout.frame : layout.barFrame
        if bar.contains(pointer) { return true }
        if layout.bareNotch { return false }
        // An alert's own content is right below its bar.
        let below: CGFloat = layout.mode == .compact ? 8 : 0
        let area = CGRect(x: bar.minX - 12, y: bar.minY - below, width: bar.width + 24, height: bar.height + below)
        guard area.contains(pointer) else { return false }
        // The app's menu bar icon can be right beside the bar.
        guard let button = statusItem?.button, let window = button.window, window.isVisible else { return true }
        return !window.convertToScreen(button.convert(button.bounds, to: nil)).contains(pointer)
    }

    /// The Shelf is always just above the bottom row.
    private func isOverShelf(_ pointer: CGPoint) -> Bool {
        let layout = presentation.layout
        guard layout.mode == .dashboard, presentation.utility == .shelf, layout.frame.contains(pointer) else { return false }
        let bottom = layout.frame.minY + IslandPresentation.bottomPadding + IslandPresentation.controlsHeight + presentation.askSpace
        let height = IslandPresentation.shelfHeight + IslandPresentation.sectionSpacing * 1.5
        return pointer.y > bottom && pointer.y <= bottom + height
    }

    /// A Shelf opened by hovering closes once the pointer moves up off it. It stays while the pointer
    /// is on the bottom row, so those buttons don't move just as they're about to be clicked.
    private func closeShelfPeek(pointer: CGPoint, now: TimeInterval) {
        let frame = presentation.layout.frame
        let onControls = frame.contains(pointer)
            && pointer.y <= frame.minY + IslandPresentation.bottomPadding + IslandPresentation.controlsHeight + presentation.askSpace
        guard presentation.shelfPeeking, !onControls, !isOverShelf(pointer), NSEvent.pressedMouseButtons == 0 else {
            leftShelfAt = nil
            return
        }
        let left = leftShelfAt ?? now
        leftShelfAt = left
        if now - left >= 0.4 { setUtility(nil) }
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
            glances.reset()
            jobsWereShown = false
            pointerWantsDashboard = false
            if presentation.utility != .mirror { stopWatchingForClicksAway() }
            return
        }
        updateUrgency()
        let showsDashboard = dashboardOpen || presentation.powerOptionsOpen
        if !showsDashboard {
            if presentation.lifted != nil { presentation.lifted = nil }
            presentation.leadGameID = nil
        } else if presentation.layout.mode != .dashboard {
            presentation.lifted = presentation.urgent
            presentation.leadGameID = sports.barGames.first?.id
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
        // An expanded alert watches for clicks outside it, as Mirror does.
        if mode == .alert {
            if clickMonitors.isEmpty { watchForClicksAway() }
        } else if presentation.utility != .mirror {
            stopWatchingForClicksAway()
        }

        if mode == .dashboard {
            presentation.updateDashboardActivity(playing: spotify.track?.playing == true, sports: sports,
                                                 calendar: calendar, timers: timers, jobs: jobs)
        }
        glances.barIsFree = mode == .compact
        spotify.isWatched = mode == .dashboard
        guard let layout = panelLayout(for: mode) else { return }
        let visible = panel.isVisible
        let previousLayout = presentation.layout
        if layout != previousLayout || !visible {
            let animated = animate && visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if mode != previousLayout.mode {
                pointerChangedAt = ProcessInfo.processInfo.systemUptime
                // Keep menu bar status items from intercepting clicks in the dashboard header.
                panel.level = mode == .dashboard ? NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1) : .statusBar
                if mode == .dashboard {
                    panel.orderFrontRegardless()
                    calendar.sync(after: 10)
                    devices.refresh(after: 20)
                }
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

    /// Spotify takes the left and moves scores to the right. Without it, two games go on either side of the camera,
    /// and a single game has a team on each side unless it's set to stay together. Everything else goes on the right.
    private var compactItems: (leading: [CompactItem], trailing: [CompactItem]) {
        let shown = sports.barGames.prefix(2)
        let others = otherItems
        if spotify.track != nil {
            if shown.isEmpty && others.isEmpty { return ([.artwork], [.transport]) }
            let games = shown.map { CompactItem.game($0.id) }
            // A question from an agent keeps its place on the bar, ahead of the second score.
            let asking = jobs.foremost?.state == .needsYou ? Array(others.prefix(1)) : []
            return ([.music], Array((asking + games + Array(others.dropFirst(asking.count))).prefix(2)))
        }
        guard let first = shown.first else { return ([], Array(others.prefix(2))) }
        let extra = Array(others.prefix(1))
        if let second = shown.dropFirst().first {
            return ([.game(first.id)], [.game(second.id)] + extra)
        }
        guard presentation.splitsSingleGame else { return ([.game(first.id)], Array(others.prefix(2))) }
        return ([.team(first.id, home: true)], [.team(first.id, home: false)] + extra)
    }

    /// Everything besides music and games, most important first.
    private var otherItems: [CompactItem] {
        var ranked: [(item: CompactItem, rank: Int)] = []
        if let job = jobs.foremost { ranked.append((.job, job.state == .needsYou ? 0 : (job.finished ? 3 : 6))) }
        if !calendar.rows.isEmpty { ranked.append((.meeting, !calendar.meetings.isEmpty || isMeetingEnding ? 1 : 5)) }
        if presentation.enabled(.timers), let session = timers.session { ranked.append((.timer(paused: session.paused), session.finished ? 2 : 4)) }
        return ranked.sorted { $0.rank < $1.rank }.map(\.item)
    }

    private func panelLayout(for mode: IslandPresentation.Mode) -> IslandPresentation.Layout? {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        else { return nil }

        let top = screen.frame.maxY
        let center: CGFloat
        var cameraWidth: CGFloat
        var barHeight: CGFloat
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

        if mode == .dashboard { barHeight += 4 }
        let hasMusic = spotify.track != nil
        let items = compactItems
        // A level or device borrows the right side, or the music's side of an alert.
        let glance = glances.showing
        // The moon goes on the outside, so the rest keeps its place beside the camera.
        let usual = items.trailing + (quiet.isOn ? [.quiet] : [])
        let trailing = glance.map { [$0] } ?? usual
        // A score or level can tighten up to clear the menu bar icon; nothing else can.
        let reserved = trailing.reduce(IslandPresentation.width(of: trailing)) { $0 - ($1.isFlexible ? 21 : 0) }
        let leadingWing: CGFloat
        let trailingWing: CGFloat
        let idle = mode == .compact && items.leading.isEmpty && trailing.isEmpty
        let bareNotch = idle && !presentation.showIdleIndent
        if bareNotch {
            // Remove the shell margins and use only the camera cutout for pointer tracking.
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
               right.minX > left.maxX, screen.safeAreaInsets.top > 0 {
                cameraWidth = right.minX - left.maxX
                barHeight = screen.safeAreaInsets.top
            }
            leadingWing = 0
            trailingWing = 0
        } else if mode == .compact {
            leadingWing = IslandPresentation.wingWidth(items.leading, margin: 20)
            // Never narrower than usual, so a busy bar holds still.
            trailingWing = max(IslandPresentation.wingWidth(trailing, margin: 14),
                               IslandPresentation.wingWidth(usual, margin: 14))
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
                scoreEdgeInset = min(max(14, clearance), max(14, trailingWing - reserved))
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
            case .pregame(let notice): IslandPresentation.goalHeight(for: notice.detail(at: .now))
            case .meeting(let meeting): IslandPresentation.jobsHeight(calendar.startingWith(meeting).count)
            case .job(let job): IslandPresentation.jobAlertHeight(for: job.detail)
            default: IslandPresentation.activityHeight
            }
            contentHeight = height + IslandPresentation.bottomPadding
        case .dashboard:
            let available = top - screen.visibleFrame.minY - barHeight - 12
            (sportsHeight, contentHeight) = dashboardSize(available: available, hasMusic: hasMusic)
        }
        let grip: CGFloat = idle && !bareNotch ? 5 : 0
        let height = barHeight + contentHeight + grip
        return IslandPresentation.Layout(
            mode: mode, frame: CGRect(x: x, y: top - height, width: width, height: height),
            leadingWing: leadingWing, trailingWing: trailingWing, cameraWidth: cameraWidth,
            barHeight: barHeight, scoreEdgeInset: scoreEdgeInset,
            sportsHeight: sportsHeight, contentHeight: contentHeight,
            // An alert carries one message, so only the music controls stay beside it.
            leading: mode == .compact ? items.leading : (glance == .level ? [.level] : (hasMusic ? [.music] : [])),
            trailing: mode == .compact ? trailing : [], bareNotch: bareNotch
        )
    }

    private func dashboardSize(available: CGFloat, hasMusic: Bool) -> (CGFloat, CGFloat) {
        let spacing = IslandPresentation.sectionSpacing
        let calendarHeight = CalendarPane.height(calendar, activeOnly: !presentation.showsAll, isOpen: presentation.utility == .agenda, day: presentation.agendaDay,
                                                 expanded: presentation.openEvent)
        if presentation.utility == .mirror {
            let meetingHeight = calendar.rows.isEmpty ? 0 : calendarHeight + spacing
            return (0, meetingHeight + IslandPresentation.mirrorHeight + IslandPresentation.controlsHeight
                + IslandPresentation.bottomPadding + spacing)
        }
        let games = presentation.gameRows(sports)
        let rows = games.reduce(CGFloat.zero) { height, row in
            let heights = row.map { game in
                let showCatchUp = presentation.catchUpGameID == game.id && game.isLive
                return IslandPresentation.gameHeight(
                    hasPlay: sports.play(for: game) != nil,
                    catchUpCount: showCatchUp ? sports.recentPlays(for: game).count : nil
                )
            }
            return height + (heights.max() ?? 0)
        } + IslandPresentation.gameSpacing * CGFloat(max(0, games.count - 1))
        let timerHeight = presentation.timerSetupOpen ? IslandPresentation.timerSetupHeight
            : (presentation.showsTimer(timers) ? IslandPresentation.activityHeight : 0)
        let jobCount = jobs.visible.count
        let hasBatteries = presentation.showsAll && glances.showsDevices && !devices.visible.isEmpty
        // Each section includes trailing spacing except the last one.
        let controls = presentation.showsAll ? IslandPresentation.controlsHeight + spacing + presentation.askSpace : 0
        let sections = controls
            + (hasMusic ? IslandPresentation.musicHeight + spacing : 0)
            + (calendarHeight == 0 ? 0 : calendarHeight + spacing)
            + (jobCount == 0 ? 0 : IslandPresentation.jobsHeight(jobCount) + spacing)
            + (timerHeight == 0 ? 0 : timerHeight + spacing)
            + presentation.quietSetupSpace
            + (hasBatteries ? BatteryStrip.height + spacing : 0)
            + (presentation.utility == .shelf ? IslandPresentation.shelfHeight + spacing : 0)
            + (games.isEmpty ? 0 : spacing)
            + (presentation.showsAll && sports.nextGame != nil ? IslandPresentation.nextGameHeight + spacing : 0)
        let fixedHeight = IslandPresentation.bottomPadding + max(0, sections - spacing)
        let hiddenRows = presentation.hiddenOpen ? HiddenItems.all(calendar: calendar, jobs: jobs, sports: sports,
                                                                  devices: devices, glances: glances).count : 0
        let sportsHeight = min(rows, max(0, available - fixedHeight - IslandPresentation.hiddenListHeight(hiddenRows)))
        return (sportsHeight, fixedHeight + IslandPresentation.hiddenListHeight(hiddenRows) + sportsHeight)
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
