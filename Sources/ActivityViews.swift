import SwiftUI

struct MeetingRow: View {
    let meeting: UpcomingMeeting

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 11) {
                Image(systemName: "calendar")
                    .foregroundStyle(IslandStyle.signal)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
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
                if let url = meeting.joinURL {
                    Button("Join") { NSWorkspace.shared.open(url) }
                        .buttonStyle(UtilityButtonStyle(prominent: true))
                        .accessibilityLabel("Join \(meeting.title)")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: IslandPresentation.activityHeight)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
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
                    .foregroundStyle(IslandStyle.signal)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(session.finished ? "\(session.kind.rawValue) complete" : session.kind.rawValue)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if !session.finished {
                    Text(session.countdown(at: context.date))
                        .font(.system(size: 15, weight: .medium, design: .monospaced))
                        .foregroundStyle(session.paused ? IslandStyle.muted : IslandStyle.signal)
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
            .padding(.horizontal, 12)
            .frame(height: IslandPresentation.activityHeight)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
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
        .font(.system(size: 11, weight: .medium))
        .buttonStyle(UtilityButtonStyle())
        .padding(.horizontal, 12)
        .frame(height: IslandPresentation.timerSetupHeight)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13))
    }
}
