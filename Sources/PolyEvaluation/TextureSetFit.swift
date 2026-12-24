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

public extension TextureSetMaker {
    /// Everything that keeps `ids` from becoming one set, all at once. The largest group that fits together stays.
    /// Objects with the same mesh stay or leave together, because they get the same new UV map.
    /// Those that leave only because of another one come last.
    /// - Parameter moves: Whether the meshes get a new UV map, which more kinds of objects do not allow.
    static func misfits(_ ids: [ObjectID], moves: Bool = true, in snapshot: DocumentSnapshot) -> [TextureSetMisfit] {
        struct Unit { var ids = [ObjectID](), reasons = [ObjectID: String](), values = [ObjectID: [[Double]]]() }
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
                    if let present = units[number].values[id], present != values {
                        units[number].reasons[id] = "materials with a different \(Look.differences(present, values))"
                    } else { units[number].values[id] = values }
                }
            }
        }
        // Copies that look different could not stay together, so they do not count unless there is nothing else.
        func largest(_ units: [Unit]) -> [[Double]]? {
            let all = units.filter(\.reasons.isEmpty).flatMap { unit in unit.ids.compactMap { unit.values[$0] } }
            let sizes = Dictionary(all.map { ($0, 1) }, uniquingKeysWith: +), most = sizes.values.max()
            return all.first { sizes[$0] == most }
        }
        let kept = largest(units.filter { Set($0.values.values).count == 1 }) ?? largest(units)
        var causes = [TextureSetMisfit](), followers = [TextureSetMisfit]()
        for unit in units {
            var reasons = unit.reasons
            for id in unit.ids where reasons[id] == nil {
                if let kept, let values = unit.values[id], values != kept { reasons[id] = "another \(Look.differences(kept, values))" }
            }
            guard let first = unit.ids.first(where: { reasons[$0] != nil }) else { continue }
            for id in unit.ids {
                let name = snapshot.objects[id]?.name ?? ""
                if let reason = reasons[id] { causes.append(TextureSetMisfit(id: id, name: name, reason: reason)) } else {
                    followers.append(TextureSetMisfit(id: id, name: name, reason: "the same mesh as ‘\(snapshot.objects[first]?.name ?? "")’"))
                }
            }
        }
        return causes + followers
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
            SurfaceLook.traits(material) + [("transparency", material.alphaMode == .blend ? [1] : [])]
        }

        static func differences(_ a: [[Double]], _ b: [[Double]]) -> String {
            let names = zip(traits(MaterialResource(name: "")).map(\.name), zip(a, b)).filter { $1.0 != $1.1 }.map(\.0)
            return names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        }
    }

    private static func obstacle(_ object: SceneObject, _ data: MeshObjectData, faces: Bool, moves: Bool, in snapshot: DocumentSnapshot) -> String? {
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
