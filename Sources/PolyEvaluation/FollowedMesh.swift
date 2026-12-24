import Foundation
import PolyCore
import PolyGeometry
import simd

/// The finished surface of a followed object, with its own modifiers, at rest and at this moment.
enum FollowedMesh {
    struct Shape: Sendable {
        let rest, posed: MeshHandle
    }

    // NSCache can be used from every thread.
    private nonisolated(unsafe) static let made: NSCache<NSString, MeshHandle> = {
        let cache = NSCache<NSString, MeshHandle>()
        cache.totalCostLimit = 256 << 20
        return cache
    }()

    /// `poses.chain` holds the objects that already wait for this one, so that a circle of followers ends at its plain meshes.
    static func shape(of id: ObjectID, manner: FollowSettings.Manner, snapshot: DocumentSnapshot, matrices: [ObjectID: simd_double4x4],
                      seconds: Double, poses: PosedMeshes) -> Shape? {
        guard let data = snapshot.objects[id]?.kind.meshData?.skippingMissingTargets(in: snapshot),
              let rest = poses.rest(id) ?? snapshot.meshes[data.meshID] else { return nil }
        let plain = Shape(rest: rest, posed: poses.posed(id) ?? rest), used = data.modifiers.filter(\.enabled)
        guard !used.isEmpty, data.geometryGraph == nil, manner != .object, !poses.chain.contains(id), let world = matrices[id] else { return plain }
        func finish(_ mesh: MeshHandle, _ modifiers: [ModifierSpec]) -> MeshHandle? {
            var own = data
            own.modifiers = modifiers
            let scene = ModifierStackEvaluator.sceneContext(snapshot: snapshot, host: id, data: own, world: world, matrices: matrices, seconds: seconds, poses: poses)
            let key = ModifierStackEvaluator.contentKey(baseMesh: mesh, modifiers: modifiers, quality: .full, sceneContext: scene) as NSString
            if let known = made.object(forKey: key) { return known }
            let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: modifiers, sceneContext: scene)
            guard result.isValid else { return nil }
            made.setObject(result.mesh, forKey: key, cost: result.mesh.estimatedMemoryBytes)
            return result.mesh
        }
        // What only moves with time or with something else is not part of the shape at rest. It stays in the list with no effect,
        // because every step may put the points in another order.
        let still = used.map { modifier in
            var calm = modifier
            switch modifier.kind.shaping { // waves of zero height would leave out the whole step
            case .follow(var s): s.strength = 0; calm.kind = .shape(.follow(s))
            case .waves(var s) where s.height != 0: s.height = 1e-12; calm.kind = .shape(.waves(s))
            default: break
            }
            return calm
        }
        // Both have to be the same points, which some modifiers cannot promise once bones move the mesh. The plain mesh always can.
        guard let calm = finish(rest, still), let moved = finish(plain.posed, used), calm.vertexCount == moved.vertexCount,
              manner != .cage || calm.vertexCount == rest.vertexCount, isAlike(calm, moved) else { return plain }
        return Shape(rest: calm, posed: moved)
    }

    /// The same faces between the same places in the list of points. Modifiers may give the points new numbers.
    private static func isAlike(_ a: MeshHandle, _ b: MeshHandle) -> Bool {
        guard a.faceCount == b.faceCount, a.cornerCount == b.cornerCount else { return false }
        defer { withExtendedLifetime((a, b)) {} }
        return zip(a.faces, b.faces).allSatisfy { $0.cornerStart == $1.cornerStart && $0.cornerCount == $1.cornerCount }
            && zip(a.corners, b.corners).allSatisfy { a.index(ofVertex: $0.vertexID) == b.index(ofVertex: $1.vertexID) }
    }
}
