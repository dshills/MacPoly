import Foundation
import simd

extension HairStyle {
    /// Lays all layers over a close cap.
    func drawn(_ layers: [HairLayer], on head: HairHead, meshID: MeshID) throws -> Made {
        var cap = HairMesh(), growth = HairLayerGrowth(head)
        cap.addCap(on: head, above: { min(HairGrowth.hairline($0), head.paint($0)) }, gap: 0.022, turns: 36, rings: 7, uneven: 0, slot: HairLayerMesh.shade)
        for (number, var layer) in layers.enumerated() {
            // Shuffle moves the locks of every layer.
            layer.seed = layer.seed &+ (seed &- 1) &* 7919
            growth.grow(layer, number: number)
        }
        let locks = growth.mesh, first = cap.points.count
        guard cap.faces.count + locks.faces.count <= 400_000 else { throw PolyCoreError.invalidOperation("This hair would have more than 400,000 faces. Use fewer locks, or shorter guides.") }
        func facing(_ way: SIMD3<Double>) -> SIMD3<Float> { SIMD3<Float>(simd_normalize(head.place.transformDirection(way))) }
        var laid = HairFaces(points: (cap.points + locks.points).map(head.place.transformPoint)), corner = 0
        for (face, slot) in zip(cap.faces, cap.slots) {
            laid.add(face, uvs: Array(cap.uvs[corner..<corner + face.count]), normals: face.map { facing(HairLayerMesh.round(cap.points[$0])) }, slot: slot)
            corner += face.count
        }
        for (i, face) in locks.faces.enumerated() { laid.add(face.map { $0 + first }, uvs: locks.uvs[i], normals: locks.normals[i].map(facing), slot: locks.slots[i]) }
        let mesh = try MeshHandle.buildFromRaw(id: meshID, positions: laid.points, faceCornerCounts: laid.counts, faceVertexIndices: laid.corners, cornerUVs: laid.uvs, cornerNormals: laid.normals,
                                               faceMaterialSlots: laid.slots).get().mesh
        return Made(mesh: mesh, hasBand: laid.slots.contains(HairLayerMesh.ribbon), hasRoots: false, hasShine: laid.slots.contains(HairLayerMesh.shine), hasShade: true,
                    triangles: laid.corners.count - 2 * laid.counts.count, groom: nil, place: head.place, places: Array(repeating: nil, count: first) + locks.places)
    }
}

/// Faces for a mesh. A lock that bends sharply folds some of its four-sided faces over, and those become two triangles.
struct HairFaces {
    let points: [SIMD3<Double>]
    private(set) var counts: [UInt32] = [], corners: [UInt32] = [], uvs: [SIMD2<Float>] = [], normals: [SIMD3<Float>] = [], slots: [UInt32] = []

    init(points: [SIMD3<Double>]) { self.points = points }

    mutating func add(_ face: [Int], uvs marks: [SIMD2<Float>], normals ways: [SIMD3<Float>], slot: UInt32) {
        for part in parts(face) {
            counts.append(UInt32(part.count))
            corners += part.map { UInt32(face[$0]) }
            uvs += part.map { marks[$0] }
            normals += part.map { ways[$0] }
            slots.append(slot)
        }
    }

    private func across(_ face: [Int], _ a: Int, _ b: Int, _ c: Int) -> SIMD3<Double> {
        simd_cross(points[face[b]] - points[face[a]], points[face[c]] - points[face[a]])
    }

    private func parts(_ face: [Int]) -> [[Int]] {
        guard face.count == 4 else { return [Array(face.indices)] }
        let whole = simd_cross(points[face[2]] - points[face[0]], points[face[3]] - points[face[1]]), size = simd_length(whole)
        let turns = (0..<4).map { simd_dot(across(face, $0, ($0 + 1) % 4, ($0 + 3) % 4), whole) }
        // Seen from its front, a sound face turns the same way at all four corners.
        if size > 1e-15, turns.allSatisfy({ $0 > 1e-3 * size * size }) { return [[0, 1, 2, 3]] }
        let ways = [[[0, 1, 2], [0, 2, 3]], [[0, 1, 3], [1, 2, 3]]]
        func least(_ way: [[Int]]) -> Double { way.map { simd_length(across(face, $0[0], $0[1], $0[2])) }.min() ?? 0 }
        let best = least(ways[1]) > least(ways[0]) ? ways[1] : ways[0]
        // What has no area at all is left out.
        return best.filter { simd_length(across(face, $0[0], $0[1], $0[2])) > 1e-13 }
    }
}
