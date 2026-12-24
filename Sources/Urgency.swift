import AppKit
import Combine

/// Something worth expanding the island for. Lower ranks go first.
enum IslandAlert: Equatable {
    case meeting(UpcomingMeeting)
    case ending(UpcomingMeeting, next: UpcomingMeeting?)
    case timer(TimerSession)
    case job(Job)
    case goal(ScoreMoment)
    case pregame(PregameNotice)

    enum Kind: Int, CaseIterable { case meeting, request, ending, timer, finished, goal, pregame }

    var kind: Kind {
        switch self {
        case .meeting: .meeting
        case .ending: .ending
        case .timer: .timer
        case .job(let job): job.finished ? .finished : .request
        case .goal: .goal
        case .pregame: .pregame
        }
    }

    var id: String {
        switch self {
        case .meeting(let meeting): "meeting:\(meeting.key)"
        case .ending(let meeting, _): "ending:\(meeting.key)"
        case .timer: "timer"
        case .job(let job): "job:\(job.id)"
        case .goal(let moment): "goal:\(moment.game.id)"
        case .pregame(let notice): "pregame:\(notice.game.id)"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .meeting: 12
        case .job(let job): job.finished ? 8 : 12
        case .timer, .pregame, .ending: 8
        case .goal: 6
        }
    }

    /// A finished timer or an open request waits until it is shown. Everything else goes stale.
    func isCurrent(arrived: Date, now: Date) -> Bool {
        switch self {
        case .meeting(let meeting): now < meeting.start.addingTimeInterval(120)
        case .ending(let meeting, _): !meeting.isOver(at: now)
        case .timer: true
        case .job(let job): !job.finished || now.timeIntervalSince(arrived) < 120
        case .goal: now.timeIntervalSince(arrived) < 30
        case .pregame(let notice): now < notice.game.startsAt && now.timeIntervalSince(arrived) < 300
        }
    }

    func announcement(at now: Date) -> String {
        switch self {
        case .meeting(let meeting):
            "\(meeting.title). \(meeting.timing(at: now))"
        case .ending(let meeting, let next): "\(meeting.minutesLeft(at: now)) minutes left in \(meeting.title). \(meeting.afterward(next))"
        case .timer(let session): "\(session.kind.rawValue) complete"
        case .job(let job): [job.title, job.status(at: now), job.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
        case .goal(let moment): "\(moment.title). \(moment.game.matchup), \(moment.game.score)"
        case .pregame(let notice): "\(notice.game.matchup). \(notice.title(at: now)). \(notice.detail(at: now))"
        }
    }
}

/// The one item the dashboard lifts and the compact bar emphasizes.
enum UrgentItem: Equatable {
    case meeting, timer, job(Job.ID), game(SportsGame.ID)
}

/// Shows one alert at a time and never cuts one off. Others wait, most important first.
@MainActor
final class AlertCenter: ObservableObject {
    @Published private(set) var current: IslandAlert?

    private struct Entry {
        var alert: IslandAlert
        var arrived: Date
    }

    private var waiting: [Entry] = []
    private var visibleKinds: Set<IslandAlert.Kind> = []
    private var dashboardOpen = false
    private var closing: Task<Void, Never>?
    private var closesAt: Date?
    private var remaining: TimeInterval = 0

    /// Do Not Disturb holds these back. They wait like any other, so what's still current shows when it ends.
    var muted: Set<IslandAlert.Kind> = [] {
        didSet {
            guard muted != oldValue else { return }
            if let current, isMuted(current) { finish() } else { advance() }
        }
    }

    private func isMuted(_ alert: IslandAlert) -> Bool {
        // A replay was just asked for.
        if case .goal(let moment) = alert, moment.game.isReplay { return false }
        return muted.contains(alert.kind)
    }

    /// The pointer is on a compact control, so nothing should open beneath it.
    var controlsInUse = false {
        didSet { if controlsInUse != oldValue { advance() } }
    }

    /// The pointer is on the alert, so it stays open.
    var held = false {
        didSet {
            guard held != oldValue, current != nil else { return }
            if held {
                remaining = max(0, closesAt?.timeIntervalSinceNow ?? 0)
                closing?.cancel()
            } else {
                close(after: max(2, remaining))
            }
        }
    }

    func add(_ alert: IslandAlert) {
        // Already on screen in the dashboard, so there is nothing left to announce.
        guard !visibleKinds.contains(alert.kind) else { return }
        if current?.id == alert.id {
            current = alert
            if held { remaining = alert.duration } else { close(after: alert.duration) }
            return
        }
        waiting.removeAll { $0.alert.id == alert.id }
        waiting.append(Entry(alert: alert, arrived: .now))
        advance()
    }

    /// Replaces an alert's details, such as a scorer arriving after the score, without extending it.
    func update(_ alert: IslandAlert) {
        if current?.id == alert.id, current != alert { current = alert }
        if let index = waiting.firstIndex(where: { $0.alert.id == alert.id }) { waiting[index].alert = alert }
    }

    func withdraw(_ kind: IslandAlert.Kind) {
        waiting.removeAll { $0.alert.kind == kind }
        if current?.kind == kind { finish() }
    }

    func withdrawWaitingGoals(except games: Set<SportsGame.ID>) {
        waiting.removeAll {
            if case .goal(let moment) = $0.alert { return !games.contains(moment.game.id) }
            return false
        }
    }

    /// Keeps job alerts current, and drops those that were answered or cleared.
    func refresh(_ jobs: [Job]) {
        func latest(_ alert: IslandAlert) -> IslandAlert? {
            guard case .job(let old) = alert else { return alert }
            return jobs.first { $0.id == old.id && $0.state != .working }.map { .job($0) }
        }
        waiting = waiting.compactMap { entry in latest(entry.alert).map { Entry(alert: $0, arrived: entry.arrived) } }
        guard let current else { return }
        if let updated = latest(current) {
            if updated != current { self.current = updated }
        } else {
            finish()
        }
    }

    /// Keeps meeting alerts current, and drops those that were joined, hidden, or moved.
    func update(meetings: [UpcomingMeeting]) {
        func latest(_ alert: IslandAlert) -> IslandAlert? {
            guard case .meeting(let old) = alert else { return alert }
            return meetings.first { $0.key == old.key }.map { .meeting($0) }
        }
        waiting = waiting.compactMap { entry in latest(entry.alert).map { Entry(alert: $0, arrived: entry.arrived) } }
        guard let current else { return }
        if let updated = latest(current) {
            if updated != current { self.current = updated }
        } else {
            finish()
        }
    }

    func dashboardChanged(open: Bool, showing kinds: Set<IslandAlert.Kind>) {
        guard open != dashboardOpen || kinds != visibleKinds else { return }
        dashboardOpen = open
        visibleKinds = kinds
        waiting.removeAll { kinds.contains($0.alert.kind) }
        if open, current != nil { finish() } else { advance() }
    }

    /// Closes the open alert. The next one waiting, if any, follows.
    func dismiss() {
        if current != nil { finish() }
    }

    func reset() {
        waiting = []
        finish()
    }

    private func advance() {
        guard current == nil, !dashboardOpen, !controlsInUse else { return }
        let now = Date()
        waiting.removeAll { !$0.alert.isCurrent(arrived: $0.arrived, now: now) }
        guard let next = waiting.filter({ !isMuted($0.alert) }).min(by: {
            ($0.alert.kind.rawValue, $0.arrived) < ($1.alert.kind.rawValue, $1.arrived)
        }) else { return }
        waiting.removeAll { $0.alert.id == next.alert.id }
        held = false
        current = next.alert
        close(after: next.alert.duration)
        NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
            .announcement: next.alert.announcement(at: now),
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    private func close(after seconds: TimeInterval) {
        closing?.cancel()
        closesAt = Date().addingTimeInterval(seconds)
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.finish() }
        }
    }

    private func finish() {
        closing?.cancel()
        closing = nil
        if current != nil { current = nil }
        held = false
        advance()
    }
}

extension ScoreMoment {
    /// The alert already says Replay beneath the score.
    var alertDetail: String {
        game.isReplay ? detail.replacingOccurrences(of: " · Replay", with: "") : detail
    }
}
