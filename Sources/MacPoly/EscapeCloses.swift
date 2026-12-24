import AppKit
import SwiftUI

extension View {
    /// For the content of a popover. Its button leaves the keyboard with the view behind it, and there Escape would clear the
    /// selection. While the popover is open, the first Escape closes it, wherever the keyboard is.
    func escapeCloses(_ close: @escaping @MainActor () -> Void) -> some View { background(EscapeCloser(close: close)) }

    func escapeCloses(_ isShown: Binding<Bool>) -> some View { escapeCloses { isShown.wrappedValue = false } }
}

private struct EscapeCloser: NSViewRepresentable {
    let close: @MainActor () -> Void

    final class Listener: NSView {
        var close: (@MainActor () -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }

        private func take(_ event: NSEvent) -> Bool {
            guard event.keyCode == 53, let window, let target = event.window, target === window || target === window.parent, target.attachedSheet == nil,
                  // Here Escape belongs to an input method, which is still composing a letter.
                  (target.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
            // The popover fades out for a moment. The next Escape is for the view behind it.
            stop()
            close?()
            return true
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) { view.close = close }
    static func dismantleNSView(_ view: Listener, coordinator: ()) { view.stop() }
}
