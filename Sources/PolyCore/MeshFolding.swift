import Foundation
import PolyGeometry
import simd

/// What a shape needs before it can move as cloth or as a soft body.
extension MeshHandle {
    /// Below this many faces, cloth and soft bodies can hardly bend.
    public static let fewFacesToFold = 64

    /// Splits the faces until the shape can fold. The outline and the numbers of the present points stay as they are.
    public func refinedToFold() throws -> MeshHandle {
        var fine = self
        while fine.faceCount < 4 * Self.fewFacesToFold {
            let next = try fine.subdivideFaces(faceIDs: nil, cuts: 1).get()
            guard next.faceCount > fine.faceCount else { break }
            fine = next
        }
        return fine.isFlatSheet ? try fine.setFaceAttributes(faceIDs: fine.faces.map(\.id), smooth: true).get().mesh : fine
    }

    /// All faces are shaded flat and lie in one plane, so that smooth shading changes nothing until it folds.
    public var isFlatSheet: Bool {
        withExtendedLifetime(self) {
            guard faces.count > 1, faces.allSatisfy({ $0.flags & UInt32(PG_FACE_SMOOTH.rawValue) == 0 }) else { return false }
            let points = vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, start = points[0]
            func far(_ measure: (SIMD3<Double>) -> Double) -> SIMD3<Double> { points.max { measure($0) < measure($1) }! - start }
            let along = far { simd_length_squared($0 - start) }
            let across = simd_cross(along, far { simd_length_squared(simd_cross($0 - start, along)) }), size = simd_length(across)
            guard size > 0 else { return false }
            return points.allSatisfy { abs(simd_dot($0 - start, across)) <= 1e-4 * size * simd_length(along) }
        }
    }
}
