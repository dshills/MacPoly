import Foundation
import PolyCore
import simd

/// Baked textures or baked light whose model changed afterwards.
public struct OldBake: Sendable, Identifiable {
    public enum Work: Sendable, Equatable {
        case light([ObjectID], LightBakeSettings)
        case detail([DetailPair], DetailBakeSettings)
    }

    public enum Reason: String, Sendable, CaseIterable {
        /// The object that shows the bake has another form or UV map.
        case shape
        /// A detailed model has another form or stands elsewhere.
        case detail
        /// The object stands elsewhere, so other light falls on it.
        case place
        case lamps
    }

    /// The first material that shows it.
    public let id: MaterialID
    public let materialIDs: [MaterialID]
    public let isLight: Bool
    /// The objects that no longer fit, among those that were asked for.
    public let objectIDs: [ObjectID]
    public let reasons: Set<Reason>
    /// Makes it again with the same settings. Nil when a detailed model is no longer in the project.
    public let again: Work?

    /// What happened. Empty for a bake that still fits.
    public var message: String {
        let cause = reasons.contains(.shape) ? "The model changed" : reasons.contains(.detail) ? "The detailed model changed"
            : reasons.contains(.place) ? "The model was moved" : reasons.contains(.lamps) ? "The lamps or the sky changed" : nil
        return [cause.map { $0 + (isLight ? " after its light was baked." : " after its textures were baked.") },
                again == nil ? "Its detailed model is no longer in the project, so it cannot be baked again." : nil].compactMap { $0 }.joined(separator: " ")
    }

    /// Looks at the bakes of `ids`, or of every object. Evaluates meshes, so call it away from the main thread.
    /// - Parameters:
    ///   - light: Only baked light, or only textures from detailed models. Nil looks at both.
    ///   - current: Also lists bakes that still fit, without a reason, to make them again.
    public static func find(_ ids: [ObjectID]? = nil, light only: Bool? = nil, current: Bool = false, in snapshot: DocumentSnapshot,
                            evaluator: SceneEvaluator = SceneEvaluator(particles: .hidden)) -> [OldBake] {
        let asked = ids.map(Set.init)
        var marks = BakeMarks(snapshot, evaluator: evaluator), found = [OldBake]()
        func shows(_ id: ObjectID, _ materials: Set<MaterialID>) -> Bool {
            snapshot.objects[id]?.kind.meshData?.materialSlots.contains { $0.map(materials.contains) == true } == true
        }
        var lights = [ImageID: [MaterialID]]()
        if only != false { for (id, material) in snapshot.materials { if let light = material.bakedLight, light.record != nil { lights[light.texture.imageID, default: []].append(id) } } }
        for materials in lights.values.map({ $0.sorted() }) {
            guard let first = materials.first, let light = snapshot.materials[first]?.bakedLight, let record = light.record, case .light(let settings) = record.recipe else { continue }
            let present = record.parts.filter { shows($0.low.object, Set(materials)) }
            var old = [ObjectID](), reasons = Set<Reason>()
            let lamps = record.lamps != nil && present.contains { asked?.contains($0.low.object) ?? true } && record.lamps != snapshot.lampMark
            for part in present where asked?.contains(part.low.object) ?? true {
                // Copies of a mesh can hold their light in different maps, so each object is asked for its own.
                let layer = snapshot.objects[part.low.object]?.kind.meshData?.materialSlots.lazy.compactMap { $0 }.filter(materials.contains)
                    .compactMap { snapshot.materials[$0]?.bakedLight?.texture.uvLayerID }.first
                guard let now = marks.light(part.low.object, layer: layer) else { continue }
                if now.shape != part.low.shape { reasons.insert(.shape) } else if !part.low.matches(now) { reasons.insert(.place) } else if !lamps && !current { continue }
                old.append(part.low.object)
            }
            if lamps { reasons.insert(.lamps) }
            if !old.isEmpty {
                found.append(OldBake(id: first, materialIDs: materials, isLight: true, objectIDs: old, reasons: reasons, again: .light(present.map(\.low.object), settings)))
            }
        }
        // The sets of one bake have the same record and are made again together.
        var details = [BakeRecord: [MaterialID]]()
        if only != true { for (id, material) in snapshot.materials { if let record = material.detailBake { details[record, default: []].append(id) } } }
        for (record, materials) in details.mapValues({ $0.sorted() }) {
            guard case .detail(var settings) = record.recipe else { continue }
            let present = record.parts.filter { shows($0.low.object, Set(materials)) }
            // The first set gives the bake its name.
            guard let id = present.lazy.compactMap({ part in snapshot.objects[part.low.object]?.kind.meshData?.materialSlots.lazy.compactMap { $0 }.first { materials.contains($0) } }).first,
                  let material = snapshot.materials[id] else { continue }
            var old = [ObjectID](), reasons = Set<Reason>()
            for part in present where asked?.contains(part.low.object) ?? true {
                guard let now = marks.detail(part.low.object, high: part.high.map(\.object).filter { snapshot.objects[$0] != nil }, material: material) else { continue }
                let shape = now.low.shape != part.low.shape
                let detail = now.high.contains { one in part.high.contains { $0.object == one.object && !$0.matches(one) } }
                guard shape || detail || current else { continue }
                old.append(part.low.object)
                if shape { reasons.insert(.shape) }
                if detail { reasons.insert(.detail) }
            }
            guard !old.isEmpty else { continue }
            // The material may have another name by now. With its own, it is updated instead of made twice.
            settings.name = material.name
            let whole = present.allSatisfy { $0.high.allSatisfy { snapshot.objects[$0.object]?.kind.meshData != nil } }
            found.append(OldBake(id: id, materialIDs: materials, isLight: false, objectIDs: old, reasons: reasons,
                                 again: whole ? .detail(present.map { DetailPair(low: $0.low.object, high: $0.high.map(\.object)) }, settings) : nil))
        }
        return found.sorted { ($0.isLight ? 1 : 0, $0.id) < ($1.isLight ? 1 : 0, $1.id) }
    }

    /// Keeps the bake as it is and stops comparing it.
    public static func keeping(_ old: OldBake, in snapshot: DocumentSnapshot) -> DocumentCommand {
        .batch(commands: old.materialIDs.compactMap { id in
            guard var material = snapshot.materials[id] else { return nil }
            if old.isLight { material.bakedLight?.record = nil } else { material.detailBake = nil }
            return .updateMaterial(material: material)
        }, label: "Keep Bake")
    }
}

/// Writes down how models look now, each only once.
struct BakeMarks {
    private let snapshot: DocumentSnapshot
    private let evaluator: SceneEvaluator
    private var meshes = [ObjectID: MeshHandle]()
    private var plain = [ObjectID: String]()

    init(_ snapshot: DocumentSnapshot, evaluator: SceneEvaluator) {
        self.snapshot = snapshot
        self.evaluator = evaluator
    }

    private mutating func mesh(_ id: ObjectID) -> MeshHandle? {
        if let known = meshes[id] { return known }
        let made = try? SurfaceWearBaker.surface(of: id, in: snapshot, evaluator: evaluator)
        meshes[id] = made
        return made
    }

    mutating func light(_ id: ObjectID, layer: UInt32?) -> BakeRecord.Source? {
        guard let mesh = mesh(id) else { return nil }
        return .init(object: id, shape: BakeRecord.shape(of: mesh, uvLayer: layer ?? mesh.renderUVLayerID), place: BakeRecord.rows(snapshot.worldMatrix(objectID: id)))
    }

    mutating func detail(_ low: ObjectID, high: [ObjectID], material: MaterialResource) -> BakeRecord.Part? {
        guard let mesh = mesh(low) else { return nil }
        let layer = [material.baseColorTexture, material.normalTexture, material.metallicRoughnessTexture, material.emissiveTexture].lazy.compactMap { $0?.uvLayerID }.first
        let back = snapshot.worldMatrix(objectID: low).inverse
        var part = BakeRecord.Part(low: .init(object: low, shape: BakeRecord.shape(of: mesh, uvLayer: layer ?? mesh.renderUVLayerID), place: []))
        for id in high {
            if plain[id] == nil { plain[id] = self.mesh(id).map { BakeRecord.shape(of: $0, uvLayer: nil) } }
            guard let shape = plain[id] else { continue }
            let place = BakeRecord.rows(back * snapshot.worldMatrix(objectID: id))
            // An object that is scaled to nothing has no place to compare.
            part.high.append(.init(object: id, shape: shape, place: place.allSatisfy(\.isFinite) ? place : []))
        }
        return part
    }
}
