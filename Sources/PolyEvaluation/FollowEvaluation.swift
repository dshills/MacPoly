import Foundation
import PolyCore
import PolyGeometry
import simd

/// Moves a mesh with another one, such as clothing with a body, without any weights.
enum FollowEvaluation {
    /// What holds each point to the other mesh at rest.
    private final class Fit: Sendable {
        let anchors: [Anchor]
        let shares: [Float] // cage mode, one row for each point
        let smoothed: [SIMD3<Double>]
        let triangles: [SIMD3<Int32>]
        init(anchors: [Anchor], shares: [Float], smoothed: [SIMD3<Double>], triangles: [SIMD3<Int32>]) {
            self.anchors = anchors
            self.shares = shares
            self.smoothed = smoothed
            self.triangles = triangles
        }
    }

    struct Anchor: Sendable {
        var corners = SIMD3<Int32>(repeating: -1)
        var shares = SIMD3<Double>.zero
        var offset = SIMD3<Double>.zero
        var strength = 0.0
    }

    // NSCache can be used from every thread.
    private nonisolated(unsafe) static let fits: NSCache<NSString, Fit> = {
        let cache = NSCache<NSString, Fit>()
        cache.totalCostLimit = 512 << 20
        return cache
    }()

    /// `rest` and `posed` are the other mesh before and after its bones, shape keys and simulation, in its own space.
    static func positions(of mesh: MeshHandle, settings s: FollowSettings, place: simd_double4x4,
                          rest: MeshHandle?, posed: MeshHandle?) throws -> [SIMD3<Double>] {
        let points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        let bind = s.place
        guard bind.isFinite, abs(simd_determinant(bind)) > 1e-18 else {
            throw PolyCoreError.invalidOperation("Follow has no starting place. Press Fit Again.")
        }
        guard s.manner != .object, let rest, let posed, rest.faceCount > 0 else {
            guard s.manner == .object || rest == nil else { throw PolyCoreError.invalidOperation("The followed object has no surface. Choose Whole object.") }
            let move = place * bind.inverse
            return points.map { $0 + (move.transformPoint($0) - $0) * s.strength }
        }
        guard rest.vertexCount == posed.vertexCount else {
            throw PolyCoreError.invalidOperation("The followed mesh changes its points while it moves. Follow the mesh that its bones move.")
        }
        let before = rest.vertices.map { bind.transformPoint(SIMD3(pgVec3d: $0.position)) }
        let after = posed.vertices.map { place.transformPoint(SIMD3(pgVec3d: $0.position)) }
        let key = "\(mesh.contentHashHex) \(rest.contentHashHex) \(s.fitSignature)" as NSString
        let fit: Fit
        if let known = fits.object(forKey: key) { fit = known } else {
            fit = try make(points, mesh: mesh, settings: s, rest: rest, before: before)
            fits.setObject(fit, forKey: key, cost: fit.anchors.count * 128 + fit.shares.count * 4 + fit.triangles.count * 48)
        }
        var moved: [SIMD3<Double>]
        if s.manner == .cage {
            let width = before.count
            moved = ParallelWork.map(count: points.count) { i in
                var sum = SIMD3<Double>.zero
                for k in 0..<width {
                    let share = Double(fit.shares[i * width + k])
                    sum += (after[k] - before[k]) * share
                }
                return points[i] + sum
            }
        } else {
            let turns = turning(from: before, to: after, triangles: triangles(of: rest))
            let size = cbrt(abs(simd_determinant(place) / simd_determinant(bind)))
            moved = points.indices.map { i in
                let anchor = fit.anchors[i]
                guard anchor.strength > 0 else { return points[i] }
                var target = SIMD3<Double>.zero
                for k in 0..<3 {
                    let v = Int(anchor.corners[k])
                    let offset: SIMD3<Double> = turns[v] * anchor.offset
                    target += (after[v] + offset * size) * anchor.shares[k]
                }
                return points[i] + (target - points[i]) * anchor.strength
            }
        }
        if s.smoothing > 0, !fit.smoothed.isEmpty {
            // Smooth the pose but not the garment: keep each point's detail over the smoothed shape at rest, and put it
            // back over the smoothed shape in the pose.
            let soft = smooth(moved, fit.triangles, s.smoothing)
            let turns = turning(from: fit.smoothed, to: soft, triangles: fit.triangles)
            moved = moved.indices.map { soft[$0] + turns[$0] * (points[$0] - fit.smoothed[$0]) }
        }
        guard s.strength < 1 else { return moved }
        return zip(points, moved).map { $0 + ($1 - $0) * s.strength }
    }

    private static func make(_ points: [SIMD3<Double>], mesh: MeshHandle, settings s: FollowSettings, rest: MeshHandle,
                             before: [SIMD3<Double>]) throws -> Fit {
        var anchors = [Anchor](), shares = [Float]()
        if s.manner == .cage {
            guard try rest.inspect().get().isWatertight else {
                throw PolyCoreError.invalidOperation("A cage must be closed. Fill its holes, or choose Surface.")
            }
            guard points.count * before.count <= 60_000_000 else {
                throw PolyCoreError.invalidOperation("The cage has too many points for this mesh. Use a simpler cage, or choose Surface.")
            }
            let faces = triangles(of: rest), width = before.count
            shares = ParallelWork.map(count: points.count) { cageShares(of: points[$0], cage: before, triangles: faces, count: width) }.flatMap { $0 }
        } else {
            let index = try rest.makeSurfaceIndex(targetToSource: s.place).get()
            let corners = Dictionary(uniqueKeysWithValues: rest.corners.lazy.map { ($0.id, $0.vertexID) })
            // Past the reach the hold fades out over half as much again.
            let end = s.reach * 1.5
            anchors = points.map { point in
                guard let hit = index.nearest(to: point, maxDistance: end) else { return Anchor() }
                var anchor = Anchor()
                for k in 0..<3 {
                    guard let id = corners[hit.cornerIDs[k]], let v = rest.index(ofVertex: id) else { return Anchor() }
                    anchor.corners[k] = Int32(v)
                }
                anchor.shares = hit.barycentric
                anchor.offset = point - (before[Int(anchor.corners[0])] * hit.barycentric[0] + before[Int(anchor.corners[1])] * hit.barycentric[1]
                    + before[Int(anchor.corners[2])] * hit.barycentric[2])
                anchor.strength = s.reach > 0 ? min(1, max(0, (end - hit.distance) / (end - s.reach))) : 1
                return anchor
            }
            guard anchors.contains(where: { $0.strength > 0 }) else {
                throw PolyCoreError.invalidOperation("No point lies within reach of the followed mesh. Raise Reach, or move the two together and press Fit Again.")
            }
        }
        let own = s.smoothing > 0 ? triangles(of: mesh) : []
        return Fit(anchors: anchors, shares: shares, smoothed: own.isEmpty ? [] : smooth(points, own, s.smoothing), triangles: own)
    }

    private static func triangles(of mesh: MeshHandle) -> [SIMD3<Int32>] {
        let corners = mesh.corners
        var result = [SIMD3<Int32>]()
        for face in mesh.faces {
            let start = Int(face.cornerStart)
            let around = (start..<start + Int(face.cornerCount)).compactMap { mesh.index(ofVertex: corners[$0].vertexID).map { Int32($0) } }
            guard around.count == Int(face.cornerCount), around.count >= 3 else { continue }
            for k in 1..<around.count - 1 { result.append(SIMD3(around[0], around[k], around[k + 1])) }
        }
        return result
    }

    /// How the surface turns at each point.
    private static func turning(from old: [SIMD3<Double>], to new: [SIMD3<Double>], triangles: [SIMD3<Int32>]) -> [simd_double3x3] {
        func frame(_ p: [SIMD3<Double>], _ t: SIMD3<Int32>) -> (simd_double3x3, Double)? {
            let a = p[Int(t.x)], u = p[Int(t.y)] - a, n = simd_cross(u, p[Int(t.z)] - a), long = simd_length(u), area = simd_length(n)
            guard long > 1e-15, area > 1e-24 else { return nil }
            let x = u / long, z = n / area
            return (simd_double3x3(x, simd_cross(z, x), z), area)
        }
        var turns = [simd_double3x3](repeating: .init(0), count: old.count)
        for t in triangles {
            guard let (a, area) = frame(old, t), let (b, _) = frame(new, t) else { continue }
            let turn = area * (b * a.transpose)
            for k in 0..<3 { turns[Int(t[k])] += turn }
        }
        return turns.map { sum in
            let size = cbrt(abs(simd_determinant(sum)))
            return size > 1e-300 ? MeshHandle.nearestRotation(sum * (1 / size)) : matrix_identity_double3x3
        }
    }

    private static func smooth(_ points: [SIMD3<Double>], _ triangles: [SIMD3<Int32>], _ rounds: Int) -> [SIMD3<Double>] {
        var current = points
        for _ in 0..<rounds {
            var sums = [SIMD3<Double>](repeating: .zero, count: points.count), counts = [Double](repeating: 0, count: points.count)
            for t in triangles {
                let a = Int(t.x), b = Int(t.y), c = Int(t.z), all = current[a] + current[b] + current[c]
                for i in [a, b, c] {
                    sums[i] += all - current[i]
                    counts[i] += 2
                }
            }
            for i in current.indices where counts[i] > 0 { current[i] = 0.5 * (current[i] + sums[i] / counts[i]) }
        }
        return current
    }

    /// Mean value coordinates (Ju, Schaefer and Warren 2005). They add up to one and repeat every linear motion exactly.
    static func cageShares(of x: SIMD3<Double>, cage: [SIMD3<Double>], triangles: [SIMD3<Int32>], count: Int) -> [Float] {
        var weights = [Double](repeating: 0, count: count)
        for (i, point) in cage.enumerated() where simd_distance_squared(point, x) < 1e-18 {
            weights[i] = 1
            return weights.map(Float.init)
        }
        for t in triangles {
            let v = [Int(t.x), Int(t.y), Int(t.z)]
            let d = v.map { simd_distance(cage[$0], x) }, u = zip(v, d).map { (cage[$0] - x) / $1 }
            let theta = (0..<3).map { 2 * asin(min(1, simd_distance(u[($0 + 1) % 3], u[($0 + 2) % 3]) / 2)) }
            let half = (theta[0] + theta[1] + theta[2]) / 2
            if .pi - half < 1e-9 {
                // On this triangle: its own plane coordinates count alone.
                var flat = [Double](repeating: 0, count: count)
                for k in 0..<3 { flat[v[k]] = sin(theta[k]) * d[(k + 1) % 3] * d[(k + 2) % 3] }
                let sum = flat.reduce(0, +)
                return flat.map { Float($0 / sum) }
            }
            let c = (0..<3).map { k in
                2 * sin(half) * sin(half - theta[k]) / (sin(theta[(k + 1) % 3]) * sin(theta[(k + 2) % 3])) - 1
            }
            let side = simd_determinant(simd_double3x3(u[0], u[1], u[2])) < 0 ? -1.0 : 1
            let s = c.map { side * max(0, 1 - $0 * $0).squareRoot() }
            guard s.allSatisfy({ abs($0) > 1e-9 }) else { continue }
            for k in 0..<3 {
                let a = (k + 1) % 3, b = (k + 2) % 3
                weights[v[k]] += (theta[k] - c[a] * theta[b] - c[b] * theta[a]) / (d[k] * sin(theta[a]) * s[b])
            }
        }
        let sum = weights.reduce(0, +)
        return abs(sum) > 1e-300 ? weights.map { Float($0 / sum) } : weights.map { _ in 0 }
    }
}

extension ShapingModifier {
    /// The mesh whose pose this modifier needs.
    var followTarget: ObjectID? { if case .follow(let settings) = self { settings.target } else { nil } }
}
