import PolyCore
import SwiftUI
import simd

/// The face sliders on the canvas, beside the face they move.
struct FaceControlOverlay: View {
    let editor: DocumentEditorState

    var body: some View {
        let shown = editor.shapes.onCanvas(editor)
        GeometryReader { geo in
            if let camera = editor.currentPacket?.activeCamera {
                let size = SIMD2(Double(geo.size.width), Double(geo.size.height)), seen = Self.seen(shown, editor, camera.viewProjMatrix, size)
                let places = Self.places(seen, editor, camera.viewProjMatrix, in: geo.frame(in: .global))
                ZStack {
                    ForEach(Array(seen.enumerated()), id: \.element.item.id) { i, slider in
                        FaceSlider(editor: editor, item: slider.item, matrix: camera.viewProjMatrix, depth: slider.point.z, canvas: size)
                            .position(x: places[i].x, y: places[i].y)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        #if DEBUG
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { editor.shapes.sliderCanvas = $0 }
        #endif
        .clipped()
        .accessibilityElement(children: .contain).accessibilityLabel("Face Sliders")
        .accessibilityIdentifier("macpoly.viewport.faceSliders")
    }

    typealias Seen = (item: ShapeKeyTool.Shown, point: SIMD3<Double>)

    private static func seen(_ shown: [ShapeKeyTool.Shown], _ editor: DocumentEditorState, _ matrix: simd_double4x4, _ size: SIMD2<Double>) -> [Seen] {
        shown.compactMap { item in
            guard let point = CameraMath.project(worldPoint: editor.shapes.place(item, editor: editor), viewProjection: matrix, viewportSize: size),
                  point.z >= 0, point.z <= 1, point.x > -60, point.y > -60, point.x < size.x + 60, point.y < size.y + 60 else { return nil }
            return (item, point)
        }
    }

    private static func panels(_ editor: DocumentEditorState, in area: CGRect) -> [FaceSliderLayout.Box] {
        editor.shapes.canvasPanels.values.filter { $0.intersects(area) }.map {
            .init(center: [Double($0.midX - area.minX), Double($0.midY - area.minY)], size: [Double($0.width), Double($0.height)])
        }
    }

    private static func boxes(_ seen: [Seen]) -> [FaceSliderLayout.Box] { seen.map { .init(center: [$0.point.x, $0.point.y], size: FaceSlider.size($0.item.control)) } }

    private static func places(_ seen: [Seen], _ editor: DocumentEditorState, _ matrix: simd_double4x4, in area: CGRect) -> [SIMD2<Double>] {
        let size = SIMD2(Double(area.width), Double(area.height)), layout = FaceSliderLayout(canvas: size, panels: panels(editor, in: area)), boxes = boxes(seen)
        guard !editor.shapes.arrangesSliders, let figure = editor.shapes.figure(seen.map(\.item), matrix: matrix, size: size, editor: editor) else {
            return layout.places(boxes, arranging: editor.shapes.arrangesSliders)
        }
        return layout.places(boxes, beside: figure)
    }

    #if DEBUG
    /// What is wrong with the sliders in a canvas, for the checks: hidden behind a panel, over each other or cut off.
    static func problems(_ editor: DocumentEditorState) -> [String] {
        let area = editor.shapes.sliderCanvas
        guard let camera = editor.currentPacket?.activeCamera else { return ["There is no camera."] }
        let size = SIMD2(Double(area.width), Double(area.height)), shown = editor.shapes.onCanvas(editor), seen = seen(shown, editor, camera.viewProjMatrix, size)
        let panels = panels(editor, in: area), names = seen.map(\.item.control.name)
        let placed = zip(boxes(seen), places(seen, editor, camera.viewProjMatrix, in: area)).map { FaceSliderLayout.Box(center: $1, size: $0.size) }
        var found = seen.count == shown.count ? [] : ["\(shown.count - seen.count) sliders are out of sight."]
        if panels.count < 3 { found.append("Only \(panels.count) panels are known.") }
        for (i, box) in placed.enumerated() {
            if panels.contains(where: box.meets) { found.append("\(names[i]) is under a panel.") }
            if box.low.x < 0 || box.low.y < 0 || box.high.x > size.x || box.high.y > size.y { found.append("\(names[i]) is cut off.") }
            for other in placed.indices where other > i && box.meets(placed[other]) { found.append("\(names[i]) touches \(names[other]).") }
        }
        // With the whole figure in view its face stays free.
        if let face = editor.shapes.figure(shown, matrix: camera.viewProjMatrix, size: size, editor: editor)?.face, face.size.y < 150 {
            for (i, box) in placed.enumerated() where box.meets(face) { found.append("\(names[i]) covers the face.") }
        }
        return found
    }
    #endif
}

extension View {
    /// Tells the face sliders where a panel of the canvas is, so that they stay clear of it.
    func keepsFaceSlidersClear(_ name: String, _ editor: DocumentEditorState) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if editor.shapes.canvasPanels[name] != frame { editor.shapes.canvasPanels[name] = frame }
        }
        .onDisappear { editor.shapes.canvasPanels[name] = nil }
    }
}

private struct FaceSlider: View {
    let editor: DocumentEditorState
    let item: ShapeKeyTool.Shown
    let matrix: simd_double4x4
    let depth: Double
    let canvas: SIMD2<Double>
    @Environment(\.studioColors) private var colors
    @State private var start: SIMD2<Double>?
    @State private var origin: SIMD3<Double>?
    @State private var hovering = false

    private static let half = 32.0

    /// The room a slider takes on the canvas, with its name and the diamond beside it.
    static func size(_ control: FaceControl) -> SIMD2<Double> {
        let x = control.reach.x, y = control.reach.y
        return [max(18 + half * (x.upperBound - x.lowerBound), 26 + 6.2 * Double(control.name.count)), 18 + half * (y.upperBound - y.lowerBound) + 20]
    }

    private var tool: ShapeKeyTool { editor.shapes }

    var body: some View {
        let reach = item.control.reach, value = tool.value(item, editor: editor)
        let wide = reach.x.lowerBound < reach.x.upperBound, tall = reach.y.lowerBound < reach.y.upperBound
        let width = wide ? Self.half * (reach.x.upperBound - reach.x.lowerBound) : 0, height = tall ? Self.half * (reach.y.upperBound - reach.y.lowerBound) : 0
        // Rest is where nothing moves. It sits at the end of a one-way slider and in the middle of a pad.
        let rest = CGPoint(x: 9 - reach.x.lowerBound * Self.half, y: 9 + reach.y.upperBound * Self.half)
        let knob = CGPoint(x: rest.x + value.x * Self.half, y: rest.y - value.y * Self.half)
        let moved = simd_length(value) > 0.001, here = tool.isKeyed(item, here: true, editor: editor), keyed = tool.isKeyed(item, here: false, editor: editor)
        VStack(spacing: 3) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(tool.arrangesSliders ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.4 : 0.2)),
                                  style: StrokeStyle(lineWidth: 1, dash: tool.arrangesSliders ? [4, 3] : []))
                arrows(reach, width + 18, height + 18, rest)
                Path { path in path.move(to: rest); path.addLine(to: knob) }.stroke(colors.accent.opacity(0.7), lineWidth: 3)
                Circle().fill(Color.primary.opacity(0.3)).frame(width: 4, height: 4).position(rest)
                Circle().fill(moved ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.white))
                    .overlay(Circle().strokeBorder(.black.opacity(0.25), lineWidth: 0.5)).shadow(radius: 1, y: 0.5)
                    .frame(width: 14, height: 14).position(knob)
            }
            .frame(width: width + 18, height: height + 18)
            HStack(spacing: 2) {
                Text(item.control.name).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                if hovering || keyed {
                    KeyDiamond(here: here, elsewhere: keyed, name: item.control.name, frame: editor.currentFrame) { tool.move(item, to: value, key: true, editor: editor) }
                }
            }
            .padding(.horizontal, 5).frame(height: 17)
            .background(.regularMaterial, in: Capsule())
            .fixedSize()
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged(drag).onEnded { _ in
            start = nil
            origin = nil
            tool.endDrag(editor)
        })
        .onTapGesture(count: 2) { if !tool.arrangesSliders { tool.move(item, to: .zero, editor: editor) } }
        .contextMenu {
            Button("Reset") { tool.move(item, to: .zero, editor: editor) }
            Button("Add Key for This Slider") { tool.move(item, to: value, key: true, editor: editor) }
            Button("Add Key for the Whole Face") { tool.keyAll(item.object.id, editor: editor) }
            Divider()
            Button(tool.arrangesSliders ? "Done Arranging" : "Arrange Sliders") { tool.arrangesSliders.toggle() }
            Button("Hide Face Sliders") { tool.showsSliders = false }
        }
        .help(tool.arrangesSliders ? "Drag to another place" : "\(hint) Double-click to reset")
        .accessibilityElement(children: .contain)
        .accessibilityRepresentation {
            VStack {
                if tall { axis("\(item.control.name)", reach.y, value.y) { SIMD2(value.x, $0) } }
                if wide { axis(tall ? "\(item.control.name), sideways" : item.control.name, reach.x, value.x) { SIMD2($0, value.y) } }
                Button("Key \(item.control.name)") { tool.move(item, to: value, key: true, editor: editor) }
            }
        }
    }

    /// Small arrows at the ends show which ways the knob goes.
    private func arrows(_ reach: (x: ClosedRange<Double>, y: ClosedRange<Double>), _ width: Double, _ height: Double, _ rest: CGPoint) -> some View {
        let ends: [(way: String, isThere: Bool, x: Double, y: Double)] = [
            ("up", reach.y.upperBound > 0, rest.x, 6), ("down", reach.y.lowerBound < 0, rest.x, height - 6),
            ("left", reach.x.lowerBound < 0, 6, rest.y), ("right", reach.x.upperBound > 0, width - 6, rest.y)
        ]
        return ForEach(ends.filter(\.isThere), id: \.way) { end in
            Image(systemName: "chevron.\(end.way)").font(.system(size: 6.5, weight: .bold)).foregroundStyle(Color.primary.opacity(hovering ? 0.75 : 0.45))
                .position(x: end.x, y: end.y)
        }
        .accessibilityHidden(true)
    }

    private var hint: String {
        func keys(_ way: FaceControl.Direction) -> Set<ShapeKeyID> { Set(item.control.links.filter { $0.direction == way }.map(\.shapeKeyID)) }
        let ways = FaceControl.Direction.allCases.filter { !keys($0).isEmpty }.map(\.rawValue), up = keys(.up), left = keys(.left), right = keys(.right)
        // A pad for both sides of a face: up moves both, sideways one of them.
        if ways.count == 3, up.count > 1, !left.isEmpty, !right.isEmpty, left.isDisjoint(with: right), left.union(right) == up { return "Drag up for both sides, or left or right for one side." }
        return "Drag \(ways.formatted(.list(type: .or))) to move the face."
    }

    private func axis(_ name: String, _ range: ClosedRange<Double>, _ value: Double, _ change: @escaping (Double) -> SIMD2<Double>) -> some View {
        Slider(value: Binding(get: { value }, set: { tool.move(item, to: change($0), editor: editor) }), in: range).accessibilityLabel(name)
            .accessibilityIdentifier("macpoly.faceSlider.\(name)")
    }

    private func drag(_ gesture: DragGesture.Value) {
        let shift = SIMD2(Double(gesture.translation.width), Double(gesture.translation.height))
        if tool.arrangesSliders {
            if origin == nil { origin = tool.place(item, editor: editor); tool.beginDrag() }
            guard let origin, let screen = CameraMath.project(worldPoint: origin, viewProjection: matrix, viewportSize: canvas),
                  let place = CameraMath.unproject(screenPoint: SIMD2(screen.x, screen.y) + shift, ndcDepth: screen.z,
                                                   inverseViewProjection: matrix.inverse, viewportSize: canvas) else { return }
            tool.setPlace(place, of: item, editor: editor)
        } else {
            if start == nil { start = tool.value(item, editor: editor); tool.beginDrag() }
            guard let start else { return }
            tool.move(item, to: start + SIMD2(shift.x, -shift.y) / Self.half, editor: editor)
        }
    }
}
