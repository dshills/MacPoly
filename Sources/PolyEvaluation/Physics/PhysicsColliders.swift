import Foundation
import PolyCore
import simd

/// The mesh of another object that a joined shape borrows, in the owner's local space before the owner's scale.
struct PhysicsSourceMesh: Sendable {
    var points: [SIMD3<Double>]
    /// Counterclockwise seen from outside.
    var triangles: [SIMD3<Int32>]
}

/// Builds collision shapes from the settings and the evaluated mesh of an object.
enum PhysicsColliders {
    /// - Parameters:
    ///   - points: In the object's rotated frame with scale applied, relative to the object's origin.
    ///   - triangles: Wound as in the mesh. A mirroring `scale` is accounted for here.
    ///   - scale: Applied to `gameAsset` and `sources`, which are in local space. For `points` only its sign matters.
    ///   - sources: Meshes that shapes in `gameAsset` name. Errors say what to do but not which object it is about.
    static func make(_ shape: ObjectPhysics.Shape, isObstacle: Bool, points: [SIMD3<Double>], triangles: [SIMD3<Int32>],
                     gameAsset: [CollisionShape], scale: SIMD3<Double>, sources: [ObjectID: PhysicsSourceMesh] = [:]) throws -> any PhysicsCollider {
        guard scale.isFinite, points.allSatisfy({ $0.isFinite && simd_reduce_max(simd_abs($0)) < 1e9 }) else {
            throw SimulationCacheError("The mesh reaches too far or has invalid points. Check its size and scale.")
        }
        let mirrored = scale.x * scale.y * scale.z < 0
        switch shape {
        case .automatic:
            return isObstacle && !triangles.isEmpty ? try mesh(points, triangles, mirrored: mirrored) : try PhysicsConvexCollider.hull(points)
        case .hull: return try PhysicsConvexCollider.hull(points)
        case .mesh:
            guard isObstacle else { throw SimulationCacheError("Only obstacles can use the exact surface. Choose Hull for something that moves.") }
            return try mesh(points, triangles, mirrored: mirrored)
        case .box, .sphere, .capsule, .cylinder: return try fitted(shape, points)
        case .gameAsset: return try joined(gameAsset, isObstacle: isObstacle, points, triangles, scale, sources)
        }
    }

    static func ground(height: Double) -> any PhysicsCollider { PhysicsGroundCollider(height: height) }

    private static func mesh(_ points: [SIMD3<Double>], _ triangles: [SIMD3<Int32>], mirrored: Bool) throws -> PhysicsMeshCollider {
        try PhysicsMeshCollider(points: points, triangles: mirrored ? triangles.map { SIMD3($0.x, $0.z, $0.y) } : triangles)
    }

    /// The smallest shape around the bounds' middle that holds every point.
    private static func fitted(_ shape: ObjectPhysics.Shape, _ points: [SIMD3<Double>]) throws -> PhysicsConvexCollider {
        guard let first = points.first else { throw SimulationCacheError("The mesh has no points. Add geometry or turn physics off.") }
        var low = first, high = first
        for p in points { low = simd_min(low, p); high = simd_max(high, p) }
        let center = (low + high) / 2, size = high - low, extent = size.max()
        guard extent > 1e-9 else { throw SimulationCacheError("The mesh has no size. Scale it up or turn physics off.") }
        let thin = PhysicsHullData.thickness(for: extent) / 2
        if shape == .box { return .box(half: simd_max(size / 2, SIMD3(repeating: thin)), center: center) }
        if shape == .sphere { return .sphere(radius: points.reduce(0) { max($0, simd_distance($1, center)) }, center: center) }
        let axis = shape == .cylinder ? PhysicsOutline.cylinderAxis(points, center: center, size: size)
            : size.y >= size.x && size.y >= size.z ? 1 : (size.x >= size.z ? 0 : 2)
        func across(_ p: SIMD3<Double>) -> Double { var d = p - center; d[axis] = 0; return simd_length(d) }
        let radius = max(points.reduce(0) { max($0, across($1)) }, thin), basis = upright(axis)
        if shape == .cylinder { return .cylinder(radius: radius, half: max(size[axis] / 2, thin), center: center, basis: basis) }
        // Each point needs the nearer cap's middle within one radius.
        let half = points.reduce(0.0) { h, p in
            let a = across(p)
            return max(h, abs(p[axis] - center[axis]) - max(0, radius * radius - a * a).squareRoot())
        }
        return .capsule(radius: radius, halfLine: half, center: center, basis: basis)
    }

    /// Turns Y to another axis.
    private static func upright(_ axis: Int) -> simd_double3x3 {
        switch axis {
        case 0: .init([0, 0, 1], [1, 0, 0], [0, 1, 0])
        case 2: .init([0, 1, 0], [0, 0, 1], [1, 0, 0])
        default: matrix_identity_double3x3
        }
    }

    private static func joined(_ shapes: [CollisionShape], isObstacle: Bool, _ points: [SIMD3<Double>], _ triangles: [SIMD3<Int32>],
                               _ scale: SIMD3<Double>, _ sources: [ObjectID: PhysicsSourceMesh]) throws -> any PhysicsCollider {
        guard !shapes.isEmpty else { throw SimulationCacheError("Add collision shapes in Game Asset first, or choose another shape.") }
        guard simd_reduce_min(simd_abs(scale)) > 1e-9 else { throw SimulationCacheError("The object has no size along one axis. Scale it up first.") }
        var solids = [PhysicsConvexCollider](), surfaces = [PhysicsMeshCollider]()
        let around = shapes.contains(where: \.followsMesh) ? points.map { $0 / scale } : []
        for stored in shapes {
            let shape = stored.refitted(to: around)
            let r = shape.transform.rotation
            let q = simd_quatd(ix: r.x, iy: r.y, iz: r.z, r: r.w)
            guard shape.transform.translation.isFinite, simd_length(q).isFinite, simd_length(q) > 1e-6 else {
                throw SimulationCacheError("A Game Asset collision shape has an invalid place. Reset it.")
            }
            let turn = simd_double3x3(q.normalized), center = shape.transform.translation * scale
            // The scaled axes of the shape. They stay square unless a turned shape is stretched unevenly.
            let axes = simd_double3x3(diagonal: scale) * turn
            let lengths = SIMD3(simd_length(axes[0]), simd_length(axes[1]), simd_length(axes[2]))
            var basis = simd_double3x3(axes[0] / lengths.x, axes[1] / lengths.y, axes[2] / lengths.z)
            let square = max(abs(simd_dot(basis[0], basis[1])), abs(simd_dot(basis[1], basis[2])), abs(simd_dot(basis[2], basis[0]))) < 1e-7
            // All of these shapes are their own mirror image.
            if simd_determinant(basis) < 0 { basis[0] = -basis[0] }
            func even(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-4 * max(a, b) }
            switch shape.geometry {
            case .box(let size):
                if square { solids.append(.box(half: size / 2 * lengths, center: center, basis: basis)); continue }
                solids.append(try .hull((0..<8).map { i in
                    center + axes * (size / 2 * SIMD3(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1))
                }))
            case .sphere(let radius):
                let s = simd_abs(scale)
                if even(s.min(), s.max()) { solids.append(.sphere(radius: radius * s.max(), center: center)); continue }
                solids.append(try stretched(radius, 0, center, axes))
            case .capsule(let radius, let height):
                let line = max(0, height / 2 - radius)
                if square, even(lengths.x, lengths.z), even(lengths.x, lengths.y) {
                    solids.append(.capsule(radius: radius * lengths.x, halfLine: line * lengths.y, center: center, basis: basis))
                } else { solids.append(try stretched(radius, line, center, axes)) }
            case .fittedHull(let corners): solids.append(try .hull(corners.map { center + axes * $0 }))
            case .convexHull(let id), .mesh(let id):
                var cloud = points, faces = triangles
                if let id {
                    guard let source = sources[id] else {
                        throw SimulationCacheError("The object that a Game Asset collision shape follows is missing. Choose it again.")
                    }
                    cloud = source.points.map { $0 * scale }
                    faces = source.triangles
                }
                if case .mesh = shape.geometry, isObstacle {
                    surfaces.append(try mesh(cloud, faces, mirrored: scale.x * scale.y * scale.z < 0))
                } else { solids.append(try .hull(cloud)) }
            }
        }
        if surfaces.isEmpty, solids.count == 1 { return solids[0] }
        if solids.isEmpty, surfaces.count == 1 { return surfaces[0] }
        return PhysicsJoinedCollider(solids, meshes: surfaces)
    }

    /// A ball or capsule that uneven scale turned into something else, as a hull with the exact volume.
    private static func stretched(_ radius: Double, _ line: Double, _ center: SIMD3<Double>, _ axes: simd_double3x3) throws -> PhysicsConvexCollider {
        var points = [SIMD3<Double>]()
        // Rings of 14 from pole to pole, 126 points in all.
        for ring in 0...10 {
            let angle = Double.pi * Double(ring) / 10
            for k in 0..<(ring == 0 || ring == 10 ? 1 : 14) {
                let turn = 2 * Double.pi * (Double(k) + (ring % 2 == 0 ? 0 : 0.5)) / 14
                let p = SIMD3(sin(angle) * cos(turn), cos(angle), sin(angle) * sin(turn)) * radius
                points.append(p)
                if line > 0, ring == 5 { points[points.count - 1].y = k % 2 == 0 ? line : -line } else { points[points.count - 1].y += ring < 5 ? line : ring > 5 ? -line : 0 }
            }
        }
        let hull = try PhysicsConvexCollider.hull(points.map { axes * $0 })
        let exact = (4 / 3 * Double.pi * radius * radius * radius + 2 * .pi * radius * radius * line) * abs(simd_determinant(axes))
        let grow = cbrt(exact / hull.volume)
        return try .hull(points.map { center + axes * ($0 * grow) })
    }
}

/// A floor without end. Solid below its height in the frame of its pose.
struct PhysicsGroundCollider: PhysicsCollider {
    let height: Double
    var center: SIMD3<Double> { .zero }
    var volume: Double { 0 }
    var inertiaPerMass: simd_double3x3 { matrix_identity_double3x3 }
    var isSurface: Bool { true }

    private func plane(_ pose: PhysicsPose) -> (normal: SIMD3<Double>, point: SIMD3<Double>) {
        let n = pose.rotation.act([0, 1, 0])
        return (n, pose.position + n * height)
    }

    func bounds(_ pose: PhysicsPose) -> PhysicsBounds {
        let far = 1e15, (n, p) = plane(pose)
        var result = PhysicsBounds(lower: .init(repeating: -far), upper: .init(repeating: far))
        if n.y > 1 - 1e-15 { result.upper.y = p.y }
        return result
    }

    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold] {
        guard let shape = other as? PhysicsConvexCollider else {
            return other.isSurface ? [] : other.contacts(otherPose, with: self, pose, margin: margin).map(\.flipped)
        }
        let (n, origin) = plane(pose)
        let placed = PlacedConvex(shape, otherPose, from: otherPose.position)
        let level = simd_dot(origin - otherPose.position, n)
        // Every corner is measured alone, which is exact for a plane.
        guard simd_dot(placed.p, n) - shape.reach < level + margin else { return [] }
        return withUnsafeTemporaryAllocation(of: PhysicsContactPoint.self, capacity: 24 + (shape.hull?.vertexCount ?? 0)) { buffer in
            let points = buffer.baseAddress!
            var count = 0
            func add(_ p: SIMD3<Double>, _ id: Int) {
                let gap = simd_dot(p, n) - level
                guard gap < margin else { return }
                (points + count).initialize(to: .init(position: p - n * (gap / 2), depth: -gap, feature: PhysicsFeature.corner(id, second: true)))
                count += 1
            }
            let m = placed.m, h = shape.half, r = shape.radius
            switch shape.kind {
            case .sphere: add(placed.p - n * r, 0)
            case .capsule:
                add(placed.p - m.columns.1 * h.y - n * r, 0)
                add(placed.p + m.columns.1 * h.y - n * r, 1)
            case .box:
                for i in 0..<8 { add(placed.p + m * (h * SIMD3(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1)), i) }
            case .hull:
                if let hull = shape.hull { for i in 0..<hull.vertexCount { add(placed.p + m * hull.vertices[i], i) } }
            case .cylinder:
                let l = placed.local(n), across = (l.x * l.x + l.z * l.z).squareRoot()
                let down = l.y >= 0 ? -1.0 : 1.0
                // The lowest point of the rim, its counterpart on the other end, and the end itself once it is nearly flat.
                let side = across > 1e-9 ? SIMD3(-l.x / across * r, 0, -l.z / across * r) : SIMD3(r, 0, 0)
                if abs(l.y) <= across || across > 1e-5 { add(placed.p + m * (side + SIMD3(0, h.y * down, 0)), down < 0 ? 40 : 41) }
                if across > 1e-5 { add(placed.p + m * (side - SIMD3(0, h.y * down, 0)), down < 0 ? 41 : 40) }
                if abs(l.y) > across {
                    for k in 0..<16 {
                        let a = Double(k) * .pi / 8
                        add(placed.p + m * SIMD3(cos(a) * r, h.y * down, sin(a) * r), k + (down < 0 ? 0 : 16))
                    }
                }
            }
            count = PhysicsClipping.reduce(points, count, normal: n, size: shape.reach)
            guard count > 0 else { return [] }
            return [.init(normal: n, points: (0..<count).map {
                .init(position: points[$0].position + otherPose.position, depth: points[$0].depth, feature: points[$0].feature)
            })]
        }
    }

    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint? {
        let (n, p) = plane(pose), d = simd_dot(point - p, n)
        return d > limit ? nil : .init(position: point - n * d, normal: n, distance: d)
    }

    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)? {
        let (n, p) = plane(pose), gap = simd_dot(start - p, n) - radius, speed = -simd_dot(motion, n)
        guard speed > 0, gap <= speed else { return nil }
        return (max(gap, 0) / speed, n)
    }
}
