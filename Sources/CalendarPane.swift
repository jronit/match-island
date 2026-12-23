import SwiftUI

/// A meeting that's about to start, or the one you're in. Click it for its details.
struct MeetingRow: View {
    let meeting: UpcomingMeeting
    var isCurrent = false
    let join: () -> Void
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar")
                            .foregroundStyle(hovering ? IslandStyle.text : IslandStyle.muted)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(meeting.title)
                                .font(.system(size: 13, weight: .semibold))
                            Text([isCurrent ? meeting.remaining(at: context.date) : meeting.timing(at: context.date), meeting.location]
                                .compactMap { $0 }.joined(separator: ", "))
                                .font(IslandStyle.caption)
                                .foregroundStyle(hovering ? IslandStyle.text : IslandStyle.muted)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 5)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(CardButtonStyle())
                .onHover { hovering = $0 }
                .accessibilityHint("Shows the details")
                if meeting.joinURL != nil {
                    Button(isCurrent ? "Rejoin" : meeting.joinLabel, action: join)
                        .buttonStyle(UtilityButtonStyle(prominent: !isCurrent))
                        .fixedSize()
                        .accessibilityLabel("\(isCurrent ? "Rejoin" : meeting.joinLabel), \(meeting.title)")
                }
            }
            .frame(height: IslandPresentation.activityHeight)
        }
    }
}

/// Five minutes before a meeting ends: how long is left, and what's after it.
struct EndingRow: View {
    let meeting: UpcomingMeeting
    let next: UpcomingMeeting?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .foregroundStyle(IslandStyle.muted)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(meeting.minutesLeft(at: context.date)) min left in \(meeting.title)")
                            .font(.system(size: 13, weight: .semibold))
                        Text(meeting.afterward(next))
                            .font(IslandStyle.caption)
                            .foregroundStyle(IslandStyle.muted)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: IslandPresentation.activityHeight)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityHint("Shows the rest of your day")
    }
}

/// One quiet line for the next event today. Click it for its details.
struct NextEventRow: View {
    let event: UpcomingMeeting
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            TimelineView(.everyMinute) { context in
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .foregroundStyle(hovering ? IslandStyle.text : IslandStyle.muted)
                        .frame(width: 20)
                    Text(event.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(event.startLabel(at: context.date))
                        .font(IslandStyle.caption)
                        .foregroundStyle(hovering ? IslandStyle.text : IslandStyle.muted)
                        .fixedSize()
                }
                .frame(height: IslandPresentation.nextGameHeight)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Next: \(event.title), \(event.startLabel(at: context.date))")
            }
        }
        .buttonStyle(CardButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityHint("Shows the details")
    }
}

extension UpcomingMeeting {
    func remaining(at now: Date) -> String {
        guard start <= now else { return timing(at: now) }
        return "\(Self.duration(minutesLeft(at: now))) left, ends at \(finish.formatted(date: .omitted, time: .shortened))"
    }

    func afterward(_ next: UpcomingMeeting?) -> String {
        guard let next else { return "Nothing after this today" }
        let time = next.start.formatted(date: .omitted, time: .shortened)
        if next.start < finish { return "\(next.title) already started at \(time)" }
        if next.start.timeIntervalSince(finish) >= AgendaLine.shortestGap { return "Free until \(next.title) at \(time)" }
        return "\(next.title) is next, at \(time)"
    }
}

/// A row in the day's list: an event, or enough time between two to be worth knowing about.
enum AgendaLine: Identifiable, Equatable {
    case event(UpcomingMeeting)
    case gap(minutes: Int, before: String)

    static let shortestGap: TimeInterval = 30 * 60

    var id: String {
        switch self {
        case .event(let event): event.key
        case .gap(_, let key): "gap:\(key)"
        }
    }

    var height: CGFloat {
        switch self {
        case .event: 32
        case .gap: 22
        }
    }

    static func lines(for events: [UpcomingMeeting], from now: Date?) -> [AgendaLine] {
        var lines: [AgendaLine] = [], free = now
        for event in events {
            if let since = free, event.start.timeIntervalSince(since) >= shortestGap {
                lines.append(.gap(minutes: Int(event.start.timeIntervalSince(since) / 60), before: event.key))
            }
            lines.append(.event(event))
            free = max(free ?? event.finish, event.finish)
        }
        return lines
    }
}

/// The calendar, opened: a day at a glance, or everything about one event.
struct CalendarPane: View {
    @ObservedObject var calendar: MeetingCalendar
    let day: AgendaDay
    let openEvent: String?
    let show: (AgendaDay, String?) -> Void

    static let headerHeight: CGFloat = 20
    static let stripHeight: CGFloat = 14
    static let messageHeight: CGFloat = 28
    static let spacing: CGFloat = 10
    /// About five events, then it scrolls. Stopping partway through a row says there's more.
    static let listLimit: CGFloat = 178

    static func height(_ calendar: MeetingCalendar, day: AgendaDay, openEvent: String?) -> CGFloat {
        guard calendar.hasAccess else { return messageHeight }
        if let event = calendar.events.first(where: { $0.key == openEvent }) { return EventDetails.height(event) }
        let events = calendar.events(on: day)
        guard !events.isEmpty else { return headerHeight + spacing + messageHeight }
        return headerHeight + spacing + (showsStrip(calendar, day) ? stripHeight + spacing : 0) + listHeight(events, day)
    }

    private static func showsStrip(_ calendar: MeetingCalendar, _ day: AgendaDay) -> Bool {
        calendar.wholeDay(day).count > 1
    }

    private static func listHeight(_ events: [UpcomingMeeting], _ day: AgendaDay) -> CGFloat {
        min(listLimit, AgendaLine.lines(for: events, from: day == .today ? .now : nil).reduce(0) { $0 + $1.height })
    }

    var body: some View {
        if !calendar.hasAccess {
            HStack(spacing: 8) {
                message("See your day and join meetings here.")
                Spacer(minLength: 8)
                Button(calendar.needsSystemSettings ? "Calendar Access…" : "Connect Calendar", action: calendar.connect)
                    .buttonStyle(UtilityButtonStyle())
                    .fixedSize()
                    .disabled(calendar.requestingAccess)
            }
            .frame(height: Self.messageHeight)
        } else if let event = calendar.events.first(where: { $0.key == openEvent }) {
            EventDetails(calendar: calendar, event: event) { show(day, nil) }
                .id(event.key)
                .transition(.opacity)
        } else {
            dayView.transition(.opacity)
        }
    }

    private var dayView: some View {
        let events = calendar.events(on: day)
        return VStack(alignment: .leading, spacing: Self.spacing) {
            HStack(spacing: 16) {
                ForEach(AgendaDay.allCases, id: \.self) { choice in
                    QuietTextButton(title: choice.title, selected: choice == day) { show(choice, nil) }
                }
                Spacer()
                QuietTextButton(title: "Open Calendar", small: true) { calendar.openInCalendar(nil) }
            }
            .frame(height: Self.headerHeight)
            if events.isEmpty {
                message(day == .today ? "Nothing left today" : "Nothing tomorrow").frame(height: Self.messageHeight)
            } else {
                if Self.showsStrip(calendar, day) {
                    DayStrip(events: calendar.wholeDay(day), isToday: day == .today, current: calendar.current?.key) { show(day, $0) }
                        .frame(height: Self.stripHeight)
                }
                list(events).id(day)
            }
        }
    }

    private func list(_ events: [UpcomingMeeting]) -> some View {
        // Titles line up after the longest time.
        let timeWidth = events.map { Self.width(of: Self.time($0)) }.max() ?? 0
        // Counts down by the second only while something is about to start.
        return TimelineView(.periodic(from: .now, by: calendar.meetings.isEmpty ? 10 : 1)) { context in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(AgendaLine.lines(for: events, from: day == .today ? context.date : nil)) { line in
                        switch line {
                        case .event(let event):
                            AgendaRow(event: event, time: Self.time(event), timeWidth: timeWidth,
                                      status: status(event, at: context.date), starting: calendar.isStarting(event),
                                      canJoin: event.joinURL != nil && (calendar.isStarting(event) || event.start <= context.date),
                                      rejoins: calendar.current?.key == event.key,
                                      join: { calendar.join(event) }, open: { show(day, event.key) })
                        case .gap(let minutes, _):
                            Text("\(UpcomingMeeting.duration(minutes)) free")
                                .font(IslandStyle.caption)
                                .foregroundStyle(IslandStyle.faint)
                                .padding(.leading, timeWidth + 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: line.height)
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(height: Self.listHeight(events, day))
    }

    private func status(_ event: UpcomingMeeting, at now: Date) -> String? {
        if calendar.current?.key == event.key, event.start <= now { return "\(UpcomingMeeting.duration(event.minutesLeft(at: now))) left" }
        if calendar.isStarting(event) { return event.timing(at: now) }
        return event.start <= now ? "Now" : nil
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(IslandStyle.muted)
    }

    static func time(_ event: UpcomingMeeting) -> String { event.start.formatted(date: .omitted, time: .shortened) }

    private static func width(of time: String) -> CGFloat {
        ceil((time as NSString).size(withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        ]).width)
    }
}

private struct AgendaRow: View {
    let event: UpcomingMeeting
    let time: String
    let timeWidth: CGFloat
    let status: String?
    let starting: Bool
    let canJoin: Bool
    let rejoins: Bool
    let join: () -> Void
    let open: () -> Void
    @State private var hovering = false

    private var secondary: Color { hovering ? IslandStyle.text : IslandStyle.muted }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Text(time)
                        .font(IslandStyle.caption)
                        .foregroundStyle(status == nil ? secondary : IslandStyle.text)
                        .fixedSize()
                        .frame(width: timeWidth, alignment: .leading)
                    HStack(spacing: 8) {
                        Text(event.title).font(.system(size: 13, weight: status == nil ? .medium : .semibold))
                        if let status {
                            Text(status).font(IslandStyle.caption).foregroundStyle(secondary).fixedSize()
                        }
                    }
                    Spacer(minLength: 0)
                    if !canJoin, let place = event.service?.rawValue ?? event.location, !place.isEmpty {
                        Text(place)
                            .font(IslandStyle.caption)
                            .foregroundStyle(secondary)
                            .frame(maxWidth: 130, alignment: .trailing)
                            .fixedSize(horizontal: event.service != nil, vertical: false)
                    }
                }
                .lineLimit(1)
                .frame(height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .onHover { hovering = $0 }
            .accessibilityHint("Shows the details")
            if canJoin {
                Button(rejoins ? "Rejoin" : event.joinLabel, action: join)
                    .buttonStyle(UtilityButtonStyle(prominent: starting))
                    .fixedSize()
                    .accessibilityLabel("\(rejoins ? "Rejoin" : event.joinLabel), \(event.title)")
            }
        }
    }
}

/// The day as a strip of blocks, so how busy it is shows without reading.
private struct DayStrip: View {
    let events: [UpcomingMeeting]
    let isToday: Bool
    let current: String?
    let open: (String) -> Void

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date, hours = Self.hours(events, now: isToday ? now : nil)
            HStack(spacing: 8) {
                label(hours.lowerBound)
                GeometryReader { area in
                    let length = hours.upperBound.timeIntervalSince(hours.lowerBound)
                    let x = { (date: Date) in area.size.width * date.timeIntervalSince(hours.lowerBound) / length }
                    ZStack(alignment: .leading) {
                        Capsule().fill(IslandStyle.fill).frame(height: 6)
                        ForEach(events, id: \.key) { event in
                            Block(event: event, fill: fill(event, at: now)) { open(event.key) }
                                .frame(width: max(4, x(min(event.finish, hours.upperBound)) - x(event.start) - 1))
                                .offset(x: x(event.start))
                        }
                        if isToday {
                            Capsule().fill(IslandStyle.text)
                                .frame(width: 2, height: CalendarPane.stripHeight)
                                // Cuts the marker out of whatever it crosses.
                                .background { Rectangle().fill(.black).frame(width: 6, height: CalendarPane.stripHeight) }
                                .offset(x: x(now) - 1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(height: area.size.height)
                }
                label(hours.upperBound)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Day at a glance")
    }

    private func fill(_ event: UpcomingMeeting, at now: Date) -> Double {
        if isToday, event.isOver(at: now) { return 0.26 }
        return event.key == current || (event.start <= now && isToday) ? 0.95 : 0.6
    }

    private func label(_ date: Date) -> some View {
        Text(date.formatted(.dateTime.hour()))
            .font(IslandStyle.caption)
            .foregroundStyle(IslandStyle.muted)
            .fixedSize()
            .accessibilityHidden(true)
    }

    /// Nine to six, stretched to whole hours around anything outside it.
    static func hours(_ events: [UpcomingMeeting], now: Date?) -> Range<Date> {
        let calendar = Calendar.current, reference = events.first?.start ?? now ?? .now
        let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: reference) ?? reference
        let six = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: reference) ?? reference.addingTimeInterval(3600)
        let first = ([nine, now].compactMap { $0 } + events.map(\.start)).min()!
        let last = ([six, now].compactMap { $0 } + events.map(\.finish)).max()!
        let midnight = calendar.startOfDay(for: reference).addingTimeInterval(86400)
        let start = calendar.dateInterval(of: .hour, for: first)?.start ?? first
        let end = calendar.dateInterval(of: .hour, for: last.addingTimeInterval(-1))?.end ?? last
        return start..<max(start.addingTimeInterval(3600), min(end, midnight))
    }

    private struct Block: View {
        let event: UpcomingMeeting
        let fill: Double
        let open: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: open) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.white.opacity(hovering ? 1 : fill))
                    // A black edge keeps overlapping events apart.
                    .overlay { RoundedRectangle(cornerRadius: 2).stroke(.black, lineWidth: 1) }
                    .frame(height: 10)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .onHover { hovering = $0 }
            .help("\(event.title), \(event.times)")
            .accessibilityLabel("\(event.title), \(event.times)")
        }
    }
}

/// Everything the calendar knows about one event.
private struct EventDetails: View {
    @ObservedObject var calendar: MeetingCalendar
    let event: UpcomingMeeting
    let back: () -> Void
    @State private var copied = false

    private static let titleHeight: CGFloat = 38
    private static let guestsHeight: CGFloat = 32
    private static let placeHeight: CGFloat = 16
    private static let linksHeight: CGFloat = 26
    private static let actionsHeight: CGFloat = 18
    private static let spacing: CGFloat = 12
    private static let notesLimit: CGFloat = 112
    private static let indent: CGFloat = 28

    static func height(_ event: UpcomingMeeting) -> CGFloat {
        let parts = [titleHeight, event.guests.isEmpty ? 0 : guestsHeight, event.location == nil ? 0 : placeHeight,
                     event.notes.map(notesHeight) ?? 0, event.links.isEmpty ? 0 : linksHeight, actionsHeight].filter { $0 > 0 }
        return parts.reduce(0, +) + spacing * CGFloat(parts.count - 1)
    }

    private static func notesHeight(_ notes: String) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        let width = IslandPresentation.dashboardWidth - IslandPresentation.contentInset * 2 - indent
        let size = (notes as NSString).boundingRect(
            with: CGSize(width: width - 2, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 12), .paragraphStyle: style]
        )
        return min(notesLimit, ceil(size.height) + 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            header
            Group {
                if !event.guests.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.guests.summary).font(.system(size: 12, weight: .medium))
                        Text(event.guests.replies).font(IslandStyle.caption).foregroundStyle(IslandStyle.muted)
                    }
                    .lineLimit(1)
                    .frame(height: Self.guestsHeight, alignment: .top)
                    .help(event.guests.map { "\($0.name)\($0.isOrganizer ? " (organizer)" : ""): \(Self.reply($0.reply))" }.joined(separator: "\n"))
                    .accessibilityElement(children: .combine)
                }
                if let location = event.location {
                    Text(location.replacingOccurrences(of: "\n", with: ", "))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .frame(height: Self.placeHeight)
                        .help(location)
                }
                if let notes = event.notes {
                    ScrollView {
                        Text(notes)
                            .font(.system(size: 12))
                            .lineSpacing(2)
                            .foregroundStyle(IslandStyle.text.opacity(0.8))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: Self.notesHeight(notes))
                }
                if !event.links.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(event.links, id: \.url) { link in
                            Button { NSWorkspace.shared.open(link.url) } label: { Text(link.title).lineLimit(1) }
                                .buttonStyle(UtilityButtonStyle())
                                .help(link.url.absoluteString)
                        }
                    }
                    .frame(height: Self.linksHeight)
                }
                HStack(spacing: 16) {
                    if let url = event.joinURL {
                        QuietTextButton(title: copied ? "Copied" : "Copy Link", small: true) { copy(url) }
                    }
                    if let map = event.mapURL {
                        QuietTextButton(title: "Directions", small: true) { NSWorkspace.shared.open(map) }
                    }
                    Spacer()
                    QuietTextButton(title: "Open in Calendar", small: true) { calendar.openInCalendar(event) }
                }
                .frame(height: Self.actionsHeight)
            }
            .padding(.leading, Self.indent)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(IslandStyle.muted)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandIconButtonStyle())
            // The arrow lines up with the content above, rather than its hover area.
            .padding(.horizontal, -6)
            .padding(.trailing, 6)
            .help("Back to the day")
            .accessibilityLabel("Back to the day")
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 15, weight: .semibold))
                    .help(event.title)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text([Calendar.current.isDateInTomorrow(event.start) ? "Tomorrow" : nil, event.times, status(at: context.date)]
                        .compactMap { $0 }.joined(separator: ", "))
                        .font(IslandStyle.caption)
                        .foregroundStyle(IslandStyle.muted)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 5)
            if event.joinURL != nil, !event.isOver(at: .now) {
                let rejoins = calendar.current?.key == event.key
                Button(rejoins ? "Rejoin" : event.joinLabel) { calendar.join(event) }
                    .buttonStyle(UtilityButtonStyle(prominent: calendar.isStarting(event)))
                    .fixedSize()
            }
        }
        .frame(height: Self.titleHeight)
    }

    private func status(at now: Date) -> String? {
        if event.isOver(at: now) { return "ended" }
        if calendar.current?.key == event.key, event.start <= now { return "\(UpcomingMeeting.duration(event.minutesLeft(at: now))) left" }
        let minutes = event.start.timeIntervalSince(now) / 60
        if minutes > 60 { return nil }
        let timing = event.timing(at: now)
        return timing.prefix(1).lowercased() + timing.dropFirst()
    }

    private func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    private static func reply(_ reply: MeetingGuest.Reply) -> String {
        switch reply {
        case .accepted: "accepted"
        case .maybe: "maybe"
        case .declined: "declined"
        case .none: "no reply"
        }
    }
}

/// Text that brightens under the pointer, for actions that shouldn't compete with the content.
struct QuietTextButton: View {
    let title: String
    var small = false
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(small ? IslandStyle.caption : .system(size: 13, weight: .semibold))
                .foregroundStyle(selected || hovering ? IslandStyle.text : IslandStyle.muted)
                .fixedSize()
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
