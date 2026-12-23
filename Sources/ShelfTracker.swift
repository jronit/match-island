import AppKit
import SwiftUI

/// Handles the mouse beneath the Shelf's tiles. SwiftUI can't drag several files at once
/// or tell Command- and Shift-clicks apart.
struct ShelfTracker: NSViewRepresentable {
    let shelf: IslandShelf
    /// Passed in so tooltips are replaced when the items change.
    let items: [URL]
    /// Offers to put recent copies on the Shelf.
    let keep: (([URL]) -> Void)?

    static let tileWidth: CGFloat = 88
    static let tileHeight: CGFloat = 78
    /// Leaves the edge of a fifth tile showing, so it is clear there are more.
    static let spacing: CGFloat = 4

    func makeNSView(context: Context) -> TrackingView { TrackingView(shelf: shelf, keep: keep) }
    func updateNSView(_ view: TrackingView, context: Context) { view.updateToolTips(items) }

    /// The tile at a horizontal position, or nil in a gap or past the end.
    static func index(at x: CGFloat, count: Int) -> Int? {
        let step = tileWidth + spacing
        guard x >= 0, x.truncatingRemainder(dividingBy: step) < tileWidth else { return nil }
        let index = Int(x / step)
        return index < count ? index : nil
    }

    /// Every tile touched by a drag between two positions.
    static func indices(from start: CGFloat, to end: CGFloat, count: Int) -> Range<Int> {
        let step = tileWidth + spacing
        let low = max(0, min(start, end)), high = max(0, max(start, end))
        let first = Int(low / step) + (low.truncatingRemainder(dividingBy: step) >= tileWidth ? 1 : 0)
        let last = min(count, Int(high / step) + 1)
        return first < last ? first..<last : 0..<0
    }

    final class TrackingView: NSView, NSDraggingSource, NSViewToolTipOwner {
        private enum Gesture { case none, pressed, selecting, draggingOut }

        private let shelf: IslandShelf
        private let keep: (([URL]) -> Void)?
        private var gesture = Gesture.none
        private var start = CGPoint.zero
        private var pressed: URL?
        private var wasSelected = false
        private var selectionBefore: Set<URL> = []
        private var describedItems: [URL] = []

        init(shelf: IslandShelf, keep: (([URL]) -> Void)?) {
            self.shelf = shelf
            self.keep = keep
            super.init(frame: .zero)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                           owner: self))
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseEntered(with event: NSEvent) { updateHover(event) }
        override func mouseMoved(with event: NSEvent) { updateHover(event) }
        override func mouseExited(with event: NSEvent) { shelf.hovered = nil }

        private func updateHover(_ event: NSEvent) {
            let x = convert(event.locationInWindow, from: nil).x
            let item = ShelfTracker.index(at: x, count: shelf.items.count).map { shelf.items[$0] }
            if shelf.hovered != item { shelf.hovered = item }
        }

        private func extends(_ event: NSEvent) -> Bool { !event.modifierFlags.isDisjoint(with: [.command, .shift]) }

        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { return showMenu(event) }
            gesture = .pressed
            start = convert(event.locationInWindow, from: nil)
            pressed = ShelfTracker.index(at: start.x, count: shelf.items.count).map { shelf.items[$0] }
            wasSelected = pressed.map(shelf.selection.contains) ?? false
            selectionBefore = extends(event) ? shelf.selection : []
            if !extends(event), !wasSelected { shelf.select(pressed.map { [$0] } ?? []) }
        }

        override func mouseDragged(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            if gesture == .pressed {
                let across = abs(point.x - start.x), down = abs(point.y - start.y)
                guard hypot(across, down) > 4 else { return }
                // The Shelf is at the top of the screen, so files leave downward and selecting goes sideways.
                let selects = pressed == nil || (!wasSelected && across > down * 1.5)
                gesture = selects ? .selecting : .draggingOut
                if !selects { return dragOut(event) }
            }
            guard gesture == .selecting else { return }
            autoscroll(with: event)
            let x = convert(event.locationInWindow, from: nil).x
            let range = ShelfTracker.indices(from: start.x, to: x, count: shelf.items.count)
            // A later Shift-click works from the end where the drag began.
            let anchor = x < start.x ? range.last : range.first
            shelf.select(selectionBefore.union(shelf.items[range]), from: anchor.map { shelf.items[$0] }, keeping: selectionBefore)
        }

        override func mouseUp(with event: NSEvent) {
            defer { gesture = .none }
            guard gesture == .pressed, let pressed else { return }
            if event.modifierFlags.contains(.shift) {
                shelf.extendSelection(to: pressed)
            } else if event.modifierFlags.contains(.command) {
                shelf.toggle(pressed)
            } else if event.clickCount == 2 {
                shelf.select([pressed])
                shelf.open([pressed])
            } else if wasSelected {
                shelf.select(shelf.selection.count == 1 ? [] : [pressed])
            }
        }

        override func rightMouseDown(with event: NSEvent) { showMenu(event) }

        private func showMenu(_ event: NSEvent) {
            gesture = .none
            let x = convert(event.locationInWindow, from: nil).x
            let clicked = ShelfTracker.index(at: x, count: shelf.items.count).map { shelf.items[$0] }
            if let clicked {
                if !shelf.selection.contains(clicked) { shelf.select([clicked]) }
            } else {
                shelf.select([])
            }
            shelf.menuOpen = true
            let menu = makeMenu()
            if menu.numberOfItems > 0 { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            shelf.menuOpen = false
        }

        /// Acts on the selection, or offers Paste in an empty spot.
        func makeMenu() -> NSMenu {
            let menu = NSMenu()
            func add(_ title: String, _ action: Selector) {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            if shelf.selection.isEmpty {
                if keep == nil { add("Paste", #selector(pasteItems)) }
            } else {
                add("Open", #selector(openItems))
                if shelf.selectedItems.contains(where: \.isFileURL) { add("Show in Finder", #selector(showItems)) }
                add("Copy", #selector(copyItems))
                if keep != nil { add("Keep on Shelf", #selector(keepItems)) }
                menu.addItem(.separator())
                add(keep == nil ? "Remove from Shelf" : "Remove", #selector(removeItems))
            }
            return menu
        }

        @objc private func keepItems() { keep?(shelf.selectedItems) }
        @objc private func pasteItems() { shelf.paste() }
        @objc private func openItems() { shelf.open(shelf.selectedItems) }
        @objc private func showItems() { shelf.showInFinder(shelf.selectedItems.filter(\.isFileURL)) }
        @objc private func copyItems() { shelf.copy(shelf.selectedItems) }
        @objc private func removeItems() { shelf.remove(shelf.selection) }

        private func dragOut(_ event: NSEvent) {
            guard let pressed else { return }
            if !shelf.selection.contains(pressed) { shelf.select(selectionBefore.union([pressed])) }
            let dragged = shelf.items.enumerated().filter { shelf.selection.contains($0.element) }.map { index, url in
                let item = NSDraggingItem(pasteboardWriter: shelf.writer(for: url))
                let x = CGFloat(index) * (ShelfTracker.tileWidth + ShelfTracker.spacing) + 20
                item.setDraggingFrame(CGRect(x: x, y: 6, width: 48, height: 48), contents: shelf.dragImage(for: url))
                return item
            }
            let session = beginDraggingSession(with: dragged, event: event, source: self)
            session.draggingFormation = dragged.count > 1 ? .pile : .none
            session.animatesToStartingPositionsOnCancelOrFail = true
        }

        /// Copying only, so dropping in Finder never moves the original.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy, .link] : []
        }

        func updateToolTips(_ items: [URL]) {
            guard items != describedItems else { return }
            describedItems = items
            removeAllToolTips()
            for index in items.indices {
                addToolTip(CGRect(x: CGFloat(index) * (ShelfTracker.tileWidth + ShelfTracker.spacing), y: 0,
                                  width: ShelfTracker.tileWidth, height: ShelfTracker.tileHeight), owner: self, userData: nil)
            }
        }

        func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
                  userData data: UnsafeMutableRawPointer?) -> String {
            guard let index = ShelfTracker.index(at: point.x, count: shelf.items.count) else { return "" }
            let item = shelf.items[index]
            let description = shelf.texts[item].map { String($0.prefix(300)) } ?? (item.isFileURL ? item.path : item.absoluteString)
            return description + "\nDouble-click to open. Drag down to take it out, or sideways to select more."
        }
    }
}
