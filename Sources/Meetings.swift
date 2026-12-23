import AppKit
import Combine
import EventKit

/// Where a meeting link leads.
enum MeetingService: String {
    case zoom = "Zoom", meet = "Meet", teams = "Teams", webex = "Webex", faceTime = "FaceTime", other = ""

    private static let hosts: [(String, MeetingService)] = [
        ("zoom.us", .zoom), ("zoomgov.com", .zoom), ("meet.google.com", .meet),
        ("teams.microsoft.com", .teams), ("teams.live.com", .teams), ("teams.cloud.microsoft", .teams),
        ("webex.com", .webex), ("facetime.apple.com", .faceTime), ("meet.goto.com", .other),
        ("gotomeeting.com", .other), ("chime.aws", .other), ("whereby.com", .other), ("meet.jit.si", .other)
    ]

    init?(_ url: URL) {
        guard let host = url.host?.lowercased(),
              let match = Self.hosts.first(where: { host == $0.0 || host.hasSuffix("." + $0.0) }) else { return nil }
        self = match.1
    }

    /// Invitations also link to dial-in numbers and settings. Those aren't the meeting.
    func isMeeting(_ url: URL) -> Bool {
        let path = url.path.lowercased()
        return switch self {
        case .zoom: ["/j/", "/w/", "/s/", "/my/", "/wc/"].contains { path.hasPrefix($0) }
        case .teams: path.contains("/meetup-join/") || path.hasPrefix("/meet/")
        case .meet: path.count > 1
        default: true
        }
    }
}

struct UpcomingMeeting: Equatable, Identifiable {
    let id: String
    let title: String
    let start: Date
    let location: String?
    let joinURL: URL?
    var end: Date?
    var hasGuests = true

    /// A rescheduled meeting counts as a new one.
    var key: String { "\(id):\(start.timeIntervalSince1970)" }
    var isMeeting: Bool { joinURL != nil || hasGuests }

    var service: MeetingService? { joinURL.flatMap(MeetingService.init) }
    var joinLabel: String {
        guard let service else { return "Open Link" }
        return service == .other ? "Join" : "Join \(service.rawValue)"
    }

    func isOver(at now: Date) -> Bool { (end ?? start.addingTimeInterval(3600)) <= now }

    /// Short, for the small bar.
    func countdown(at now: Date) -> String {
        let seconds = start.timeIntervalSince(now)
        if seconds <= -60 { return "\(Int(-seconds / 60))m ago" }
        if seconds <= 0 { return "Now" }
        return seconds <= 60 ? "\(Int(ceil(seconds)))s" : "\(Int(ceil(seconds / 60)))m"
    }

    func timing(at now: Date) -> String {
        let seconds = start.timeIntervalSince(now)
        if seconds <= -60 { return "Started \(Int(-seconds / 60)) min ago" }
        if seconds <= 0 { return "Starting now" }
        return seconds <= 60 ? "In \(Int(ceil(seconds))) sec" : "In \(Int(ceil(seconds / 60))) min"
    }

    /// For a meeting further off: the time, or how long once it's within the hour.
    func startLabel(at now: Date) -> String {
        let minutes = Int(ceil(start.timeIntervalSince(now) / 60))
        return (1...60).contains(minutes) ? "in \(minutes) min" : start.formatted(date: .omitted, time: .shortened)
    }

    /// The meeting's own link wherever it's written, or else the event's link.
    static func joinURL(eventURL: URL?, location: String?, notes: String?) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let written = [location, notes].compactMap { $0 }.flatMap { text in
            detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        }
        let links = ([eventURL].compactMap { $0 } + written).map(unwrapped).filter(isWebURL)
        let meetings = links.compactMap { link in MeetingService(link).map { (link, $0) } }
        return (meetings.first { $0.1.isMeeting($0.0) } ?? meetings.first)?.0
            ?? eventURL.flatMap { isWebURL($0) ? $0 : nil }
    }

    /// Mail filters replace links with their own. This finds the original inside.
    private static func unwrapped(_ url: URL) -> URL {
        let host = url.host?.lowercased() ?? ""
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        func item(_ name: String) -> URL? { query?.first { $0.name == name }?.value.flatMap(URL.init) }
        if host.hasSuffix(".safelinks.protection.outlook.com") { return item("url") ?? url }
        if host == "www.google.com", url.path == "/url" { return item("q") ?? url }
        if host == "urldefense.com" {
            let parts = url.absoluteString.components(separatedBy: "__")
            if parts.count >= 3, let original = URL(string: parts[1]) { return original }
        }
        return url
    }

    private static func isWebURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    /// Opens straight in Zoom or Teams, skipping the browser page in between.
    static func appURL(for url: URL) -> URL? {
        guard let service = MeetingService(url), service.isMeeting(url),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch service {
        case .zoom:
            let path = url.path.split(separator: "/")
            // Personal links and registrations need Zoom's website to look them up.
            guard path.count == 2, path[0] == "j", path[1].allSatisfy(\.isNumber),
                  parts.queryItems?.contains(where: { $0.name == "tk" }) != true else { return nil }
            let password = parts.percentEncodedQueryItems?.first { $0.name == "pwd" }
            parts.scheme = "zoommtg"
            parts.path = "/join"
            parts.fragment = nil
            parts.percentEncodedQueryItems = [.init(name: "action", value: "join"), .init(name: "confno", value: String(path[1]))]
                + [password].compactMap { $0 }
            return parts.url
        case .teams:
            parts.scheme = "msteams"
            return parts.url
        default:
            return nil
        }
    }
}

@MainActor
final class MeetingCalendar: ObservableObject {
    struct Source: Identifiable, Equatable {
        let id: String
        let title: String
        let account: String
    }

    /// Starting soon or just started, and not joined yet. In order of start.
    @Published private(set) var meetings: [UpcomingMeeting] = []
    /// Everything timed that isn't over, through the end of tomorrow.
    @Published private(set) var events: [UpcomingMeeting] = []
    @Published private(set) var authorization = EKEventStore.authorizationStatus(for: .event)
    @Published private(set) var requestingAccess = false
    @Published private(set) var joined: Set<String> = []
    @Published private(set) var sources: [Source] = []
    @Published private var hidden: Set<String> = []

    @Published private(set) var enabled: Bool
    @Published private(set) var leadMinutes: Int
    @Published private(set) var includesSolo: Bool
    @Published private(set) var skippedCalendars: Set<String>

    /// Sent a minute before a meeting, and again when it starts if it hasn't been joined.
    let alerts = PassthroughSubject<UpcomingMeeting, Never>()

    static let leadChoices = [2, 5, 10, 15, 30]
    var hasAccess: Bool { authorization == .fullAccess || preview }
    var needsSystemSettings: Bool { authorization == .denied || authorization == .restricted }

    private let defaults: UserDefaults
    private lazy var store = EKEventStore()
    private var observation: AnyCancellable?
    private var refreshTimer: Timer?
    private var preview = false
    private var alerted: Set<String> = []
    private var alertTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "meetings.enabled") as? Bool ?? true
        leadMinutes = defaults.object(forKey: "meetings.lead") as? Int ?? 5
        includesSolo = defaults.bool(forKey: "meetings.solo")
        skippedCalendars = Set(defaults.stringArray(forKey: "meetings.skippedCalendars") ?? [])
    }

    func start(preview: Bool) {
        self.preview = preview
        if preview {
            events = [UpcomingMeeting(id: "preview", title: "Design review", start: Date().addingTimeInterval(80),
                                      location: nil, joinURL: URL(string: "https://meet.google.com/abc-defg-hij"))]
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

    // MARK: Settings

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        defaults.set(enabled, forKey: "meetings.enabled")
        refresh()
    }

    func setLeadMinutes(_ minutes: Int) {
        leadMinutes = minutes
        defaults.set(minutes, forKey: "meetings.lead")
        refresh()
    }

    func setIncludesSolo(_ included: Bool) {
        includesSolo = included
        defaults.set(included, forKey: "meetings.solo")
        refresh()
    }

    func setCalendar(_ id: String, shown: Bool) {
        if shown { skippedCalendars.remove(id) } else { skippedCalendars.insert(id) }
        defaults.set(skippedCalendars.sorted(), forKey: "meetings.skippedCalendars")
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

    // MARK: Events

    /// The one closest to starting, whether just before or just after.
    var meeting: UpcomingMeeting? {
        let now = Date()
        return meetings.min { abs($0.start.timeIntervalSince(now)) < abs($1.start.timeIntervalSince(now)) }
    }

    /// The rest of today, and a meeting starting just after midnight.
    var agenda: [UpcomingMeeting] {
        events.filter { Calendar.current.isDateInToday($0.start) || isStarting($0) }
    }

    /// Whether it's close enough to count down to.
    func isStarting(_ event: UpcomingMeeting) -> Bool { meetings.contains { $0.key == event.key } }

    /// The next thing today that isn't close enough to show on its own.
    var next: UpcomingMeeting? { agenda.first { $0.start > .now && !isStarting($0) } }

    var tomorrow: UpcomingMeeting? { events.first { Calendar.current.isDateInTomorrow($0.start) } }

    /// Meetings that start together share one alert.
    func startingWith(_ meeting: UpcomingMeeting) -> [UpcomingMeeting] {
        let together = meetings.filter { abs($0.start.timeIntervalSince(meeting.start)) < 60 }
        return together.isEmpty ? [meeting] : together
    }

    func refresh() {
        if !preview {
            let status = EKEventStore.authorizationStatus(for: .event)
            if authorization != status { authorization = status }
            let found = enabled && hasAccess ? fetch() : []
            if events != found { events = found }
        }
        update()
    }

    private func fetch() -> [UpcomingMeeting] {
        let calendars = store.calendars(for: .event)
        let sources = calendars.map { Source(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "") }
            .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
        if self.sources != sources { self.sources = sources }
        let shown = calendars.filter { !skippedCalendars.contains($0.calendarIdentifier) }
        let now = Date(), today = Calendar.current.startOfDay(for: now)
        guard !shown.isEmpty, let end = Calendar.current.date(byAdding: .day, value: 2, to: today) else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: shown))
            .compactMap { event -> UpcomingMeeting? in
                guard !event.isAllDay, event.status != .canceled, event.endDate > now, let start = event.startDate,
                      !(event.attendees ?? []).contains(where: { $0.isCurrentUser && $0.participantStatus == .declined })
                else { return nil }
                let url = UpcomingMeeting.joinURL(eventURL: event.url, location: event.location, notes: event.notes)
                return UpcomingMeeting(
                    id: event.calendarItemIdentifier, title: event.title?.isEmpty == false ? event.title : "Meeting",
                    start: start, location: url == nil && event.location?.isEmpty == false ? event.location : nil,
                    joinURL: url, end: event.endDate, hasGuests: !(event.attendees ?? []).isEmpty
                )
            }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    private func update() {
        let current = showing(at: .now).filter { !hidden.contains($0.key) }
        if meetings != current { meetings = current }
        scheduleAlert()
    }

    private func showing(at now: Date) -> [UpcomingMeeting] {
        guard enabled else { return [] }
        return Array(events.filter { event in
            let wait = event.start.timeIntervalSince(now)
            // Long enough to join late. Without a link, there's nothing left to do.
            let grace: TimeInterval = event.joinURL == nil ? 5 * 60 : 15 * 60
            return (event.isMeeting || includesSolo) && !joined.contains(event.key) && !event.isOver(at: now)
                && wait <= Double(leadMinutes * 60) && wait > -grace
        }.suffix(3))
    }

    /// Meetings closed from the island that would otherwise still show.
    var hiddenMeetings: [UpcomingMeeting] { showing(at: .now).filter { hidden.contains($0.key) } }

    func hide(_ meeting: UpcomingMeeting) {
        hidden.insert(meeting.key)
        update()
    }

    func showHiddenMeetings() {
        hidden = []
        update()
    }

    func join(_ meeting: UpcomingMeeting) {
        guard let url = meeting.joinURL else { return }
        joined.insert(meeting.key)
        update()
        let workspace = NSWorkspace.shared
        if let app = UpcomingMeeting.appURL(for: url), workspace.urlForApplication(toOpen: app) != nil, workspace.open(app) { return }
        workspace.open(url)
    }

    /// Runs on every refresh too, so waking from sleep inside the window still alerts.
    private func scheduleAlert() {
        alertTask?.cancel()
        let now = Date()
        var due: [UpcomingMeeting] = [], wait = TimeInterval.infinity
        for meeting in meetings {
            // Nothing to act on at the start without a link, or once you're in another that started with it.
            let busy = joined.contains { key in
                events.contains { $0.key == key && abs($0.start.timeIntervalSince(meeting.start)) < 60 }
            }
            for lead in meeting.joinURL == nil || busy ? [60.0] : [60.0, 0] {
                let id = "\(meeting.key):\(Int(lead))", left = meeting.start.timeIntervalSince(now) - lead
                guard !alerted.contains(id) else { continue }
                guard left <= 0 else { wait = min(wait, left); continue }
                alerted.insert(id)
                if left > -60, due.last != meeting { due.append(meeting) }
            }
        }
        for meeting in due where !due.prefix(while: { $0 != meeting }).contains(where: {
            abs($0.start.timeIntervalSince(meeting.start)) < 60
        }) { alerts.send(meeting) }
        guard wait.isFinite else { return }
        alertTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait + 0.02))
            if !Task.isCancelled { self?.scheduleAlert() }
        }
    }
}
