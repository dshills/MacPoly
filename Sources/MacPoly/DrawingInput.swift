import AppKit
import SwiftUI
import PolyCore

/// AppKit delivers tablet pressure alongside mouse events. Render the evolving
/// drag locally, then emit one edit when the pointer lifts.
struct DrawingInput: NSViewRepresentable {
    let size: CGSize
    let preview: NSImage?
    let color: NSColor
    let width: Double
    let pressure: Double
    let submit: ([DrawingPoint]) -> Void

    func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }

    func updateNSView(_ view: Surface, context: Context) {
        view.config = self
        view.needsDisplay = true
    }

    final class Surface: NSView {
        var config: DrawingInput?
        private var drag = [DrawingPoint]()
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            drag.removeAll(keepingCapacity: true)
            append(event)
        }

        override func mouseDragged(with event: NSEvent) { append(event) }
        override func mouseUp(with event: NSEvent) {
            defer { drag.removeAll(keepingCapacity: true); needsDisplay = true }
            if !drag.isEmpty { config?.submit(drag) }
        }

        override func cancelOperation(_ sender: Any?) {
            drag.removeAll(keepingCapacity: true)
            needsDisplay = true
        }

        private func append(_ event: NSEvent) {
            guard let config, bounds.width > 0, bounds.height > 0 else { return }
            let p = convert(event.locationInWindow, from: nil)
            let force = event.subtype == .tabletPoint ? Double(event.pressure) : config.pressure
            let x = min(config.size.width, max(0, p.x / bounds.width * config.size.width))
            let y = min(config.size.height, max(0, p.y / bounds.height * config.size.height))
            if let last = drag.last, hypot(last.position.x-x,last.position.y-y) < 0.25 { return }
            drag.append(.init([x,y,0], pressure: min(1,max(0,force))))
            needsDisplay = true
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let config else { return }
            NSColor(white: 0.96, alpha: 1).setFill()
            bounds.fill()
            config.preview?.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1,
                                 respectFlipped: true, hints: nil)
            guard !drag.isEmpty else { return }
            config.color.setStroke()
            let scale = bounds.width / config.size.width
            func screen(_ p: DrawingPoint) -> CGPoint { CGPoint(x:p.position.x*scale,y:p.position.y*scale) }
            for i in drag.indices {
                let path = NSBezierPath()
                path.lineCapStyle = .round
                path.lineWidth = max(0.5,config.width * drag[i].pressure * scale)
                path.move(to: screen(drag[max(0,i-1)]))
                path.line(to: screen(drag[i]))
                path.stroke()
            }
        }
    }
}
