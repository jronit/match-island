import AppKit
import Combine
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
    /// Confirms a copy for a moment.
    @Published private(set) var copied: Set<URL> = []
    /// The item under the pointer, which shows a copy button.
    @Published var hovered: URL?
    /// Where a Shift-click selects from, and what was selected before it.
    private var anchor: URL?
    private var selectionBeforeRange: Set<URL> = []
    private var copiedTimer: Task<Void, Never>?
    private var storage: URL?
    private var saving: AnyCancellable?
    /// The change count of the last copy made here, so the clipboard history can skip it.
    static var ownCopy: [NSPasteboard.Name: Int] = [:]
    private var problemTimer: Task<Void, Never>?

    struct Detail: Equatable {
        var size: Int64?
        var thumbnail: NSImage?
    }

    /// Pasted text, by the stand-in URL that represents it.
    @Published private(set) var texts: [URL: String] = [:]
    /// A right-click menu can reach past the island, which should stay open meanwhile.
    var menuOpen = false

    enum Content {
        case urls([URL]), text(String), image(Data)
    }

    static let pasteboardTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .png, .tiff]

    static func content(of pasteboard: NSPasteboard) -> Content? {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).filter(isShelfURL)
        if !urls.isEmpty { return .urls(urls) }
        if let text = pasteboard.string(forType: .string) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed), isShelfURL(url), !url.isFileURL {
                return .urls([url])
            }
            if !trimmed.isEmpty { return .text(text) }
        }
        return (pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff)).map { .image($0) }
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
        loadDetails(of: new)
    }

    /// Moves or adds items to the front. Returns the items as they are stored.
    func insertFirst(_ urls: [URL]) -> [URL] {
        var seen: Set<URL> = []
        let urls = urls.map { $0.isFileURL ? $0.standardizedFileURL : $0 }.filter { seen.insert($0).inserted }
        let new = urls.filter { !items.contains($0) }
        items = urls + items.filter { !seen.contains($0) }
        loadDetails(of: new)
        return urls
    }

    func insertFirst(_ text: String) -> [URL] {
        guard let url = texts.first(where: { $0.value == text })?.key ?? URL(string: "shelf-text:\(UUID().uuidString)")
        else { return [] }
        texts[url] = text
        return insertFirst([url])
    }

    private func loadDetails(of urls: [URL]) {
        for url in urls where url.isFileURL {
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

    /// Adds dropped or pasted content.
    func add(_ content: Content) {
        switch content {
        case .urls(let urls): add(urls)
        case .text(let text): add(text)
        case .image(let data):
            do { add([try ShelfTools.save(image: data)]) } catch { report("Couldn’t read that image") }
        }
    }

    private func add(_ text: String) {
        guard !texts.values.contains(text), let url = URL(string: "shelf-text:\(UUID().uuidString)") else { return }
        texts[url] = text
        items.append(url)
    }

    /// Selects what was pasted, ready to drag out.
    func paste(from pasteboard: NSPasteboard = .general) {
        guard let content = Self.content(of: pasteboard) else { return report("Nothing to paste") }
        let before = items.count
        add(content)
        switch content {
        case .urls(let urls): select(Set(urls.map { $0.isFileURL ? $0.standardizedFileURL : $0 }).intersection(items))
        case .text(let text): select(Set(texts.filter { $0.value == text }.keys))
        case .image: if items.count > before, let new = items.last { select([new]) }
        }
    }

    func copy(_ urls: [URL], to pasteboard: NSPasteboard = .general) {
        guard !urls.isEmpty else { return }
        pasteboard.clearContents()
        defer {
            Self.ownCopy[pasteboard.name] = pasteboard.changeCount
            confirmCopy(of: urls)
        }
        // Several texts paste as one, with a line between them.
        let all = urls.compactMap { texts[$0] }
        if all.count == urls.count {
            pasteboard.setString(all.joined(separator: "\n"), forType: .string)
        } else {
            pasteboard.writeObjects(urls.map(writer))
        }
    }

    /// The whole selection when the item is part of it, as with dragging.
    func group(for url: URL) -> [URL] { selection.contains(url) ? selectedItems : [url] }

    private func confirmCopy(of urls: [URL]) {
        copied = Set(urls)
        copiedTimer?.cancel()
        copiedTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.copied = [] }
        }
    }

    /// What an item becomes when copied or dragged out.
    func writer(for url: URL) -> NSPasteboardWriting {
        if let text = texts[url] { return text as NSString }
        return url as NSURL
    }

    func name(of url: URL) -> String {
        if let text = texts[url] {
            let line = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            return String((line ?? "Text").prefix(60))
        }
        return url.isFileURL ? url.lastPathComponent : (url.host ?? url.absoluteString)
    }

    /// Adds recent copies to this Shelf. Clipboard images get their own file, since the originals are temporary.
    func keep(_ urls: [URL], from other: IslandShelf) {
        for url in urls {
            if let text = other.texts[url] {
                add(.text(text))
            } else if ShelfTools.isClipboardImage(url) {
                if let image = try? Data(contentsOf: url) { add(.image(image)) }
            } else {
                add([url])
            }
        }
        other.select([])
        other.confirmKeep()
    }

    private func confirmKeep() {
        activity = "Added to Shelf"
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            self?.activity = nil
        }
    }

    // MARK: Opening

    var openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    func open(_ urls: [URL]) {
        for url in urls {
            do {
                // Text only becomes a file when it's opened.
                let target = try texts[url].map { try ShelfTools.save(text: $0) } ?? url
                if target.isFileURL, !FileManager.default.fileExists(atPath: target.path) {
                    report("Couldn’t find \(name(of: url))")
                } else if !openURL(target) {
                    report("Couldn’t open \(name(of: url))")
                }
            } catch { report("Couldn’t open \(name(of: url))") }
        }
    }

    func showInFinder(_ urls: [URL]) {
        let found = urls.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
        if found.isEmpty, let first = urls.first { return report("Couldn’t find \(name(of: first))") }
        NSWorkspace.shared.activateFileViewerSelecting(found)
    }

    func remove(_ urls: Set<URL>) {
        items.removeAll(where: urls.contains)
        selection.subtract(urls)
        selectionBeforeRange.subtract(urls)
        if let hovered, urls.contains(hovered) { self.hovered = nil }
        for url in urls { (details[url], texts[url]) = (nil, nil) }
        if let anchor, urls.contains(anchor) { self.anchor = nil }
    }

    func clear() { remove(Set(items)) }

    func icon(for url: URL) -> NSImage {
        guard url.isFileURL else {
            return NSImage(systemSymbolName: texts[url] == nil ? "link" : "text.alignleft", accessibilityDescription: nil) ?? NSImage()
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

    // MARK: Saving

    private struct Saved: Codable {
        var url: URL
        var text: String?
        /// Finds a file again after it's moved or renamed.
        var bookmark: Data?
        /// Saved so that restoring doesn't read files, which could make macOS ask for permission.
        var size: Int64?
        var thumbnail: Data?
    }

    nonisolated static var defaultStorage: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Match Island/shelf.json")
    }

    /// Brings back the last session's items and keeps saving from here on.
    func restore(from storage: URL = defaultStorage) {
        self.storage = storage
        let saved = (try? Data(contentsOf: storage)).flatMap { try? JSONDecoder().decode([Saved].self, from: $0) } ?? []
        var restored: [URL] = []
        for item in saved {
            guard let url = item.url.isFileURL ? Self.locate(item) : item.url, !restored.contains(url) else { continue }
            restored.append(url)
            if let text = item.text { texts[url] = text }
            if item.size != nil || item.thumbnail != nil {
                details[url] = Detail(size: item.size, thumbnail: item.thumbnail.flatMap(NSImage.init(data:)))
            }
        }
        items = restored
        saving = $items.map { _ in }.merge(with: $texts.map { _ in }, $details.map { _ in })
            .dropFirst(3)
            .debounce(for: .seconds(0.5), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.save() }
    }

    private static func locate(_ item: Saved) -> URL? {
        // A disconnected drive may come back.
        if FileManager.default.fileExists(atPath: item.url.path) || item.url.path.hasPrefix("/Volumes/") { return item.url }
        var stale = false
        let moved = item.bookmark.flatMap {
            try? URL(resolvingBookmarkData: $0, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
        }
        return moved.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.standardizedFileURL : nil }
    }

    private var bookmarks: [URL: Data] = [:]

    func save() {
        guard let storage else { return }
        let saved = items.map { url in
            if url.isFileURL, bookmarks[url] == nil { bookmarks[url] = try? url.bookmarkData() }
            let thumbnail = details[url]?.thumbnail?.tiffRepresentation
                .flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
            return Saved(url: url, text: texts[url], bookmark: bookmarks[url], size: details[url]?.size, thumbnail: thumbnail)
        }
        bookmarks = bookmarks.filter { items.contains($0.key) }
        guard let data = try? JSONEncoder().encode(saved) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: storage.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        try? data.write(to: storage, options: .atomic)
        // Pasted text can be private.
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storage.path)
    }

    // MARK: Selection

    /// A later Shift-click selects from `anchor`, and leaves anything in `keeping` selected.
    func select(_ urls: Set<URL>, from anchor: URL? = nil, keeping: Set<URL> = []) {
        if selection != urls { selection = urls }
        self.anchor = anchor ?? items.first(where: urls.contains)
        selectionBeforeRange = keeping
    }

    func toggle(_ url: URL) {
        if selection.remove(url) == nil { selection.insert(url) }
        anchor = url
        selectionBeforeRange = selection.subtracting([url])
    }

    /// Selects from the anchor to an item, replacing the last range so it can shrink as well as grow.
    func extendSelection(to url: URL) {
        guard let anchor, let start = items.firstIndex(of: anchor), let end = items.firstIndex(of: url) else {
            return toggle(url)
        }
        selection = selectionBeforeRange.union(items[min(start, end)...max(start, end)])
    }

    // MARK: Actions

    /// Actions use the selection, or everything when nothing is selected.
    var selectedItems: [URL] { items.filter(selection.contains) }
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
    let shelf: IslandShelf
    @ObservedObject var clipboard: ClipboardHistory
    @Binding var showsClipboard: Bool
    let isReceiving: Bool

    var body: some View {
        let onClipboard = clipboard.enabled && showsClipboard
        ShelfItems(shelf: onClipboard ? clipboard.shelf : shelf,
                   tab: clipboard.enabled ? $showsClipboard : nil,
                   keep: onClipboard ? { shelf.keep($0, from: clipboard.shelf) } : nil,
                   isReceiving: isReceiving)
            // Each list has its own scroll position and mouse handling.
            .id(onClipboard)
            .frame(height: IslandPresentation.shelfHeight)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(onClipboard ? "Clipboard" : "Shelf")
    }
}

/// Items on the Shelf, or recent copies.
private struct ShelfItems: View {
    @ObservedObject var shelf: IslandShelf
    /// Whether the clipboard is showing. Nil when its history is off.
    let tab: Binding<Bool>?
    /// Puts recent copies on the Shelf. Nil on the Shelf itself.
    let keep: (([URL]) -> Void)?
    let isReceiving: Bool
    @State private var choosingFormat = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            toolbar.frame(height: 22)
            if shelf.items.isEmpty {
                Text(keep == nil ? "Drop files, links, or text here" : "Things you copy will show up here")
                    .font(.system(size: 12))
                    .foregroundStyle(isReceiving ? IslandStyle.text : IslandStyle.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(isReceiving ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 9))
            } else {
                tiles
            }
        }
        .onChange(of: shelf.images.isEmpty) { _, none in if none { choosingFormat = false } }
        .onDisappear { shelf.hovered = nil }
    }

    // MARK: Actions

    private var toolbar: some View {
        HStack(spacing: 2) {
            if let status {
                Text(status)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(shelf.problem == nil ? IslandStyle.muted : IslandStyle.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else if let tab {
                HStack(spacing: 2) {
                    tabButton("Shelf", selected: !tab.wrappedValue) { tab.wrappedValue = false }
                    tabButton("Clipboard", selected: tab.wrappedValue) { tab.wrappedValue = true }
                }
                .padding(.leading, -8)
            }
            Spacer(minLength: 8)
            if shelf.activity == nil, shelf.problem == nil {
                if choosingFormat { formats } else if keep == nil { shelfActions } else { clipboardActions }
            }
        }
        // Lines up the last word, rather than its hover area, with the content below.
        .padding(.trailing, -8)
        // Clicking the bar's empty space lets go of the selection, as clicking off the Shelf does.
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { shelf.select([]) }
        }
    }

    @ViewBuilder private var formats: some View {
        ForEach(ShelfTools.Format.allCases) { format in
            action(format.rawValue, help: "Convert to \(format.rawValue)") {
                choosingFormat = false
                shelf.convert(to: format)
            }
        }
        action("Cancel", quiet: true, help: "Don’t convert") { choosingFormat = false }
    }

    @ViewBuilder private var shelfActions: some View {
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
            action("Paste", help: "Paste from the clipboard (⌘V)") { shelf.paste() }
            if !shelf.items.isEmpty { action("Clear", quiet: true, help: "Clear the Shelf", perform: shelf.clear) }
        } else {
            copyAction
            action("Remove", quiet: true, help: "Take the selected items off the Shelf") { shelf.remove(shelf.selection) }
        }
    }

    @ViewBuilder private var clipboardActions: some View {
        if !shelf.selection.isEmpty {
            copyAction
            action("Keep", help: "Put the selected items on the Shelf") { keep?(shelf.selectedItems) }
            action("Remove", quiet: true, help: "Forget the selected items") { shelf.remove(shelf.selection) }
        } else if !shelf.items.isEmpty {
            action("Clear", quiet: true, help: "Forget everything copied so far", perform: shelf.clear)
        }
    }

    private var copyAction: some View {
        action("Copy", help: "Copy the selected items (⌘C)") { shelf.copy(shelf.selectedItems) }
    }

    /// What's happening or selected. Nil when there's room for the tabs.
    private var status: String? {
        if let message = shelf.activity ?? shelf.problem { return message }
        if choosingFormat { return "Convert \(counted(shelf.images, "image")) to" }
        if !shelf.copied.isEmpty { return shelf.copied.count == 1 ? "Copied" : "Copied \(shelf.copied.count) items" }
        if shelf.selection.isEmpty {
            if tab != nil || shelf.items.isEmpty { return nil }
            return shelf.items.count == 1 ? "1 item" : "\(shelf.items.count) items"
        }
        let count = "\(shelf.selection.count) selected"
        let sizes = shelf.files.compactMap { shelf.details[$0]?.size }
        guard !sizes.isEmpty, sizes.count == shelf.files.count else { return count }
        return count + ", " + ByteCountFormatter.string(fromByteCount: sizes.reduce(0, +), countStyle: .file)
    }

    private func tabButton(_ title: String, selected: Bool, perform: @escaping () -> Void) -> some View {
        action(title, quiet: !selected, help: title, perform: perform)
            .accessibilityAddTraits(selected ? .isSelected : [])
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
                    ForEach(shelf.items, id: \.self) { item in
                        tile(item)
                            // The tracker behind the tiles handles the mouse, apart from the copy button.
                            .allowsHitTesting(false)
                            .overlay(alignment: .topTrailing) { if shelf.hovered == item { copyButton(item) } }
                            .id(item)
                    }
                }
                .frame(minWidth: IslandPresentation.dashboardWidth - IslandPresentation.contentInset * 2,
                       maxHeight: .infinity, alignment: .topLeading)
                .background { ShelfTracker(shelf: shelf, items: shelf.items, keep: keep) }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
            .background(.white.opacity(isReceiving ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 9))
            .onChange(of: shelf.items) { old, new in
                if keep != nil {
                    if let first = new.first, first != old.first { scroller.scrollTo(first, anchor: .leading) }
                } else if new.count > old.count, let last = new.last {
                    scroller.scrollTo(last, anchor: .trailing)
                }
            }
        }
    }

    private func tile(_ item: URL) -> some View {
        let selected = shelf.selection.contains(item)
        return VStack(spacing: 6) {
            preview(item).frame(width: 72, height: 48)
            Text(shelf.name(of: item))
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(shelf.texts[item] == nil ? .middle : .tail)
                .frame(width: ShelfTracker.tileWidth - 10)
        }
        .frame(width: ShelfTracker.tileWidth, height: ShelfTracker.tileHeight)
        .background(.white.opacity(selected ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shelf.name(of: item))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { shelf.toggle(item) }
        .accessibilityAction(named: Text("Open")) { shelf.open([item]) }
        .accessibilityAction(named: Text("Copy")) { shelf.copy([item]) }
        .accessibilityAction(named: Text("Remove")) { shelf.remove([item]) }
    }

    /// Copies without selecting first. On a selected item it copies the whole selection.
    private func copyButton(_ item: URL) -> some View {
        let group = shelf.group(for: item)
        let done = shelf.copied.contains(item)
        return Button { shelf.copy(group) } label: {
            Image(systemName: done ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 22, height: 22)
                .background(.white, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(3)
        .help(group.count == 1 ? "Copy" : "Copy \(group.count) selected items")
        .accessibilityLabel(group.count == 1 ? "Copy \(shelf.name(of: item))" : "Copy \(group.count) selected items")
    }

    @ViewBuilder private func preview(_ item: URL) -> some View {
        if let thumbnail = shelf.details[item]?.thumbnail {
            Image(nsImage: thumbnail).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 3))
        } else if let text = shelf.texts[item] {
            Text(text.prefix(300))
                .font(.system(size: 7))
                .foregroundStyle(IslandStyle.muted)
                .multilineTextAlignment(.leading)
                .padding(5)
                .frame(width: 72, height: 48, alignment: .topLeading)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 3))
                .clipped()
        } else if item.isFileURL {
            Image(nsImage: shelf.icon(for: item)).resizable().scaledToFit()
        } else {
            Image(systemName: "link").font(.system(size: 22)).foregroundStyle(IslandStyle.muted)
        }
    }
}
