import AppKit
import SwiftUI
import simd
import PolyCore
import PolyMetal

/// Pointer, keys and drawing of the UV canvas. Everything that changes the map goes through `UVTool`.
final class UVCanvasNSView: NSView {
    private let editor: DocumentEditorState
    private var tool: UVTool { editor.uv }
    var colors = StudioColors(0, 0, 0, 0) { didSet { needsDisplay = true } }

    /// View position of UV 0, 0 and the length of one unit. Nil until the first layout fits the tile.
    private var origin = CGPoint.zero
    private(set) var unit: CGFloat = 0
    private var shownTile = 0

    private enum Press {
        case none, pan
        /// Down on the map. It becomes a drag once the pointer moves.
        case pending(at: CGPoint, onSelection: Bool)
        case region([CGPoint])
        case drag, brush
    }
    private var press = Press.none
    private var hover: CGPoint?
    private var picture: (image: CGImage, source: UVCanvasPainter)?
    private var painting: Task<Void, Never>?

    init(editor: DocumentEditorState) {
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("UV Map")
        setAccessibilityHelp("Click to select. Drag to move, or to select a box from an empty place.")
        setAccessibilityIdentifier("macpoly.uv.map")
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    // MARK: - Where things are

    private func uv(_ p: CGPoint) -> SIMD2<Float> { SIMD2(Float((p.x - origin.x) / unit), Float((p.y - origin.y) / unit)) }
    func place(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: origin.x + CGFloat(p.x) * unit, y: origin.y + CGFloat(p.y) * unit) }
    private func position(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    private func show(_ low: SIMD2<Float>, _ high: SIMD2<Float>) {
        let room = CGSize(width: max(40, bounds.width - 100), height: max(40, bounds.height - 72))
        let size = simd_max(high - low, SIMD2(repeating: 1e-4))
        unit = min(1e6, max(4, min(room.width / CGFloat(size.x), room.height / CGFloat(size.y))))
        let middle = (low + high) * 0.5
        // The tool rail covers the left edge.
        origin = CGPoint(x: bounds.midX + 18 - CGFloat(middle.x) * unit, y: bounds.midY - CGFloat(middle.y) * unit)
        needsDisplay = true
    }

    func showTile() {
        shownTile = tool.tile
        let low = SIMD2(Float((tool.tile - 1001) % 10), Float((tool.tile - 1001) / 10))
        show(low, low + 1)
    }

    func showSelection() {
        guard let box = tool.bounds else { return showTile() }
        show(box.min, box.max)
    }

    override func setFrameSize(_ size: NSSize) {
        let old = bounds.size
        super.setFrameSize(size)
        guard size.width > 60, size.height > 60 else { return }
        if unit == 0 || old.width < 60 { showTile() } else {
            origin.x += (size.width - old.width) / 2
            origin.y += (size.height - old.height) / 2
        }
        needsDisplay = true
    }

    private func zoom(by factor: CGFloat, around p: CGPoint) {
        let next = min(1e6, max(8, unit * factor)), scale = next / unit
        origin = CGPoint(x: p.x - (p.x - origin.x) * scale, y: p.y - (p.y - origin.y) * scale)
        unit = next
        needsDisplay = true
    }

    func refresh() {
        tool.sync(editor)
        if unit > 0, shownTile != tool.tile { showTile() }
        setAccessibilityValue(tool.hasSelection ? "\(tool.markedCount) points selected" : "Nothing selected")
        needsDisplay = true
    }

    // MARK: - Drawing

    private func painter() -> UVCanvasPainter? {
        guard let layout = tool.layout, tool.points.count == layout.points.count else { return nil }
        let line = colors.isLight && !editor.uvOptions.showCheckerboard ? NSColor.black : NSColor.white
        var painter = UVCanvasPainter(layout: layout, points: tool.points, marks: tool.marks, colors: .init(
            back: NSColor(colors.sidebar).cgColor, tile: NSColor(colors.field).cgColor,
            line: line.usingColorSpace(.sRGB)!.cgColor, accent: NSColor(colors.accent).cgColor))
        painter.stretch = tool.stretch
        painter.showsMatching = tool.showsMatching
        painter.showsChecker = editor.uvOptions.showCheckerboard
        painter.mode = tool.pickMode
        painter.tile = tool.tile
        painter.origin = origin
        painter.unit = unit
        painter.size = bounds.size
        painter.faces.faces = tool.faceMarks
        painter.edges = tool.edges
        painter.lineMarks = tool.lineMarks
        // The report belongs to the committed map, so it would be wrong during a drag.
        if !tool.isEditing, let report = editor.uvAnalysis {
            func marks(_ ids: [UInt64], _ shown: Bool) -> [Bool] {
                guard shown, !ids.isEmpty else { return [] }
                let set = Set(ids)
                return layout.mesh.faces.map { set.contains($0.id) }
            }
            painter.faces.overlapping = marks(report.overlappingFaces, editor.uvOptions.showOverlaps)
            painter.faces.mirrored = marks(report.flippedFaces, editor.uvOptions.showFlipped)
        }
        return painter
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        guard unit > 0, let painter = painter() else {
            context.setFillColor(NSColor(colors.sidebar).cgColor)
            context.fill(bounds)
            let text = NSAttributedString(string: "Select an object to see its map.", attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
            text.draw(at: CGPoint(x: bounds.midX - text.size().width / 2, y: bounds.midY - 8))
            return
        }
        if painter.isSmall {
            picture = nil
            painter.paint(context)
        } else {
            context.setFillColor(painter.colors.back)
            context.fill(bounds)
            if let picture {
                // Follow panning and zooming at once with the last picture.
                let scale = unit / picture.source.unit
                let rect = CGRect(x: origin.x - picture.source.origin.x * scale, y: origin.y - picture.source.origin.y * scale,
                                  width: bounds.width * scale, height: bounds.height * scale)
                context.saveGState()
                context.translateBy(x: 0, y: rect.midY * 2)
                context.scaleBy(x: 1, y: -1)
                context.draw(picture.image, in: rect)
                context.restoreGState()
            }
            if picture.map({ !painter.draws(sameAs: $0.source) }) ?? true { paintLater(painter) }
        }
        drawOverlay(context)
    }

    private func paintLater(_ painter: UVCanvasPainter) {
        guard painting == nil else { return }
        let scale = window?.backingScaleFactor ?? 2
        painting = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let context = CGContext(data: nil, width: max(1, Int(painter.size.width * scale)), height: max(1, Int(painter.size.height * scale)),
                                              bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
                context.translateBy(x: 0, y: painter.size.height * scale)
                context.scaleBy(x: scale, y: -scale)
                painter.paint(context)
                return context.makeImage()
            }.value
            guard let self else { return }
            painting = nil
            // Drawing again starts the next picture when the map changed meanwhile.
            if let image { picture = (image, painter); needsDisplay = true }
        }
    }

    private func drawOverlay(_ context: CGContext) {
        let corner = place(SIMD2(Float((tool.tile - 1001) % 10), Float((tool.tile - 1001) / 10)))
        func label(_ text: String, _ color: NSColor, at p: CGPoint) {
            NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold), .foregroundColor: color]).draw(at: p)
        }
        let u = (tool.tile - 1001) % 10, v = (tool.tile - 1001) / 10
        label("\(u), \(v)", .secondaryLabelColor, at: CGPoint(x: corner.x - 2, y: corner.y - 16))
        label("U → \(u + 1)", .systemRed, at: CGPoint(x: corner.x + unit - 38, y: corner.y - 16))
        label("V ↓ \(v + 1)", .systemGreen, at: CGPoint(x: corner.x + 4, y: corner.y + unit + 3))

        let accent = NSColor(colors.accent)
        if let box = tool.packBox {
            let a = place(box.min), b = place(box.max)
            outline(NSBezierPath(rect: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)), .systemTeal, dashed: true)
        }
        if case .region(let path) = press, path.count > 1 {
            let shape = NSBezierPath()
            if tool.usesLasso && !tool.isDrawingBox {
                shape.move(to: path[0])
                for p in path.dropFirst() { shape.line(to: p) }
                shape.close()
            } else { shape.appendRect(rect(path[0], path[path.count - 1])) }
            (tool.isDrawingBox ? NSColor.systemTeal : accent).withAlphaComponent(0.14).setFill()
            shape.fill()
            outline(shape, tool.isDrawingBox ? .systemTeal : accent, dashed: false)
        }
        if tool.usesBrush, let hover {
            outline(NSBezierPath(ovalIn: CGRect(x: hover.x - tool.brushSize, y: hover.y - tool.brushSize, width: tool.brushSize * 2, height: tool.brushSize * 2)), .white, dashed: false)
        } else if !tool.isModal { drawHandles(context) }
        if let drag = tool.drag, let change = text(of: drag) {
            let text = NSAttributedString(string: change, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium), .foregroundColor: NSColor.white])
            let size = text.size(), at = CGPoint(x: bounds.midX - size.width / 2, y: 12)
            NSColor.black.withAlphaComponent(0.72).setFill()
            NSBezierPath(roundedRect: CGRect(origin: at, size: size).insetBy(dx: -9, dy: -4), xRadius: 7, yRadius: 7).fill()
            text.draw(at: at)
        }
    }

    private func outline(_ path: NSBezierPath, _ color: NSColor, dashed: Bool) {
        NSColor.black.withAlphaComponent(0.5).setStroke()
        path.lineWidth = 3
        path.stroke()
        if dashed { path.setLineDash([6, 4], count: 2, phase: 0) }
        color.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }

    private func text(of drag: UVDrag) -> String? {
        guard let box = tool.bounds else { return nil }
        let axis = drag.axis.map { " along \($0.rawValue.uppercased())" } ?? ""
        if !drag.typed.isEmpty { return "\(["Move", "Turn", "Scale"][[.move, .turn, .scale].firstIndex(of: drag.kind)!])\(axis) \(drag.typed)\(drag.kind == .turn ? "°" : "")" }
        switch drag.kind {
        case .move:
            let d = (box.min + box.max) * 0.5 - drag.pivot
            return String(format: "Move%@  U %+.4f  V %+.4f", axis, d.x, d.y)
        case .turn: return "Turn"
        case .scale: return "Scale\(axis)"
        }
    }

    // MARK: - Handles

    private var handleCenter: CGPoint? {
        guard editor.activeGizmoTool != .select, !tool.isWorking, let box = tool.bounds else { return nil }
        if let drag = tool.drag, drag.kind != .move { return place(drag.pivot) }
        return place((box.min + box.max) * 0.5)
    }

    private func handle(at p: CGPoint) -> (kind: UVDrag.Kind, axis: UVAxis?)? {
        guard let c = handleCenter else { return nil }
        let x = p.x - c.x, y = p.y - c.y
        if editor.activeGizmoTool == .rotate { return abs(hypot(x, y) - 52) < 8 ? (.turn, nil) : nil }
        let kind: UVDrag.Kind = editor.activeGizmoTool == .scale ? .scale : .move
        if abs(x) < 10, abs(y) < 10 { return kind == .move ? (kind, nil) : nil }
        if abs(y) < 8, x > 0, x < 68 { return (kind, .u) }
        if abs(x) < 8, y > 0, y < 68 { return (kind, .v) }
        return kind == .scale && abs(x - 44) < 9 && abs(y - 44) < 9 ? (kind, nil) : nil
    }

    private func drawHandles(_ context: CGContext) {
        guard let c = handleCenter else { return }
        if editor.activeGizmoTool == .rotate {
            outline(NSBezierPath(ovalIn: CGRect(x: c.x - 52, y: c.y - 52, width: 104, height: 104)), .systemYellow, dashed: false)
            return
        }
        let scales = editor.activeGizmoTool == .scale
        for (color, d) in [(NSColor.systemRed, CGPoint(x: 1, y: 0)), (.systemGreen, CGPoint(x: 0, y: 1))] {
            let line = NSBezierPath()
            line.move(to: CGPoint(x: c.x + d.x * 10, y: c.y + d.y * 10))
            line.line(to: CGPoint(x: c.x + d.x * 54, y: c.y + d.y * 54))
            outline(line, color, dashed: false)
            let tip = CGPoint(x: c.x + d.x * 62, y: c.y + d.y * 62), head = NSBezierPath()
            if scales { head.appendRect(CGRect(x: tip.x - 9, y: tip.y - 5, width: 10, height: 10).offsetBy(dx: d.y * 4, dy: 0)) } else {
                head.move(to: tip)
                head.line(to: CGPoint(x: tip.x - d.x * 11 - d.y * 5, y: tip.y - d.y * 11 - d.x * 5))
                head.line(to: CGPoint(x: tip.x - d.x * 11 + d.y * 5, y: tip.y - d.y * 11 + d.x * 5))
                head.close()
            }
            color.setFill()
            head.fill()
        }
        let square = scales ? CGRect(x: c.x + 38, y: c.y + 38, width: 12, height: 12) : CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12)
        NSColor.white.withAlphaComponent(0.9).setFill()
        let path = NSBezierPath(roundedRect: square, xRadius: 2.5, yRadius: 2.5)
        path.fill()
        NSColor.black.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    // MARK: - Pointer

    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }

    private func pick(at p: CGPoint) -> MeshComponentSelection? {
        guard let mesh = tool.layout?.mesh else { return nil }
        do { return try mesh.uvPick(at: uv(p), mode: tool.pickMode, radius: Float(7 / unit)) }
        catch { editor.reportTransientError(error.localizedDescription); return nil }
    }

    private func select(_ picked: MeshComponentSelection, adding: Bool) {
        guard let mesh = tool.layout?.mesh else { return }
        editor.updateSelection { $0.selectUV(picked, on: mesh, additive: adding) }
        refresh()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = position(event)
        hover = p
        guard unit > 0 else { return }
        tool.sync(editor)
        if tool.isModal { tool.finish(editor); refresh(); return }
        if event.modifierFlags.contains(.option) { press = .pan; return }
        if tool.isWorking || tool.isEditing { return }
        if tool.isDrawingBox { press = .region([p]); return }
        if tool.usesBrush {
            tool.beginBrush(at: uv(p), pointsPerUnit: unit, editor: editor)
            press = tool.isBrushing ? .brush : .none
            needsDisplay = true
            return
        }
        if let handle = handle(at: p) {
            if tool.begin(handle.kind, at: uv(p), axis: handle.axis, editor: editor) { press = .drag }
            return
        }
        let extends = !event.modifierFlags.isDisjoint(with: [.shift, .command])
        guard let picked = pick(at: p) else { press = .region([p]); return }
        let chosen = chosenCorners
        let inside = !picked.corners.isEmpty && picked.corners.isSubset(of: chosen)
        if editor.activeGizmoTool != .select, !extends, !inside { select(picked, adding: false) }
        press = .pending(at: p, onSelection: inside)
    }

    private var chosenCorners: Set<UInt64> {
        guard let mesh = tool.layout?.mesh else { return [] }
        return UVSelection(editor.selection, on: mesh).corners
    }

    override func mouseDragged(with event: NSEvent) {
        let p = position(event)
        hover = p
        switch press {
        case .none: break
        case .pan: origin.x += event.deltaX; origin.y += event.deltaY
        case .pending(let start, _):
            guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
            let kind: UVDrag.Kind? = !event.modifierFlags.isDisjoint(with: [.shift, .command]) ? nil : [.translate: .move, .rotate: .turn, .scale: .scale][editor.activeGizmoTool]
            if let kind {
                press = tool.begin(kind, at: uv(start), editor: editor) ? .drag : .none
                tool.update(to: uv(p), pointsPerUnit: unit, editor: editor)
            } else { press = .region([start, p]) }
        case .region(var path):
            if tool.usesLasso && !tool.isDrawingBox { path.append(p) } else { path = [path[0], p] }
            press = .region(path)
        case .drag: tool.update(to: uv(p), pointsPerUnit: unit, editor: editor)
        case .brush: tool.brush(to: uv(p), pointsPerUnit: unit, editor: editor)
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let ended = press
        press = .none
        let shift = event.modifierFlags.contains(.shift), command = event.modifierFlags.contains(.command)
        switch ended {
        case .none, .pan: break
        case .pending(let p, let inside):
            // With the other tools, something new was already selected when the button went down.
            guard shift || command || inside || editor.activeGizmoTool == .select, let picked = pick(at: p) else { break }
            if command, let mesh = tool.layout?.mesh { editor.updateSelection { $0.selectUVRegion(picked, on: mesh, adding: false, removing: true) } }
            else { select(picked, adding: shift) }
        case .region(let path):
            guard let mesh = tool.layout?.mesh, let layout = tool.layout else { break }
            if tool.isDrawingBox {
                tool.isDrawingBox = false
                let box = rect(path[0], path[path.count - 1])
                if box.width > 4, box.height > 4 { tool.packBox = (uv(box.origin), uv(CGPoint(x: box.maxX, y: box.maxY))) }
                break
            }
            var picked = MeshComponentSelection()
            if path.count > 1 {
                let box = rect(path[0], path[path.count - 1])
                let outline = tool.usesLasso ? path : [box.origin, CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)]
                picked = layout.selection(inside: outline.map(uv), mode: tool.pickMode)
            }
            editor.updateSelection { $0.selectUVRegion(picked, on: mesh, adding: shift, removing: command) }
        case .drag, .brush: tool.finish(editor)
        }
        refresh()
    }

    override func mouseMoved(with event: NSEvent) {
        hover = position(event)
        if tool.isModal, let hover { tool.update(to: uv(hover), pointsPerUnit: unit, editor: editor) }
        if tool.isModal || tool.usesBrush { needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hover = nil; if tool.usesBrush { needsDisplay = true } }

    // The middle button only pans, so it never touches what the left button is doing.
    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseDragged(with event: NSEvent) { origin.x += event.deltaX; origin.y += event.deltaY; needsDisplay = true }
    override func otherMouseUp(with event: NSEvent) {}

    override func scrollWheel(with event: NSEvent) {
        guard unit > 0 else { return }
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            origin.x += event.scrollingDeltaX
            origin.y += event.scrollingDeltaY
            needsDisplay = true
        } else { zoom(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08)), around: position(event)) }
    }
    override func magnify(with event: NSEvent) { if unit > 0 { zoom(by: 1 + event.magnification, around: position(event)) } }

    // MARK: - Keys, as on the 3D canvas

    private func start(_ kind: UVDrag.Kind) {
        guard unit > 0 else { return }
        let box = tool.bounds.map { place(($0.min + $0.max) * 0.5) } ?? CGPoint(x: bounds.midX, y: bounds.midY)
        // Without a pointer over the canvas, turning and scaling still need a distance from the center.
        let from = hover ?? CGPoint(x: box.x + 60, y: box.y)
        tool.begin(kind, at: uv(from), modal: true, editor: editor)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        let key = event.keyCode, chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        defer { needsDisplay = true }
        if tool.isEditing {
            if key == 53 { press = .none; tool.cancel(editor); refresh(); return }
            if key == 36 || key == 76 { press = .none; tool.finish(editor); refresh(); return }
            guard mods.isEmpty else { return }
            if chars == "x" || chars == "u" { tool.constrain(.u, pointsPerUnit: unit, editor: editor) }
            else if chars == "y" || chars == "v" { tool.constrain(.v, pointsPerUnit: unit, editor: editor) }
            else if let c = key == 51 ? "\u{7F}" : chars.first { _ = tool.type(c, pointsPerUnit: unit, editor: editor) }
            return
        }
        if key == 53 {
            if tool.isWorking { tool.stopWork() } else if tool.isDrawingBox { tool.isDrawingBox = false } else if tool.usesBrush { tool.usesBrush = false }
            return
        }
        if key == 48 {
            switch mods {
            case .option: window?.selectNextKeyView(self)
            case [.option, .shift]: window?.selectPreviousKeyView(self)
            case .shift: editor.snapSettings.enabled.toggle()
            case []: editor.toggleEditMode()
            default: break
            }
            return
        }
        let edits = editor.selection.mode == .edit
        switch (mods, chars) {
        case ([], "w"): choose(.translate)
        case ([], "e") where !edits: choose(.rotate)
        case ([], "r") where !edits: choose(.scale)
        case ([], "g"): start(.move)
        case ([], "r"), (.shift, "r"): start(.turn)
        case ([], "s"): start(.scale)
        case ([], "1"): tool.pickMode = .point
        case ([], "2"): tool.pickMode = .edge
        case ([], "3"): tool.pickMode = .face
        case ([], "4"): tool.pickMode = .island
        case ([], "f"): showSelection()
        case (.shift, "f"): showTile()
        case ([], "[") where tool.usesBrush: tool.brushSize = max(8, tool.brushSize * 0.85)
        case ([], "]") where tool.usesBrush: tool.brushSize = min(400, tool.brushSize * 1.18)
        default: super.keyDown(with: event)
        }
    }

    private func choose(_ kind: GizmoToolKind) {
        tool.usesBrush = false
        editor.setActiveGizmoTool(kind)
    }
}

struct UVCanvasSurface: NSViewRepresentable {
    let editor: DocumentEditorState
    let colors: StudioColors

    func makeNSView(context: Context) -> UVCanvasNSView { UVCanvasNSView(editor: editor) }

    func updateNSView(_ view: UVCanvasNSView, context: Context) {
        // Reading these here makes SwiftUI call again when they change.
        let tool = editor.uv
        _ = (editor.snapshot.revision, editor.selection, editor.uvOptions, editor.uvAnalysis?.islandCount, editor.activeGizmoTool)
        _ = (tool.points, tool.tile, tool.pickMode, tool.stretch, tool.showsMatching, tool.packBox?.min, tool.isDrawingBox, tool.usesBrush, tool.brushSize)
        view.colors = colors
        view.refresh()
    }
}
