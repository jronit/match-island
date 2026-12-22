import SwiftUI

/// Samples the compositor behind the window, including the menu bar and wallpaper.
struct WindowGlass: NSViewRepresentable {
    var notch: NotchShell? = nil

    func makeNSView(context: Context) -> BackdropView {
        let view = BackdropView()
        view.material = notch == nil ? .sidebar : .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: BackdropView, context: Context) {
        view.notch = notch
    }

    final class BackdropView: NSVisualEffectView {
        var notch: NotchShell? {
            didSet {
                if notch != oldValue { updateMask() }
            }
        }

        private var maskedSize: NSSize = .zero

        override func layout() {
            super.layout()
            if maskedSize != bounds.size { updateMask() }
        }

        private func updateMask() {
            maskedSize = bounds.size
            guard let notch, maskedSize.width > 0, maskedSize.height > 0 else {
                maskImage = nil
                return
            }
            maskImage = NSImage(size: maskedSize, flipped: true) { rect in
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.addPath(notch.path(in: rect).cgPath)
                context.setFillColor(NSColor.black.cgColor)
                context.fillPath()
                return true
            }
        }
    }
}

struct NotchGlass: View {
    let shape: NotchShell
    let isCompact: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if !isCompact && !reduceTransparency {
                WindowGlass(notch: shape)
            }
            shape.fill(.black.opacity(isCompact || reduceTransparency ? 1 : 0.925))
            if !isCompact && !reduceTransparency {
                shape.stroke(LinearGradient(colors: [.white.opacity(0.19), .white.opacity(0.04)],
                                            startPoint: .top, endPoint: .bottom), lineWidth: 0.65)
            }
        }
        .clipShape(shape)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SettingsGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if !reduceTransparency { WindowGlass() }
            LinearGradient(colors: [
                IslandStyle.rail.opacity(reduceTransparency ? 1 : 0.56),
                IslandStyle.window.opacity(reduceTransparency ? 1 : 0.80)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            if !reduceTransparency {
                RadialGradient(colors: [
                    Color(red: 0.36, green: 0.57, blue: 0.84).opacity(0.28), .clear
                ], center: .topTrailing, startRadius: 0, endRadius: 420)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
