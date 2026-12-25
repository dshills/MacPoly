import Foundation
import PolyGeometry
import simd

/// An object's world matrix the way physics reads it: a place and a turn, with the scale kept apart as part of the shape.
public struct PhysicsPlacement: Sendable {
    public let origin: SIMD3<Double>
    public let rotation: Quatd
    /// Object space to the turned frame. Diagonal unless a parent shears the object.
    public let scale: simd_double3x3

    /// Nil for a matrix that flattens the object.
    public init?(_ world: simd_double4x4) {
        let linear = world.upperLeft3x3, determinant = simd_determinant(linear)
        guard world.isFinite, abs(determinant) > 1e-18, let x = linear.columns.0.normalized(),
              let y = (linear.columns.1 - x * simd_dot(x, linear.columns.1)).normalized() else { return nil }
        // A mirrored object flips X, as `Transform.decompose` does.
        let right = determinant < 0 ? -x : x
        let turn = simd_double3x3(right, y, simd_cross(right, y))
        origin = world.transformPoint(.zero)
        // The same turn as everywhere else. Only a sheared object, which has none there, takes the one from here.
        rotation = (try? Transform.decompose(matrix: world).rotation) ?? Quatd.fromRotationMatrix(turn)
        scale = rotation.toMatrix3x3().transpose * linear
    }

    /// Places geometry that already includes the scale.
    public var matrix: simd_double4x4 { Transform(translation: origin, rotation: rotation).matrix }
}

public extension PhysicsJoint {
    /// Where the joint is in the world while its first object has this matrix.
    func pose(on first: simd_double4x4) -> (position: SIMD3<Double>, rotation: Quatd)? {
        guard let place = PhysicsPlacement(first) else { return nil }
        return (first.transformPoint(position), (place.rotation * rotation).normalized() ?? place.rotation)
    }

    /// Puts the joint at a place in the world. False, and unchanged, when the object's matrix cannot be undone.
    @discardableResult
    mutating func setPose(position: SIMD3<Double>, rotation: Quatd, on first: simd_double4x4) -> Bool {
        guard let place = PhysicsPlacement(first), position.isFinite,
              let turn = (place.rotation.conjugate * rotation).normalized() else { return false }
        let local = first.inverse.transformPoint(position)
        guard local.isFinite else { return false }
        (self.position, self.rotation) = (local, turn)
        return true
    }
}

public extension PhysicsJoint {
    /// Springs and distance joints run between two points. The other kinds hold both objects at one.
    var hasTwoEnds: Bool { kind == .spring || kind == .distance }

    /// Where the second end is in the world.
    /// - Parameters:
    ///   - second: The matrix of the second object.
    ///   - centre: The middle of the second object in the world, which holds the end when no point is chosen.
    ///   - start: Where the first end starts, which holds the end when there is no second object and no point is chosen.
    func secondEnd(on second: simd_double4x4?, centre: SIMD3<Double>?, start: SIMD3<Double>?) -> SIMD3<Double>? {
        guard hasTwoEnds else { return nil }
        guard self.second != nil else { return secondPosition ?? start }
        guard let secondPosition else { return centre }
        return second?.transformPoint(secondPosition)
    }

    /// Holds the second end at a place in the world. False, and unchanged, when that is not possible.
    @discardableResult
    mutating func setSecondEnd(_ place: SIMD3<Double>, on second: simd_double4x4?) -> Bool {
        guard hasTwoEnds, place.isFinite else { return false }
        if self.second == nil { secondPosition = place; return true }
        guard let second, PhysicsPlacement(second) != nil else { return false }
        let local = second.inverse.transformPoint(place)
        guard local.isFinite else { return false }
        secondPosition = local
        return true
    }
}

/// The lines that show a collision shape.
public struct PhysicsOutline: Sendable, Equatable {
    /// Pairs of points.
    public var segments: [SIMD3<Double>]
    /// The points are in object space and take its whole matrix. Otherwise they already include its scale and are only
    /// turned and moved, because a stretched sphere is still a sphere to the solver.
    public var followsObjectScale: Bool

    /// Above this many edges only the sharpest are drawn, which keeps a dense surface readable and quick.
    public static let edgeLimit = 12_000

    public init(segments: [SIMD3<Double>], followsObjectScale: Bool) {
        self.segments = segments
        self.followsObjectScale = followsObjectScale
    }

    /// - Parameter scale: From `PhysicsPlacement`. Only round shapes read it.
    /// - Parameter source: The mesh of another object in the owner's space, for authored Game Asset shapes.
    public static func make(_ shape: ObjectPhysics.Shape, isObstacle: Bool, mesh: MeshHandle, gameAsset: [CollisionShape] = [],
                            scale: simd_double3x3 = matrix_identity_double3x3,
                            source: (ObjectID) -> MeshHandle? = { _ in nil }) throws -> PhysicsOutline {
        func points(_ mesh: MeshHandle) -> [SIMD3<Double>] {
            // Vertices borrow the mesh's memory.
            withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
        }
        func hull(_ mesh: MeshHandle) throws -> [SIMD3<Double>] {
            let cloud = points(mesh)
            // Flat geometry has no hull. A thin box stands in for it.
            guard let hull = try? ConvexHull(of: cloud, vertexLimit: 128) else { return try Self.box(cloud) }
            return edges(of: hull)
        }
        switch shape {
        case .automatic where isObstacle, .mesh: return .init(segments: edges(of: mesh), followsObjectScale: true)
        case .automatic, .hull: return .init(segments: try hull(mesh), followsObjectScale: true)
        case .box: return .init(segments: try box(points(mesh)), followsObjectScale: true)
        case .sphere, .capsule:
            let fit = try CollisionShape.fitting(shape == .sphere ? .sphere : .capsule, to: points(mesh).map { scale * $0 })
            return .init(segments: primitive(fit), followsObjectScale: false)
        case .cylinder: return .init(segments: try cylinder(points(mesh).map { scale * $0 }), followsObjectScale: false)
        case .gameAsset:
            var all = [SIMD3<Double>]()
            let around = gameAsset.contains(where: \.followsMesh) ? points(mesh) : []
            for stored in gameAsset {
                let shape = stored.refitted(to: around)
                switch shape.geometry {
                case .convexHull(let id), .mesh(let id):
                    guard let solid = id.map(source) ?? mesh else { continue }
                    if case .mesh = shape.geometry { all += edges(of: solid) } else { all += try hull(solid) }
                default: all += primitive(shape)
                }
            }
            return .init(segments: all, followsObjectScale: true)
        }
    }

    // MARK: - Shapes

    private static func box(_ points: [SIMD3<Double>]) throws -> [SIMD3<Double>] {
        primitive(try CollisionShape.fitting(.box, to: points))
    }

    static func primitive(_ shape: CollisionShape) -> [SIMD3<Double>] {
        let lines: [SIMD3<Double>]
        switch shape.geometry {
        case .box(let size):
            func corner(_ i: Int) -> SIMD3<Double> {
                let sign = SIMD3<Double>(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1)
                return size / 2 * sign
            }
            var ends = [SIMD3<Double>]()
            for i in 0..<8 { for bit in [1, 2, 4] where i & bit == 0 { ends += [corner(i), corner(i | bit)] } }
            lines = ends
        case .sphere(let r):
            let x = SIMD3<Double>(r, 0, 0), y = SIMD3<Double>(0, r, 0), z = SIMD3<Double>(0, 0, r)
            lines = arc(.zero, x, y) + arc(.zero, y, z) + arc(.zero, z, x)
        case .capsule(let r, let height):
            let top = SIMD3<Double>(0, max(0, height / 2 - r), 0), up = SIMD3<Double>(0, r, 0)
            let sides = [SIMD3<Double>(r, 0, 0), SIMD3<Double>(0, 0, r)]
            var all = arc(top, sides[0], sides[1]) + arc(-top, sides[0], sides[1])
            for side in sides {
                all += arc(top, side, up, sweep: .pi)
                all += arc(-top, side, -up, sweep: .pi)
                all += [top + side, side - top, top - side, -top - side]
            }
            lines = all
        case .fittedHull(let points): lines = (try? ConvexHull(of: points)).map(edges(of:)) ?? []
        case .convexHull, .mesh: lines = []
        }
        let place = shape.transform.matrix
        return lines.map(place.transformPoint)
    }

    /// The side of the bounds, 0 to 2, that a round cylinder around these points runs along: the one that wastes least room.
    /// A table top or a coin stands on its face and a rod runs lengthwise. Y wins when sides are as good as each other.
    public static func cylinderAxis(_ points: [SIMD3<Double>], center: SIMD3<Double>, size: SIMD3<Double>) -> Int {
        var reach = SIMD3<Double>.zero
        for point in points {
            let d = (point - center) * (point - center)
            reach = simd_max(reach, [d.y + d.z, d.z + d.x, d.x + d.y])
        }
        let thin = max(size.max() * 1e-6, 1e-12), volume = simd_max(size, .init(repeating: thin)) * reach
        return [1, 0, 2].reduce(1) { volume[$1] < volume[$0] * 0.999 ? $1 : $0 }
    }

    /// The smallest cylinder about one side of the bounds.
    static func cylinder(_ points: [SIMD3<Double>]) throws -> [SIMD3<Double>] {
        guard case .box(let size) = try CollisionShape.fitting(.box, to: points).geometry else { return [] }
        let centre = BoundingBox3d(points: points).center
        let axis = cylinderAxis(points, center: centre, size: size)
        var radius = 1e-3
        for point in points {
            var d = point - centre
            d[axis] = 0
            radius = max(radius, simd_length(d))
        }
        var along = SIMD3<Double>.zero, u = SIMD3<Double>.zero, v = SIMD3<Double>.zero
        along[axis] = size[axis] / 2
        u[(axis + 1) % 3] = radius
        v[(axis + 2) % 3] = radius
        return arc(centre + along, u, v) + arc(centre - along, u, v)
            + [u, -u, v, -v].flatMap { [centre + along + $0, centre - along + $0] }
    }

    /// An arc from `u` toward `v`, as pairs of points.
    static func arc(_ centre: SIMD3<Double>, _ u: SIMD3<Double>, _ v: SIMD3<Double>, sweep: Double = 2 * .pi) -> [SIMD3<Double>] {
        let steps = max(2, Int((abs(sweep) / (2 * .pi) * 64).rounded(.up)))
        let ring = (0...steps).map { i -> SIMD3<Double> in
            let angle = sweep * Double(i) / Double(steps)
            return centre + u * cos(angle) + v * sin(angle)
        }
        return zip(ring, ring.dropFirst()).flatMap { [$0, $1] }
    }

    // MARK: - Edges

    /// Leaves out the lines across flat faces.
    static func edges(of hull: ConvexHull) -> [SIMD3<Double>] {
        struct Edge: Hashable { let a: Int, b: Int }
        var first = [Edge: SIMD3<Double>](), lines = [SIMD3<Double>]()
        for t in hull.triangles {
            let p = hull.points
            guard let normal = simd_cross(p[t.y] - p[t.x], p[t.z] - p[t.x]).normalized() else { continue }
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] {
                let edge = Edge(a: min(a, b), b: max(a, b))
                guard let other = first[edge] else { first[edge] = normal; continue }
                if simd_dot(normal, other) < 0.9998 { lines += [p[edge.a], p[edge.b]] }
            }
        }
        return lines
    }

    static func edges(of mesh: MeshHandle, limit: Int = edgeLimit) -> [SIMD3<Double>] {
        withExtendedLifetime(mesh) {
            let vertices = mesh.vertices, edges = mesh.edges
            var slot = [UInt64: Int](minimumCapacity: vertices.count)
            for (i, vertex) in vertices.enumerated() { slot[vertex.id] = i }
            func point(_ id: UInt64) -> SIMD3<Double>? { slot[id].map { SIMD3(pgVec3d: vertices[$0].position) } }
            func line(_ edge: PGEdgeRecord) -> [SIMD3<Double>] {
                guard let a = point(edge.v0), let b = point(edge.v1) else { return [] }
                return [a, b]
            }
            guard edges.count > limit else { return edges.flatMap(line) }

            var index = [UInt64: Int](minimumCapacity: edges.count)
            for (i, edge) in edges.enumerated() { index[edge.id] = i }
            // Open borders count as the sharpest.
            var bend = [Double](repeating: -2, count: edges.count), normals = [SIMD3<Double>?](repeating: nil, count: edges.count)
            for face in mesh.faces {
                let corners = (0..<Int(face.cornerCount)).map { mesh.corners[Int(face.cornerStart) + $0] }
                guard corners.count >= 3, let origin = point(corners[0].vertexID) else { continue }
                var normal = SIMD3<Double>.zero
                for i in 1..<corners.count - 1 {
                    guard let a = point(corners[i].vertexID), let b = point(corners[i + 1].vertexID) else { continue }
                    normal += simd_cross(a - origin, b - origin)
                }
                guard let unit = normal.normalized() else { continue }
                for corner in corners {
                    guard let i = index[corner.edgeID] else { continue }
                    if let other = normals[i] { bend[i] = simd_dot(unit, other) } else { normals[i] = unit }
                }
            }
            let sharpest = edges.indices.sorted { bend[$0] != bend[$1] ? bend[$0] < bend[$1] : $0 < $1 }.prefix(limit)
            return sharpest.sorted().flatMap { line(edges[$0]) }
        }
    }
}
