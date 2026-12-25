import Foundation
import os
import simd

/// Finds the parts of a mesh that have no inside, such as petals, leaves, ribbons and single panes. A ray that meets the back of
/// one came through open air, so the tracer must not dim it as if it had traveled through the material.
/// The live view shows the backs of such parts, and hides those of closed shapes, which only cost time.
enum OpenSurfaces {
    /// Beyond this many triangles a mesh counts as closed, because the search would take too long.
    static let limit = 2_000_000

    /// Kept with a mesh, and found the first time a material asks.
    final class Slots: @unchecked Sendable {
        private let found = OSAllocatedUnfairLock<Set<UInt32>?>(initialState: nil)

        func contains(_ slot: UInt32, _ find: () -> Set<UInt32>) -> Bool {
            if let known = found.withLock({ $0 }) { return known.contains(slot) }
            let slots = find()
            found.withLock { $0 = slots }
            return slots.contains(slot)
        }
    }

    /// The material slots with a long open edge for their size. A closed shape with a small hole, such as a statue without a
    /// bottom, still has an inside.
    static func slots(count: Int, indices: UnsafeBufferPointer<UInt32>, submeshes: [GPUSubmeshRange], point: (Int) -> SIMD3<Float>) -> Set<UInt32> {
        guard count > 0, indices.count / 3 <= limit else { return [] }
        var low = point(0), high = low
        for i in 0..<count { low = simd_min(low, point(i)); high = simd_max(high, point(i)) }
        let size = max(high.x - low.x, high.y - low.y, high.z - low.z)
        guard size > 0, size.isFinite else { return [] }
        // Seams of pictures and sharp edges repeat vertices, so corners are compared by place.
        let places = (0..<count).map { i -> UInt64 in
            let q = (point(i) - low) / size * 1_048_576
            return UInt64(q.x.rounded()) | UInt64(q.y.rounded()) << 21 | UInt64(q.z.rounded()) << 42
        }
        func mix(_ value: UInt64) -> UInt64 {
            var x = (value ^ value >> 30) &* 0xBF58476D1CE4E5B9
            x = (x ^ x >> 27) &* 0x94D049BB133111EB
            return x ^ x >> 31
        }
        func edges(_ body: (_ key: UInt64, _ forward: Bool, _ submesh: Int, _ a: Int, _ b: Int) -> Void) {
            for (s, submesh) in submeshes.enumerated() {
                for t in stride(from: submesh.indexOffset, to: min(submesh.indexOffset + submesh.indexCount / 3 * 3, indices.count - 2), by: 3) {
                    let corners = (Int(indices[t]), Int(indices[t + 1]), Int(indices[t + 2]))
                    for (a, b) in [(corners.0, corners.1), (corners.1, corners.2), (corners.2, corners.0)] {
                        let p = places[a], q = places[b]
                        if p != q { body(mix(mix(min(p, q)) &+ max(p, q)), p < q, s, a, b) }
                    }
                }
            }
        }
        // Every edge of a closed shape is used once in each direction, so everything cancels out.
        var sum: UInt64 = 0
        edges { key, forward, _, _, _ in sum = forward ? sum &+ key : sum &- key }
        guard sum != 0 else { return [] }

        struct Edge { var key: UInt64, length: Float, submesh: Int32, turn: Int32 }
        var all: [Edge] = []
        all.reserveCapacity(indices.count)
        edges { key, forward, submesh, a, b in
            all.append(Edge(key: key, length: simd_distance(point(a), point(b)), submesh: Int32(submesh), turn: forward ? 1 : -1))
        }
        all.sort { $0.key < $1.key }
        var rim: [UInt32: Float] = [:], area: [UInt32: Float] = [:], start = 0
        while start < all.count {
            var end = start, turn: Int32 = 0
            while end < all.count, all[end].key == all[start].key { turn += all[end].turn; end += 1 }
            if turn != 0 { rim[submeshes[Int(all[start].submesh)].materialSlot, default: 0] += all[start].length }
            start = end
        }
        for submesh in submeshes where rim[submesh.materialSlot] != nil {
            for t in stride(from: submesh.indexOffset, to: min(submesh.indexOffset + submesh.indexCount / 3 * 3, indices.count - 2), by: 3) {
                let a = point(Int(indices[t])), b = point(Int(indices[t + 1])), c = point(Int(indices[t + 2]))
                area[submesh.materialSlot, default: 0] += simd_length(simd_cross(b - a, c - a)) / 2
            }
        }
        // A flat disk has 12.6 here and half a ball 6.3. Every further sheet adds to it.
        return Set(rim.compactMap { slot, length in length * length > 3 * (area[slot] ?? 0) ? slot : nil })
    }

    static func slots(vertices: [PTVertex], indices: [UInt32], submeshes: [GPUSubmeshRange]) -> Set<UInt32> {
        vertices.withUnsafeBufferPointer { v in
            indices.withUnsafeBufferPointer { slots(count: v.count, indices: $0, submeshes: submeshes) { let p = v[$0].positionAndU; return SIMD3(p.x, p.y, p.z) } }
        }
    }
}
