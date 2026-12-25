import SwiftUI

struct JobRow: View {
    let job: Job
    /// Nil when there is no app to go to.
    let open: (() -> Void)?
    var detailLines = 1
    /// Buttons for a question the user answers from the notch.
    var choices: Choices?
    @State private var hovering = false

    struct Choices {
        let allow: String
        let refuse: String
        let pick: (Bool) -> Void
    }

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
                if let choices {
                    HStack(spacing: 6) {
                        Button(choices.refuse) { choices.pick(false) }
                        Button(choices.allow) { choices.pick(true) }
                    }
                    .buttonStyle(UtilityButtonStyle(prominent: true))
                    .fixedSize()
                }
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
    let isTyping: Bool
    let setTyping: (Bool) -> Void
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
                HStack(spacing: 2) {
                    MinutesField(minutes: $minutes, isTyping: isTyping, setTyping: setTyping) { startCustom() }
                    Stepper("Custom timer minutes", value: $minutes, in: MinutesField.range).labelsHidden()
                }
                .fixedSize()
                Button("Start", action: startCustom)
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

    private func startCustom() {
        setTyping(false)
        start(.timer, minutes)
    }
}

/// The custom time. Click it to type one, then press Return to start or Escape to keep the old one.
private struct MinutesField: View {
    static let range = 1...999

    @Binding var minutes: Int
    let isTyping: Bool
    let setTyping: (Bool) -> Void
    let submit: () -> Void
    @State private var text = ""
    @State private var before = 0
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            if isTyping {
                TextField("Minutes", text: $text, prompt: Text("\(before)").foregroundStyle(IslandStyle.muted))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .frame(width: 24)
                    .onSubmit(submit)
                    .onExitCommand {
                        minutes = before
                        setTyping(false)
                    }
                    .onChange(of: text) { _, new in
                        let digits = String(new.filter(\.isASCII).filter(\.isNumber).prefix(3))
                        if digits != new { text = digits }
                        // Start always matches what's shown. An empty field goes back to the old time.
                        minutes = Int(digits).flatMap { Self.range.contains($0) ? $0 : nil } ?? before
                    }
            } else {
                Text("\(minutes)").frame(minWidth: 24, alignment: .trailing)
            }
            Text("m")
        }
        .monospacedDigit()
        .padding(.horizontal, 6)
        .frame(height: 24)
        .background(IslandStyle.text.opacity(isTyping ? 0.2 : (hovering ? 0.13 : 0)), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            guard !isTyping else { return }
            before = minutes
            // Starts empty, so typing replaces the time instead of adding to it.
            text = ""
            setTyping(true)
            DispatchQueue.main.async { focused = true }
        }
        .help("Click to type a time")
        .accessibilityElement(children: isTyping ? .contain : .ignore)
        .accessibilityLabel("\(minutes) minutes")
        .accessibilityHint("Click to type a time")
        .accessibilityAddTraits(isTyping ? [] : .isButton)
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

/// Every battery worth seeing on one line, however many there are.
struct BatteryStrip: View {
    static let height: CGFloat = 24
    let gauges: [BatteryGauge]

    var body: some View {
        HStack(spacing: 24) {
            ForEach(gauges) { BatteryRing(gauge: $0).transition(.opacity) }
            Spacer(minLength: 0)
        }
        .frame(height: Self.height)
    }
}

private struct BatteryRing: View {
    let gauge: BatteryGauge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var color: Color { gauge.isLow ? IslandStyle.live : IslandStyle.text }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: gauge.icon)
                .resizable()
                .scaledToFit()
                .frame(width: 13.5, height: 10.5)
                .frame(width: BatteryStrip.height, height: BatteryStrip.height)
                .background {
                    ZStack {
                        Circle().stroke(IslandStyle.text.opacity(0.18), lineWidth: 2)
                        Circle().trim(from: 0, to: Double(gauge.level ?? 0) / 100)
                            .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: gauge.level)
                    }
                    .padding(1)
                }
            Text(gauge.level.map { "\($0)%" } ?? "Connected")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
                .fixedSize()
        }
        .contentShape(Rectangle())
        .help(gauge.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(gauge.label)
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
