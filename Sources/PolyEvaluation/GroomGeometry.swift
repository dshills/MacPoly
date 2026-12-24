import Foundation
import simd
import PolyCore

/// Swept, tapered triangular tubes keep the same silhouette in raster, the
/// path tracer and exchange. Parallel transport avoids twisting along bends.
enum GroomGeometry {
    /// How many pieces of hair one object shows while you work. Final pictures and files get all of them.
    static let livePieces = 48_000

    /// An even share of many hairs, each a little wider, so that the hair covers the same.
    static func thinned(_ strands: [GroomStrand], to limit: Int) -> [GroomStrand] {
        let pieces = strands.reduce(0) { $0 + $1.points.count - 1 }
        guard pieces > limit else { return strands }
        let share = Double(limit) / Double(pieces), wider = pow(share, -0.75)
        var sum = 0.5
        return strands.compactMap { strand in
            sum += share
            guard sum >= 1 else { return nil }
            sum -= 1
            return GroomStrand(guideID: strand.guideID, childIndex: strand.childIndex, points: strand.points, radius: strand.radius * wider)
        }
    }

    static func build(_ groom: GroomResource, on mesh: MeshHandle, limit: Int? = nil, broker: ResourceBroker,
                      priority: ResourcePriority, documentID: DocumentID) throws -> MeshHandle? {
        guard !groom.guides.isEmpty else { return nil }
        let scratch = groom.segmentCount * 4096
        let lease = try broker.acquire(ResourceRequest(cpuScratchBytes: scratch), priority: priority, documentID: documentID)
        defer { withExtendedLifetime(lease) {} }
        let all = try groom.deformed(on: mesh), strands = limit.map { thinned(all, to: $0) } ?? all
        var vertices: [SIMD3<Double>] = []
        var corners: [UInt32] = []
        var uvs: [SIMD2<Float>] = []
        // Hair is round, so light runs around it without edges.
        var outs: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        vertices.reserveCapacity(strands.reduce(0) { $0 + 3 * $1.points.count })
        let around = [SIMD2<Double>(1, 0), SIMD2(-0.5, sqrt(0.75)), SIMD2(-0.5, -sqrt(0.75))]
        for strand in strands {
            let path = strand.points
            var side = SIMD3<Double>.zero
            let base = vertices.count
            let last = path.count - 1
            for i in 0...last {
                let d = path[min(i+1, last)] - path[max(0, i-1)]
                guard simd_length_squared(d) > 1e-22 else { throw GroomError.invalidGuide(strand.guideID) }
                let tangent = simd_normalize(d)
                side -= tangent * simd_dot(tangent, side)
                if simd_length_squared(side) < 1e-12 {
                    let axis = abs(tangent.z) < 0.9 ? SIMD3<Double>(0,0,1) : SIMD3<Double>(1,0,0)
                    side = simd_cross(tangent, axis)
                }
                side = simd_normalize(side)
                let up = simd_cross(tangent, side)
                let radius = strand.radius * (1 - 0.85 * Double(i) / Double(last))
                for uv in around {
                    let out = side * uv.x + up * uv.y
                    vertices.append(path[i] + out * radius)
                    outs.append(SIMD3(out))
                }
                guard i > 0 else { continue }
                let a = Float(i-1) / Float(last), b = Float(i) / Float(last)
                for j in 0..<3 {
                    let l = UInt32(base + 3 * (i-1) + j), r = UInt32(base + 3 * (i-1) + (j+1) % 3)
                    let u = Float(j) / 3, v = Float(j+1) / 3
                    let ring = [l,r,r+3, l,r+3,l+3]
                    corners.append(contentsOf: ring)
                    normals.append(contentsOf: ring.map { outs[Int($0)] })
                    uvs.append(contentsOf: [SIMD2(u,a), SIMD2(v,a), SIMD2(v,b), SIMD2(u,a), SIMD2(v,b), SIMD2(u,b)])
                }
            }
        }
        guard !vertices.isEmpty else { return nil }
        let faces = corners.count / 3
        let built = try MeshHandle.buildFromRaw(id: mesh.meshID, positions: vertices,
            faceCornerCounts: Array(repeating: 3, count: faces), faceVertexIndices: corners,
            cornerUVs: uvs, cornerNormals: normals, faceMaterialSlots: Array(repeating: groom.materialSlot, count: faces)).get()
        return built.mesh
    }
}
