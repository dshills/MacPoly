import Foundation
import PolyCore
import PolyEvaluation

/// What an object without a material looks like on the stage. Only shown, never stored or exported.
struct StageFinish: Sendable {
    let choices: [MaterialResource]
    /// Objects differ only while there are few of them, because equal neighbors draw together.
    private static let variedLimit = 1000

    static func palette(_ look: StageLook) -> StageFinish { palettes[look]! }

    private static let palettes: [StageLook: StageFinish] = Dictionary(uniqueKeysWithValues: StageLook.allCases.map { ($0, make($0)) })

    private static func make(_ look: StageLook) -> StageFinish {
        func finish(_ name: String, _ color: SIMD3<Double>, metal: Double = 0, rough: Double, coat: Double = 0) -> MaterialResource {
            var material = MaterialResource(name: name)
            material.baseColorFactor = SIMD4(color, 1)
            material.metallicFactor = metal
            material.roughnessFactor = rough
            material.clearcoatFactor = coat
            material.clearcoatRoughness = 0.12
            return material
        }
        switch look {
        case .gallery:
            return StageFinish(choices: [
                finish("Celadon Glaze", SIMD3(0.33, 0.50, 0.43), rough: 0.42, coat: 0.7),
                finish("Porcelain", SIMD3(0.80, 0.76, 0.69), rough: 0.40, coat: 0.6),
                finish("Coral Glaze", SIMD3(0.72, 0.25, 0.17), rough: 0.45, coat: 0.6),
                finish("Ink Glaze", SIMD3(0.06, 0.12, 0.24), rough: 0.38, coat: 0.8)])
        case .goldenHour:
            return StageFinish(choices: [
                finish("Terracotta", SIMD3(0.62, 0.25, 0.13), rough: 0.72),
                finish("Sandstone", SIMD3(0.74, 0.58, 0.40), rough: 0.80),
                finish("Copper", SIMD3(0.92, 0.50, 0.34), metal: 1, rough: 0.30),
                finish("Sea Slate", SIMD3(0.14, 0.27, 0.32), rough: 0.60)])
        case .showroom:
            return StageFinish(choices: [
                finish("Red Lacquer", SIMD3(0.62, 0.03, 0.03), rough: 0.34, coat: 1),
                finish("Satin Steel", SIMD3(0.62, 0.64, 0.67), metal: 1, rough: 0.28),
                finish("Pearl", SIMD3(0.82, 0.82, 0.80), rough: 0.32, coat: 1),
                finish("Midnight Lacquer", SIMD3(0.02, 0.05, 0.16), rough: 0.30, coat: 1)])
        }
    }

    /// The untouched gray that a new project assigns counts as no material.
    static func isUnpicked(_ material: MaterialResource?) -> Bool {
        guard let material else { return true }
        return material.name == "Default Material" && material == MaterialResource(id: material.id, name: material.name)
    }

    /// The same object keeps the same finish while it is edited, copied to another file or reopened.
    func material(for object: ObjectID, among count: Int) -> MaterialResource {
        guard count <= Self.variedLimit else { return choices[0] }
        let sum = object.rawValue.uuidString.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return choices[Int(sum >> 8) % choices.count]
    }
}

/// The colors of edges and corners that are not selected while a mesh is edited.
struct CageColors: Equatable {
    var edge: SIMD4<Float>
    var vertex: SIMD4<Float>

    static let plain = CageColors(edge: SIMD4(0.16, 0.17, 0.20, 0.85), vertex: SIMD4(0.12, 0.13, 0.16, 0.92))
    static let onLight = CageColors(edge: SIMD4(0.10, 0.11, 0.14, 0.50), vertex: SIMD4(0.10, 0.11, 0.14, 0.90))
    static let onDark = CageColors(edge: SIMD4(0.94, 0.95, 0.98, 0.55), vertex: SIMD4(0.94, 0.95, 0.98, 0.92))
}

extension StageFinish {
    /// Light lines on a dark material and dark lines on a light one. A picture's own brightness is not looked at.
    func cage(on instance: RenderInstance, in packet: RenderPacket) -> CageColors {
        let picked = instance.materialSlots.first.flatMap { $0 }.flatMap { packet.materials[$0] }
        let shown = Self.isUnpicked(picked) ? material(for: instance.objectID, among: packet.instances.count) : picked!
        let color = shown.baseColorFactor
        return 0.2126 * color.x + 0.7152 * color.y + 0.0722 * color.z < 0.18 ? .onDark : .onLight
    }
}

extension StageLook {
    /// Real materials for a starter scene, with identities of their own. They belong to the project and can be changed.
    public func starterMaterials() -> [MaterialResource] {
        StageFinish.palette(self).choices.map { finish in
            var material = MaterialResource(name: finish.name)
            material.baseColorFactor = finish.baseColorFactor
            material.metallicFactor = finish.metallicFactor
            material.roughnessFactor = finish.roughnessFactor
            material.clearcoatFactor = finish.clearcoatFactor
            material.clearcoatRoughness = finish.clearcoatRoughness
            return material
        }
    }
}
