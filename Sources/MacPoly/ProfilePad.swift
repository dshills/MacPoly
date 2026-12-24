import SwiftUI
import PolyCore
import simd

/// A small pad to draw the cross-section of a curve. Every gesture shows on the object at once and is one undo step.
struct ProfilePad: View {
    let editor: DocumentEditorState
    let objectID: ObjectID
    let curve: CurveSource
    @Environment(\.studioColors) private var colors
    @State private var sketch: ProfileSketch
    @State private var mode = Mode.adjust
    @State private var snapping = true
    @State private var line: [SIMD2<Double>] = []
    @State private var grabbed: CurveSelection.Item?
    @State private var problem: String?
    @State private var hovered: ProfileSketch.Hit?
    /// Fixed during a drag, so that the pad does not zoom under the pointer.
    @State private var heldSpan: Double?
    @FocusState private var focused: Bool

    private enum Mode: String, CaseIterable { case adjust = "Adjust", draw = "Draw" }
    private static let height: CGFloat = 210

    init(editor: DocumentEditorState, objectID: ObjectID, curve: CurveSource) {
        self.editor = editor
        self.objectID = objectID
        self.curve = curve
        _sketch = State(initialValue: ProfileSketch(curve.profile))
    }

    /// Half the height of the pad, in tube radii.
    private var span: Double {
        if let heldSpan { return heldSpan }
        let far = sketch.outline.reduce(1.0) { max($0, abs($1.x), abs($1.y)) }
        return min(ProfileSketch.reach, far * 1.3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                StudioSegments(items: [
                    .init(value: Mode.adjust, title: "Adjust", systemImage: "hand.point.up.left", help: "Drag points, or click a side to add one", identifier: "macpoly.curve.pad.adjust"),
                    .init(value: .draw, title: "Draw", systemImage: "scribble", help: "Draw a new shape with one line", identifier: "macpoly.curve.pad.draw")
                ], selection: mode, height: 20) { mode = $0; problem = nil }
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Spacer(minLength: 0)
                Toggle("Snap", isOn: $snapping).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11.5))
                    .help("Points jump to the lines of the grid").accessibilityIdentifier("macpoly.curve.pad.snap")
            }
            pad
            HStack(spacing: 6) {
                let picked = sketch.chosen.touched
                let smooth = !picked.isEmpty && picked.allSatisfy(sketch.isSmooth)
                Button("Sharp") { edit { try $0.setSmooth(false) } }
                    .disabled(picked.isEmpty || !sketch.hasHandles).help(picked.isEmpty ? "Click a point first" : "Make the chosen points sharp")
                    .accessibilityIdentifier("macpoly.curve.pad.corner")
                Button("Round") { edit { try $0.setSmooth(true) } }
                    .disabled(picked.isEmpty || smooth || !sketch.hasHandles).help(picked.isEmpty ? "Click a point first" : "Bend the outline through the chosen points")
                    .accessibilityIdentifier("macpoly.curve.pad.round")
                Button("Delete", action: delete).disabled(sketch.chosen.points.isEmpty)
                    .help(picked.isEmpty ? "Click a point first" : "Remove the chosen points").accessibilityIdentifier("macpoly.curve.pad.delete")
                Spacer(minLength: 0)
                Toggle("Closed", isOn: Binding(get: { sketch.curve.cyclic }, set: { on in edit { try $0.setClosed(on) } }))
                    .toggleStyle(.switch).controlSize(.mini).font(.system(size: 11.5)).lineLimit(1).fixedSize()
                    .help("Closed shapes make solid tubes, open shapes make ribbons").accessibilityIdentifier("macpoly.curve.pad.closed")
            }
            .controlSize(.small)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("macpoly.curve.pad.problem")
            } else {
                StudioHint(mode == .draw ? "Draw the outline with one line. End near the start to close it."
                           : "Drag a point to shape it. Click a side to add a point.")
            }
        }
        // Undo, MCP and the tiles above change the shape as well.
        .onChange(of: curve.profile) { _, now in
            if grabbed == nil, now != sketch.profile { sketch = ProfileSketch(now) }
        }
    }

    private var pad: some View {
        GeometryReader { area in
            let size = area.size, span = span, scale = Double(size.height) / 2 / span
            Canvas { context, size in draw(context, size, scale) }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase, mode == .adjust { hovered = sketch.hit(place(point, size, scale), within: 9 / scale) } else { hovered = nil }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag($0, size, scale, span) }
                    .onEnded { release($0, size, scale) })
        }
        .frame(height: Self.height)
        .background(colors.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(focused ? colors.accent : Color.primary.opacity(0.12), lineWidth: focused ? 1.5 : 1) }
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in delete(); return .handled }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in nudge(press.key); return .handled }
        .accessibilityElement()
        .accessibilityLabel("Profile drawing pad")
        .accessibilityValue("\(sketch.curve.points.count) points, \(sketch.curve.cyclic ? "closed" : "open")")
        .accessibilityIdentifier("macpoly.curve.pad")
    }

    private func place(_ point: CGPoint, _ size: CGSize, _ scale: Double) -> SIMD2<Double> {
        SIMD2(Double(point.x - size.width / 2), Double(size.height / 2 - point.y)) / scale
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ scale: Double) {
        func at(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: size.width / 2 + p.x * scale, y: size.height / 2 - p.y * scale) }
        // Grid lines thin out when the shape is large.
        var step = ProfileSketch.grid
        while step * scale < 7 { step *= 5 }
        let wide = Int(Double(size.width) / 2 / scale / step), high = Int(Double(size.height) / 2 / scale / step)
        for (count, vertical) in [(wide, true), (high, false)] {
            for i in -count...count {
                let v = Double(i) * step
                var path = Path()
                path.move(to: vertical ? CGPoint(x: at([v, 0]).x, y: 0) : CGPoint(x: 0, y: at([0, v]).y))
                path.addLine(to: vertical ? CGPoint(x: at([v, 0]).x, y: size.height) : CGPoint(x: size.width, y: at([0, v]).y))
                context.stroke(path, with: .color(.primary.opacity(i == 0 ? 0.22 : i % 5 == 0 ? 0.09 : 0.04)), lineWidth: i == 0 ? 1 : 0.7)
            }
        }
        // The round tube, for scale.
        let ring = Path(ellipseIn: CGRect(x: at([-1, 1]).x, y: at([-1, 1]).y, width: 2 * scale, height: 2 * scale))
        context.stroke(ring, with: .color(.primary.opacity(0.28)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        if !line.isEmpty {
            var path = Path()
            path.addLines(line.map(at))
            context.stroke(path, with: .color(colors.accent), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            return
        }
        var outline = Path()
        outline.addLines(sketch.outline.map(at))
        if sketch.curve.cyclic {
            outline.closeSubpath()
            context.fill(outline, with: .color(colors.accent.opacity(0.20)))
        }
        context.stroke(outline, with: .color(colors.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        guard mode == .adjust else { return }
        if case .segment(let segment, let t)? = hovered, sketch.sides.contains(segment) {
            var side = Path()
            let points = sketch.side(segment)
            side.addLines(points.map(at))
            context.stroke(side, with: .color(colors.accent), lineWidth: 4)
            let k = min(points.count - 2, Int(t * Double(points.count - 1))), f = t * Double(points.count - 1) - Double(k)
            dot(context, at(points[k] * (1 - f) + points[k + 1] * f), 8, fill: colors.accent, ring: .white)
        }
        for item in sketch.shownHandles {
            guard let end = sketch.curve.position(of: item).map(ProfileSketch.place) else { continue }
            var arm = Path()
            arm.move(to: at(ProfileSketch.place(sketch.curve.points[item.index].position)))
            arm.addLine(to: at(end))
            context.stroke(arm, with: .color(.primary.opacity(0.5)), lineWidth: 1)
            dot(context, at(end), 7, fill: colors.field, ring: .primary.opacity(0.7))
        }
        for (i, point) in sketch.curve.points.enumerated() {
            let chosen = sketch.chosen.items.contains(.init(i)), hot = hovered == .item(.init(i)), center = at(ProfileSketch.place(point.position))
            let radius: CGFloat = hot || chosen ? 5.5 : 4.5
            let box = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
            // Round points are circles and corners are squares.
            let mark = sketch.isSmooth(i) ? Path(ellipseIn: box) : Path(roundedRect: box, cornerRadius: 1.5)
            context.fill(mark, with: .color(chosen ? colors.accent : .white))
            context.stroke(mark, with: .color(chosen ? .white : colors.accent), lineWidth: 1.8)
        }
    }

    private func dot(_ context: GraphicsContext, _ center: CGPoint, _ size: CGFloat, fill: Color, ring: Color) {
        let path = Path(ellipseIn: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
        context.fill(path, with: .color(fill))
        context.stroke(path, with: .color(ring), lineWidth: 1.3)
    }

    // MARK: Pointer

    private func drag(_ drag: DragGesture.Value, _ size: CGSize, _ scale: Double, _ span: Double) {
        focused = true
        let now = place(drag.location, size, scale)
        if mode == .draw {
            if line.isEmpty { heldSpan = span; problem = nil }
            if line.count < CurveFit.sampleLimit, line.last.map({ simd_distance($0, now) * scale > 1.5 }) ?? true { line.append(now) }
            return
        }
        if heldSpan == nil {
            heldSpan = span
            problem = nil
            switch sketch.hit(place(drag.startLocation, size, scale), within: 9 / scale) {
            case .item(let item):
                sketch.choose(item, adding: NSEvent.modifierFlags.contains(.shift))
                grabbed = item
            case .segment(let segment, let t):
                do {
                    try sketch.insert(in: segment, at: t)
                    grabbed = sketch.chosen.active.map { .init($0) }
                    store("Add Profile Point", moving: true)
                } catch { problem = error.localizedDescription }
            case nil: sketch.choose(nil)
            }
        }
        guard let grabbed, hypot(drag.translation.width, drag.translation.height) > 2 else { return }
        do {
            try sketch.move(grabbed, to: now, snapping: snapping)
            store("Shape Profile", moving: true)
        } catch { problem = error.localizedDescription }
    }

    private func release(_ drag: DragGesture.Value, _ size: CGSize, _ scale: Double) {
        defer { grabbed = nil; heldSpan = nil; line = [] }
        if mode == .draw {
            do {
                try sketch.draw(line, tolerance: 2.5 / scale)
                store("Draw Profile", moving: false)
                if problem == nil { mode = .adjust }
            } catch { problem = error.localizedDescription }
            return
        }
        editor.curves.endDrag(editor, reports: false)
        settle()
    }

    // MARK: Changes

    private func edit(_ change: (inout ProfileSketch) throws -> Void) {
        problem = nil
        do {
            try change(&sketch)
            store("Shape Profile", moving: false)
        } catch { problem = error.localizedDescription }
    }

    private func delete() {
        guard !sketch.chosen.points.isEmpty else { return }
        edit { try $0.delete() }
    }

    private func nudge(_ key: KeyEquivalent) {
        guard let index = sketch.chosen.active, sketch.curve.points.indices.contains(index) else { return }
        let step: SIMD2<Double> = switch key { case .leftArrow: [-1, 0]; case .rightArrow: [1, 0]; case .upArrow: [0, 1]; default: [0, -1] }
        let item = CurveSelection.Item(index), start = ProfileSketch.place(sketch.curve.points[index].position)
        edit { try $0.move(item, to: start + step * ProfileSketch.grid, snapping: snapping) }
    }

    private var mesh: MeshID? { editor.committedSnapshot.objects[objectID]?.kind.meshData?.meshID }

    private func store(_ label: String, moving: Bool) {
        guard let mesh, case .curve(var next)? = editor.committedSnapshot.geometrySources[mesh] else { return }
        next.profile = sketch.profile
        next.fill = false
        // Say why here, beside the pad. The object keeps the last shape that worked.
        problem = editor.curves.show(.curve(next), for: objectID, label: label, editor)
        if !moving {
            editor.curves.endDrag(editor, reports: false)
            settle()
        }
    }

    /// The pad never keeps showing something the object did not take.
    private func settle() {
        guard let mesh, case .curve(let stored)? = editor.snapshot.geometrySources[mesh], stored.profile != sketch.profile else { return }
        sketch = ProfileSketch(stored.profile)
    }
}
