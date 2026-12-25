import PolyCore
import PolyEvaluation
import simd
import SwiftUI

extension LightHandleLayout {
    func label(_ part: Part) -> String {
        switch (part, light.kind) {
        case (.size, .directional): light.shaping.sunAngleDegrees == 0 ? "Hard shadows" : String(format: "Sun %.1f° wide", light.shaping.sunAngleDegrees)
        case (.size, _): light.shaping.sourceRadius == 0 ? "Hard shadows" : "\(LightSection.length(light.shaping.sourceRadius * 2)) wide"
        case (.cone, .spot(_, let outer)): "Cone \(Int(outer.rounded()))°"
        case (.fade, .spot(let inner, let outer)): "Edge fade \(outer > 0 ? Int(((1 - inner / outer) * 100).rounded()) : 0)%"
        case (.width, .area(let width, _)): "\(LightSection.length(width)) wide"
        case (.height, .area(_, let height)): "\(LightSection.length(height)) high"
        case (.reach, _): light.range.map { "Reaches \(LightSection.length($0))" } ?? "Reaches everywhere"
        default: ""
        }
    }
}

/// Drags the size, angle and reach of the selected light on the canvas. One drag is one undo step.
struct LightHandlesOverlay: View {
    let editor: DocumentEditorState
    @State private var active: (part: LightHandleLayout.Part, offset: SIMD2<Double>, start: LightHandleLayout)?
    @State private var hovered: LightHandleLayout.Part?
    @Environment(\.studioColors) private var colors

    private var selected: (id: ObjectID, light: LightData)? {
        guard editor.selection.mode == .object, editor.selection.selectedObjectIDs.count == 1, let id = editor.selection.selectedObjectIDs.first,
              case .light(let light)? = editor.snapshot.objects[id]?.kind, !editor.snapshot.effectiveLocked(objectID: id),
              editor.snapshot.effectiveViewportVisible(objectID: id), editor.activeGizmoDrag == nil, editor.modalSession == nil,
              active != nil || !editor.hasActivePreview else { return nil }
        return (id, light)
    }

    var body: some View {
        GeometryReader { space in
            if let (id, light) = selected, let packet = editor.currentPacket, let world = packet.worldMatrices[id],
               let layout = LightHandleLayout(light: light, world: world, camera: packet.activeCamera, viewport: SIMD2(space.size.width, space.size.height)) {
                Canvas { context, _ in
                    for (points, dashed) in layout.outlines where points.count > 1 {
                        var path = Path()
                        path.addLines(points.map { CGPoint(x: $0.x, y: $0.y) })
                        let style = StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: dashed ? [4, 5] : [])
                        context.stroke(path, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, dash: dashed ? [4, 5] : []))
                        context.stroke(path, with: .color(Color(red: 1, green: 0.86, blue: 0.5).opacity(dashed ? 0.75 : 0.95)), style: style)
                    }
                }
                .allowsHitTesting(false)
                ForEach(LightHandleLayout.Part.allCases, id: \.self) { part in
                    if let place = layout.position(part) { handle(part, at: place, id: id, layout: layout) }
                }
            }
        }
    }

    private func handle(_ part: LightHandleLayout.Part, at place: SIMD2<Double>, id: ObjectID, layout: LightHandleLayout) -> some View {
        let lit = active?.part == part || (active == nil && hovered == part)
        return Circle().fill(lit ? colors.accent : .white)
            .overlay(Circle().strokeBorder(.black.opacity(0.55), lineWidth: 1))
            .frame(width: lit ? 13 : 10, height: lit ? 13 : 10)
            .frame(width: 24, height: 24).contentShape(Circle())
            .overlay(alignment: .top) {
                if lit {
                    Text(layout.label(part)).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white).fixedSize()
                        .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.72), in: Capsule())
                        .offset(y: -23).allowsHitTesting(false)
                }
            }
            .position(x: place.x, y: place.y)
            .onHover { inside in hovered = inside ? part : hovered == part ? nil : hovered }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("lights")).onChanged { drag in
                if active == nil {
                    guard editor.beginLightPreview() else { return }
                    active = (part, place - SIMD2(drag.startLocation.x, drag.startLocation.y), layout)
                }
                guard let active, let next = active.start.dragging(active.part, to: SIMD2(drag.location.x, drag.location.y) + active.offset) else { return }
                editor.updateLightPreview(id, next)
            }.onEnded { _ in
                guard active != nil else { return }
                active = nil
                editor.endLightPreview()
            })
            .simultaneousGesture(TapGesture(count: 2).onEnded { reset(part, id: id, light: layout.light) })
            .help(part == .reach ? "Drag to set how far the light goes. Double-click for no limit." : "Drag to change. The number shows the size.")
            .accessibilityLabel(layout.label(part))
            .accessibilityIdentifier("macpoly.light.handle.\(part.rawValue)")
    }

    /// Double-clicking takes the limit off the reach, and makes shadows hard again.
    private func reset(_ part: LightHandleLayout.Part, id: ObjectID, light: LightData) {
        var next = light
        switch part {
        case .reach: next.range = nil
        case .size: next.shaping.sourceRadius = 0; next.shaping.sunAngleDegrees = 0
        default: return
        }
        if next != light { _ = editor.commit(.updateLight(objectID: id, light: next)) }
    }
}
