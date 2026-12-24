import SwiftUI
import simd
import PolyCore
import PolyEvaluation

@MainActor @Observable
final class GroomTool {
    struct PlantSettings {
        var length = 0.15
        var radius = 0.002
        var segments = 4
    }

    private struct Stroke {
        let host: ObjectID
        let revision: UInt64
        let surface: MeshHandle
        let index: MeshSurfaceIndex
        let inverse: simd_double4x4
        let brush: GroomBrush
        let plant: PlantSettings?
        var hit: SurfaceHit?
        var samples: [SculptSample] = []
    }
    var brush = GroomBrush()
    var planting = false
    var settings = PlantSettings()
    var activeHost: ObjectID?
    private var stroke: Stroke?
    var drawing: Bool { stroke != nil }

    func cancel() { stroke = nil }

    func begin(editor: DocumentEditorState) {
        cancel()
        guard let host = activeHost, host == editor.selection.activeObjectID, let groom = editor.snapshot.grooms[host],
              planting || !groom.guides.isEmpty,
              !editor.hasActivePreview, !editor.snapshot.effectiveLocked(objectID: host),
              let packet = editor.currentPacket, packet.documentRevision == editor.snapshot.revision,
              let instance = packet.instances.first(where: { $0.objectID == host }), !instance.hasInvalidModifier,
              let mesh = packet.meshes[instance.contentKey]?.meshHandle else { return }
        do {
            stroke = Stroke(host: host, revision: editor.snapshot.revision, surface: mesh,
                index: try mesh.makeSurfaceIndex().get(), inverse: instance.worldMatrix.inverse, brush: brush,
                plant: planting ? settings : nil)
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    func sample(origin: SIMD3<Double>, direction: SIMD3<Double>, pressure: Double, tilt: SIMD2<Double>) {
        guard let inverse = stroke?.inverse, let direction = inverse.transformDirection(direction).normalized(),
              let hit = stroke?.index.raycast(origin: inverse.transformPoint(origin), direction: direction) else { return }
        if stroke?.plant != nil {
            // A click, including any pointer jitter before mouse-up, creates one root.
            if stroke?.hit == nil { stroke?.hit = hit }
            return
        }
        let delta = hit.point - (stroke?.samples.last?.position ?? hit.point)
        stroke?.samples.append(SculptSample(position: hit.point, normal: hit.normal,
            pressure: min(1, max(0, pressure)), tilt: tilt, delta: delta))
    }

    func finish(editor: DocumentEditorState) {
        defer { cancel() }
        guard let stroke, editor.snapshot.revision == stroke.revision,
              editor.selection.activeObjectID == stroke.host, let groom = editor.snapshot.grooms[stroke.host] else { return }
        do {
            let updated: GroomResource
            if let settings = stroke.plant {
                guard let hit = stroke.hit else { return }
                updated = try groom.planting(on: stroke.surface, hits: [hit], length: settings.length,
                                             radius: settings.radius, segments: settings.segments)
            } else {
                guard !stroke.samples.isEmpty else { return }
                updated = try groom.applying(stroke.brush, samples: stroke.samples, on: stroke.surface)
            }
            if updated != groom { editor.commit(.setGroom(objectID: stroke.host, groom: updated)) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}

struct GroomInspector: View {
    @Bindable var editor: DocumentEditorState
    let host: ObjectID
    @State private var count = 256
    @State private var distance = 0.02
    @State private var report = ""
    private var groom: GroomResource? { editor.snapshot.grooms[host] }

    private func update(_ make: (MeshHandle) throws -> GroomResource) {
        do {
            guard let packet = editor.currentPacket, packet.documentRevision == editor.snapshot.revision,
                  let instance = packet.instances.first(where: { $0.objectID == host }), !instance.hasInvalidModifier,
                  let mesh = packet.meshes[instance.contentKey]?.meshHandle else { throw GroomError.noSurface }
            let updated = try make(mesh)
            if editor.commit(.setGroom(objectID: host, groom: updated)) { editor.groomTool.cancel() }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func mode(_ plant: Bool) -> Binding<Bool> {
        let tool = editor.groomTool
        return Binding(get: { tool.activeHost == host && tool.planting == plant }, set: { enabled in
            tool.cancel()
            tool.activeHost = enabled ? host : nil
            tool.planting = plant
        })
    }

    @ViewBuilder
    private func newGuides(_ existing: GroomResource?) -> some View {
        @Bindable var tool = editor.groomTool
        TextField("Length (m)", value: $tool.settings.length, format: .number)
        TextField("Root radius (m)", value: $tool.settings.radius, format: .number)
        Stepper("Segments  \(tool.settings.segments)", value: $tool.settings.segments, in: 1...32)
        if existing != nil {
            Toggle("Plant in viewport", isOn: mode(true))
                .accessibilityIdentifier("macpoly.groom.plant")
            if tool.activeHost == host && tool.planting {
                Text("Click the surface in Object mode to plant one guide. Press Esc before release to cancel.").font(.caption)
            }
        }
        HStack {
            TextField("Guides", value: $count, format: .number)
            Button(existing == nil ? "Bind guides" : "Add guides") {
                let settings = tool.settings
                update { mesh in
                    let layer = try existing ?? GroomResource.empty(on: mesh)
                    return try layer.addingGuides(on: mesh, count: count, length: settings.length,
                                                  radius: settings.radius, segments: settings.segments)
                }
            }
            .accessibilityIdentifier("macpoly.groom.addGuides")
        }
    }

    /// Settings of the finished hair. The guides stay as they were combed, so each can be changed at any time.
    @ViewBuilder private func look(_ groom: GroomResource) -> some View {
        amount("Extra Hairs", Double(groom.children), 0...16, { "\(Int($0.rounded()))" }) { try $0.configured(children: Int($1.rounded()), clump: $0.clump, materialSlot: $0.materialSlot) }
        amount("Clump", Double(groom.clump)) { try $0.configured(children: $0.children, clump: Float($1), materialSlot: $0.materialSlot) }
        shape("Curl", \.curl, groom)
        shape("Frizz", \.frizz, groom)
        shape("Braid", \.braid, groom)
        if groom.shape.braid > 0, groom.children < 5 { StudioHint("A braid needs at least 5 extra hairs for each guide.") }
        let slots = editor.snapshot.objects[host]?.kind.meshData?.materialSlots.count ?? 0
        if slots > 1 {
            Stepper("Material slot  \(groom.materialSlot + 1)", value: Binding(get: { Int(groom.materialSlot) }, set: { slot in
                change { try $0.configured(children: $0.children, clump: $0.clump, materialSlot: UInt32(slot)) }
            }), in: 0...(slots - 1))
        }
    }

    private func shape(_ title: String, _ part: WritableKeyPath<GroomShape, Float>, _ groom: GroomResource) -> some View {
        amount(title, Double(groom.shape[keyPath: part])) { groom, value in
            var shape = groom.shape
            shape[keyPath: part] = Float(value)
            return try groom.configured(children: groom.children, clump: groom.clump, materialSlot: groom.materialSlot, shape: shape)
        }
    }

    private func amount(_ title: String, _ value: Double, _ range: ClosedRange<Double> = 0...1, _ format: @escaping (Double) -> String = { "\(Int(($0 * 100).rounded()))%" },
                        _ make: @escaping (GroomResource, Double) throws -> GroomResource) -> some View {
        StudioSlider(title: title, value: value, range: range, dragging: { editor.sharing.drag($0, in: editor) }, format: format) { value in change { try make($0, value) } }
    }

    private func change(_ make: (GroomResource) throws -> GroomResource) {
        guard let old = editor.committedSnapshot.grooms[host] else { return }
        do {
            let next = try make(old)
            if next != groom { _ = editor.sharing.run(.setGroom(objectID: host, groom: next), in: editor) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    var body: some View {
        @Bindable var tool = editor.groomTool
        StudioSection("Hair and Fur", systemImage: "comb") {
            VStack(alignment: .leading, spacing: 6) {
                if let groom {
                    Text("\(groom.guides.count) guides · \(groom.segmentCount) segments").font(.caption)
                    if groom.guides.isEmpty {
                        Text("Plant individual guides or add a batch to this surface.").font(.caption)
                        newGuides(groom)
                    } else {
                        DisclosureGroup("Add guides") { newGuides(groom) }
                    }
                    Toggle("Brush in viewport", isOn: mode(false))
                        .disabled(groom.guides.isEmpty)
                    if tool.activeHost == host && !tool.planting && !groom.guides.isEmpty {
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
                    look(groom)
                    if !groom.guides.isEmpty {
                        TextField("Rebind limit (m)", value: $distance, format: .number)
                    }
                    HStack {
                        Button("Rebind") {
                            update { mesh in
                                let value = try groom.rebound(to: mesh, maxDistance: distance)
                                report = String(format: "Drift %.4f mm mean, %.4f mm max", value.meanDistance * 1000, value.maximumDistance * 1000)
                                return value.groom
                            }
                        }
                        .disabled(groom.guides.isEmpty)
                        Button("Remove", role: .destructive) {
                            tool.cancel()
                            tool.activeHost = nil
                            editor.commit(.setGroom(objectID: host, groom: nil))
                        }
                    }
                    if !report.isEmpty { Text(report).font(.caption) }
                } else {
                    Button("Create empty groom") {
                        update { try GroomResource.empty(on: $0) }
                    }
                    .accessibilityIdentifier("macpoly.groom.createEmpty")
                    newGuides(nil)
                }
            }
            .controlSize(.small)
            .disabled(editor.snapshot.effectiveLocked(objectID: host))
            .onChange(of: groom?.contentHash, initial: true) {
                if tool.activeHost == host && (groom == nil || (groom?.guides.isEmpty == true && !tool.planting)) {
                    tool.cancel()
                    tool.activeHost = nil
                }
                if groom?.guides.isEmpty != false { report = "" }
            }
        }
    }
}
