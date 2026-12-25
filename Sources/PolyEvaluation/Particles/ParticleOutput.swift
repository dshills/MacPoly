import Foundation
import PolyCore
import PolyGeometry
import simd

/// What exporters need beyond the placements in a packet.
public extension ParticleStore {
    /// Emitters that a render of the open scene shows, ordered by ID.
    static func emitters(in snapshot: DocumentSnapshot) -> [ObjectID] { ParticleInstancing.emitters(in: snapshot, quality: .full) }

    struct Shape: Sendable {
        /// Equal for equal geometry.
        public var key: String
        public var mesh: MeshHandle
        public var slots: [MaterialID?]
        /// Takes the mesh to one unit across its longest side, about its middle. A particle's own placement comes after it.
        public var fit: simd_float4x4
    }

    /// What a source looks like in an evaluated scene. Nil when it has no mesh of its own or no size.
    static func shape(of source: ParticleFrame.Source, emitter: ObjectID, in packet: RenderPacket, _ snapshot: DocumentSnapshot) -> Shape? {
        switch source {
        case .ball:
            return Shape(key: "particle ball", mesh: ParticleInstancing.ball, slots: [snapshot.objects[emitter]?.kind.meshData?.materialSlots.first ?? nil],
                         fit: matrix_identity_float4x4)
        case .object(let id):
            guard let look = packet.instances.first(where: { $0.objectID == id }), let mesh = packet.meshes[look.contentKey]?.meshHandle,
                  let fit = ParticleInstancing.fit(mesh, world: look.worldMatrix) else { return nil }
            return Shape(key: look.contentKey, mesh: mesh, slots: look.materialSlots, fit: fit)
        }
    }
}

public extension RenderPacket {
    /// Files hang placements on the object they belong to, while the renderers place particles in the world. This moves them over, and gives
    /// fading particles their own material back, because files make a see-through one from the tint.
    func hangingParticlesOnEmitters(in snapshot: DocumentSnapshot) -> RenderPacket {
        guard instanceBatches.contains(where: { snapshot.objects[$0.prototype.objectID]?.particles != nil }) else { return self }
        var materials = [ParticleInstancing.fading(nil): MaterialID?.none]
        for id in snapshot.materials.keys { materials[ParticleInstancing.fading(id)] = id }
        var result = self
        result.instanceBatches = instanceBatches.map { batch in
            let host = batch.prototype
            // Copies from geometry nodes hang on the emitter already, and moving them changes nothing.
            guard snapshot.objects[host.objectID]?.particles?.isEnabled == true, let world = worldMatrices[host.objectID] else { return batch }
            let move = world.inverse * host.worldMatrix
            guard move.isFinite else { return batch }
            // A ball looks the same from every side, so it can stand square to a stretched emitter.
            let isBall = meshes[host.contentKey]?.meshHandle.meshID == ParticleInstancing.ball.meshID
            let turn = isBall ? PhysicsSolid.rotation(of: world) : nil
            let placements = batch.placements.map { item -> RenderPlacement in
                var m = item.localMatrix.placementMatrix
                if let turn {
                    let size = simd_length(m.columns.0)
                    for i in 0..<3 { m[i] = SIMD4(turn[i] * size, 0) }
                }
                m = move * m
                for i in 0..<4 { m[i].w = i == 3 ? 1 : 0 }
                return RenderPlacement(localMatrix: simd_float4x4(placement: m), stableID: item.stableID, color: item.color, isSelected: item.isSelected, pickID: item.pickID)
            }
            let slots = host.materialSlots.map { slot in slot.flatMap { materials[$0] ?? $0 } }
            let moved = RenderInstance(objectID: host.objectID, pickID: host.pickID, name: host.name, contentKey: host.contentKey, worldMatrix: world,
                cameraRelativeModelMatrix: RenderMathHelpers.cameraRelativeModelMatrix(worldMatrix: world, cameraPositionWorld: cameraPositionWorld),
                normalMatrix: RenderMathHelpers.normalMatrix(worldMatrix: world), hasNegativeScale: simd_determinant(world.upperLeft3x3) < 0,
                worldBounds: host.worldBounds, materialSlots: slots, viewportVisible: host.viewportVisible, renderVisible: host.renderVisible, locked: host.locked,
                isSelected: host.isSelected, isActive: host.isActive, hasInvalidModifier: host.hasInvalidModifier, firstFailingModifierID: host.firstFailingModifierID,
                usedReducedViewportLevel: host.usedReducedViewportLevel, editCageContentKey: host.editCageContentKey)
            return RenderInstanceBatch(prototype: moved, placements: placements, generation: batch.generation, isParticles: batch.isParticles)
        }
        return result
    }

    /// The same scene without the placements of some objects.
    func withoutPlacements(of objects: Set<ObjectID>) -> RenderPacket {
        guard !objects.isEmpty else { return self }
        var result = self
        result.instanceBatches.removeAll { objects.contains($0.prototype.objectID) }
        return result
    }
}
