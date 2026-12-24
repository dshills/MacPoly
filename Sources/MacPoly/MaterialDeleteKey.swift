import AppKit
import SwiftUI

/// What the Delete key takes away before anything else: the ramp stop or curve point that has the keyboard.
@MainActor final class MaterialDeleteTarget {
    private var owner: UUID?
    private var remove: (() -> Void)?
    fileprivate weak var window: NSWindow?
    /// Keys held when the mouse last went down. A tap is handled later, when a quick hand has let go of Shift.
    fileprivate(set) var clickKeys: NSEvent.ModifierFlags = []

    /// A number field, stop or point keeps the keyboard after a click on something that takes no keys.
    /// Choosing a card calls this, so that Delete is about the card. What was typed is kept.
    func takeKeyboard() {
        if let window, window.firstResponder !== window { window.makeFirstResponder(nil) }
    }

    func set(_ id: UUID, _ remove: (() -> Void)?) {
        if let remove { (owner, self.remove) = (id, remove) } else if owner == id { (owner, self.remove) = (nil, nil) }
    }

    func perform() -> Bool {
        remove?()
        return remove != nil
    }
}

extension EnvironmentValues {
    @Entry var materialDeleteTarget: MaterialDeleteTarget?
}

/// Hears Delete before the Edit menu, whose Delete is about objects. It listens only after a click inside
/// this area, so that Delete goes back to the scene once the artist works there.
struct MaterialDeleteKey: NSViewRepresentable {
    let target: MaterialDeleteTarget
    /// Removes the chosen card. False when there is none.
    let removeCard: @MainActor () -> Bool

    final class Catcher: NSView {
        var target: MaterialDeleteTarget?
        var removeCard: (@MainActor () -> Bool)?
        private var monitor: Any?
        private var isInUse = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            target?.window = window
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }

        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil else { return false }
            guard event.type == .keyDown else {
                // Not visibleRect alone. A view that does not clip counts everything around it as visible.
                target?.clickKeys = event.modifierFlags
                isInUse = bounds.intersection(visibleRect).contains(convert(event.locationInWindow, from: nil))
                return false
            }
            // 51 is Delete, 117 is Forward Delete. In a text field both belong to the text.
            guard isInUse, event.keyCode == 51 || event.keyCode == 117, !(window.firstResponder is NSText),
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
            if event.isARepeat { return true }
            return target?.perform() == true || removeCard?() == true
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) {
        (view.target, view.removeCard) = (target, removeCard)
        target.window = view.window
    }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }
}
