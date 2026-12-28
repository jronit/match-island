import AppKit
import SwiftUI

@main enum SettingsTests {
    @MainActor static func main() {
        let domain = "matchisland.harness.SettingsTests"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        let presentation = delegate.presentation
        presentation.featureChanged = { [weak delegate] in delegate?.featureChanged($0, $1) }
        var failures = 0
        @MainActor func check(_ condition: Bool, _ message: String) {
            print(condition ? "pass" : "FAIL", message)
            if !condition { failures += 1 }
        }
        Task { @MainActor in
            check(IslandSettings.Section.allCases.last == .general, "General is last")
            delegate.spotify.start(preview: true)
            presentation.binding(for: .music).wrappedValue = false
            check(delegate.spotify.track == nil, "Music releases the notch")
            check(!IslandPresentation().enabled(.music), "Music stays off after relaunch")
            presentation.binding(for: .music).wrappedValue = true
            check(delegate.spotify.track != nil, "Music starts again")
            delegate.sports.replayGoal()
            let saved = delegate.sports.preferences
            presentation.binding(for: .games).wrappedValue = false
            check(delegate.sports.barGames.isEmpty && delegate.sports.expandedGames.isEmpty, "Games clears both layouts")
            check(saved == delegate.sports.preferences, "Turning off Games keeps follows")
            delegate.timers.start(.timer, minutes: 10)
            presentation.binding(for: .timers).wrappedValue = false
            check(!delegate.timers.soundEnabled && !delegate.compactItems.trailing.contains(where: \.isTimer), "Timers are silent and hidden")
            presentation.binding(for: .timers).wrappedValue = true
            check(delegate.timers.session != nil && delegate.timers.soundEnabled, "Countdown survives a toggle")
            delegate.timers.dismiss()
            presentation.utility = .shelf
            presentation.binding(for: .shelf).wrappedValue = false
            check(presentation.utility == nil, "Shelf closes immediately")
            presentation.binding(for: .mirror).wrappedValue = false
            delegate.setUtility(.mirror)
            check(presentation.utility == nil, "Disabled mirror cannot open")
            if let output = ProcessInfo.processInfo.environment["SETTINGS_PREVIEWS"] {
                presentation.binding(for: .games).wrappedValue = true
                for section in IslandSettings.Section.allCases {
                    delegate.openSettingsWindow(section: section)
                    try? await Task.sleep(for: .milliseconds(550))
                    guard let view = delegate.settingsWindow?.contentView,
                          let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to:
                        URL(fileURLWithPath: output).appendingPathComponent("\(section).png"))
                }
            }
            defaults.removePersistentDomain(forName: domain)
            print("failures:", failures)
            exit(Int32(failures))
        }
        app.run()
    }
}
