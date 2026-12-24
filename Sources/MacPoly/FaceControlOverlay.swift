import PolyCore
import SwiftUI
import simd

/// The face sliders on the canvas, beside the face they move.
struct FaceControlOverlay: View {
    let editor: DocumentEditorState

    var body: some View {
        let shown = editor.shapes.shown(editor)
        GeometryReader { geo in
            if let camera = editor.currentPacket?.activeCamera {
                let size = SIMD2(Double(geo.size.width), Double(geo.size.height)), aside = Self.aside(shown, editor, camera.viewProjMatrix, size)
                let seen = shown.compactMap { item -> (item: ShapeKeyTool.Shown, point: SIMD3<Double>)? in
                    guard let point = CameraMath.project(worldPoint: editor.shapes.place(item, editor: editor), viewProjection: camera.viewProjMatrix, viewportSize: size),
                          point.z >= 0, point.z <= 1, point.x > -60, point.y > -60, point.x < size.x + 60, point.y < size.y + 60 else { return nil }
                    return (item, point)
                }
                let boxes = seen.map { (center: SIMD2($0.point.x - aside, $0.point.y), size: FaceSlider.size($0.item.control)) }
                // While they are arranged, each stays under the pointer.
                let places = editor.shapes.arrangesSliders ? boxes.map(\.center) : Self.apart(boxes, in: size)
                ZStack {
                    ForEach(Array(seen.enumerated()), id: \.element.item.id) { i, slider in
                        FaceSlider(editor: editor, item: slider.item, matrix: camera.viewProjMatrix, depth: slider.point.z, canvas: size)
                            .position(x: places[i].x, y: places[i].y)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .clipped()
        .accessibilityElement(children: .contain).accessibilityLabel("Face Sliders")
        .accessibilityIdentifier("macpoly.viewport.faceSliders")
    }

    /// Sliders keep their size when a face is far away, so they make room for each other upward and downward, and stay inside the canvas.
    static func apart(_ boxes: [(center: SIMD2<Double>, size: SIMD2<Double>)], in canvas: SIMD2<Double>) -> [SIMD2<Double>] {
        var places = boxes.map(\.center)
        guard boxes.count <= 48 else { return places }
        let gap = 6.0, order = boxes.indices.sorted { (places[$0].y, $0) < (places[$1].y, $1) }
        for _ in 0..<80 {
            var moved = false
            for (n, a) in order.enumerated() {
                for b in order[(n + 1)...] where abs(places[a].x - places[b].x) < (boxes[a].size.x + boxes[b].size.x) / 2 {
                    let short = (boxes[a].size.y + boxes[b].size.y) / 2 + gap - (places[b].y - places[a].y)
                    if short > 0.5 { places[a].y -= short / 2; places[b].y += short / 2; moved = true }
                }
            }
            for i in order {
                let half = boxes[i].size.y / 2 + gap, y = max(half, min(max(half, canvas.y - half), places[i].y))
                if abs(y - places[i].y) > 0.5 { moved = true }
                places[i].y = y
            }
            if !moved { break }
        }
        return places
    }

    /// How far all sliders step to the left, so that none is hidden behind the view controls in the corner.
    private static func aside(_ shown: [ShapeKeyTool.Shown], _ editor: DocumentEditorState, _ matrix: simd_double4x4, _ size: SIMD2<Double>) -> Double {
        let wide = size.x >= 800 && size.y >= 560
        let edge = size.x - (wide ? 128 : 78) - 18, bottom = wide ? 256.0 : 182
        return shown.reduce(0) { most, item in
            guard let p = CameraMath.project(worldPoint: editor.shapes.place(item, editor: editor), viewProjection: matrix, viewportSize: size),
                  p.z >= 0, p.z <= 1, p.x < size.x + 60, p.y > -60, p.y - 50 < bottom else { return most }
            let sideways = item.control.reach.x, half = max(30, 9 + 16 * (sideways.upperBound - sideways.lowerBound))
            return max(most, p.x + half - edge)
        }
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

    /// The room a slider takes on the canvas, with its name.
    static func size(_ control: FaceControl) -> SIMD2<Double> {
        let x = control.reach.x, y = control.reach.y
        return [max(18 + half * (x.upperBound - x.lowerBound), 12 + 6.2 * Double(control.name.count)), 18 + half * (y.upperBound - y.lowerBound) + 20]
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
        .help(tool.arrangesSliders ? "Drag to another place" : "Drag to move the face. Double-click to reset")
        .accessibilityElement(children: .contain)
        .accessibilityRepresentation {
            VStack {
                if tall { axis("\(item.control.name)", reach.y, value.y) { SIMD2(value.x, $0) } }
                if wide { axis(tall ? "\(item.control.name), sideways" : item.control.name, reach.x, value.x) { SIMD2($0, value.y) } }
                Button("Key \(item.control.name)") { tool.move(item, to: value, key: true, editor: editor) }
            }
        }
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
