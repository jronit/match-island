import AppKit
import Combine
import EventKit

struct UpcomingMeeting: Equatable {
    let id: String
    let title: String
    let start: Date
    let location: String?
    let joinURL: URL?

    /// A rescheduled meeting counts as a new one.
    var key: String { "\(id):\(start.timeIntervalSince1970)" }

    func countdown(at now: Date) -> String {
        let seconds = start.timeIntervalSince(now)
        guard seconds > 0 else { return "Now" }
        if seconds <= 60 { return "\(Int(ceil(seconds)))s" }
        return "\(Int(ceil(seconds / 60)))m"
    }

    static func joinURL(eventURL: URL?, location: String?, notes: String?) -> URL? {
        if let eventURL, isWebURL(eventURL) { return eventURL }
        let text = [location, notes].compactMap { $0 }.joined(separator: "\n")
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap(\.url)
            .first { url in
                guard isWebURL(url), let host = url.host?.lowercased() else { return false }
                return ["zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com",
                        "teams.live.com", "teams.cloud.microsoft", "webex.com", "meet.goto.com",
                        "chime.aws", "whereby.com", "facetime.apple.com"].contains {
                    host == $0 || host.hasSuffix("." + $0)
                }
            }
    }

    private static func isWebURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
}

@MainActor
final class MeetingCalendar: ObservableObject {
    @Published private(set) var meeting: UpcomingMeeting?
    @Published private(set) var authorization = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var requestingAccess = false
    @Published private(set) var enabled = UserDefaults.standard.object(forKey: "meetings.enabled") as? Bool ?? true

    /// Set once per meeting, a minute before it starts.
    @Published private(set) var alertingMeeting: UpcomingMeeting?
    @Published private(set) var joined: Set<String> = []
    @Published private var hidden: [UpcomingMeeting] = []

    static let leadMinutes = 5
    static let alertLead: TimeInterval = 60
    var hasAccess: Bool { authorization == .fullAccess }
    var needsSystemSettings: Bool { authorization == .denied || authorization == .restricted }

    private lazy var store = EKEventStore()
    private var observation: AnyCancellable?
    private var refreshTimer: Timer?
    private var preview = false
    private var alerted: Set<String> = []
    private var alertTask: Task<Void, Never>?

    func start(preview: Bool) {
        self.preview = preview
        if preview {
            meeting = UpcomingMeeting(id: "preview", title: "Design review", start: Date().addingTimeInterval(80),
                                      location: nil, joinURL: URL(string: "https://meet.google.com/"))
            scheduleAlert()
            return
        }

        observation = NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
        refresh()
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        UserDefaults.standard.set(enabled, forKey: "meetings.enabled")
        refresh()
    }

    func connect() {
        guard !requestingAccess, !preview else { return }
        if needsSystemSettings {
            if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(settings)
            }
            return
        }
        requestingAccess = true
        Task {
            defer {
                requestingAccess = false
                refresh()
            }
            _ = try? await store.requestFullAccessToEvents()
        }
    }

    func refresh() {
        guard !preview else { return }
        let status = EKEventStore.authorizationStatus(for: .event)
        if authorization != status { authorization = status }
        guard enabled, hasAccess else {
            if meeting != nil { meeting = nil }
            scheduleAlert()
            return
        }
        let now = Date()
        let gracePeriod: TimeInterval = 5 * 60
        let latestStart = now.addingTimeInterval(Double(Self.leadMinutes * 60))
        let range = store.predicateForEvents(withStart: now.addingTimeInterval(-gracePeriod),
                                             end: latestStart, calendars: nil)
        let candidates = store.events(matching: range).compactMap { event -> UpcomingMeeting? in
            guard !event.isAllDay, event.status != .canceled, event.endDate > now,
                  event.startDate > now.addingTimeInterval(-gracePeriod), event.startDate <= latestStart,
                  !(event.attendees ?? []).contains(where: { $0.isCurrentUser && $0.participantStatus == .declined })
            else { return nil }

            let url = UpcomingMeeting.joinURL(eventURL: event.url, location: event.location, notes: event.notes)
            guard url != nil || !(event.attendees ?? []).isEmpty else { return nil }
            return UpcomingMeeting(id: event.calendarItemIdentifier, title: event.title?.isEmpty == false ? event.title : "Meeting",
                                   start: event.startDate, location: url == nil ? event.location : nil, joinURL: url)
        }.filter { candidate in !hidden.contains { $0.key == candidate.key } }
        let next = candidates.min { lhs, rhs in
            // Keep Join handy briefly after start while still surfacing an imminent meeting.
            if (lhs.start >= now) != (rhs.start >= now) { return lhs.start >= now }
            if lhs.start == rhs.start { return lhs.id < rhs.id }
            return lhs.start >= now ? lhs.start < rhs.start : lhs.start > rhs.start
        }
        if meeting != next { meeting = next }
        scheduleAlert()
    }

    /// Meetings closed from the island that would otherwise still show.
    var hiddenMeetings: [UpcomingMeeting] { hidden.filter { $0.start.timeIntervalSinceNow > -5 * 60 } }

    func hide(_ meeting: UpcomingMeeting) {
        hidden.append(meeting)
        if preview { self.meeting = nil }
        refresh()
    }

    func showHiddenMeetings() {
        if preview, meeting == nil { meeting = hidden.last }
        hidden = []
        refresh()
    }

    func join(_ meeting: UpcomingMeeting) {
        guard let url = meeting.joinURL else { return }
        joined.insert(meeting.key)
        NSWorkspace.shared.open(url)
    }

    /// Runs on every refresh too, so waking from sleep inside the window still alerts.
    private func scheduleAlert() {
        alertTask?.cancel()
        guard let meeting, !alerted.contains(meeting.key), !joined.contains(meeting.key) else { return }
        let wait = meeting.start.timeIntervalSinceNow - Self.alertLead
        if wait <= 0 {
            alerted.insert(meeting.key)
            if meeting.start.timeIntervalSinceNow > -60 { alertingMeeting = meeting }
            return
        }
        alertTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.scheduleAlert() }
        }
    }
}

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
        NSSound.beep()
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
