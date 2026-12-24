import AppKit
import PolyCore
import SwiftUI

/// Lies over the icon, name and free space of a row in the scene list. A click runs its action and a pull drags the row.
///
/// SwiftUI has to guess whether a press is the click or the drag of a row that has both, and nearly always gives a slow
/// pull to the click. Here the press belongs to one view, and distance alone decides.
struct SceneListHandle: NSViewRepresentable {
    let drag: SceneListDrag
    let title: String
    let symbol: String
    /// Called when the drag starts. Empty for a row that has to stay where it is.
    let items: () -> [SceneListItem]
    /// Gets the keys that were held at the press. Nothing above the handle may take clicks too, or Shift would add and remove at once.
    var click: (NSEvent.ModifierFlags) -> Void = { _ in }

    func makeNSView(context: Context) -> SceneListHandleView { SceneListHandleView() }
    func updateNSView(_ view: SceneListHandleView, context: Context) { view.handle = self }
}

final class SceneListHandleView: NSView, NSDraggingSource {
    /// How far the pointer goes before a press is a drag, in points.
    static let reach = 4.0
    /// The list may recycle the row while it is dragged, and AppKit still reports to it.
    private static var dragged: SceneListHandleView?

    var handle: SceneListHandle?
    private var start: NSPoint?
    private var keys: NSEvent.ModifierFlags = []

    #if DEBUG
    /// Set by checks off screen, where no real drag may begin.
    static var rehearsal: (([SceneListItem]) -> Void)?
    #endif

    /// Only a plain press stops here. Menus, scrolling, hovering and drops go on to the row.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDown, !event.modifierFlags.contains(.control) else { return nil }
        return super.hitTest(point)
    }

    /// A row in a window behind can be clicked or dragged right away, as in Finder. The buttons beside it do not take such a press.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func isAccessibilityElement() -> Bool { false }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        keys = event.modifierFlags
        // A name that is being typed ends as it does with a press anywhere else in the list.
        guard let window, window.firstResponder is NSText else { return }
        var list = superview
        while let view = list, !(view is NSTableView) { list = view.superview }
        window.makeFirstResponder(list)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let handle, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) >= Self.reach else { return }
        let items = handle.items()
        guard !items.isEmpty else { return }
        self.start = nil
        handle.drag.begin(items)
        #if DEBUG
        if let rehearsal = Self.rehearsal { return rehearsal(items) }
        #endif
        Self.dragged = self
        beginDraggingSession(with: [draggingItem(handle, count: items.count, event)], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        if start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) { handle?.click(keys) }
        start = nil
    }

    private func draggingItem(_ handle: SceneListHandle, count: Int, _ event: NSEvent) -> NSDraggingItem {
        let note = NSPasteboardItem()
        note.setData(Data([1]), forType: NSPasteboard.PasteboardType(SceneListDrag.type.identifier))
        let item = NSDraggingItem(pasteboardWriter: note)
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let label = ImageRenderer(content: SceneListDragLabel(title: count > 1 ? "\(count) rows" : handle.title, symbol: count > 1 ? "square.stack" : handle.symbol)
            .environment(\.colorScheme, isDark ? .dark : .light))
        label.scale = window?.backingScaleFactor ?? 2
        let picture = label.nsImage, size = picture?.size ?? NSSize(width: 80, height: 24), place = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: place.x - 14, y: place.y - size.height / 2, width: size.width, height: size.height), contents: picture)
        return item
    }

    /// Rows stay in their window, and no key changes what a drop does.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation.isEmpty { handle?.drag.cancel() }
        Self.dragged = nil
    }
}

/// What hangs on the pointer.
private struct SceneListDragLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(.primary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.18)) }
            .frame(maxWidth: 260).fixedSize()
    }
}

extension View {
    /// Puts controls after a row's content, outside of what is laid over it.
    func followed(spacing: CGFloat, @ViewBuilder by controls: () -> some View) -> some View {
        HStack(spacing: spacing) { self; controls() }
    }
}
