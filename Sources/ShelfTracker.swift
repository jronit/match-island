import AppKit
import SwiftUI

/// Handles the mouse beneath the Shelf's tiles. SwiftUI can't drag several files at once
/// or tell Command- and Shift-clicks apart.
struct ShelfTracker: NSViewRepresentable {
    let shelf: IslandShelf
    /// Passed in so tooltips are replaced when the items change.
    let items: [URL]

    static let tileWidth: CGFloat = 88
    static let tileHeight: CGFloat = 78
    /// Leaves the edge of a fifth tile showing, so it is clear there are more.
    static let spacing: CGFloat = 4

    func makeNSView(context: Context) -> TrackingView { TrackingView(shelf: shelf) }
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
        private var gesture = Gesture.none
        private var start = CGPoint.zero
        private var pressed: URL?
        private var wasSelected = false
        private var selectionBefore: Set<URL> = []
        private var describedItems: [URL] = []

        init(shelf: IslandShelf) {
            self.shelf = shelf
            super.init(frame: .zero)
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func extends(_ event: NSEvent) -> Bool { !event.modifierFlags.isDisjoint(with: [.command, .shift]) }

        override func mouseDown(with event: NSEvent) {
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
            shelf.select(selectionBefore.union(shelf.items[range]))
        }

        override func mouseUp(with event: NSEvent) {
            defer { gesture = .none }
            guard gesture == .pressed, let pressed else { return }
            if event.modifierFlags.contains(.shift) {
                shelf.extendSelection(to: pressed)
            } else if event.modifierFlags.contains(.command) {
                shelf.toggle(pressed)
            } else if wasSelected {
                shelf.select(shelf.selection.count == 1 ? [] : [pressed])
            }
        }

        private func dragOut(_ event: NSEvent) {
            guard let pressed else { return }
            if !shelf.selection.contains(pressed) { shelf.select(selectionBefore.union([pressed])) }
            let dragged = shelf.items.enumerated().filter { shelf.selection.contains($0.element) }.map { index, url in
                let item = NSDraggingItem(pasteboardWriter: url as NSURL)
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
            return (item.isFileURL ? item.path : item.absoluteString) + "\nDrag down to take it out, or sideways to select more"
        }
    }
}
