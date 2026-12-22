import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class IslandShelf: ObservableObject {
    @Published private(set) var items: [URL] = []
    @Published private(set) var selection: Set<URL> = []
    @Published private(set) var details: [URL: Detail] = [:]
    /// What the Shelf is doing, such as "Zipping…".
    @Published private(set) var activity: String?
    @Published private(set) var problem: String?
    /// Where a Shift-click selects from.
    private var anchor: URL?
    private var problemTimer: Task<Void, Never>?

    struct Detail: Equatable {
        var size: Int64?
        var thumbnail: NSImage?
    }

    static let pasteboardTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string]

    static func urls(from pasteboard: NSPasteboard) -> [URL] {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).filter(isShelfURL)
        if !urls.isEmpty { return urls }
        guard let text = pasteboard.string(forType: .string),
              let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              isShelfURL(url) else { return [] }
        return [url]
    }

    private static func isShelfURL(_ url: URL) -> Bool {
        if url.isFileURL {
            return url.path.hasPrefix("/") && (url.host == nil || url.host == "" || url.host == "localhost")
        }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "") &&
            url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    func add(_ urls: [URL]) {
        var seen = Set(items)
        let new = urls.filter(Self.isShelfURL).map { $0.isFileURL ? $0.standardizedFileURL : $0 }
            .filter { seen.insert($0).inserted }
        guard !new.isEmpty else { return }
        items.append(contentsOf: new)
        for url in new where url.isFileURL {
            Task { [weak self] in
                let (size, image) = await Task.detached(priority: .userInitiated) {
                    (ShelfTools.size(of: url), await ShelfTools.thumbnail(of: url))
                }.value
                guard let self, self.items.contains(url) else { return }
                self.details[url] = Detail(size: size, thumbnail: image.map {
                    NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
                })
            }
        }
    }

    func remove(_ urls: Set<URL>) {
        items.removeAll(where: urls.contains)
        selection.subtract(urls)
        for url in urls { details[url] = nil }
        if let anchor, urls.contains(anchor) { self.anchor = nil }
    }

    func clear() { remove(Set(items)) }

    func icon(for url: URL) -> NSImage {
        guard url.isFileURL else {
            return NSImage(systemSymbolName: "link", accessibilityDescription: nil) ?? NSImage()
        }
        return details[url]?.thumbnail ?? NSWorkspace.shared.icon(forFile: url.path)
    }

    /// The icon centered in a square, so previews aren't stretched while dragging.
    func dragImage(for url: URL) -> NSImage {
        let icon = icon(for: url), side: CGFloat = 48
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            let scale = side / max(icon.size.width, icon.size.height, 1)
            let size = NSSize(width: icon.size.width * scale, height: icon.size.height * scale)
            icon.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
            return true
        }
    }

    // MARK: Selection

    func select(_ urls: Set<URL>) {
        if selection != urls { selection = urls }
        if urls.count == 1 { anchor = urls.first } else if urls.isEmpty { anchor = nil }
    }

    func toggle(_ url: URL) {
        if selection.remove(url) == nil { selection.insert(url) }
        anchor = url
    }

    func extendSelection(to url: URL) {
        guard let anchor, let start = items.firstIndex(of: anchor), let end = items.firstIndex(of: url) else {
            return toggle(url)
        }
        selection.formUnion(items[min(start, end)...max(start, end)])
    }

    // MARK: Actions

    /// Actions use the selection, or everything when nothing is selected.
    private var targets: [URL] { selection.isEmpty ? items : items.filter(selection.contains) }
    var files: [URL] { targets.filter(\.isFileURL) }
    var images: [URL] { targets.filter(ShelfTools.isImage) }

    func shrink() {
        let images = images
        perform("Shrinking…", nothing: images.count == 1 ? "Already small" : "Already small enough") {
            try images.compactMap { url in try autoreleasepool { try ShelfTools.shrink(url) } }
        }
    }

    func convert(to format: ShelfTools.Format) {
        let images = images.filter { UTType(filenameExtension: $0.pathExtension) != format.type }
        perform("Converting…", nothing: "Already \(format.rawValue)") {
            try images.map { url in try autoreleasepool { try ShelfTools.convert(url, to: format) } }
        }
    }

    func zip() {
        let files = files
        perform("Zipping…", nothing: "Nothing to zip") { files.isEmpty ? [] : [try ShelfTools.zip(files)] }
    }

    /// Adds the results and selects them, ready to drag out together.
    private func perform(_ activity: String, nothing: String, _ work: @escaping @Sendable () throws -> [URL]) {
        guard self.activity == nil else { return }
        self.activity = activity
        problem = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try work() } }.value
            self.activity = nil
            switch result {
            case .success(let urls) where urls.isEmpty: report(nothing)
            case .success(let urls):
                add(urls)
                select(Set(urls.map(\.standardizedFileURL)))
            case .failure(let error): report((error as? ShelfTools.Problem)?.message ?? "That didn’t work")
            }
        }
    }

    private func report(_ message: String) {
        problem = message
        problemTimer?.cancel()
        problemTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { self?.problem = nil }
        }
    }
}

struct ShelfPane: View {
    @ObservedObject var shelf: IslandShelf
    let isReceiving: Bool
    @State private var choosingFormat = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if shelf.items.isEmpty {
                Text("Drop files or links here")
                    .font(.system(size: 12))
                    .foregroundStyle(isReceiving ? IslandStyle.text : IslandStyle.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(isReceiving ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 9))
            } else {
                toolbar.frame(height: 22)
                tiles
            }
        }
        .frame(height: IslandPresentation.shelfHeight)
        .onChange(of: shelf.images.isEmpty) { _, none in if none { choosingFormat = false } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Shelf")
    }

    // MARK: Actions

    private var toolbar: some View {
        HStack(spacing: 2) {
            Text(status)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(shelf.problem == nil ? IslandStyle.muted : IslandStyle.text)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if shelf.activity != nil || shelf.problem != nil {
                EmptyView()
            } else if choosingFormat {
                ForEach(ShelfTools.Format.allCases) { format in
                    action(format.rawValue, help: "Convert to \(format.rawValue)") {
                        choosingFormat = false
                        shelf.convert(to: format)
                    }
                }
                action("Cancel", quiet: true, help: "Don’t convert") { choosingFormat = false }
            } else {
                if !shelf.images.isEmpty {
                    action("Shrink", help: "Make a smaller copy of \(counted(shelf.images, "image")), up to \(ShelfTools.shrunkenEdge) pixels",
                           perform: shelf.shrink)
                    action("Convert", help: "Make a copy of \(counted(shelf.images, "image")) in another format") {
                        choosingFormat = true
                    }
                }
                if !shelf.files.isEmpty {
                    action("Zip", help: "Zip \(counted(shelf.files, "file"))", perform: shelf.zip)
                }
                if shelf.selection.isEmpty {
                    action("Clear", quiet: true, help: "Clear the Shelf", perform: shelf.clear)
                } else {
                    action("Remove", quiet: true, help: "Take the selected items off the Shelf") { shelf.remove(shelf.selection) }
                }
            }
        }
        // Lines up the last word, rather than its hover area, with the content below.
        .padding(.trailing, -8)
    }

    private var status: String {
        if let message = shelf.activity ?? shelf.problem { return message }
        if choosingFormat { return "Convert \(counted(shelf.images, "image")) to" }
        let count = shelf.selection.isEmpty ? (shelf.items.count == 1 ? "1 item" : "\(shelf.items.count) items")
            : "\(shelf.selection.count) selected"
        let sizes = shelf.files.compactMap { shelf.details[$0]?.size }
        guard !sizes.isEmpty, sizes.count == shelf.files.count else { return count }
        return count + ", " + ByteCountFormatter.string(fromByteCount: sizes.reduce(0, +), countStyle: .file)
    }

    private func counted(_ urls: [URL], _ noun: String) -> String {
        urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) \(noun)s"
    }

    private func action(_ title: String, quiet: Bool = false, help: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(quiet ? IslandStyle.muted : IslandStyle.text)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandIconButtonStyle())
        .fixedSize()
        .help(help)
    }

    // MARK: Items

    private var tiles: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: ShelfTracker.spacing) {
                    ForEach(shelf.items, id: \.self) { tile($0).id($0) }
                }
                // The tracker behind the tiles handles the mouse.
                .allowsHitTesting(false)
                .frame(minWidth: IslandPresentation.dashboardWidth - IslandPresentation.contentInset * 2,
                       maxHeight: .infinity, alignment: .topLeading)
                .background { ShelfTracker(shelf: shelf, items: shelf.items) }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
            .background(.white.opacity(isReceiving ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 9))
            .onChange(of: shelf.items) { old, new in
                if new.count > old.count, let last = new.last { scroller.scrollTo(last, anchor: .trailing) }
            }
        }
    }

    private func name(_ item: URL) -> String {
        item.isFileURL ? item.lastPathComponent : (item.host ?? item.absoluteString)
    }

    private func tile(_ item: URL) -> some View {
        let selected = shelf.selection.contains(item)
        return VStack(spacing: 6) {
            preview(item).frame(width: 72, height: 48)
            Text(name(item))
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: ShelfTracker.tileWidth - 10)
        }
        .frame(width: ShelfTracker.tileWidth, height: ShelfTracker.tileHeight)
        .background(.white.opacity(selected ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name(item))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { shelf.toggle(item) }
        .accessibilityAction(named: Text("Remove")) { shelf.remove([item]) }
    }

    @ViewBuilder private func preview(_ item: URL) -> some View {
        if let thumbnail = shelf.details[item]?.thumbnail {
            Image(nsImage: thumbnail).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 3))
        } else if item.isFileURL {
            Image(nsImage: shelf.icon(for: item)).resizable().scaledToFit()
        } else {
            Image(systemName: "link").font(.system(size: 22)).foregroundStyle(IslandStyle.muted)
        }
    }
}
