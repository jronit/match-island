import AppKit
import SwiftUI

enum IslandStyle {
    static let text = Color.white
    static let muted = Color.white.opacity(0.62)
    static let faint = Color.white.opacity(0.48)
    static let fill = Color.white.opacity(0.11)
    static let rule = Color.white.opacity(0.12)
    /// Reserved for games in progress.
    static let live = Color(red: 1, green: 0.35, blue: 0.31)
    static let caption = Font.system(size: 11).monospacedDigit()
}

struct TeamMark: View {
    let team: SportsTeam
    var size: CGFloat
    @State private var darkUnavailable = false
    /// The team's saved high-resolution logo, once it's ready.
    @State private var sharp: NSImage?

    /// Prefers ESPN's logo for dark backgrounds, where one exists.
    private var url: URL? {
        guard !darkUnavailable, let original = team.markURL?.absoluteString else { return team.markURL }
        return URL(string: original.replacingOccurrences(of: "/500/", with: "/500-dark/"))
    }

    var body: some View {
        Group {
            if let sharp = sharp ?? TeamLogos.shared.loaded(team) {
                // Drawn at the full frame. A fractional inset would put the edges between screen pixels and blur them.
                Image(nsImage: sharp).resizable().interpolation(.high).scaledToFit()
            } else {
                AsyncImage(url: url, transaction: Transaction(animation: nil)) { phase in
                    if let image = phase.image {
                        image.resizable().interpolation(.high).scaledToFit()
                    } else {
                        Text(team.abbreviation.prefix(3))
                            .font(.system(size: size * 0.43, weight: .bold))
                            .foregroundStyle(IslandStyle.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .onChange(of: phase.error != nil, initial: true) { _, failed in
                                if failed && url != team.markURL { darkUnavailable = true }
                            }
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .fixedSize()
        .accessibilityHidden(true)
        .task(id: team) {
            sharp = await TeamLogos.shared.image(for: team)
        }
    }
}

/// For a whole row that can be clicked. It only dims while pressed.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    /// An icon button that takes clicks a little beyond its edges, without changing how it looks or moving anything.
    /// A button ignores clicks outside its own frame, so the room is part of it and only the layout around it shrinks back.
    func iconButton(active: Bool = false, outset: CGSize) -> some View {
        buttonStyle(IslandIconButtonStyle(active: active, outset: outset))
            .padding(.horizontal, -outset.width).padding(.vertical, -outset.height)
    }
}

struct UtilityButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Surface(label: configuration.label, pressed: configuration.isPressed, prominent: prominent)
    }

    private struct Surface<Label: View>: View {
        let label: Label
        let pressed: Bool
        let prominent: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        private var fill: Double {
            if prominent { return pressed ? 0.75 : (hovering ? 0.88 : 1) }
            return pressed ? 0.26 : (hovering ? 0.2 : 0.13)
        }

        var body: some View {
            label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(prominent ? .black : IslandStyle.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 26)
                .background(.white.opacity(fill), in: Capsule())
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.47)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct IslandIconButtonStyle: ButtonStyle {
    var active = false
    var outset = CGSize.zero

    func makeBody(configuration: Configuration) -> some View {
        Icon(label: configuration.label, pressed: configuration.isPressed, active: active, outset: outset)
    }

    private struct Icon<Label: View>: View {
        let label: Label
        let pressed: Bool
        let active: Bool
        let outset: CGSize
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            label
                .background(.white.opacity(pressed ? 0.24 : (active ? 0.17 : (hovering ? 0.12 : 0))),
                            in: RoundedRectangle(cornerRadius: 7))
                .padding(.horizontal, outset.width).padding(.vertical, outset.height)
                .contentShape(Rectangle())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}
