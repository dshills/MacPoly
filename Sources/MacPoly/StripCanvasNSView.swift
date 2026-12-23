import AppKit
import PolyCore
import SwiftUI

/// Rows of the Strips tab. The top row is the top layer, which plays over the ones below it.
enum StripRows {
    static let height: CGFloat = 44
    /// Free space above the layers. A strip that lands here gets a layer of its own.
    static let lane: CGFloat = 24

    /// The timeline grows while the Strips tab is open, so that a few layers show at once.
    @MainActor static func dockHeight(for editor: DocumentEditorState, preferred: CGFloat, room: CGFloat) -> CGFloat {
        guard editor.timeline.tab == .strips, let clip = editor.activeClip else { return preferred }
        let layers = clip.action?.layers.count ?? 0
        return max(preferred, min(room, layers == 0 ? 220 : 148 + height(layers: min(max(layers, 2), 4))))
    }

    static func height(layers: Int) -> CGFloat { lane + CGFloat(layers) * height }
    static func top(_ layer: Int, of layers: Int) -> CGFloat { lane + CGFloat(layers - 1 - layer) * height }
}

/// Draws the strips beside the layer names, and turns the pointer and keys into `StripEdit`s.
final class StripCanvasNSView: NSView {
    private let editor: DocumentEditorState
    private let tool: StripTool
    var colors = StudioColors(0, 0, 0, 0) { didSet { needsDisplay = true } }

    private enum Part { case body, start, end, fadeIn, fadeOut }
    private enum Press {
        case none
        case pending(CGPoint, UUID, Part)
        case drag(CGPoint, ActionStrip, Part, copies: Bool)
        case box(CGPoint, CGPoint, Set<UUID>)
    }
    private var press = Press.none
    private var hover: (id: UUID, part: Part)?
    /// Where a drag snapped to another strip, a marker or the playhead.
    private var snapLine: Int64?

    init(editor: DocumentEditorState, tool: StripTool) {
        self.editor = editor
        self.tool = tool
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("Strips")
        setAccessibilityHelp("Drag a strip to move it. Drag its ends to trim it and its top corners to fade it.")
        setAccessibilityIdentifier("macpoly.strips.canvas")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var clip: AnimationClip? { editor.activeClip }
    private var axis: TimelineAxis { editor.timeline.axis }
    private var layers: [ActionLayer] { clip?.action?.layers ?? [] }
    private func position(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    func refresh() {
        setAccessibilityChildren(elements())
        needsDisplay = true
    }

    // MARK: - Where things are

    private func rect(_ strip: ActionStrip, layer: Int, in clip: AnimationClip) -> CGRect {
        let left = axis.x(strip.start, clip), right = axis.x(strip.end, clip)
        return CGRect(x: left, y: StripRows.top(layer, of: layers.count) + 3, width: max(4, right - left), height: StripRows.height - 6)
    }

    /// For tests and pictures: where a strip is drawn.
    func rect(of id: UUID) -> CGRect? {
        guard let clip else { return nil }
        for (index, layer) in layers.enumerated() {
            if let strip = layer.strips.first(where: { $0.id == id }) { return rect(strip, layer: index, in: clip) }
        }
        return nil
    }

    private func fadeWidths(_ strip: ActionStrip, _ rect: CGRect) -> (start: CGFloat, end: CGFloat) {
        let scale = rect.width / CGFloat(max(1, strip.end - strip.start))
        return (CGFloat(strip.blendIn) * scale, CGFloat(strip.blendOut) * scale)
    }

    private func hit(_ p: CGPoint) -> (strip: ActionStrip, part: Part)? {
        guard let clip else { return nil }
        for (index, layer) in layers.enumerated() {
            // Later strips lie on top.
            for strip in layer.strips.reversed() {
                let r = rect(strip, layer: index, in: clip)
                guard r.insetBy(dx: -4, dy: 0).contains(p) else { continue }
                if r.width > 44, p.y < r.minY + 15 {
                    let fade = fadeWidths(strip, r)
                    if abs(p.x - (r.minX + max(fade.start, 7))) < 8 { return (strip, .fadeIn) }
                    if abs(p.x - (r.maxX - max(fade.end, 7))) < 8 { return (strip, .fadeOut) }
                }
                let reach = min(7, r.width / 4)
                if p.x < r.minX + reach { return (strip, .start) }
                if p.x > r.maxX - reach { return (strip, .end) }
                return (strip, .body)
            }
        }
        return nil
    }

    private func rows(from a: CGPoint, to b: CGPoint) -> Int { Int(((a.y - b.y) / StripRows.height).rounded()) }

    /// Whole frames, or the edge of another strip, a marker or the playhead when one is near. Command drags freely.
    private func snap(_ tick: Int64, ignoring ids: Set<UUID>, free: Bool) -> Int64 {
        snapLine = nil
        guard let clip, !free else { return tick }
        let reach = Int64(clamping: Int128(Double(6 * axis.framesPerPoint) * Double(clip.tick(atFrame: 1))))
        let found = clip.stripSnap(tick, reach: reach, ignoring: ids, also: [clip.tick(atFrame: editor.currentFrame)])
        if found.isEdge { snapLine = found.tick }
        return found.tick
    }

    // MARK: - Drawing

    /// Each source clip keeps one color for good, so its strips are easy to find.
    private func tint(_ source: ClipID) -> NSColor {
        let index = Int(source.rawValue.uuid.15)
        let hues: [CGFloat] = [0.58, 0.38, 0.08, 0.78, 0.48, 0.95, 0.14, 0.68]
        return NSColor(calibratedHue: hues[index % hues.count], saturation: colors.isLight ? 0.42 : 0.50, brightness: colors.isLight ? 0.86 : 0.56, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let clip, let context = NSGraphicsContext.current?.cgContext else { return }
        let accent = NSColor(colors.accent), ink = NSColor.labelColor
        let left = axis.x(clip.startTick, clip), right = axis.x(clip.endTick, clip)
        ink.withAlphaComponent(0.035).setFill()
        CGRect(x: left, y: 0, width: max(1, right - left), height: bounds.height).fill()
        for index in layers.indices {
            ink.withAlphaComponent(0.09).setFill()
            CGRect(x: 0, y: StripRows.top(index, of: layers.count) + StripRows.height - 0.5, width: bounds.width, height: 1).fill()
        }
        if case .drag(_, _, .body, _) = press {
            let lane = NSBezierPath(roundedRect: CGRect(x: 4, y: 3, width: bounds.width - 8, height: StripRows.lane - 6), xRadius: 6, yRadius: 6)
            lane.setLineDash([4, 3], count: 2, phase: 0)
            accent.withAlphaComponent(0.7).setStroke()
            lane.stroke()
            text("Drop here for a new layer", size: 10.5, color: .secondaryLabelColor).draw(at: CGPoint(x: 14, y: 5))
        }
        let anySolo = layers.contains(where: \.solo)
        for (index, layer) in layers.enumerated() {
            for strip in layer.strips {
                let r = rect(strip, layer: index, in: clip)
                guard r.maxX > -20, r.minX < bounds.width + 20 else { continue }
                let silent = strip.muted || layer.muted || (anySolo && !layer.solo) || (clip.openStrip.map { $0.id != strip.id } ?? false)
                draw(strip, in: r, silent: silent, context)
            }
        }
        if case .box(let a, let b, _) = press {
            let box = NSBezierPath(rect: CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
            accent.withAlphaComponent(0.14).setFill()
            box.fill()
            accent.setStroke()
            box.stroke()
        }
        if let snapLine {
            NSColor.systemYellow.setFill()
            CGRect(x: axis.x(snapLine, clip) - 0.75, y: 0, width: 1.5, height: bounds.height).fill()
        }
        accent.setFill()
        CGRect(x: axis.x(frame: Double(editor.currentFrame)) - 0.75, y: 0, width: 1.5, height: bounds.height).fill()
        if let words = tool.readout, !words.isEmpty {
            let label = text(words, size: 11.5, color: .white, weight: .medium), size = label.size()
            let x: CGFloat = if case .drag(_, let strip, _, _) = press, let r = rect(of: tool.selection.first ?? strip.id) { r.midX } else { bounds.midX }
            let at = CGPoint(x: min(max(x - size.width / 2, 12), max(12, visibleRect.maxX - size.width - 12)), y: visibleRect.minY + 6)
            NSColor.black.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect: CGRect(origin: at, size: size).insetBy(dx: -9, dy: -4), xRadius: 7, yRadius: 7).fill()
            label.draw(at: at)
        }
    }

    private func text(_ string: String, size: CGFloat, color: NSColor, weight: NSFont.Weight = .regular) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }

    private func draw(_ strip: ActionStrip, in r: CGRect, silent: Bool, _ context: CGContext) {
        let chosen = tool.selection.contains(strip.id), base = tint(strip.clipID)
        let shape = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        context.saveGState()
        shape.addClip()
        // The panel color below keeps strips readable where they overlap.
        NSColor(colors.sidebar).setFill()
        r.fill()
        base.withAlphaComponent(silent ? 0.22 : 0.92).setFill()
        r.fill()
        // A fade takes the color away towards the strip's end.
        let fade = fadeWidths(strip, r)
        NSColor(colors.sidebar).withAlphaComponent(0.55).setFill()
        for (width, x, inner) in [(fade.start, r.minX, r.minX + fade.start), (fade.end, r.maxX, r.maxX - fade.end)] where width > 0.5 {
            let corner = NSBezierPath()
            corner.move(to: CGPoint(x: x, y: r.minY))
            corner.line(to: CGPoint(x: inner, y: r.minY))
            corner.line(to: CGPoint(x: x, y: r.maxY))
            corner.close()
            corner.fill()
        }
        let ink: NSColor = silent ? .secondaryLabelColor : colors.isLight ? .black : .white
        if strip.influenceKeys.count > 1 {
            let line = NSBezierPath(), span = CGFloat(max(1, strip.end - strip.start))
            for (i, key) in strip.influenceKeys.enumerated() {
                let p = CGPoint(x: r.minX + CGFloat(key.offset) / span * r.width, y: r.maxY - 3 - CGFloat(min(max(key.value, 0), 1)) * (r.height - 6))
                if i == 0 { line.move(to: p) } else { line.line(to: p) }
            }
            ink.withAlphaComponent(0.55).setStroke()
            line.stroke()
        }
        if strip.repeats > 1, r.width / CGFloat(strip.repeats) > 5 {
            ink.withAlphaComponent(0.35).setFill()
            for i in 1..<strip.repeats { CGRect(x: r.minX + r.width * CGFloat(i) / CGFloat(strip.repeats), y: r.minY + 5, width: 1, height: r.height - 10).fill() }
        }
        let room = CGRect(x: max(r.minX, 0) + 12, y: r.minY, width: min(r.maxX, bounds.width) - max(r.minX, 0) - 22, height: r.height)
        if room.width > 14 {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            func line(_ string: String, _ font: NSFont, _ color: NSColor, _ y: CGFloat) {
                NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
                    .draw(in: CGRect(x: room.minX, y: y, width: room.width, height: 15))
            }
            let notes = notes(strip)
            line(editor.snapshot.clips[strip.clipID]?.name ?? "Missing clip", .systemFont(ofSize: 12, weight: .semibold), ink, r.minY + (notes.isEmpty ? 11.5 : 5))
            if !notes.isEmpty { line(notes, .monospacedDigitSystemFont(ofSize: 10, weight: .regular), ink.withAlphaComponent(0.75), r.minY + 20) }
        }
        context.restoreGState()
        (chosen ? NSColor(colors.accent) : ink.withAlphaComponent(0.28)).setStroke()
        let edge = NSBezierPath(roundedRect: r.insetBy(dx: chosen ? 1 : 0.5, dy: chosen ? 1 : 0.5), xRadius: 6.5, yRadius: 6.5)
        edge.lineWidth = chosen ? 2 : 1
        edge.stroke()
        guard chosen || hover?.id == strip.id, r.width > 44 else { return }
        for x in [r.minX + max(fade.start, 7), r.maxX - max(fade.end, 7)] {
            let dot = NSBezierPath(ovalIn: CGRect(x: x - 4, y: r.minY + 3, width: 8, height: 8))
            NSColor.white.setFill()
            dot.fill()
            NSColor.black.withAlphaComponent(0.55).setStroke()
            dot.stroke()
        }
        for x in [r.minX + 3.5, r.maxX - 5.5] {
            ink.withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: r.midY - 5, width: 2, height: 14), xRadius: 1, yRadius: 1).fill()
        }
    }

    /// What differs from simply playing the clip.
    private func notes(_ strip: ActionStrip) -> String {
        var notes = [String]()
        if strip.muted { notes.append("Muted") }
        if strip.reversed { notes.append("Backwards") }
        if strip.repeats > 1 { notes.append("\(strip.repeats) times") }
        let length = Double(strip.sourceEnd - strip.sourceStart) * Double(strip.repeats), speed = length / Double(max(1, strip.end - strip.start))
        if length > 0, abs(speed - 1) > 0.005 { notes.append("\(Int((speed * 100).rounded()))% speed") }
        if strip.mix != .replace { notes.append(strip.mix.rawValue.capitalized) }
        if strip.influence < 0.995 { notes.append("\(Int((strip.influence * 100).rounded()))% strength") }
        return notes.joined(separator: " · ")
    }

    // MARK: - Pointer

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard !tool.isDragging else { return }
        let p = position(event)
        guard let hit = hit(p) else {
            let adding = !event.modifierFlags.isDisjoint(with: [.shift, .command])
            if !adding { tool.select([]) }
            press = .box(p, p, adding ? tool.selection : [])
            return refresh()
        }
        if event.clickCount == 2, hit.part == .body { press = .none; tool.select([hit.strip.id]); return tool.editKeys(of: hit.strip, editor: editor) }
        if !event.modifierFlags.isDisjoint(with: [.shift, .command]) {
            tool.select(tool.selection.symmetricDifference([hit.strip.id]))
            press = .none
            return refresh()
        }
        if !tool.selection.contains(hit.strip.id) { tool.select([hit.strip.id]) }
        press = .pending(p, hit.strip.id, hit.part)
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        let p = position(event)
        if case .pending(let from, let id, let part) = press {
            guard hypot(p.x - from.x, p.y - from.y) > 3, let strip = clip?.strip(id) else { return }
            let copies = part == .body && event.modifierFlags.contains(.option)
            let label = copies ? "Duplicate Strip" : part == .body ? "Move Strip" : part == .start || part == .end ? "Trim Strip" : "Fade Strip"
            guard tool.begin(label, editor: editor) else { press = .none; return }
            press = .drag(from, strip, part, copies: copies)
        }
        switch press {
        case .drag(let from, let strip, let part, let copies): drag(strip, part, copies, from: from, to: p, free: event.modifierFlags.contains(.command))
        case .box(let from, _, let kept):
            press = .box(from, p, kept)
            let box = CGRect(x: min(from.x, p.x), y: min(from.y, p.y), width: abs(from.x - p.x), height: abs(from.y - p.y))
            tool.select(kept.union(layers.flatMap(\.strips).map(\.id).filter { rect(of: $0)?.intersects(box) == true }))
        default: break
        }
        refresh()
    }

    private func drag(_ strip: ActionStrip, _ part: Part, _ copies: Bool, from: CGPoint, to p: CGPoint, free: Bool) {
        guard let clip else { return }
        let one = Double(clip.tick(atFrame: 1)), shift = Int64(clamping: Int128(Double(p.x - from.x) * axis.framesPerPoint * one))
        func frames(_ ticks: Int64) -> String {
            let value = Double(ticks) / one
            return abs(value - value.rounded()) < 0.01 ? "\(Int(value.rounded()))" : String(format: "%.1f", value)
        }
        func count(_ ticks: Int64) -> String { frames(ticks) + (frames(ticks) == "1" ? " frame" : " frames") }
        switch part {
        case .body:
            let ids = copies ? [strip.id] : tool.selection.isEmpty ? [strip.id] : tool.selection
            // Either end may meet a neighbour. The nearer one decides.
            let start = snap(strip.start + shift, ignoring: ids, free: free), startLine = snapLine
            let end = snap(strip.end + shift, ignoring: ids, free: free), endLine = snapLine
            let byEnd = endLine != nil && (startLine == nil || abs(end - strip.end - shift) < abs(start - strip.start - shift))
            snapLine = byEnd ? endLine : startLine
            let moved = byEnd ? end - strip.end : start - strip.start
            let words = "Frame \(frames(strip.start + moved)) to \(frames(strip.end + moved))"
            if copies { tool.update(.duplicate([strip.id], ticks: moved), readout: { _ in "Copy at \(words.lowercased())" }, editor: editor) }
            else { tool.update(.move(ids, ticks: moved, layers: rows(from: from, to: p), keepsEmptyLayers: true), readout: { _ in words }, editor: editor) }
        case .start, .end:
            let edge: StripEdge = part == .start ? .start : .end
            let at = snap((part == .start ? strip.start : strip.end) + shift, ignoring: [strip.id], free: free)
            tool.update(.trim(strip.id, edge, to: at), readout: { clip in
                guard let now = clip.strip(strip.id) else { return "" }
                return "\(part == .start ? "Starts" : "Ends") at frame \(frames(part == .start ? now.start : now.end)) · \(count(now.end - now.start)) long"
            }, editor: editor)
        case .fadeIn, .fadeOut:
            let edge: StripEdge = part == .fadeIn ? .start : .end
            let old = part == .fadeIn ? strip.blendIn : strip.blendOut
            var length = max(0, old + (part == .fadeIn ? shift : -shift))
            if !free { length = Int64((Double(length) / one).rounded() * one) }
            length = min(length, strip.end - strip.start - (part == .fadeIn ? strip.blendOut : strip.blendIn))
            tool.update(.fade(strip.id, edge, length: length), readout: { _ in "Fade \(part == .fadeIn ? "in" : "out") over \(count(length))" }, editor: editor)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if case .pending(_, let id, _) = press { tool.select([id]) }
        press = .none
        snapLine = nil
        tool.finish(editor: editor)
        refresh()
    }

    override func mouseMoved(with event: NSEvent) {
        let found = hit(position(event))
        if found?.strip.id != hover?.id { needsDisplay = true }
        hover = found.map { ($0.strip.id, $0.part) }
        toolTip = switch found?.part {
        case .start?, .end?: "Drag to trim"
        case .fadeIn?, .fadeOut?: "Drag to fade"
        case .body?: "Drag to move. Option-drag makes a copy. Double-click to edit the keys."
        case nil: nil
        }
        switch found?.part {
        case .start?, .end?: NSCursor.resizeLeftRight.set()
        case .fadeIn?, .fadeOut?: NSCursor.pointingHand.set()
        case .body?: NSCursor.openHand.set()
        case nil: NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hover = nil
        NSCursor.arrow.set()
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            editor.timeline.zoom(by: exp(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.08)), around: position(event).x)
        } else if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            editor.timeline.pan(by: event.scrollingDeltaX)
        } else { super.scrollWheel(with: event) }
    }

    override func magnify(with event: NSEvent) { editor.timeline.zoom(by: 1 + event.magnification, around: position(event).x) }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !tool.isDragging, let strip = hit(position(event))?.strip else { return nil }
        if !tool.selection.contains(strip.id) { tool.select([strip.id]); refresh() }
        let ids = tool.selection, menu = NSMenu()
        func item(_ title: String, _ action: @escaping @MainActor @Sendable () -> Void) { menu.addItem(ClosureMenuItem(title, action)) }
        item("Edit Keys") { [self] in tool.editKeys(of: strip, editor: editor) }
        menu.addItem(.separator())
        item("Split at Playhead") { [self] in splitAtPlayhead() }
        item("Duplicate") { [self] in tool.perform(.duplicate(ids), editor: editor) }
        item(strip.muted ? "Unmute" : "Mute") { [self] in tool.perform(.mute(ids, !strip.muted), editor: editor) }
        menu.addItem(.separator())
        item("Delete") { [self] in tool.perform(.delete(ids), editor: editor) }
        return menu
    }

    private func splitAtPlayhead() {
        guard let clip else { return }
        tool.perform(.split(tool.selection, at: clip.tick(atFrame: editor.currentFrame)), editor: editor)
    }

    // MARK: - Keys

    override func keyDown(with event: NSEvent) {
        defer { refresh() }
        if event.keyCode == 53 {
            press = .none
            snapLine = nil
            if tool.isDragging { tool.cancel(editor: editor) } else if !tool.selection.isEmpty { tool.select([]) } else { super.keyDown(with: event) }
            return
        }
        guard !tool.isDragging, !tool.selection.isEmpty, let clip,
              event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.keyDown(with: event) }
        let step = clip.tick(atFrame: event.modifierFlags.contains(.shift) ? 10 : 1)
        switch event.keyCode {
        case 51, 117: tool.perform(.delete(tool.selection), editor: editor)
        case 123: tool.perform(.move(tool.selection, ticks: -step, layers: 0), editor: editor)
        case 124: tool.perform(.move(tool.selection, ticks: step, layers: 0), editor: editor)
        case 125: tool.perform(.move(tool.selection, ticks: 0, layers: -1), editor: editor)
        case 126: tool.perform(.move(tool.selection, ticks: 0, layers: 1), editor: editor)
        case 36, 76:
            if let strip = tool.strips(in: clip).first { tool.editKeys(of: strip, editor: editor) }
        default: super.keyDown(with: event)
        }
    }

    // MARK: - Accessibility

    private func elements() -> [NSAccessibilityElement] {
        guard let clip else { return [] }
        return layers.enumerated().reversed().flatMap { index, layer in
            layer.strips.map { strip in
                let element = StripAccessibilityElement { [weak self] in self?.tool.select([strip.id]); self?.refresh() }
                let r = rect(strip, layer: index, in: clip)
                element.setAccessibilityParent(self)
                element.setAccessibilityRole(.button)
                element.setAccessibilityFrameInParentSpace(CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height))
                element.setAccessibilityLabel("\(editor.snapshot.clips[strip.clipID]?.name ?? "Missing clip"), \(layer.name), frame \(clip.nearestFrame(atTick: strip.start)) to \(clip.nearestFrame(atTick: strip.end))")
                element.setAccessibilityValue(notes(strip))
                element.setAccessibilitySelected(tool.selection.contains(strip.id))
                return element
            }
        }
    }
}

private final class StripAccessibilityElement: NSAccessibilityElement {
    private let press: @MainActor @Sendable () -> Void
    init(_ press: @escaping @MainActor @Sendable () -> Void) { self.press = press; super.init() }
    override func accessibilityPerformPress() -> Bool {
        let press = press
        MainActor.assumeIsolated { press() }
        return true
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let run: @MainActor @Sendable () -> Void
    init(_ title: String, _ run: @escaping @MainActor @Sendable () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("Made in code only.") }
    @objc private func choose() {
        let run = run
        MainActor.assumeIsolated { run() }
    }
}

struct StripCanvas: NSViewRepresentable {
    let editor: DocumentEditorState
    let tool: StripTool
    let colors: StudioColors

    func makeNSView(context: Context) -> StripCanvasNSView { StripCanvasNSView(editor: editor, tool: tool) }

    func updateNSView(_ view: StripCanvasNSView, context: Context) {
        // Reading these here makes SwiftUI call again when they change.
        _ = (editor.snapshot.revision, editor.activeClip?.action, editor.currentFrame, editor.timeline.axis, tool.selection, tool.readout)
        view.colors = colors
        view.refresh()
    }
}
