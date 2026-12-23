import AppKit
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// Makes new files from ones on the Shelf. Originals are never changed.
enum ShelfTools {
    enum Format: String, CaseIterable, Identifiable {
        case jpeg = "JPEG", png = "PNG", heic = "HEIC"
        var id: String { rawValue }
        var type: UTType {
            switch self {
            case .jpeg: .jpeg
            case .png: .png
            case .heic: .heic
            }
        }
        var fileExtension: String { self == .jpeg ? "jpg" : rawValue.lowercased() }
    }

    struct Problem: Error { let message: String }

    static let shrunkenEdge = 2048

    static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Match Island/Shelf", isDirectory: true)
    }

    static var clipboardFolder: URL { folder.deletingLastPathComponent().appendingPathComponent("Clipboard", isDirectory: true) }

    static func isClipboardImage(_ url: URL) -> Bool {
        url.isFileURL && url.path.hasPrefix(clipboardFolder.standardizedFileURL.path + "/")
    }

    static func removeClipboardImages(except urls: [URL]) {
        let kept = Set(urls.map { $0.deletingLastPathComponent().lastPathComponent })
        let folders = try? FileManager.default.contentsOfDirectory(at: clipboardFolder, includingPropertiesForKeys: nil)
        for folder in folders ?? [] where !kept.contains(folder.lastPathComponent) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Results stay for a while after leaving the Shelf, in case an app still refers to one.
    static func removeOldResults(except urls: [URL] = [], before date: Date = Date().addingTimeInterval(-2 * 86_400)) {
        let results = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])
        let kept = Set(urls.map { $0.deletingLastPathComponent().lastPathComponent })
        for result in results ?? [] where !kept.contains(result.lastPathComponent) {
            if let created = try? result.resourceValues(forKeys: [.creationDateKey]).creationDate, created < date {
                try? FileManager.default.removeItem(at: result)
            }
        }
    }

    private static let readableTypes = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])

    /// Leaves out GIFs, which would lose their animation.
    static func isImage(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) && type != .gif && readableTypes.contains(type.identifier)
    }

    static func size(of url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]),
              values.isDirectory != true else { return nil }
        return values.fileSize.map(Int64.init)
    }

    /// A preview of the contents, or nil for files that only have an icon.
    static func thumbnail(of url: URL) async -> CGImage? {
        if isImage(url) { return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { load($0, longestEdge: 160) } }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 76, height: 48), scale: 2,
                                                   representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
    }

    // MARK: Images

    static func convert(_ url: URL, to format: Format) throws -> URL {
        let source = try open(url)
        guard let image = load(source, longestEdge: longestEdge(of: source)) else { throw unreadable(url) }
        let result = try newFile(named: url.deletingPathExtension().lastPathComponent, format.fileExtension)
        try write(image, as: format, quality: 0.9, to: result)
        return result
    }

    /// Fits the image within 2048 pixels and compresses it. Returns nil if that wouldn't save much.
    static func shrink(_ url: URL) throws -> URL? {
        let source = try open(url)
        guard let image = load(source, longestEdge: min(shrunkenEdge, longestEdge(of: source))) else { throw unreadable(url) }
        let format: Format = UTType(filenameExtension: url.pathExtension)?.conforms(to: .heic) == true ? .heic
            : (hasTransparency(image) ? .png : .jpeg)
        let result = try newFile(named: url.deletingPathExtension().lastPathComponent + " small", format.fileExtension)
        try write(image, as: format, quality: 0.72, to: result)
        if let before = size(of: url), let after = size(of: result), Double(after) > Double(before) * 0.9 {
            try? FileManager.default.removeItem(at: result.deletingLastPathComponent())
            return nil
        }
        return result
    }

    private static func unreadable(_ url: URL) -> Problem { Problem(message: "Couldn’t read \(url.lastPathComponent)") }

    private static func open(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0
        else { throw unreadable(url) }
        return source
    }

    private static func longestEdge(of source: CGImageSource) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return max(properties?[kCGImagePropertyPixelWidth] as? Int ?? 0, properties?[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }

    /// Applies the photo's rotation. Never enlarges.
    private static func load(_ source: CGImageSource, longestEdge: Int) -> CGImage? {
        guard longestEdge > 0 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestEdge
        ] as CFDictionary)
    }

    /// Checks actual pixels, because many opaque images still carry an alpha channel.
    private static func hasTransparency(_ image: CGImage) -> Bool {
        if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { return false }
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return true }
        return UnsafeRawBufferPointer(start: data, count: context.bytesPerRow * height).contains { $0 < 255 }
    }

    private static func write(_ image: CGImage, as format: Format, quality: Double, to url: URL) throws {
        var image = image
        if format == .jpeg, hasTransparency(image) {
            // JPEG has no transparency, and would otherwise turn it black.
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            if let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
                context.setFillColor(.white)
                context.fill(bounds)
                context.draw(image, in: bounds)
                image = context.makeImage() ?? image
            }
        }
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw Problem(message: "Couldn’t save \(format.rawValue)") }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw Problem(message: "Couldn’t save \(format.rawValue)") }
    }

    // MARK: Pasted content

    static func save(image data: Data, in folder: URL = folder) throws -> URL {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Problem(message: "Couldn’t read that image") }
        let result = try newFile(named: "Pasted image", "png", in: folder)
        try write(image, as: .png, quality: 1, to: result)
        return result
    }

    static func save(text: String) throws -> URL {
        let result = try newFile(named: "Text", "txt")
        try text.write(to: result, atomically: true, encoding: .utf8)
        return result
    }

    // MARK: Zip

    static func zip(_ urls: [URL]) throws -> URL {
        let files = FileManager.default
        let name = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "Archive"
        let result = try newFile(named: name, "zip")
        let folder = result.deletingLastPathComponent()
        // Gathers items from different folders. On the same disk these copies take no extra space.
        let contents = folder.appendingPathComponent("contents", isDirectory: true)
        defer { try? files.removeItem(at: contents) }
        do {
            try files.createDirectory(at: contents, withIntermediateDirectories: true)
            for url in urls { try files.copyItem(at: url, to: unusedName(for: url, in: contents)) }
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-c", "-k", "--norsrc", contents.path, result.path]
            ditto.standardError = FileHandle.nullDevice
            try ditto.run()
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else { throw Problem(message: "") }
        } catch {
            try? files.removeItem(at: folder)
            let missing = urls.first { !files.fileExists(atPath: $0.path) }
            throw Problem(message: missing.map { "Couldn’t find \($0.lastPathComponent)" } ?? "Couldn’t make the zip")
        }
        return result
    }

    private static func unusedName(for url: URL, in folder: URL) -> URL {
        let name = url.deletingPathExtension().lastPathComponent, suffix = url.pathExtension
        var candidate = folder.appendingPathComponent(url.lastPathComponent)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(name) \(number)" + (suffix.isEmpty ? "" : ".\(suffix)"))
            number += 1
        }
        return candidate
    }

    /// Each result gets its own folder, so it can keep a plain name.
    private static func newFile(named name: String, _ fileExtension: String, in parent: URL = folder) throws -> URL {
        let folder = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch { throw Problem(message: "Couldn’t save the result") }
        return folder.appendingPathComponent("\(name).\(fileExtension)")
    }
}
