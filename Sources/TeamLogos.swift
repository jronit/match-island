import AppKit

/// Each team's best logo from ESPN, saved on this Mac at a size that stays sharp on a Retina screen.
/// A team without a high-resolution logo keeps the 500-pixel one from `SportsTeam.markURL`.
@MainActor
final class TeamLogos {
    static let shared = TeamLogos()

    /// Larger than any logo in the island, with room for Retina.
    nonisolated static let pixels = 256
    nonisolated static let folder: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Match Island/Logos", isDirectory: true)

    private var images: [String: NSImage] = [:]
    private var pending: [String: Task<URL?, Never>] = [:]
    private var missing: Set<String> = []

    /// The logo if it's already loaded, so a new row in a list shows it right away.
    func loaded(_ team: SportsTeam) -> NSImage? {
        team.league.flatMap { images["\($0.id)-\(team.id)"] }
    }

    /// The saved logo, fetched the first time. Nil if the team has no higher-resolution logo.
    func image(for team: SportsTeam) async -> NSImage? {
        guard let league = team.league else { return nil }
        let key = "\(league.id)-\(team.id)"
        if let image = images[key] { return image }
        if missing.contains(key) { return nil }
        let task: Task<URL?, Never>
        if let running = pending[key] {
            task = running
        } else {
            task = Task { await Self.load(team, league, key: key) }
            pending[key] = task
        }
        let file = await task.value
        pending[key] = nil
        // Only file locations cross threads. Images are made here, on the main actor.
        guard let file, let image = NSImage(contentsOf: file) else {
            missing.insert(key)
            return nil
        }
        images[key] = image
        return image
    }

    nonisolated private static func load(_ team: SportsTeam, _ league: League, key: String) async -> URL? {
        let file = folder.appendingPathComponent("\(key).png")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let source = await highResolutionURL(team, league),
              let (data, response) = try? await URLSession.shared.data(from: source),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return await Task.detached(priority: .utility) { save(data, to: file) ? file : nil }.value
    }

    /// The logo drawn for a black background, so none of it disappears against the island.
    nonisolated private static func highResolutionURL(_ team: SportsTeam, _ league: League) async -> URL? {
        guard let url = URL(string: "https://site.api.espn.com/apis/site/v2/sports/\(league.sport.id)/\(league.id)/teams/\(team.id)"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let detail = try? JSONDecoder().decode(Detail.self, from: data) else { return nil }
        return detail.team.logos?.first {
            ($0.width ?? 0) >= 1000 && ($0.rel ?? []).contains("primary_logo_on_black_color")
        }?.href
    }

    /// Scales the logo to fit a square of `pixels`, centered, and saves it as a PNG.
    nonisolated private static func save(_ data: Data, to file: URL) -> Bool {
        guard let source = NSImage(data: data), source.size.width > 0, source.size.height > 0 else { return false }
        let side = CGFloat(pixels)
        let scale = min(side / source.size.width, side / source.size.height)
        let width = source.size.width * scale, height = source.size.height * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return false }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        source.draw(in: NSRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height),
                    from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? png.write(to: file, options: .atomic)) != nil
    }

    private struct Detail: Decodable {
        struct Team: Decodable { let logos: [Logo]? }
        struct Logo: Decodable {
            let href: URL
            let width: Int?
            let rel: [String]?
        }
        let team: Team
    }
}
