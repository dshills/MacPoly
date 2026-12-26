import Foundation
import PolyCore

public extension SceneEvaluator {
    /// The object's surface as rendered at full detail: modifiers, multires
    /// sculpting and shape keys applied, in local space at frame 0.
    /// Throws when a modifier cannot be evaluated.
    func evaluatedMesh(objectID: ObjectID, in snapshot: DocumentSnapshot) throws -> MeshHandle {
        guard let object = snapshot.objects[objectID], let data = object.kind.meshData,
              let base = snapshot.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Choose a mesh object.")
        }
        let plain = data.modifiers.allSatisfy { !$0.enabled } && data.shapeKeys.isEmpty && data.skinBinding == nil
            && data.geometryGraph == nil && snapshot.sculpts[data.meshID] == nil
        if plain { return base }
        // The authored surface, not where cloth lies in the active clip.
        var rest = snapshot
        rest.meshMotions = [:]
        rest.meshCaches = [:]
        let packet = evaluate(snapshot: rest, frame: 0, quality: .full)
        guard let instance = packet.instances.first(where: { $0.objectID == objectID }), !instance.hasInvalidModifier,
              let mesh = packet.meshes[instance.contentKey]?.meshHandle, mesh.faceCount > 0 else {
            throw PolyCoreError.invalidOperation("'\(object.name)' has a modifier that cannot be evaluated. Fix or disable it first.")
        }
        return mesh
    }
}

/// A remesh prepared off the main thread. The optional check compares the two
/// skinned cages at the same animation frame before any modifiers are run.
public struct QuadRemeshEdit: Sendable {
    public struct PoseCheck: Sendable {
        public let frame: Int
        public let vertices: Int
        public let shapeKeys: Int
        public let correctives: Int
        public let maximumDistance: Double
    }
    public let result: QuadRemeshResult
    public let command: DocumentCommand
    public let pose: PoseCheck?

    public var summary: String {
        guard let pose else { return result.summary }
        return "\(result.summary). \(pose.vertices) points bound, \(pose.shapeKeys) shapes, \(pose.correctives) pose correctives. Frame \(pose.frame) maximum skin gap \(String(format: "%.2f", pose.maximumDistance * 1000)) mm"
    }
}

public extension SceneEvaluator {
    func prepareQuadRemesh(objectID id: ObjectID, in scene: DocumentSnapshot, settings: QuadRemeshSettings,
                           destination: QuadRemeshDestination = .newObject, transferRig: Bool = true, frame: Int = 0,
                           progress: ((Double) -> Bool)? = nil) throws -> QuadRemeshEdit {
        try destination.check(id, in: scene)
        guard let data = scene.objects[id]?.kind.meshData, let base = scene.meshes[data.meshID] else {
            throw PolyCoreError.objectNotFound(id)
        }
        let live = transferRig && destination == .newObject && data.skinBinding != nil
        let surface: MeshHandle
        if live {
            // Never bake a bent limb and then bend it again. Multires gives the
            // high-resolution rest surface, with weights still on the base cage.
            surface = scene.sculpts[data.meshID]?.surface ?? base
        } else {
            surface = destination == .replace ? base : try evaluatedMesh(objectID: id, in: scene)
        }
        let result = try surface.quadRemesh(settings, documentID: scene.documentID) { progress?($0 * (live ? 0.8 : 1)) ?? true }
        try Task.checkCancellation()
        let prepared = try destination.publication(for: result.mesh, objectID: id, in: scene, transferRig: live)
        let check: QuadRemeshEdit.PoseCheck?
        if let transfer = prepared.rig {
            guard progress?(0.92) != false else { throw CancellationError() }
            var pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: scene.shownClip?.id, frame: frame).pose
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let world = worlds[id] ?? scene.worldMatrix(objectID: id)
            let solved = try SkinningEvaluator.checkedSkeleton(transfer.skeleton, pose: pose, objectWorldMatrices: worlds, curves: scene.rigCurves)
            for (old, new) in transfer.keyIDs { pose.shapeKeyWeights[new] = pose.shapeKeyWeights[old] }
            func bent(_ mesh: MeshHandle, _ object: MeshObjectData) -> MeshHandle {
                SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: world, shapeKeys: object.shownShapeKeys(),
                                             skinBinding: object.skinBinding, evaluatedSkeleton: solved, pose: pose, skeleton: transfer.skeleton)
            }
            let index = try bent(base, data).makeSurfaceIndex(targetToSource: world, documentID: scene.documentID).get()
            let cage = bent(result.mesh, transfer.data)
            var worst = 0.0
            for (i, vertex) in cage.vertices.enumerated() {
                if i % 512 == 0 { try Task.checkCancellation() }
                let p = vertex.position
                guard let hit = index.nearest(to: world.transformPoint([p.x, p.y, p.z])) else {
                    throw PolyCoreError.invalidOperation("The original skin could not be inspected at frame \(frame).")
                }
                worst = max(worst, hit.distance)
            }
            check = .init(frame: frame, vertices: result.mesh.vertexCount, shapeKeys: transfer.data.shapeKeys.count,
                          correctives: transfer.correctiveCount, maximumDistance: worst)
            guard progress?(1) != false else { throw CancellationError() }
        } else { check = nil }
        return QuadRemeshEdit(result: result, command: prepared.command, pose: check)
    }
}
