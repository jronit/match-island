import AppKit
import SwiftUI

/// The color and soft light taken from an album cover.
struct AlbumLight: Equatable {
    /// Bright enough to read on black. White for covers without much color.
    let tint: Color
    let glow: NSImage

    static func == (left: AlbumLight, right: AlbumLight) -> Bool { left.glow === right.glow }

    init?(cover: CGImage) {
        guard let sample = Self.resized(cover, to: 24), let soft = Self.corners(of: sample) else { return nil }
        glow = NSImage(cgImage: soft, size: NSSize(width: soft.width, height: soft.height))
        tint = Self.tint(of: sample)
    }

    /// Blends the cover's four quarters into one wash, so no shape in the artwork shows up as a smudge.
    /// Done once per cover rather than blurring on every frame.
    private static func corners(of image: CGImage) -> CGImage? {
        guard let quarters = resized(image, to: 2), let data = quarters.dataProvider?.data as Data? else { return nil }
        let side = 64
        func value(_ x: Int, _ y: Int, _ channel: Int) -> Double { Double(data[y * quarters.bytesPerRow + x * 4 + channel]) }
        func eased(_ position: Int) -> Double { let t = Double(position) / Double(side - 1); return t * t * (3 - 2 * t) }
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                let across = eased(x), down = eased(y)
                for channel in 0..<3 {
                    let top = value(0, 0, channel) * (1 - across) + value(1, 0, channel) * across
                    let bottom = value(0, 1, channel) * (1 - across) + value(1, 1, channel) * across
                    pixels[(y * side + x) * 4 + channel] = UInt8(top * (1 - down) + bottom * down)
                }
            }
        }
        return CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    private static func resized(_ image: CGImage, to side: Int) -> CGImage? {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context?.makeImage()
    }

    /// The strongest hue on the cover, weighted by how vivid each pixel is.
    private static func tint(of image: CGImage) -> Color {
        guard let data = image.dataProvider?.data as Data? else { return .white }
        var weights = [Double](repeating: 0, count: 12), hues = weights, saturations = weights
        for y in 0..<image.height {
            for x in 0..<image.width {
                let pixel = y * image.bytesPerRow + x * 4
                let color = NSColor(srgbRed: CGFloat(data[pixel]) / 255, green: CGFloat(data[pixel + 1]) / 255,
                                    blue: CGFloat(data[pixel + 2]) / 255, alpha: 1)
                let hue = color.hueComponent, saturation = color.saturationComponent
                let weight = saturation * saturation * color.brightnessComponent
                let bin = min(11, Int(hue * 12))
                weights[bin] += weight
                hues[bin] += hue * weight
                saturations[bin] += saturation * weight
            }
        }
        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }),
              weights[best] > Double(image.width * image.height) * 0.012 else { return .white }
        return Color(hue: hues[best] / weights[best], saturation: min(0.55, saturations[best] / weights[best]), brightness: 1)
    }
}

/// Light from the cover, fading to black before it reaches the notch or the island's edge.
struct AlbumGlow: View {
    let light: AlbumLight
    static let size = CGSize(width: 440, height: 210)

    /// A smooth curve. A few straight steps would show as rings on black.
    private static let falloff: [Gradient.Stop] = (0...16).map { step in
        let distance = Double(step) / 16
        let light = (1 + cos(distance * .pi)) / 2
        return .init(color: .black.opacity(pow(light, 1.3)), location: distance)
    }

    var body: some View {
        Image(nsImage: light.glow)
            .resizable()
            .interpolation(.high)
            .frame(width: Self.size.width, height: Self.size.height)
            .saturation(1.3)
            .mask {
                EllipticalGradient(stops: Self.falloff,
                                   center: UnitPoint(x: 64 / Self.size.width, y: 0.5))
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Four small bars that move while music plays and rest as dots when it's paused.
/// Core Animation runs them, so they cost the app nothing between changes.
struct PlaybackBars: NSViewRepresentable {
    let color: Color
    let moving: Bool

    static let size = CGSize(width: 14, height: 13)

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.update(color: NSColor(color).cgColor, moving: moving) }

    final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private var moving = false
        private static let rest: CGFloat = 2.5
        /// Uneven patterns and lengths, so the bars never fall into step.
        private static let patterns: [(heights: [CGFloat], duration: CFTimeInterval)] = [
            ([4, 9, 5, 12, 6, 4], 1.25), ([10, 5, 13, 7, 11, 10], 1.05), ([6, 12, 8, 4, 10, 6], 1.4), ([8, 4, 10, 6, 3, 8], 1.15)
        ]

        init() {
            super.init(frame: CGRect(origin: .zero, size: PlaybackBars.size))
            wantsLayer = true
            for (index, bar) in bars.enumerated() {
                bar.cornerRadius = 1
                bar.bounds = CGRect(x: 0, y: 0, width: 2, height: Self.rest)
                bar.position = CGPoint(x: 1 + CGFloat(index) * 4, y: PlaybackBars.size.height / 2)
                layer?.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Layers lose their animations when they leave a window.
            if window != nil { animate() }
        }

        func update(color: CGColor, moving: Bool) {
            for bar in bars where bar.backgroundColor != color { bar.backgroundColor = color }
            guard moving != self.moving else { return }
            self.moving = moving
            animate()
        }

        private func animate() {
            for (bar, pattern) in zip(bars, Self.patterns) {
                let current = bar.presentation()?.bounds.height ?? bar.bounds.height
                bar.removeAllAnimations()
                bar.bounds.size.height = moving ? pattern.heights[0] : Self.rest
                let settle = CABasicAnimation(keyPath: "bounds.size.height")
                settle.fromValue = current
                settle.duration = 0.25
                settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bar.add(settle, forKey: "settle")
                guard moving else { continue }
                let dance = CAKeyframeAnimation(keyPath: "bounds.size.height")
                dance.values = pattern.heights
                dance.duration = pattern.duration
                dance.calculationMode = .cubic
                dance.repeatCount = .infinity
                dance.beginTime = CACurrentMediaTime() + 0.25
                bar.add(dance, forKey: "dance")
            }
        }
    }
}
