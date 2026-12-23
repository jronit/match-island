import SwiftUI

struct MeetingRow: View {
    let meeting: UpcomingMeeting
    let join: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                    .foregroundStyle(IslandStyle.muted)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meeting.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text([meeting.countdown(at: context.date) == "Now" ? "Starting now" : "In " + meeting.countdown(at: context.date),
                          meeting.location].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(IslandStyle.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 5)
                if meeting.joinURL != nil {
                    Button("Join", action: join)
                        .buttonStyle(UtilityButtonStyle(prominent: true))
                        .accessibilityLabel("Join \(meeting.title)")
                }
            }
            .frame(height: IslandPresentation.activityHeight)
        }
    }
}

struct JobRow: View {
    let job: Job
    /// Nil when there is no app to go to.
    let open: (() -> Void)?
    var detailLines = 1
    @State private var hovering = false

    var body: some View {
        if let open {
            Button(action: open) { card.contentShape(Rectangle()) }
                .buttonStyle(CardStyle())
                .onHover { hovering = $0 }
                .accessibilityHint("Opens its app")
        } else {
            card
        }
    }

    /// Brightens under the pointer to show that it can be clicked.
    private var secondary: Color { hovering ? IslandStyle.text : IslandStyle.muted }

    private var card: some View {
        // Ticks just after each full second, so the count never skips.
        TimelineView(.periodic(from: job.startedAt.addingTimeInterval(0.05), by: 1)) { context in
            HStack(spacing: 8) {
                Image(systemName: job.icon)
                    .foregroundStyle(secondary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(job.title)
                            .font(.system(size: 13, weight: .semibold))
                        Text(job.status(at: context.date, seconds: true))
                            .font(.system(size: 13, weight: .medium)).monospacedDigit()
                            .foregroundStyle(job.state == .needsYou ? IslandStyle.text : secondary)
                            .fixedSize()
                    }
                    .lineLimit(1)
                    if let detail = job.detail {
                        Text(detail)
                            .font(.system(size: IslandPresentation.jobDetailSize))
                            .foregroundStyle(secondary)
                            .lineLimit(detailLines)
                            .multilineTextAlignment(.leading)
                            .help(detail)
                    }
                }
                Spacer(minLength: 5)
            }
            .frame(height: detailLines == 1 ? IslandPresentation.activityHeight
                   : IslandPresentation.jobAlertHeight(for: job.detail))
        }
    }

    private struct CardStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
        }
    }
}

struct TimerRow: View {
    let session: TimerSession
    let pause: () -> Void
    let extend: () -> Void
    let dismiss: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                Image(systemName: session.finished ? "checkmark.circle" : session.kind.icon)
                    .foregroundStyle(IslandStyle.muted)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(session.finished ? "\(session.kind.rawValue) complete" : session.kind.rawValue)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if !session.finished {
                    Text(session.countdown(at: context.date))
                        .font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundStyle(session.paused ? IslandStyle.faint : IslandStyle.muted)
                }
                Spacer(minLength: 4)
                if session.finished {
                    Button("+5 min", action: extend)
                        .buttonStyle(UtilityButtonStyle())
                    Button("Dismiss", action: dismiss)
                        .buttonStyle(UtilityButtonStyle())
                } else {
                    Button(session.paused ? "Resume" : "Pause", action: pause)
                        .buttonStyle(UtilityButtonStyle())
                    Button("End", action: dismiss)
                        .buttonStyle(UtilityButtonStyle())
                }
            }
            .frame(height: IslandPresentation.activityHeight)
        }
    }
}

struct TimerSetup: View {
    let start: (TimerSession.Kind, Int) -> Void
    @State private var minutes = 20

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 6) {
                Text("Timer").frame(width: 42, alignment: .leading)
                ForEach([5, 10, 15], id: \.self) { preset in
                    Button("\(preset)m") { start(.timer, preset) }
                        .accessibilityLabel("Start \(preset)-minute timer")
                }
                Spacer(minLength: 0)
                Stepper(value: $minutes, in: 1...120) {
                    Text("\(minutes)m").monospacedDigit()
                        .accessibilityLabel("Custom timer minutes")
                }
                .fixedSize()
                Button("Start") { start(.timer, minutes) }
                    .accessibilityLabel("Start custom timer")
            }
            HStack(spacing: 6) {
                Text("Focus").frame(width: 42, alignment: .leading)
                ForEach([25, 50], id: \.self) { preset in
                    Button("\(preset)m") { start(.focus, preset) }
                        .accessibilityLabel("Start \(preset)-minute focus session")
                }
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .buttonStyle(UtilityButtonStyle())
        .frame(height: IslandPresentation.timerSetupHeight)
    }
}
