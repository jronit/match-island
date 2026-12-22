import SwiftUI

enum IslandStyle {
    static let text = Color(red: 0.97, green: 0.982, blue: 1)
    static let muted = Color(red: 0.72, green: 0.77, blue: 0.84)
    static let faint = Color(red: 0.62, green: 0.67, blue: 0.75)
    static let signal = Color(red: 0.72, green: 0.87, blue: 1)
    static let window = Color(red: 0.065, green: 0.085, blue: 0.12)
    static let rail = Color(red: 0.079, green: 0.102, blue: 0.143)
    static let surface = Color(red: 0.13, green: 0.155, blue: 0.20)
    static let rule = Color.white.opacity(0.13)
    static let pageTitle = Font.system(size: 38, weight: .semibold)
    static let measure = Font.system(size: 10, weight: .semibold, design: .monospaced)

    static func reflection(strength: Double = 1) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: .white.opacity(0.56 * strength), location: 0),
            .init(color: .white.opacity(0.19 * strength), location: 0.34),
            .init(color: .white.opacity(0.06 * strength), location: 0.62),
            .init(color: signal.opacity(0.32 * strength), location: 1)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct GlassSurface: View {
    var radius: CGFloat
    var tint: Color = .white
    var luminous = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(reduceTransparency ? IslandStyle.surface : .clear)
            .overlay {
                shape.fill(LinearGradient(stops: [
                    .init(color: tint.opacity(luminous ? 0.19 : 0.12), location: 0),
                    .init(color: tint.opacity(0.035), location: 0.52),
                    .init(color: .black.opacity(luminous ? 0.23 : 0.28), location: 1)
                ], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(IslandStyle.reflection(strength: luminous ? 0.94 : 0.65))
            }
            .allowsHitTesting(false)
    }
}

struct TeamMark: View {
    let team: SportsTeam
    var size: CGFloat

    var body: some View {
        AsyncImage(url: team.markURL, transaction: Transaction(animation: nil)) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit().padding(size > 16 ? 1.2 : 0.6)
            } else {
                Text(team.abbreviation.prefix(3))
                    .font(.system(size: size * 0.43, weight: .bold, design: .monospaced))
                    .foregroundStyle(IslandStyle.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: size, height: size)
        .fixedSize()
        .accessibilityHidden(true)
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

        var body: some View {
            label
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(prominent ? IslandStyle.rail : IslandStyle.text)
                .padding(.horizontal, 12)
                .frame(minHeight: 29)
                .background {
                    if prominent {
                        Capsule().fill(IslandStyle.signal.opacity(pressed ? 0.75 : 0.98))
                            .overlay { Capsule().strokeBorder(.white.opacity(0.58)) }
                    } else {
                        GlassSurface(radius: 9, luminous: hovering || pressed)
                    }
                }
                .opacity(enabled ? 1 : 0.47)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

struct IslandIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Icon(label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Icon<Label: View>: View {
        let label: Label
        let pressed: Bool
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            label
                .background {
                    if hovering || pressed { GlassSurface(radius: 9, luminous: pressed) }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}
