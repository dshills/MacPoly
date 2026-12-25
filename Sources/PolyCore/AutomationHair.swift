import Foundation
import simd

/// The script command for hairstyles.
enum AutomationHair {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot) throws -> AutomationAuthoring.Outcome {
        guard let id = a.id else { throw AutomationError("\(a.op): 'id' is missing.") }
        guard let rig = a.skeletonID, scene.skeletons[rig] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        guard let wearer = scene.wearer(following: rig) else { throw AutomationError("\(a.op): no mesh follows this armature, so there is no head to put hair on.") }
        let old = scene.objects[id]
        if let old, old.hair == nil || old.kind.meshData?.skinBinding?.skeletonID != rig { throw AutomationError("\(a.op): 'id' must be new, or name hair of this armature that has settings.") }
        func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ text: String?, _ field: String) throws -> T? where T.RawValue == String {
            guard let text else { return nil }
            guard let found = T(rawValue: text) else { throw AutomationError("\(a.op): '\(field)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return found
        }
        var style = HairStyle.changing(old?.hair, to: try choice(HairStyle.Cut.self, a.style, "style"))
        if let finish = try choice(HairStyle.Finish.self, a.finish, "finish") { style.finish = finish }
        for (field, value) in [(\HairStyle.length, a.length), (\.volume, a.volume), (\.part, a.parting), (\.curl, a.curl), (\.mess, a.mess), (\.density, a.density)] { if let value { style[keyPath: field] = value } }
        if let seed = a.seed {
            guard seed >= 0 else { throw AutomationError("\(a.op): 'seed' must be 0 or more.") }
            style.seed = UInt64(seed)
        }
        if let color = a.color {
            guard color.count == 4 else { throw AutomationError("\(a.op): 'color' needs four numbers from 0 to 1.") }
            style.color = [color[0], color[1], color[2]]
        } else if old == nil, let own = scene.hairColor(of: wearer) { style.color = own }
        do {
            let made = try scene.hairCommand(style, on: wearer, replacing: old == nil ? nil : id, objectID: id)
            return .init(output: ["id": id.uuidString, "triangles": made.triangles], command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}

public extension HairStyle {
    /// Another cut brings its own curl, mess and part. Length, volume, color and finish stay.
    static func changing(_ old: HairStyle?, to cut: Cut?) -> HairStyle {
        guard let old else { return HairStyle(cut ?? .short) }
        if let cut, old.layers != nil { return HairStyle(cut, color: old.color, seed: old.seed) }
        guard let cut, cut != old.cut else { return old }
        return HairStyle(cut, finish: old.finish, length: old.length, volume: old.volume, color: old.color, density: old.density, seed: old.seed)
    }
}

public extension DocumentSnapshot {
    /// The color of the painted scalp of a ready character, or else the one that the palette names Hair.
    func hairColor(of wearer: ObjectID) -> SIMD3<Double>? {
        paintedHair(of: wearer).map { [$0.baseColorFactor.x, $0.baseColorFactor.y, $0.baseColorFactor.z] } ?? paletteColor(named: "Hair")
    }
}
