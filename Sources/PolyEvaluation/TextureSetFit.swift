import Foundation
import PolyCore
import PolyGeometry

/// An object that cannot share one material with the others that were chosen.
public struct TextureSetMisfit: Sendable, Equatable {
    public let id: ObjectID
    public let name: String
    /// A few words, such as "another clear coat".
    public let reason: String
}

/// What combining some objects would make.
public struct TextureSetPlan: Sendable, Equatable {
    /// Objects that cannot join at all.
    public var misfits = [TextureSetMisfit]()
    /// Number of materials that the others need.
    public var sets = 0
    /// Why there is more than one, such as "clear coat and transparency".
    public var differences = ""

    public init() {}
}

public extension TextureSetMaker {
    /// Everything that keeps `ids` from being combined, all at once. See `plan`.
    static func misfits(_ ids: [ObjectID], moves: Bool = true, splits: Bool = true, in snapshot: DocumentSnapshot) -> [TextureSetMisfit] {
        plan(ids, moves: moves, splits: splits, in: snapshot).misfits
    }

    /// Objects with the same mesh stay or leave together, because they get the same new UV map.
    /// Misfits that leave only because of another one come last.
    /// - Parameters:
    ///   - moves: Whether the meshes get a new UV map, which more kinds of objects do not allow.
    ///   - splits: Whether objects whose materials cannot be one get a set of their own. Otherwise the largest group that fits together stays.
    static func plan(_ ids: [ObjectID], moves: Bool = true, splits: Bool = true, in snapshot: DocumentSnapshot) -> TextureSetPlan {
        struct Unit { var ids = [ObjectID](), reasons = [ObjectID: String](), values = [ObjectID: [[[Double]]]]() }
        var units = [Unit](), index = [MeshID: Int](), looks = [MaterialID?: Look](), slots = [MeshID: [Int]]()
        var seen = Set<ObjectID>()
        for id in ids where seen.insert(id).inserted {
            guard let object = snapshot.objects[id] else { continue }
            guard let data = object.kind.meshData else {
                units.append(Unit(ids: [id], reasons: [id: "not a mesh"]))
                continue
            }
            let number = index[data.meshID] ?? units.count
            if number == units.count { units.append(Unit()) }
            index[data.meshID] = number
            units[number].ids.append(id)
            let used = slots[data.meshID] ?? snapshot.meshes[data.meshID].map { mesh in
                withExtendedLifetime(mesh) { Set(mesh.faces.map { Int($0.materialSlot) }).sorted() }
            } ?? []
            slots[data.meshID] = used
            if let reason = obstacle(object, data, faces: !used.isEmpty, moves: moves, in: snapshot) {
                units[number].reasons[id] = reason
                continue
            }
            for slot in used {
                let key = data.materialSlots.indices.contains(slot) ? data.materialSlots[slot] : nil
                let look = looks[key] ?? Look(key.flatMap { snapshot.materials[$0] }, images: snapshot.images)
                looks[key] = look
                switch look {
                case .bad(let reason): units[number].reasons[id] = reason
                case .fine(let values):
                    let present = units[number].values[id] ?? []
                    guard !present.contains(values) else { continue }
                    if let first = present.first, !splits { units[number].reasons[id] = "materials with a different \(Look.differences(first, values))" } else {
                        units[number].values[id] = present + [values]
                    }
                }
            }
        }
        // Copies that look different could not stay together, so they do not count unless there is nothing else.
        func largest(_ units: [Unit]) -> [[Double]]? {
            let all = units.filter(\.reasons.isEmpty).flatMap { unit in unit.ids.compactMap { unit.values[$0]?.first } }
            let sizes = Dictionary(all.map { ($0, 1) }, uniquingKeysWith: +), most = sizes.values.max()
            return all.first { sizes[$0] == most }
        }
        let kept = largest(units.filter { Set($0.values.values).count == 1 }) ?? largest(units)
        var causes = [TextureSetMisfit](), followers = [TextureSetMisfit]()
        for unit in units {
            var reasons = unit.reasons
            for id in unit.ids where reasons[id] == nil {
                if !splits, let kept, let values = unit.values[id]?.first, values != kept { reasons[id] = "another \(Look.differences(kept, values))" }
            }
            guard let first = unit.ids.first(where: { reasons[$0] != nil }) else { continue }
            for id in unit.ids {
                let name = snapshot.objects[id]?.name ?? ""
                if let reason = reasons[id] { causes.append(TextureSetMisfit(id: id, name: name, reason: reason)) } else {
                    followers.append(TextureSetMisfit(id: id, name: name, reason: "the same mesh as ‘\(snapshot.objects[first]?.name ?? "")’"))
                }
            }
        }
        var plan = TextureSetPlan(), different = [[[Double]]]()
        plan.misfits = causes + followers
        let out = Set(plan.misfits.map(\.id))
        for unit in units { for id in unit.ids where !out.contains(id) { for values in unit.values[id] ?? [] where !different.contains(values) { different.append(values) } } }
        plan.sets = different.count
        plan.differences = Look.differences(among: different)
        return plan
    }

    /// Parts whose materials can become one, in the order of the first of each group. A mesh with several kinds of materials is cut into one part for each.
    /// - Parameters:
    ///   - moves: Whether the meshes get a new UV map. Otherwise a cut part keeps the whole mesh and only looks at its own faces.
    ///   - blends: For a part with one kind of material, whether its image will be see-through, when that does not depend on its material.
    internal static func groups(_ parts: [TextureSetPart], _ coordinates: [[SIMD2<Float>]], moves: Bool = true, images: [ImageID: ImageResource],
                                blends: (TextureSetPart) -> Bool? = { _ in nil }) throws -> [[(part: TextureSetPart, uv: [SIMD2<Float>])]] {
        var order = [[[Double]]](), groups = [[[Double]]: [(part: TextureSetPart, uv: [SIMD2<Float>])]](), looks = [MaterialID?: Look]()
        for (part, uv) in zip(parts, coordinates) {
            var kinds = [(values: [[Double]], slots: [Int])]()
            for slot in part.slots {
                let key = part.look(slot), look = looks[key] ?? Look(part.materials[slot], images: images)
                looks[key] = look
                // What cannot be drawn was refused before, or does not matter because everything comes from a detailed model.
                let values: [[Double]] = if case .fine(let found) = look { found } else { Look.plain }
                if let i = kinds.firstIndex(where: { $0.values == values }) { kinds[i].slots.append(slot) } else { kinds.append((values, [slot])) }
            }
            if kinds.count == 1, let blends = blends(part) { kinds[0].values[kinds[0].values.count - 1] = Look.transparency(blends) }
            for (number, kind) in kinds.enumerated() {
                if groups[kind.values] == nil { order.append(kind.values) }
                groups[kind.values, default: []].append(kinds.count == 1 ? (part, uv) : try TextureSetLayout.cut(part, uv: uv, slots: kind.slots, number: number, of: kinds.count, moves: moves))
            }
        }
        return order.compactMap { groups[$0] }
    }

    private enum Look {
        case fine([[Double]]), bad(String)

        init(_ original: MaterialResource?, images: [ImageID: ImageResource]) {
            do {
                var material = try SurfaceSource.check(original, images: images, purpose: "add it to the texture set", patterns: true)
                if material.shaderGraph?.program != nil { material = try MaterialIR.compile(material: material).resolvedMaterial(from: material) }
                self = .fine(Self.traits(material).map(\.value))
            } catch {
                let broken = original?.referencedImageIDs.contains { images[$0].map { $0.isMissingOrCorrupt || $0.format == .hdr } ?? true } ?? false
                self = .bad(original?.realSize != nil ? "a material that keeps its real size" : broken ? "a missing, damaged or HDR image" : "a material that cannot be drawn into images")
            }
        }

        private static func traits(_ material: MaterialResource) -> [(name: String, value: [Double])] {
            SurfaceLook.traits(material) + [("transparency", transparency(material.alphaMode == .blend))]
        }

        static func transparency(_ blends: Bool) -> [Double] { blends ? [1] : [] }
        static var plain: [[Double]] { traits(MaterialResource(name: "")).map(\.value) }

        static func differences(_ a: [[Double]], _ b: [[Double]]) -> String { differences(among: [a, b]) }

        static func differences(among all: [[[Double]]]) -> String {
            guard let first = all.first else { return "" }
            let names = traits(MaterialResource(name: "")).map(\.name).enumerated().filter { i, _ in all.contains { $0[i] != first[i] } }.map(\.element)
            return names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    internal static func obstacle(_ object: SceneObject, _ data: MeshObjectData, faces: Bool, moves: Bool, in snapshot: DocumentSnapshot) -> String? {
        if snapshot.effectiveLocked(objectID: object.id) { return "locked" }
        if snapshot.grooms[object.id] != nil { return "hair" }
        if moves, snapshot.geometrySources[data.meshID] != nil { return "not a mesh yet" }
        if moves, data.geometryGraph != nil { return "geometry nodes" }
        return faces ? nil : "no faces"
    }

    internal static func refusal(_ misfits: [TextureSetMisfit]) -> PolyCoreError {
        let names = misfits.prefix(12).map { "‘\($0.name)’ (\($0.reason))" }.joined(separator: ", ")
        let more = misfits.count > 12 ? " and \(misfits.count - 12) more" : ""
        return .invalidOperation(misfits.count == 1
            ? "\(names) does not fit with the others in one material. Leave it out, or change it first."
            : "\(names)\(more) do not fit with the others in one material. Leave them out, or change them first.")
    }
}
