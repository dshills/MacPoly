import Foundation
import simd

public extension GroomResource {
    /// Convert solved emitter-local guide positions back into root tangent
    /// coordinates. The first particle in each strand is the anchored root.
    func applyingSolvedGuides(_ points: [SIMD3<Double>], on mesh: MeshHandle) throws -> GroomResource {
        guard !guides.isEmpty else { throw GroomError.noGuides }
        guard points.count == guides.reduce(0, { $0 + 1 + $1.points.count }) else {
            throw PolyCoreError.invalidOperation("Solved groom does not match the current guides.")
        }
        var next = guides
        var offset = 0
        for i in guides.indices {
            let frame = try GroomFrame(mesh: mesh, guide: guides[i])
            guard simd_distance(points[offset], frame.origin) < 0.0001 else {
                throw GroomError.invalidRoot(guides[i].id)
            }
            offset += 1
            for j in guides[i].points.indices {
                let local = frame.basis.transpose * (points[offset] - frame.origin)
                next[i].points[j] = SIMD3<Float>(local)
                offset += 1
            }
        }
        return try .init(guides: next, children: children, clump: clump, materialSlot: materialSlot)
    }
}
