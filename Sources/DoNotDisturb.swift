import AppKit
import Combine

/// Keeps the island from opening itself. The bar goes on as usual.
@MainActor
final class DoNotDisturb: ObservableObject {
    enum Length: CaseIterable {
        case hour, morning, open

        var title: String {
            switch self {
            case .hour: "For 1 Hour"
            case .morning: "Until Morning"
            case .open: "Until I Turn It Off"
            }
        }

        func end(from now: Date, calendar: Calendar = .current) -> Date {
            switch self {
            case .hour: now.addingTimeInterval(3600)
            case .morning: calendar.nextDate(after: now, matching: DateComponents(hour: 7), matchingPolicy: .nextTime)
                ?? now.addingTimeInterval(12 * 3600)
            case .open: .distantFuture
            }
        }
    }

    private static let untilKey = "quiet.until"
    private static let meetingsKey = "quiet.meetings"

    /// Nil when off.
    @Published private(set) var until: Date?
    @Published private(set) var allowsMeetings: Bool
    private let defaults: UserDefaults
    private var ending: Timer?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allowsMeetings = defaults.object(forKey: Self.meetingsKey) as? Bool ?? true
        if let saved = defaults.object(forKey: Self.untilKey) as? Date, saved > .now { until = saved }
        scheduleEnd()
    }

    var isOn: Bool { until != nil }

    /// Timers always come through, since they were asked for.
    var muted: Set<IslandAlert.Kind> {
        guard isOn else { return [] }
        return Set(IslandAlert.Kind.allCases).subtracting(allowsMeetings ? [.timer, .meeting, .ending] : [.timer])
    }

    var summary: String {
        guard let until else { return "Do Not Disturb" }
        guard until != .distantFuture else { return "Do Not Disturb is on" }
        return "Do Not Disturb is on until \(until.formatted(date: .omitted, time: .shortened))"
    }

    func turnOn(_ length: Length) { set(length.end(from: .now)) }
    func turnOff() { set(nil) }

    func setAllowsMeetings(_ allowed: Bool) {
        allowsMeetings = allowed
        defaults.set(allowed, forKey: Self.meetingsKey)
    }

    private func set(_ date: Date?) {
        until = date
        defaults.set(date, forKey: Self.untilKey)
        scheduleEnd()
    }

    /// A set time rather than a delay, so it still ends on time after the Mac sleeps.
    private func scheduleEnd() {
        ending?.invalidate()
        ending = nil
        guard let until, until != .distantFuture else { return }
        let timer = Timer(fire: until, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.turnOff() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ending = timer
    }

    /// Opens at the pointer, and returns once something is chosen or it's closed.
    func showMenu() {
        let menu = menu()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title: "Do Not Disturb"))
        for length in Length.allCases {
            let item = menu.addItem(withTitle: length.title, action: #selector(choose), keyEquivalent: "")
            item.target = self
            item.representedObject = length
        }
        return menu
    }

    @objc private func choose(_ item: NSMenuItem) {
        if let length = item.representedObject as? Length { turnOn(length) }
    }
}
