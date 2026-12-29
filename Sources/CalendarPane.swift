import SwiftUI

/// A meeting in an alert. Click it for its details.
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

/// A row in the calendar: an event, or enough time between two to be worth knowing about.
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

/// The calendar's one place in the island. Closed, it's the meeting that matters now. Opened, the rest of the day
/// fills in around that same row. Any event unfolds its details right below itself.
struct CalendarPane: View {
    @ObservedObject var calendar: MeetingCalendar
    var activeOnly = false
    let isOpen: Bool
    let day: AgendaDay
    let expanded: String?
    let highlighted: String?
    let showDay: (AgendaDay) -> Void
    let toggle: (String) -> Void

    static let rowHeight: CGFloat = 30
    private static let gapHeight: CGFloat = 20
    private static let headerHeight: CGFloat = 20
    static let stripHeight: CGFloat = 14
    private static let spacing: CGFloat = 10
    /// Taller lists scroll. Stopping partway through a row says there's more.
    private static let listLimit: CGFloat = 166
    private static let expandedLimit: CGFloat = 346

    // MARK: Contents

    private static func lines(_ calendar: MeetingCalendar, activeOnly: Bool, isOpen: Bool, day: AgendaDay, expanded: String?) -> [AgendaLine] {
        guard isOpen else {
            let rows = calendar.rows
            if activeOnly { return rows.map { .event($0) } }
            return (rows.isEmpty ? [calendar.next].compactMap { $0 } : rows).map { .event($0) }
        }
        let events = calendar.events(on: day)
        let lines = AgendaLine.lines(for: events, from: day == .today ? .now : nil)
        // Something already over can still be opened from the strip.
        guard let past = calendar.wholeDay(day).first(where: { $0.key == expanded }), !events.contains(past) else { return lines }
        return [.event(past)] + lines
    }

    private static func height(of lines: [AgendaLine], expanded: String?) -> CGFloat {
        var isExpanded = false
        let total = lines.reduce(CGFloat.zero) { height, line in
            guard case .event(let event) = line else { return height + gapHeight }
            guard event.key == expanded else { return height + rowHeight }
            isExpanded = true
            return height + rowHeight + EventDetails.height(event, indent: indent)
        }
        return min(total, isExpanded ? expandedLimit : listLimit)
    }

    static func height(_ calendar: MeetingCalendar, activeOnly: Bool = false, isOpen: Bool, day: AgendaDay, expanded: String?) -> CGFloat {
        let lines = lines(calendar, activeOnly: activeOnly, isOpen: isOpen, day: day, expanded: expanded)
        guard isOpen else { return height(of: lines, expanded: expanded) }
        guard calendar.hasAccess else { return rowHeight }
        return headerHeight + spacing + (showsStrip(calendar, day) ? stripHeight + spacing : 0)
            + (lines.isEmpty ? rowHeight : height(of: lines, expanded: expanded))
    }

    private static func showsStrip(_ calendar: MeetingCalendar, _ day: AgendaDay) -> Bool { calendar.wholeDay(day).count > 1 }

    /// Titles, details, and free time line up after the widest time there can be, so they never shift sideways.
    private static let indent: CGFloat = {
        let widest = Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: .now) ?? .now
        let time = widest.formatted(date: .omitted, time: .shortened) as NSString
        return ceil(time.size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)]).width) + 12
    }()

    private static func time(_ event: UpcomingMeeting) -> String { event.start.formatted(date: .omitted, time: .shortened) }

    /// Fades in once the rows have made room, and gets out of their way first when closing.
    private static let reveal = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18).delay(0.1)),
                                                         removal: .opacity.animation(.easeOut(duration: 0.07)))

    // MARK: Views

    var body: some View {
        if isOpen, !calendar.hasAccess {
            HStack(spacing: 8) {
                message("See your day and join meetings here.")
                Spacer(minLength: 8)
                Button(calendar.needsSystemSettings ? "Calendar Access…" : "Connect Calendar", action: calendar.connect)
                    .buttonStyle(UtilityButtonStyle())
                    .fixedSize()
                    .disabled(calendar.requestingAccess)
            }
            .frame(height: Self.rowHeight)
        } else {
            let lines = Self.lines(calendar, activeOnly: activeOnly, isOpen: isOpen, day: day, expanded: expanded)
            VStack(alignment: .leading, spacing: Self.spacing) {
                if isOpen { header.transition(Self.reveal) }
                if isOpen, lines.isEmpty {
                    message(day == .today ? "Nothing left today" : "Nothing tomorrow").frame(height: Self.rowHeight)
                } else {
                    list(lines)
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: Self.spacing) {
            HStack(spacing: 16) {
                ForEach(AgendaDay.allCases, id: \.self) { choice in
                    QuietTextButton(title: choice.title, selected: choice == day) { showDay(choice) }
                }
                Spacer()
                QuietTextButton(title: calendar.opensGoogle ? "Open Google Calendar" : "Open Calendar", small: true) {
                    calendar.openInCalendar(nil, day: day)
                }
            }
            .frame(height: Self.headerHeight)
            if Self.showsStrip(calendar, day) {
                DayStrip(events: calendar.wholeDay(day), isToday: day == .today, current: calendar.current?.key,
                         expanded: expanded, open: toggle)
                    .frame(height: Self.stripHeight)
            }
        }
    }

    private func list(_ lines: [AgendaLine]) -> some View {
        ScrollViewReader { reader in
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(lines) { line in
                            switch line {
                            case .event(let event): eventRow(event, at: context.date)
                            case .gap(let minutes, _):
                                Text("\(UpcomingMeeting.duration(minutes)) free")
                                    .font(IslandStyle.caption)
                                    .foregroundStyle(IslandStyle.faint)
                                    .padding(.leading, Self.indent)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: Self.gapHeight)
                                    .transition(.opacity)
                            }
                        }
                    }
                    // Room for the close buttons and a highlight's edges, which would otherwise be clipped.
                    .padding(.horizontal, Closable.margin)
                    .padding(.vertical, Highlight.outset.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
            }
            .onChange(of: expanded) { _, key in
                if let key { reader.scrollTo(key) }
            }
        }
        .frame(height: Self.height(of: lines, expanded: expanded) + Highlight.outset.height * 2)
        .padding(.horizontal, -Closable.margin)
        .padding(.vertical, -Highlight.outset.height)
    }

    private func eventRow(_ event: UpcomingMeeting, at now: Date) -> some View {
        let isExpanded = event.key == expanded, starting = calendar.isStarting(event)
        let isCurrent = calendar.current?.key == event.key
        let row = AgendaRow(
            event: event, time: Self.time(event), indent: Self.indent, status: status(event, at: now),
            trailing: trailing(event, at: now), isExpanded: isExpanded, prominent: starting,
            joinLabel: event.joinURL == nil || event.isOver(at: now) || !(starting || isCurrent || event.start <= now) ? nil
                : (isCurrent ? "Rejoin" : event.joinLabel),
            join: { calendar.join(event) }, toggle: { toggle(event.key) }
        )
        .modifier(Highlight(active: highlighted == event.key))
        return VStack(spacing: 0) {
            // The card's next event closes too, from the collapsed view. Its × frees the space like the others.
        if starting || isCurrent || (!isOpen && event.key == calendar.next?.key) {
                row.modifier(Closable(label: "Hide \(event.title)", rowHeight: Self.rowHeight) { calendar.hide(event) })
            } else {
                row
            }
            if isExpanded {
                EventDetails(calendar: calendar, event: event, indent: Self.indent)
                    .transition(Self.reveal)
            }
        }
        .id(event.key)
        .transition(.opacity)
    }

    private func status(_ event: UpcomingMeeting, at now: Date) -> String? {
        if event.isOver(at: now) { return "Ended" }
        if calendar.current?.key == event.key, event.start <= now { return "\(UpcomingMeeting.duration(event.minutesLeft(at: now))) left" }
        if calendar.isStarting(event) { return event.timing(at: now) }
        return event.start <= now ? "Now" : nil
    }

    /// How soon, if it's within the hour. Otherwise where.
    private func trailing(_ event: UpcomingMeeting, at now: Date) -> String? {
        let wait = event.start.timeIntervalSince(now)
        if wait > 0, wait <= 3600 { return event.startLabel(at: now) }
        if let service = event.service { return service.rawValue }
        if event.joinURL != nil, event.location == nil { return "Link" }
        // Unfolded, the full location is just below.
        return event.key == expanded ? nil : event.location
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(IslandStyle.muted)
    }
}

private struct AgendaRow: View {
    let event: UpcomingMeeting
    let time: String
    let indent: CGFloat
    let status: String?
    let trailing: String?
    let isExpanded: Bool
    let prominent: Bool
    let joinLabel: String?
    let join: () -> Void
    let toggle: () -> Void
    @State private var hovering = false

    private var secondary: Color { hovering || isExpanded ? IslandStyle.text : IslandStyle.muted }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Text(time)
                        .font(IslandStyle.caption)
                        .foregroundStyle(status == nil ? secondary : IslandStyle.text)
                        .fixedSize()
                        .frame(width: indent - 8, alignment: .leading)
                    Text(event.title).font(.system(size: 13, weight: .semibold))
                    if let status {
                        Text(status).font(IslandStyle.caption).foregroundStyle(secondary).fixedSize()
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(IslandStyle.muted)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .opacity(hovering || isExpanded ? 1 : 0)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    if joinLabel == nil, let trailing, !trailing.isEmpty {
                        // Only a long address gives up space to the title.
                        let text = Text(trailing).font(IslandStyle.caption).foregroundStyle(secondary)
                        if trailing.count > 16 { text.frame(maxWidth: 120, alignment: .trailing) } else { text.fixedSize() }
                    }
                }
                .lineLimit(1)
                .frame(height: CalendarPane.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardButtonStyle())
            .onHover { hovering = $0 }
            .accessibilityLabel([time, event.title, status].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(isExpanded ? "Hides the details" : "Shows the details")
            if let joinLabel {
                Button(joinLabel, action: join)
                    .buttonStyle(UtilityButtonStyle(prominent: prominent))
                    .fixedSize()
                    .accessibilityLabel("\(joinLabel), \(event.title)")
            }
        }
        .frame(height: CalendarPane.rowHeight)
    }
}

/// The day as a strip of blocks, so how busy it is shows without reading.
private struct DayStrip: View {
    let events: [UpcomingMeeting]
    let isToday: Bool
    let current: String?
    let expanded: String?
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
        if event.key == expanded { return 1 }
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

/// Everything the calendar knows about one event, unfolded below its row.
private struct EventDetails: View {
    let calendar: MeetingCalendar
    let event: UpcomingMeeting
    let indent: CGFloat
    @State private var copied = false

    private static let timesHeight: CGFloat = 14
    private static let guestsHeight: CGFloat = 32
    private static let placeHeight: CGFloat = 16
    private static let linksHeight: CGFloat = 26
    private static let actionsHeight: CGFloat = 16
    private static let spacing: CGFloat = 11
    private static let bottom: CGFloat = 12

    static func height(_ event: UpcomingMeeting, indent: CGFloat) -> CGFloat {
        let parts = [timesHeight, event.guests.isEmpty ? 0 : guestsHeight, event.location == nil ? 0 : placeHeight,
                     event.notes.map { notesHeight($0, indent: indent) } ?? 0, event.links.isEmpty ? 0 : linksHeight,
                     actionsHeight].filter { $0 > 0 }
        return parts.reduce(0, +) + spacing * CGFloat(parts.count - 1) + bottom
    }

    private static func notesHeight(_ notes: String, indent: CGFloat) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        let width = IslandPresentation.dashboardWidth - IslandPresentation.contentInset * 2 - indent
        let size = (notes as NSString).boundingRect(
            with: CGSize(width: width - 2, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 12), .paragraphStyle: style]
        )
        return ceil(size.height) + 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            Text("Until \(event.finish.formatted(date: .omitted, time: .shortened)), "
                 + UpcomingMeeting.duration(Int(event.finish.timeIntervalSince(event.start) / 60)))
                .font(IslandStyle.caption)
                .foregroundStyle(IslandStyle.muted)
                .frame(height: Self.timesHeight)
            if !event.guests.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.guests.summary).font(.system(size: 12, weight: .medium))
                    Text(event.guests.replies).font(IslandStyle.caption).foregroundStyle(IslandStyle.muted)
                }
                .lineLimit(1)
                .frame(height: Self.guestsHeight)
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
                Text(notes)
                    .font(.system(size: 12))
                    .lineSpacing(2)
                    .foregroundStyle(IslandStyle.text.opacity(0.8))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: Self.notesHeight(notes, indent: indent), alignment: .top)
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
                    // Closer to the start, Join is on the row itself.
                    if event.start > .now, !calendar.isStarting(event), calendar.current?.key != event.key {
                        QuietTextButton(title: event.joinLabel, small: true) { calendar.join(event) }
                    }
                    QuietTextButton(title: copied ? "Copied" : "Copy Link", small: true) { copy(url) }
                }
                if let map = event.mapURL {
                    QuietTextButton(title: "Directions", small: true) { NSWorkspace.shared.open(map) }
                }
                QuietTextButton(title: calendar.opensInGoogle(event) ? "Open in Google" : "Open in Calendar", small: true) {
                    calendar.openInCalendar(event)
                }
            }
            .frame(height: Self.actionsHeight)
        }
        .padding(.leading, indent)
        .padding(.bottom, Self.bottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height(event, indent: indent), alignment: .top)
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
                .padding(.vertical, 6).padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle())
        // The extra room to click doesn't move anything.
        .padding(.vertical, -2).padding(.horizontal, -4)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
