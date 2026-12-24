import Foundation
import PolyCore
import simd

/// The surface that objects stand on, ready to be asked for heights. It is made once, and again only when the ground itself changes.
/// Moving, turning or scaling the ground changes nothing in it.
final class GroundSurface: Sendable {
    let key: String
    private let index: MeshSurfaceIndex
    private let corners: [SIMD3<Double>]

    private init(_ index: MeshSurfaceIndex, _ mesh: MeshHandle, key: String) {
        self.index = index
        self.key = key
        let box = mesh.bounds
        corners = (0..<8).map { SIMD3($0 & 1 == 0 ? box.min.x : box.max.x, $0 & 2 == 0 ? box.min.y : box.max.y, $0 & 4 == 0 ? box.min.z : box.max.z) }
    }

    // NSCache can be used from every thread.
    private nonisolated(unsafe) static let made: NSCache<NSString, GroundSurface> = {
        let cache = NSCache<NSString, GroundSurface>()
        cache.totalCostLimit = 256 << 20
        return cache
    }()

    /// Nil for objects without a surface.
    static func of(_ id: ObjectID, in snapshot: DocumentSnapshot, world: simd_double4x4, seconds: Double) -> GroundSurface? {
        guard let data = snapshot.objects[id]?.kind.meshData, let mesh = snapshot.sculpts[data.meshID]?.surface ?? snapshot.meshes[data.meshID] else { return nil }
        var own = data
        own.modifiers = shapingItself(data)
        let scene = own.modifiers.isEmpty ? nil : ModifierStackEvaluator.sceneContext(snapshot: snapshot, host: id, data: own, world: world, matrices: [id: world], seconds: seconds)
        let key = own.modifiers.isEmpty ? mesh.contentHashHex : ModifierStackEvaluator.contentKey(baseMesh: mesh, modifiers: own.modifiers, quality: .full, sceneContext: scene)
        if let known = made.object(forKey: key as NSString) { return known }
        var shape = mesh
        if !own.modifiers.isEmpty {
            let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: own.modifiers, sceneContext: scene)
            if result.isValid { shape = result.mesh }
        }
        guard case .success(let index) = shape.makeSurfaceIndex() else { return nil }
        let surface = GroundSurface(index, shape, key: key)
        made.setObject(surface, forKey: key as NSString, cost: index.estimatedMemoryBytes)
        return surface
    }

    /// The modifiers that need nothing but the ground itself. With bones, shape keys, nodes or another object in play, the ground is its plain shape,
    /// because those are only known after every object has its place.
    static func shapingItself(_ data: MeshObjectData) -> [ModifierSpec] {
        isPlain(data) ? [] : data.modifiers.filter(\.enabled)
    }

    /// True when the ground is taken without its modifiers, so that the interface can say so.
    static func isPlain(_ data: MeshObjectData) -> Bool {
        let used = data.modifiers.filter(\.enabled)
        return used.isEmpty || data.skinBinding != nil || data.geometryGraph != nil || used.contains { modifier in
            if case .particleEmitter = modifier.kind { return true }
            return !modifier.targetObjectIDs.isEmpty || modifier.reach != nil
        }
    }

    struct Hit { let height: Double, normal: SIMD3<Double> }

    /// The ground below or above a place. `headroom` passes by everything that is higher than that above the place.
    func height(at p: SIMD3<Double>, world: simd_double4x4, headroom: Double?) -> Hit? {
        let back = world.inverse
        guard back.isFinite else { return nil }
        let top = corners.map { world.transformPoint($0).y }.max()! + 1
        func look(from height: Double) -> (hit: Hit, isBelow: Bool)? {
            guard let hit = index.raycast(origin: back.transformPoint(SIMD3(p.x, height, p.z)), direction: back.transformDirection(SIMD3(0, -1, 0))) else { return nil }
            let place = world.transformPoint(hit.point), basis = back.transpose
            let normal = simd_normalize(SIMD3(simd_dot(SIMD3(basis[0].x, basis[1].x, basis[2].x), hit.normal), simd_dot(SIMD3(basis[0].y, basis[1].y, basis[2].y), hit.normal),
                                              simd_dot(SIMD3(basis[0].z, basis[1].z, basis[2].z), hit.normal)))
            return (Hit(height: place.y, normal: normal), normal.y < 0)
        }
        // A side that looks down is the inside of something solid, so the place itself is in the ground. Then its top counts.
        if let headroom, p.y + headroom < top, let found = look(from: p.y + headroom), !found.isBelow { return found.hit }
        return look(from: top)?.hit
    }
}
