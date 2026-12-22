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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let spotify = Spotify()
    private let sports = LiveSports()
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
    private var lastPointerInside = false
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

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        placePanel(for: presentation.mode)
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

    @objc private func showSettings() {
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
                sports: sports, presentation: presentation,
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
            spotify: spotify, sports: sports, presentation: presentation,
            openSettings: { [weak self] in self?.showSettings() },
            togglePowerOptions: { [weak self] in
                self?.presentation.powerOptionsOpen.toggle()
                self?.updateExpansion()
            },
            hideIsland: { [weak self] in self?.setVisibility(false) },
            quit: { NSApp.terminate(nil) }
        ))
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        placePanel(for: .compact)

        // Reading the pointer location works across apps without an event tap or Input Monitoring.
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func updatePointer() {
        guard let panel, panel.isVisible else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let frame = panel.frame
        // An incoming alert can appear under the pointer. Only the compact bar opens the dashboard.
        let grip: CGFloat = presentation.mode == .compact && spotify.track == nil && sports.displayedGame == nil ? 5 : 0
        let triggerHeight = presentation.barHeight + grip
        let hoverArea = presentation.mode == .dashboard
            ? frame
            : NSRect(x: frame.minX, y: frame.maxY - triggerHeight, width: frame.width, height: triggerHeight)
        let inside = hoverArea.contains(NSEvent.mouseLocation)
        if lastPointerInside != inside {
            lastPointerInside = inside
            pointerChangedAt = now
        }
        guard presentation.pointerInside != inside, now - pointerChangedAt >= 0.16 else { return }
        presentation.pointerInside = inside
        if !inside { presentation.powerOptionsOpen = false }
        sports.isInteracting = inside
        updateExpansion()
    }

    private func syncPanel() {
        guard let panel else { return }
        guard presentation.isVisible else {
            panel.orderOut(nil)
            resizeTask?.cancel()
            resizeTask = nil
            presentation.pointerInside = false
            presentation.mode = .compact
            presentation.powerOptionsOpen = false
            sports.isInteracting = false
            lastPointerInside = false
            return
        }
        let previousMode = presentation.mode
        updateExpansion()
        if previousMode == presentation.mode && resizeTask == nil {
            placePanel(for: presentation.mode)
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func updateExpansion() {
        let mode: IslandPresentation.Mode
        if presentation.pointerInside || presentation.powerOptionsOpen {
            mode = .dashboard
        } else if sports.moment != nil {
            mode = .alert
        } else {
            mode = .compact
        }
        guard mode != presentation.mode else { return }
        resizeTask?.cancel()
        resizeTask = nil
        if mode != .compact { placePanel(for: mode) }
        presentation.mode = mode

        if mode == .compact {
            resizeTask = Task {
                try? await Task.sleep(for: .milliseconds(190))
                if !Task.isCancelled {
                    placePanel(for: .compact)
                    resizeTask = nil
                }
            }
        }
    }

    private func placePanel(for mode: IslandPresentation.Mode) {
        guard let panel,
              let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
        else { return }

        let top = screen.frame.maxY
        var center = screen.frame.midX
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           right.minX > left.maxX {
            presentation.cameraWidth = right.minX - left.maxX + 4
            center = (right.minX + left.maxX) / 2
            presentation.barHeight = max(25, screen.safeAreaInsets.top)
        } else {
            presentation.cameraWidth = 28
            presentation.barHeight = 30
        }
        let hasMusic = spotify.track != nil
        let hasGame = sports.displayedGame != nil
        let idle = !hasMusic && !hasGame
        if mode == .compact {
            presentation.leadingWing = hasMusic ? 108 : 12
            presentation.trailingWing = hasGame ? 124 : 12
        } else {
            let panelWidth: CGFloat = mode == .dashboard ? 454 : 407
            let wing = max(124, (panelWidth - presentation.cameraWidth) / 2)
            presentation.leadingWing = wing
            presentation.trailingWing = wing
        }
        presentation.width = presentation.cameraWidth + presentation.leadingWing + presentation.trailingWing
        let x = center - presentation.cameraWidth / 2 - presentation.leadingWing
        presentation.scoreEdgeInset = 14
        if let button = statusItem?.button, let statusWindow = button.window, statusWindow.isVisible {
            let statusBounds = statusWindow.convertToScreen(button.convert(button.bounds, to: nil))
            if statusBounds.maxY >= top - presentation.barHeight,
               statusBounds.minX >= center + presentation.cameraWidth / 2 {
                let clearance = x + presentation.width - statusBounds.minX + 6
                presentation.scoreEdgeInset = min(max(14, clearance), max(14, presentation.trailingWing - 89))
            }
        }
        let available = top - screen.visibleFrame.minY - presentation.barHeight - 12
        switch mode {
        case .compact:
            presentation.sportsHeight = 0
            presentation.contentHeight = 0
        case .alert:
            presentation.sportsHeight = 0
            presentation.contentHeight = IslandPresentation.alertHeight + IslandPresentation.bottomPadding
        case .dashboard:
            sizeDashboard(available: available)
        }
        let height = presentation.barHeight + presentation.contentHeight + (mode == .compact && idle ? 5 : 0)
        let frame = NSRect(x: x, y: top - height, width: presentation.width, height: height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    private func sizeDashboard(available: CGFloat) {
        let games = sports.expandedGames
        let spacing = IslandPresentation.sectionSpacing
        let rows = games.reduce(CGFloat.zero) {
            $0 + IslandPresentation.scoreHeight(hasPlay: sports.play(for: $1) != nil)
        } + IslandPresentation.rowSpacing * CGFloat(max(0, games.count - 1))
        let hasMusic = spotify.track != nil
        let fixedHeight = IslandPresentation.controlsHeight + IslandPresentation.bottomPadding
            + (hasMusic ? IslandPresentation.musicHeight + spacing : 0)
            + (games.isEmpty ? 0 : spacing)
        presentation.sportsHeight = min(rows, max(0, available - fixedHeight))
        presentation.contentHeight = fixedHeight + presentation.sportsHeight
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
