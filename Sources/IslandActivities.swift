import AppKit

struct TimerSession: Codable, Equatable {
    enum Kind: String, Codable {
        case timer = "Timer"
        case focus = "Focus"
        var icon: String { self == .timer ? "timer" : "scope" }
    }

    let kind: Kind
    var deadline: Date?
    var pausedSeconds: TimeInterval

    var finished: Bool { deadline == nil && pausedSeconds == 0 }
    var paused: Bool { deadline == nil && !finished }

    func isUrgent(at now: Date) -> Bool { finished || (!paused && secondsLeft(at: now) <= 60) }

    func secondsLeft(at now: Date) -> TimeInterval {
        max(0, deadline?.timeIntervalSince(now) ?? pausedSeconds)
    }

    func countdown(at now: Date) -> String {
        let seconds = Int(ceil(secondsLeft(at: now)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

@MainActor
final class IslandTimers: ObservableObject {
    @Published private(set) var session: TimerSession?
    /// Finished, and not yet dismissed or restarted, since the app opened.
    @Published private(set) var justFinished = false
    private let defaults: UserDefaults?
    private let key = "activities.timer"
    var soundEnabled = true
    private var deadlineTask: Task<Void, Never>?

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: key) {
            session = try? JSONDecoder().decode(TimerSession.self, from: data)
        }
        scheduleDeadline()
    }

    func start(_ kind: TimerSession.Kind, minutes: Int) {
        justFinished = false
        update(TimerSession(kind: kind, deadline: Date().addingTimeInterval(Double(minutes * 60)), pausedSeconds: 0))
    }

    func togglePause() {
        guard var session, !session.finished else { return }
        if session.paused {
            session.deadline = Date().addingTimeInterval(session.pausedSeconds)
            session.pausedSeconds = 0
        } else {
            let seconds = session.secondsLeft(at: .now)
            guard seconds > 0 else {
                finish()
                return
            }
            session.pausedSeconds = seconds
            session.deadline = nil
        }
        update(session)
    }

    func dismiss() {
        justFinished = false
        update(nil)
    }

    private func finish() {
        guard let session else { return }
        update(TimerSession(kind: session.kind, deadline: nil, pausedSeconds: 0))
        justFinished = true
        if soundEnabled { NSSound.beep() }
    }

    private func update(_ session: TimerSession?) {
        self.session = session
        if let session, let data = try? JSONEncoder().encode(session) {
            defaults?.set(data, forKey: key)
        } else {
            defaults?.removeObject(forKey: key)
        }
        scheduleDeadline()
    }

    private func scheduleDeadline() {
        deadlineTask?.cancel()
        guard let deadline = session?.deadline else { return }
        deadlineTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
            if !Task.isCancelled { self?.finish() }
        }
    }
}
