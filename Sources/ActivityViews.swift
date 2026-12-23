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
                .buttonStyle(CardButtonStyle())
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

/// One quiet line for the next game, shown while nothing is live.
struct NextGameRow: View {
    let game: SportsGame
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            TimelineView(.everyMinute) { context in
                HStack(spacing: 8) {
                    TeamMark(team: game.home.team, size: 18)
                    TeamMark(team: game.away.team, size: 18)
                    Text("\(game.home.team.scoreName) vs \(game.away.team.scoreName)")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(game.startLabel(at: context.date))
                        .font(IslandStyle.caption)
                        .foregroundStyle(hovering ? IslandStyle.text : IslandStyle.muted)
                        .fixedSize()
                }
                .frame(height: IslandPresentation.nextGameHeight)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Next game: \(game.matchup), \(game.startLabel(at: context.date))")
            }
        }
        .buttonStyle(CardButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityHint("Shows more about the game")
    }
}

/// An icon and a line for the volume or brightness.
struct LevelGauge: View {
    let level: SystemLevel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            // The speaker's waves grow to the right, so the icon keeps its left edge.
            Image(systemName: level.icon)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 20, alignment: level.kind == .volume ? .leading : .center)
            GeometryReader { track in
                Capsule().fill(IslandStyle.text.opacity(0.22))
                    .overlay(alignment: .leading) {
                        // Slides in from the left, so a low level keeps its round end.
                        Capsule().fill(level.isSilent ? IslandStyle.muted : IslandStyle.text)
                            .offset(x: -track.size.width * (1 - level.value))
                    }
                    .clipShape(Capsule())
            }
            .frame(height: 4)
        }
        .foregroundStyle(level.isSilent ? IslandStyle.muted : IslandStyle.text)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: level)
        .id(level.kind)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(level.label)
    }
}
