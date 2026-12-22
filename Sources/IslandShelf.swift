import AppKit
import SwiftUI

@MainActor
final class IslandShelf: ObservableObject {
    @Published private(set) var items: [URL] = []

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
        if !new.isEmpty { items.append(contentsOf: new) }
    }

    func remove(_ url: URL) { items.removeAll { $0 == url } }
    func clear() { items = [] }
}

struct ShelfPane: View {
    @ObservedObject var shelf: IslandShelf
    let isReceiving: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Label("Shelf", systemImage: "tray")
                    .font(.system(size: 13, weight: .semibold))
                if !shelf.items.isEmpty {
                    Text(shelf.items.count, format: .number)
                        .font(IslandStyle.measure)
                        .foregroundStyle(IslandStyle.muted)
                }
                Spacer()
                if !shelf.items.isEmpty {
                    Button("Clear", action: shelf.clear)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(IslandStyle.muted)
                        .help("Clear the shelf")
                }
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 23)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IslandIconButtonStyle())
                .accessibilityLabel("Close Shelf")
                .help("Close Shelf")
            }
            if shelf.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.to.line")
                        .foregroundStyle(IslandStyle.signal)
                        .accessibilityHidden(true)
                    Text("Drop files or links here")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(IslandStyle.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(shelf.items, id: \.self) { item in
                            shelfItem(item)
                        }
                    }
                }
                .scrollIndicators(.automatic)
                .frame(height: 63)
                Text("Drag an item into another app")
                    .font(.system(size: 10))
                    .foregroundStyle(IslandStyle.muted)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(height: IslandPresentation.shelfHeight)
        .background(.white.opacity(isReceiving ? 0.13 : 0.06), in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            if isReceiving {
                RoundedRectangle(cornerRadius: 13).strokeBorder(IslandStyle.signal.opacity(0.8))
                    .allowsHitTesting(false)
            }
        }
    }

    private func shelfItem(_ item: URL) -> some View {
        let title = item.isFileURL ? item.lastPathComponent : (item.host ?? item.absoluteString)
        return VStack(alignment: .leading, spacing: 5) {
            Image(systemName: item.isFileURL ? "doc.fill" : "link")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(IslandStyle.signal)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 9)
        .frame(width: 118, height: 53, alignment: .leading)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(object: item as NSURL) }
        .help(item.isFileURL ? item.path : item.absoluteString)
        .overlay(alignment: .topTrailing) {
            Button { shelf.remove(item) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(IslandStyle.muted)
                    .frame(width: 21, height: 21)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandIconButtonStyle())
            .accessibilityLabel("Remove \(title) from Shelf")
        }
    }
}
