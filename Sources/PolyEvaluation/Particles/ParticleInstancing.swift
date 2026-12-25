import Foundation
import PolyCore
import PolyGeometry
import simd

/// Turns solved particles into placements for the renderers.
enum ParticleInstancing {
    /// Emitters whose particles count at a quality.
    static func emitters(in snapshot: DocumentSnapshot, quality: EvaluationQuality) -> [ObjectID] {
        snapshot.objects.values.filter { object in
            guard object.particles?.isEnabled == true, object.kind.meshData != nil, snapshot.belongsToSelectedScene(object.id) else { return false }
            return quality == .full ? snapshot.effectiveRenderVisible(objectID: object.id)
                : snapshot.effectiveViewportVisible(objectID: object.id) || snapshot.effectiveRenderVisible(objectID: object.id)
        }.map(\.id).sorted()
    }

    /// One across, round enough at the size of a particle, with smooth normals.
    static let ball: MeshHandle = {
        MeshHandle.uvSphere(id: MeshID(UUID(uuidString: "6D616370-6F6C-7970-6172-7469636C6531")!), radius: 0.5, segments: 16, rings: 8)
    }()

    struct Batch {
        var mesh: MeshHandle
        var slots: [MaterialID?]
        var placements: [RenderPlacement]
        var bounds: BoundingBox3d
        var generation: UInt64
    }

    /// Takes a source from its own space to one unit across its longest side, about its middle, with its scale and turn.
    static func fit(_ mesh: MeshHandle, world: simd_double4x4) -> simd_float4x4? {
        let box = mesh.bounds
        guard box.isValid, world.isFinite else { return nil }
        let turned = box.transformed(by: simd_double4x4(columns: (world.columns.0, world.columns.1, world.columns.2, SIMD4(0, 0, 0, 1))))
        let size = simd_reduce_max(turned.max - turned.min)
        guard size > 1e-9, size.isFinite else { return nil }
        let linear = world.upperLeft3x3 * (1 / size), shift = linear * -box.center
        guard abs(simd_determinant(linear)) > 1e-12 else { return nil }
        return simd_float4x4(SIMD4(SIMD3<Float>(linear.columns.0), 0), SIMD4(SIMD3<Float>(linear.columns.1), 0), SIMD4(SIMD3<Float>(linear.columns.2), 0),
                             SIMD4(SIMD3<Float>(shift), 1))
    }

    /// See-through particles need a material that blends. The others keep theirs, so that only the fading ones cost more.
    static func split(_ group: ParticleFrame.Group, mesh: MeshHandle, slots: [MaterialID?], fit: simd_float4x4?, tick: Int64,
                      materials: inout [MaterialID: MaterialResource]) -> [Batch] {
        let source = group.placements, half = SIMD3<Float>(mesh.bounds.extents) / 2, middle = SIMD4<Float>(SIMD3<Float>(mesh.bounds.center), 1)
        guard !source.isEmpty else { return [] }
        let made = UnsafeMutableBufferPointer<RenderPlacement>.allocate(capacity: source.count)
        let parts = (source.count + 2047) / 2048
        let boxes = UnsafeMutableBufferPointer<(SIMD3<Float>, SIMD3<Float>, Bool, UInt64)>.allocate(capacity: parts)
        defer { made.deallocate(); boxes.deallocate() }
        let out = (ParticleBuffer(pointer: made), ParticleBuffer(pointer: boxes))
        _ = ParticleThreads.run(parts, part: 1, keepGoing: { true }) { range in
            for part in range {
                var low = SIMD3<Float>(repeating: .infinity), high = -low, fades = false, sum: UInt64 = 0
                for i in part * 2048..<min(source.count, (part + 1) * 2048) {
                    let item = source[i], m = fit.map { item.localMatrix * $0 } ?? item.localMatrix, center = m * middle
                    let reach = simd_abs(m.columns.0) * half.x + simd_abs(m.columns.1) * half.y + simd_abs(m.columns.2) * half.z
                    low = simd_min(low, SIMD3(center.x - reach.x, center.y - reach.y, center.z - reach.z))
                    high = simd_max(high, SIMD3(center.x + reach.x, center.y + reach.y, center.z + reach.z))
                    fades = fades || item.color.w < 1
                    // Cheap, and different whenever something moved or changed.
                    let place = UInt64(m.columns.3.x.bitPattern) ^ UInt64(m.columns.3.y.bitPattern) << 21 ^ UInt64(m.columns.3.z.bitPattern) << 42
                    let look = UInt64(m.columns.0.x.bitPattern) ^ UInt64(m.columns.1.z.bitPattern) << 17 ^ UInt64(item.color.x.bitPattern &+ item.color.y.bitPattern &* 3 &+ item.color.z.bitPattern &* 5 &+ item.color.w.bitPattern &* 7) << 31
                    sum = (sum ^ place ^ (look &* 0x9e37_79b9_7f4a_7c15) ^ item.stableID) &* 0xd6e8_feb8_6659_fd93
                    sum ^= sum >> 32
                    (out.0.pointer.baseAddress! + i).initialize(to: RenderPlacement(localMatrix: m, stableID: item.stableID, color: item.color))
                }
                (out.1.pointer.baseAddress! + part).initialize(to: (low, high, fades, sum))
            }
        }
        var hash = Hasher()
        hash.combine(tick)
        hash.combine(source.count)
        for box in boxes { hash.combine(box.3) }
        let low = boxes.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1.0) }, high = boxes.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1.1) }
        let bounds = BoundingBox3d(min: SIMD3<Double>(low), max: SIMD3<Double>(high)), fades = boxes.contains { $0.2 }
        let whole = Batch(mesh: mesh, slots: slots, placements: Array(made), bounds: bounds, generation: UInt64(truncatingIfNeeded: hash.finalize()))
        guard fades else { return [whole] }
        var solid = whole, clear = whole
        solid.placements = whole.placements.filter { $0.color.w >= 1 }
        clear.placements = whole.placements.filter { $0.color.w < 1 && $0.color.w > 0 }
        clear.generation = ~whole.generation
        clear.slots = (slots.isEmpty ? [nil] : slots).map { slot in
            let material = slot.flatMap { materials[$0] }
            guard material?.alphaMode.isOpaque ?? true else { return slot }
            let id = fading(slot)
            if materials[id] == nil {
                var copy = material?.copy(id: id, name: material!.name) ?? MaterialResource(id: id, name: "Particles")
                copy.alphaMode = .blend
                materials[id] = copy
            }
            return id
        }
        return [solid, clear].filter { !$0.placements.isEmpty }
    }

    /// The material that stands in for one while it fades. Only packets have it, never a document.
    static func fading(_ id: MaterialID?) -> MaterialID {
        var bytes = id.map { withUnsafeBytes(of: $0.rawValue.uuid) { Array($0) } } ?? [UInt8](repeating: 0, count: 16)
        for (i, byte) in Array("particles fading".utf8).enumerated() { bytes[i] ^= byte }
        return MaterialID(bytes16: bytes)
    }
}
