import Foundation
import simd

/// Several shapes that move as one.
final class PhysicsJoinedCollider: PhysicsCollider, @unchecked Sendable {
    let center: SIMD3<Double>
    let volume: Double
    let inertiaPerMass: simd_double3x3
    let isSurface: Bool
    private let solids: [PhysicsConvexCollider]
    /// Obstacles only. Their middle is measured from `center`.
    private let meshes: [(collider: PhysicsMeshCollider, offset: SIMD3<Double>)]

    /// The parts are placed by their own centers. Where they overlap, the material counts once.
    init(_ parts: [PhysicsConvexCollider], meshes: [PhysicsMeshCollider] = []) {
        let mass = Self.mass(of: parts)
        let middle = mass?.center ?? meshes.first?.center ?? .zero
        center = middle
        volume = (mass?.volume ?? 0) + meshes.reduce(0) { $0 + $1.volume }
        inertiaPerMass = mass?.inertia ?? meshes.first?.inertiaPerMass ?? matrix_identity_double3x3
        solids = parts.map { $0.moved(to: $0.center - middle) }
        self.meshes = meshes.map { ($0, $0.center - middle) }
        isSurface = !meshes.isEmpty
    }

    private func pose(_ pose: PhysicsPose, _ offset: SIMD3<Double>) -> PhysicsPose {
        .init(position: pose.position + pose.rotation.act(offset), rotation: pose.rotation)
    }

    func bounds(_ pose: PhysicsPose) -> PhysicsBounds {
        let all = solids.map { $0.bounds(pose) } + meshes.map { $0.collider.bounds(self.pose(pose, $0.offset)) }
        return all.dropFirst().reduce(all.first ?? .init(lower: pose.position, upper: pose.position)) { $0.union($1) }
    }

    func contacts(_ pose: PhysicsPose, with other: any PhysicsCollider, _ otherPose: PhysicsPose, margin: Double) -> [PhysicsManifold] {
        var result = [PhysicsManifold]()
        func add(_ found: [PhysicsManifold], _ part: Int) {
            for var manifold in found {
                for i in manifold.points.indices { manifold.points[i].feature = PhysicsFeature.mixed(manifold.points[i].feature, UInt64(part)) }
                result.append(manifold)
            }
        }
        let bounds = other.bounds(otherPose).expanded(by: margin)
        for (i, part) in solids.enumerated() where part.bounds(pose).overlaps(bounds) {
            add(part.contacts(pose, with: other, otherPose, margin: margin), i)
        }
        for (i, part) in meshes.enumerated() {
            let placed = self.pose(pose, part.offset)
            if part.collider.bounds(placed).overlaps(bounds) {
                add(part.collider.contacts(placed, with: other, otherPose, margin: margin), solids.count + i)
            }
        }
        return result
    }

    func closest(to point: SIMD3<Double>, _ pose: PhysicsPose, limit: Double) -> PhysicsSurfacePoint? {
        func nearest(_ p: SIMD3<Double>, _ limit: Double, except: Int) -> (hit: PhysicsSurfacePoint, part: Int)? {
            var best: (hit: PhysicsSurfacePoint, part: Int)?
            for (i, part) in solids.enumerated() where i != except {
                if let hit = part.closest(to: p, pose, limit: min(limit, best?.hit.distance ?? limit)), hit.distance < best?.hit.distance ?? .infinity { best = (hit, i) }
            }
            for (i, part) in meshes.enumerated() where solids.count + i != except {
                let hit = part.collider.closest(to: p, self.pose(pose, part.offset), limit: max(0, min(limit, best?.hit.distance ?? limit)))
                if let hit, hit.distance < best?.hit.distance ?? .infinity { best = (hit, solids.count + i) }
            }
            return best
        }
        guard var best = nearest(point, limit, except: -1) else { return nil }
        guard best.hit.distance < 0 else { return best.hit }
        // From inside, the surface of one part may lie within another. Go on until the outside.
        var covered = false
        for _ in 0..<8 {
            guard let next = nearest(best.hit.position, 0, except: best.part), next.hit.distance < 0 else { break }
            best = next
            covered = true
        }
        if covered {
            let out = best.hit.position - point, l = simd_length(out)
            best.hit.distance = -l
            if l > 0 { best.hit.normal = out / l }
        }
        return best.hit
    }

    func cast(from start: SIMD3<Double>, motion: SIMD3<Double>, radius: Double, _ pose: PhysicsPose) -> (fraction: Double, normal: SIMD3<Double>)? {
        var best: (fraction: Double, normal: SIMD3<Double>)?
        for part in solids {
            if let hit = part.cast(from: start, motion: motion, radius: radius, pose), hit.fraction < best?.fraction ?? .infinity { best = hit }
        }
        for part in meshes {
            if let hit = part.collider.cast(from: start, motion: motion, radius: radius, self.pose(pose, part.offset)),
               hit.fraction < best?.fraction ?? .infinity { best = hit }
        }
        return best
    }

    // MARK: Mass

    private static func mass(of parts: [PhysicsConvexCollider]) -> PhysicsMass? {
        guard let first = parts.first else { return nil }
        let origin = first.center
        // Sums of volume, first and second moments.
        var volume = 0.0, moment = SIMD3<Double>.zero, second = simd_double3x3(0)
        for part in parts {
            let c = part.center - origin
            volume += part.volume
            moment += c * part.volume
            var s = PhysicsMass.covariance(inertia: part.inertiaPerMass)
            for k in 0..<3 { s[k] += c * c[k] }
            second += s * part.volume
        }
        let still = PhysicsPose()
        let placed = parts.map { $0.moved(to: $0.center - origin) }, bounds = placed.map { $0.bounds(still) }
        for i in placed.indices.dropFirst() {
            let rivals = (0..<i).filter { j in
                bounds[i].overlaps(bounds[j]) && (PhysicsConvexContacts.manifold(placed[i], still, placed[j], still, margin: 0)?.points.contains { $0.depth > 0 } ?? false)
            }
            if rivals.isEmpty { continue }
            // Lines through the shared region meet every part exactly, so only two directions are sampled.
            var low = SIMD3(repeating: Double.infinity), high = -low
            for j in rivals {
                low = simd_min(low, simd_max(bounds[i].lower, bounds[j].lower))
                high = simd_max(high, simd_min(bounds[i].upper, bounds[j].upper))
            }
            let size = high - low
            guard size.min() > 0 else { continue }
            let axis = size.x <= size.y ? (size.x <= size.z ? 0 : 2) : (size.y <= size.z ? 1 : 2)
            let u = (axis + 1) % 3, v = (axis + 2) % 3, steps = parts.count > 12 ? 48 : 128
            let area = size[u] * size[v] / Double(steps * steps)
            var d = SIMD3<Double>.zero
            d[axis] = 1
            let lines = ([i] + rivals).map { j in (placed[j], placed[j].basis.transpose, placed[j].basis.transpose * d) }
            var spans = [(Double, Double)]()
            for a in 0..<steps {
                for b in 0..<steps {
                    var p = SIMD3<Double>.zero
                    p[u] = low[u] + size[u] * (Double(a) + 0.5) / Double(steps)
                    p[v] = low[v] + size[v] * (Double(b) + 0.5) / Double(steps)
                    guard let own = lines[0].0.crossing(lines[0].1 * (p - lines[0].0.origin), lines[0].2) else { continue }
                    spans.removeAll(keepingCapacity: true)
                    for (part, turn, along) in lines.dropFirst() {
                        guard let other = part.crossing(turn * (p - part.origin), along) else { continue }
                        let s = max(own.0, other.0), e = min(own.1, other.1)
                        if s < e { spans.append((s, e)) }
                    }
                    spans.sort { $0.0 < $1.0 }
                    var reached = -Double.infinity
                    for (s, e) in spans where e > reached {
                        let s = max(s, reached), l = e - s
                        reached = e
                        // Exact moments of a thin square column.
                        var c = p
                        c[axis] = (s + e) / 2
                        let w = l * area
                        volume -= w
                        moment -= c * w
                        for k in 0..<3 { second[k] -= c * (c[k] * w) }
                        second[axis][axis] -= w * l * l / 12
                        second[u][u] -= w * size[u] * size[u] / Double(12 * steps * steps)
                        second[v][v] -= w * size[v] * size[v] / Double(12 * steps * steps)
                    }
                }
            }
        }
        guard volume > 0 else { return nil }
        let c = moment / volume
        var covariance = second * (1 / volume)
        for k in 0..<3 { covariance[k] -= c * c[k] }
        return .init(volume: volume, center: origin + c, inertia: PhysicsMass.inertia(covariance: covariance))
    }
}
