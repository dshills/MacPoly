import Foundation
import PolyCore
import simd

/// The visible surfaces of one moment, to draw on. What is drawn meanwhile is not in it, so a growing rope never gets in its own way.
public struct DrawingSurfaces: Sendable {
    private struct Part: Sendable {
        let mesh: MeshHandle
        let world: simd_double4x4
        let inverse: simd_double4x4
        let bounds: BoundingBox3d
    }

    private let parts: [Part]
    private static let copyLimit = 2_000
    public var isEmpty: Bool { parts.isEmpty }

    /// `only` leaves out everything else. Nil takes every visible object.
    public init(_ packet: RenderPacket, only: Set<ObjectID>? = nil) {
        func mesh(_ instance: RenderInstance) -> MeshHandle? {
            guard instance.viewportVisible, only?.contains(instance.objectID) != false, let mesh = packet.meshes[instance.contentKey]?.meshHandle, mesh.faceCount > 0 else { return nil }
            return mesh
        }
        var parts: [Part] = packet.instances.compactMap { instance in
            guard let mesh = mesh(instance) else { return nil }
            let inverse = instance.worldMatrix.inverse
            return inverse.isFinite ? Part(mesh: mesh, world: instance.worldMatrix, inverse: inverse, bounds: instance.worldBounds) : nil
        }
        // Copies too, as long as there are few enough to look through while the pointer moves. Nobody draws on sparks or grass.
        for batch in packet.instanceBatches where !batch.isParticles && batch.placements.count <= Self.copyLimit {
            guard let mesh = mesh(batch.prototype) else { continue }
            let points = mesh.vertices.map { SIMD3(Double($0.position.x), Double($0.position.y), Double($0.position.z)) }
            guard let first = points.first else { continue }
            let low = points.reduce(first, simd_min), high = points.reduce(first, simd_max)
            let corners = (0..<8).map { SIMD3($0 & 1 == 0 ? low.x : high.x, $0 & 2 == 0 ? low.y : high.y, $0 & 4 == 0 ? low.z : high.z) }
            for placement in batch.placements {
                let world = batch.prototype.worldMatrix * placement.localMatrix.placementMatrix, inverse = world.inverse
                guard inverse.isFinite else { continue }
                parts.append(Part(mesh: mesh, world: world, inverse: inverse, bounds: BoundingBox3d(points: corners.map(world.transformPoint))))
            }
        }
        self.parts = parts
    }

    /// The first surface along a ray. The normal faces where the ray came from.
    public func hit(from origin: SIMD3<Double>, along direction: SIMD3<Double>, within reach: Double = .infinity) -> CurveDrawing.Hit? {
        guard let way = direction.normalized(), origin.isFinite else { return nil }
        var best = reach, found: CurveDrawing.Hit?
        for part in parts where Self.meets(part.bounds, origin, way, best) {
            guard let local = part.inverse.transformDirection(way).normalized(),
                  let hit = part.mesh.raycast(origin: part.inverse.transformPoint(origin), direction: local) else { continue }
            let place = part.world.transformPoint(hit.point), far = simd_dot(place - origin, way)
            guard far >= 0, far < best, let normal = part.world.transformNormal(hit.normal).normalized() else { continue }
            best = far
            found = .init(point: place, normal: simd_dot(normal, way) > 0 ? -normal : normal)
        }
        return found
    }

    /// The surface nearest to a point on the line through it: outside first, so that a point inside a wall comes out in front.
    public func near(_ point: SIMD3<Double>, _ normal: SIMD3<Double>, _ reach: Double) -> CurveDrawing.Hit? {
        guard let up = normal.normalized() else { return nil }
        return hit(from: point + up * reach, along: -up, within: reach * 2)
    }

    /// For places given as numbers, which have no line of sight. The normal is the outer side of the face, also for a place that is a little inside. Builds what it needs for many lookups, so ask once for a whole row.
    public func closest(to points: [SIMD3<Double>]) throws -> [CurveDrawing.Hit?] {
        var found = [CurveDrawing.Hit?](repeating: nil, count: points.count), best = [Double](repeating: .infinity, count: points.count)
        for part in parts {
            let index = try part.mesh.makeSurfaceIndex(targetToSource: part.world).get()
            for (i, point) in points.enumerated() {
                guard let hit = index.nearest(to: point, maxDistance: 0), hit.distance < best[i], let out = hit.normal.normalized() else { continue }
                best[i] = hit.distance
                found[i] = .init(point: hit.point, normal: out)
            }
        }
        return found
    }

    private static func meets(_ box: BoundingBox3d, _ origin: SIMD3<Double>, _ way: SIMD3<Double>, _ reach: Double) -> Bool {
        var near = 0.0, far = reach
        for i in 0..<3 {
            let low = box.min[i] - 1e-6, high = box.max[i] + 1e-6
            if abs(way[i]) < 1e-15 {
                if origin[i] < low || origin[i] > high { return false }
                continue
            }
            let a = (low - origin[i]) / way[i], b = (high - origin[i]) / way[i]
            near = max(near, min(a, b))
            far = min(far, max(a, b))
            if near > far { return false }
        }
        return true
    }
}

public extension RenderPacket {
    /// What an object costs a game: its own triangles and those of every copy it shows.
    func triangleCount(of id: ObjectID) -> Int {
        func one(_ instance: RenderInstance) -> Int { meshes[instance.contentKey]?.triangleCount ?? 0 }
        let own = instances.reduce(0) { $0 + ($1.objectID == id ? one($1) : 0) }
        return instanceBatches.reduce(own) { $0 + ($1.prototype.objectID == id ? one($1.prototype) * $1.placements.count : 0) }
    }
}
