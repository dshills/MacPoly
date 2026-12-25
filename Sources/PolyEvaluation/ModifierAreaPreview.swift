import Foundation
import PolyCore
import simd

/// Where one modifier works, on the shape that it makes.
public struct ModifierAreaPreview: Sendable {
    /// Places in the object's own space, as triangles.
    public let positions: [SIMD3<Double>]
    public let triangles: [SIMD3<Int32>]
    public let weights: [Float]

    /// Nil when the modifier changes the whole mesh. `packet` is the picture on screen.
    public static func make(_ modifierID: ModifierID, on host: ObjectID, snapshot: DocumentSnapshot, packet: RenderPacket) throws -> ModifierAreaPreview? {
        guard let data = snapshot.objects[host]?.kind.meshData, let base = snapshot.meshes[data.meshID],
              let place = data.modifiers.firstIndex(where: { $0.id == modifierID }), let reach = data.modifiers[place].reach else { return nil }
        let world = packet.worldMatrices[host] ?? snapshot.worldMatrix(objectID: host)
        let rig = data.skinBinding.flatMap { snapshot.skeletons[$0.skeletonID] }
        let bent = SkinningEvaluator.deformMesh(baseMesh: base, meshWorldMatrix: world, shapeKeys: data.shownShapeKeys(), skinBinding: data.skinBinding,
                                                evaluatedSkeleton: packet.skeletons.first { $0.id == rig?.id }, pose: packet.evaluatedPose ?? EvaluatedPose(), skeleton: rig)
        var before = data
        before.modifiers = Array(data.modifiers[..<place])
        // Keep the modifier itself in the scene, so that the objects and pictures its area reads are there.
        var whole = before
        var own = data.modifiers[place]
        own.enabled = true
        whole.modifiers.append(own)
        let context = ModifierStackEvaluator.sceneContext(snapshot: snapshot, host: host, data: whole, world: world, matrices: packet.worldMatrices, seconds: 0)
        let reached = before.modifiers.contains(where: \.enabled)
            ? ModifierStackEvaluator.evaluate(baseMesh: bent, modifiers: before.modifiers, quality: packet.quality, sceneContext: context).mesh : bent
        let mesh = try reached.commitTriangulate().get().mesh
        var field: [Float]
        if reach.source.isMeasured {
            guard let shaping = context?.shaping else { return nil }
            field = try shaping.weights(reach.source, on: mesh)
        } else {
            guard let weights = data.weights(for: reach.source, mesh: base, skeleton: rig) else {
                throw PolyCoreError.invalidOperation("The area of this modifier is gone. Choose another one under Where.")
            }
            field = try weights.carried(from: bent, to: mesh).dense(on: mesh)
        }
        if reach.inverted { field = field.map { 1 - $0 } }
        // Light up the shape on screen. Where nothing is left of it, as with a hidden part, show what was there.
        var shown = mesh
        let after = ModifierStackEvaluator.evaluate(baseMesh: bent, modifiers: whole.modifiers, quality: packet.quality, sceneContext: context)
        if after.isValid, let made = try? after.mesh.commitTriangulate().get().mesh, made.faceCount > 0, data.modifiers[place].kind.reachStyle != .faces {
            if made.vertexCount == mesh.vertexCount { shown = made } else {
                let weights = VertexWeights(Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), field)))
                field = try weights.carried(from: mesh, to: made).dense(on: made)
                shown = made
            }
        }
        defer { withExtendedLifetime(shown) {} }
        let corners = shown.corners
        let triangles = shown.faces.compactMap { face -> SIMD3<Int32>? in
            let ids = (0..<3).compactMap { shown.index(ofVertex: corners[Int(face.cornerStart) + $0].vertexID).map(Int32.init) }
            return ids.count == 3 ? SIMD3(ids[0], ids[1], ids[2]) : nil
        }
        return .init(positions: shown.vertices.map { SIMD3(pgVec3d: $0.position) }, triangles: triangles, weights: field)
    }
}

public extension ModifierAreaPreview {
    /// A measured area as weights that stay with the points of the base mesh, ready to keep as a vertex group.
    static func measure(_ source: ModifierReach.Source, on host: ObjectID, snapshot: DocumentSnapshot) throws -> VertexWeights {
        guard source.isMeasured else { throw PolyCoreError.invalidOperation("This area is kept with the mesh already.") }
        try source.validate(in: snapshot, host: host)
        guard let data = snapshot.objects[host]?.kind.meshData, let mesh = snapshot.meshes[data.meshID] else { throw PolyCoreError.objectNotFound(host) }
        var matrices = [host: snapshot.worldMatrix(objectID: host)]
        if case .near(let area) = source { matrices[area.object] = snapshot.worldMatrix(objectID: area.object) }
        // Any modifier that can be limited brings the area's objects and pictures into the scene.
        let probe = ModifierSpec(kind: .shape(.hide), reach: ModifierReach(source))
        guard let scene = ShapingScene.make(modifiers: [probe], host: host, snapshot: snapshot, world: matrices[host]!, matrices: matrices, seconds: 0) else { return .empty }
        return VertexWeights(Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), try scene.weights(source, on: mesh))))
    }
}
