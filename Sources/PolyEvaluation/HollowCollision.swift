import Foundation
import PolyCore
import PolyGeometry
import simd

extension GameAssetRealization {
    /// Collision for one object that keeps its openings free.
    public struct HollowCollision: Sendable {
        public let shapes: [CollisionShape]
        /// Free space that the shapes still block, as a share of what one hull around everything would block.
        public let blocked: Double
        /// For `GameAssetSpec.hullsFittedTo`.
        public let mesh: String
    }

    public static let hollowHullLimit = 16

    /// Fits several hulls to the evaluated mesh at rest, so that a character can walk through an arch or sit on a chair.
    public static func hollowCollision(of id: ObjectID, in source: DocumentSnapshot, limit: Int = hollowHullLimit,
                                       evaluator: SceneEvaluator = SceneEvaluator()) throws -> HollowCollision {
        guard (1...GameAssetSpec.maximumCollisions).contains(limit) else {
            throw PolyCoreError.invalidOperation("Choose between 1 and \(GameAssetSpec.maximumCollisions) hulls.")
        }
        guard let mesh = restMeshes([id], in: source, evaluator: evaluator)[id], mesh.faceCount > 0 else {
            throw PolyCoreError.invalidOperation("The object has no evaluated mesh with faces.")
        }
        let full = soup(mesh)
        // The cuts do not need every triangle. The hulls are fitted to all points afterwards.
        var simple = full
        let enough = 5_000
        if full.triangles.count > enough,
           case .success(let reduced) = mesh.decimateQEM(targetRatio: Double(enough) / Double(full.triangles.count), preserveBoundaries: true), reduced.faceCount > 0 {
            simple = soup(reduced)
        }
        let parts = try ConvexParts(points: simple.points, triangles: simple.triangles,
                                    covering: simple.triangles.count < full.triangles.count ? full.points : [], options: .init(limit: limit))
        return HollowCollision(shapes: parts.hulls.map { CollisionShape(geometry: .fittedHull(points: $0.points)) }, blocked: parts.blocked, mesh: GameAssetSpec.fingerprint(of: mesh))
    }

    private static func soup(_ mesh: MeshHandle) -> (points: [SIMD3<Double>], triangles: [SIMD3<Int>]) {
        // Records borrow the mesh's memory.
        withExtendedLifetime(mesh) {
            let vertices = mesh.vertices, corners = mesh.corners
            let slot = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
            let points = vertices.map { SIMD3(pgVec3d: $0.position) }
            var triangles = [SIMD3<Int>]()
            for face in mesh.faces {
                let ring = (0..<Int(face.cornerCount)).compactMap { slot[corners[Int(face.cornerStart) + $0].vertexID] }
                guard ring.count >= 3 else { continue }
                triangles += triangulated(ring, points)
            }
            return (points, triangles)
        }
    }

    /// A fan would cover the opening of a face shaped like an arch, so ears are cut off one by one.
    static func triangulated(_ ring: [Int], _ points: [SIMD3<Double>]) -> [SIMD3<Int>] {
        guard ring.count > 3 else { return [SIMD3(ring[0], ring[1], ring[2])] }
        var normal = SIMD3<Double>.zero
        for i in ring.indices { normal += simd_cross(points[ring[i]] - points[ring[0]], points[ring[(i + 1) % ring.count]] - points[ring[0]]) }
        var left = ring, result = [SIMD3<Int>]()
        while left.count > 3 {
            let count = left.count
            func turn(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Double { simd_dot(simd_cross(b - a, c - a), normal) }
            let ear = left.indices.first { i in
                let p = left[(i + count - 1) % count], q = left[i], r = left[(i + 1) % count]
                let a = points[p], b = points[q], c = points[r]
                guard turn(a, b, c) > 0 else { return false }
                return !left.contains { k in
                    k != p && k != q && k != r && points[k] != a && points[k] != b && points[k] != c
                        && turn(a, b, points[k]) >= 0 && turn(b, c, points[k]) >= 0 && turn(c, a, points[k]) >= 0
                }
            } ?? 0
            result.append(SIMD3(left[(ear + count - 1) % count], left[ear], left[(ear + 1) % count]))
            left.remove(at: ear)
        }
        return result + [SIMD3(left[0], left[1], left[2])]
    }
}
