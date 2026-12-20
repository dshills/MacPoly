import SwiftUI
import simd
import PolyCore
import PolyEvaluation

@MainActor @Observable
final class GroomTool {
    private struct Stroke {
        let host: ObjectID
        let revision: UInt64
        let surface: MeshHandle
        let index: MeshSurfaceIndex
        let inverse: simd_double4x4
        let brush: GroomBrush
        var samples: [SculptSample] = []
    }
    var brush = GroomBrush()
    var activeHost: ObjectID?
    private var stroke: Stroke?
    var drawing: Bool { stroke != nil }

    func cancel() { stroke = nil }

    func begin(editor: DocumentEditorState) {
        cancel()
        guard let host = activeHost, host == editor.selection.activeObjectID, editor.snapshot.grooms[host] != nil,
              !editor.hasActivePreview, !editor.snapshot.effectiveLocked(objectID: host),
              let packet = editor.currentPacket,
              let instance = packet.instances.first(where: { $0.objectID == host }), !instance.hasInvalidModifier,
              let mesh = packet.meshes[instance.contentKey]?.meshHandle else { return }
        do {
            stroke = Stroke(host: host, revision: editor.snapshot.revision, surface: mesh,
                index: try mesh.makeSurfaceIndex().get(), inverse: instance.worldMatrix.inverse, brush: brush)
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    func sample(origin: SIMD3<Double>, direction: SIMD3<Double>, pressure: Double, tilt: SIMD2<Double>) {
        guard let inverse = stroke?.inverse, let direction = inverse.transformDirection(direction).normalized(),
              let hit = stroke?.index.raycast(origin: inverse.transformPoint(origin), direction: direction) else { return }
        let delta = hit.point - (stroke?.samples.last?.position ?? hit.point)
        stroke?.samples.append(SculptSample(position: hit.point, normal: hit.normal,
            pressure: min(1, max(0, pressure)), tilt: tilt, delta: delta))
    }

    func finish(editor: DocumentEditorState) {
        defer { cancel() }
        guard let stroke, !stroke.samples.isEmpty, editor.snapshot.revision == stroke.revision,
              editor.selection.activeObjectID == stroke.host, let groom = editor.snapshot.grooms[stroke.host] else { return }
        do {
            let updated = try groom.applying(stroke.brush, samples: stroke.samples, on: stroke.surface)
            if updated != groom { editor.commit(.setGroom(objectID: stroke.host, groom: updated)) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

struct GroomInspector: View {
    @Bindable var editor: DocumentEditorState
    let host: ObjectID
    @State private var count = 256
    @State private var length = 0.15
    @State private var radius = 0.002
    @State private var distance = 0.02
    @State private var children = 0
    @State private var clump: Float = 0
    @State private var slot = 0
    @State private var report = ""
    private var groom: GroomResource? { editor.snapshot.grooms[host] }

    private func update(_ make: (MeshHandle) throws -> GroomResource) {
        do {
            guard let packet = editor.currentPacket,
                  let instance = packet.instances.first(where: { $0.objectID == host }), !instance.hasInvalidModifier,
                  let mesh = packet.meshes[instance.contentKey]?.meshHandle else { throw GroomError.noSurface }
            let updated = try make(mesh)
            editor.commit(.setGroom(objectID: host, groom: updated))
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    var body: some View {
        @Bindable var tool = editor.groomTool
        DisclosureGroup("Groom") {
            VStack(alignment: .leading, spacing: 6) {
                if let groom {
                    Text("\(groom.guides.count) guides • \(groom.segmentCount) segments").font(.caption)
                    Toggle("Brush in viewport", isOn: Binding(get: { tool.activeHost == host }, set: {
                        tool.cancel()
                        tool.activeHost = $0 ? host : nil
                    }))
                    if tool.activeHost == host {
                        Picker("Brush", selection: $tool.brush.kind) {
                            ForEach(GroomBrushKind.allCases, id: \.self) { kind in Text(kind.rawValue.capitalized).tag(kind) }
                        }
                        TextField("Radius (m)", value: $tool.brush.radius, format: .number)
                        Slider(value: $tool.brush.strength, in: 0...1) { Text("Strength") }
                        HStack {
                            Toggle("Invert", isOn: $tool.brush.invert)
                            Toggle("Mirror X", isOn: $tool.brush.symmetryX)
                        }
                        Text("Drag on the surface in Object mode. Release to apply or press Esc to cancel.").font(.caption)
                    }
                    Stepper("Children  \(children)", value: $children, in: 0...16)
                    Slider(value: $clump, in: 0...1) { Text("Clump") }
                    let slots = editor.snapshot.objects[host]?.kind.meshData?.materialSlots.count ?? 0
                    if slots > 1 { Stepper("Material slot  \(slot + 1)", value: $slot, in: 0...(slots-1)) }
                    Button("Apply strand settings") {
                        update { _ in try groom.configured(children: children, clump: clump, materialSlot: UInt32(slot)) }
                    }
                    TextField("Rebind limit (m)", value: $distance, format: .number)
                    HStack {
                        Button("Rebind") {
                            update { mesh in
                                let value = try groom.rebound(to: mesh, maxDistance: distance)
                                report = String(format: "Drift %.4f mm mean, %.4f mm max", value.meanDistance * 1000, value.maximumDistance * 1000)
                                return value.groom
                            }
                        }
                        Button("Remove", role: .destructive) {
                            tool.cancel()
                            tool.activeHost = nil
                            editor.commit(.setGroom(objectID: host, groom: nil))
                        }
                    }
                    if !report.isEmpty { Text(report).font(.caption) }
                } else {
                    TextField("Guides", value: $count, format: .number)
                    TextField("Length (m)", value: $length, format: .number)
                    TextField("Root radius (m)", value: $radius, format: .number)
                    Button("Bind guides") {
                        update { try GroomResource.bind(to: $0, count: count, length: length, radius: radius) }
                    }
                }
            }
            .controlSize(.small)
            .disabled(editor.snapshot.effectiveLocked(objectID: host))
            .onChange(of: groom?.contentHash, initial: true) {
                children = groom?.children ?? 0
                clump = groom?.clump ?? 0
                slot = Int(groom?.materialSlot ?? 0)
            }
        }
    }
}
