import Foundation
import simd

/// Where a hat sits: a plane through the head, higher at the forehead than at the back, in the measure of the head.
struct HatLine {
    typealias V = SIMD3<Double>
    let origin: V, up: V, forward: V
    /// From the mesh to the measure of the head, and how tall the head is.
    let inside: simd_double4x4, size: Double

    init(_ head: HairHead) {
        let front = max(head.brow + 0.11, 0.04), z = 0.38, slope = 0.12 / (2 * z)
        up = simd_normalize([0, 1, -slope])
        forward = simd_normalize([0, slope, 1])
        origin = [0, front - slope * z, 0]
        inside = head.place.inverse
        size = simd_length(SIMD3(head.place.columns.1.x, head.place.columns.1.y, head.place.columns.1.z))
    }

    /// The same for a place in the measure of the head.
    func rise(_ p: V) -> Double { simd_dot(p - origin, up) }

    /// How high above the line a place of the mesh lies, in units of the mesh.
    func height(_ p: V) -> Double { rise(inside.transformPoint(p)) * size }

    /// Locks that go up into the hat outside its brim. Their lower ends would float in the air, so they are left out whole.
    func looseEnds(_ hair: [(id: UInt64, place: V)], of mesh: MeshHandle, hidden: Set<UInt64>, below hat: [V]) -> Set<UInt64> {
        func flat(_ p: V) -> (angle: Double, out: Double) {
            let q = inside.transformPoint(p) - origin, z = simd_dot(q, forward)
            return (atan2(q.x, z), (q.x * q.x + z * z).squareRoot())
        }
        var brim = [Double](repeating: 0, count: 24)
        func bin(_ angle: Double) -> Int { Int(((angle / (2 * .pi) + 1) * 24).rounded()) % 24 }
        for p in hat { let f = flat(p); brim[bin(f.angle)] = max(brim[bin(f.angle)], f.out) }
        let places = Dictionary(uniqueKeysWithValues: hair.map { ($0.id, $0.place) }), corners = mesh.corners
        var leader = Dictionary(uniqueKeysWithValues: hair.map { ($0.id, $0.id) })
        func top(_ i: UInt64) -> UInt64 { var i = i; while let next = leader[i], next != i { leader[i] = leader[next]; i = next }; return i }
        for face in mesh.faces {
            let first = top(corners[Int(face.cornerStart)].vertexID)
            for k in 1..<Int(face.cornerCount) { leader[top(corners[Int(face.cornerStart) + k].vertexID)] = first }
        }
        var gone = Set<UInt64>()
        for lock in Dictionary(grouping: hair.map(\.id), by: top).values where lock.contains(where: hidden.contains) {
            let rest = lock.filter { !hidden.contains($0) }
            guard let highest = rest.max(by: { height(places[$0]!) < height(places[$1]!) }) else { continue }
            let f = flat(places[highest]!)
            if f.out > brim[bin(f.angle)] * 0.95 { gone.formUnion(rest) }
        }
        return gone
    }
}

extension Garment {
    /// A crown around the head and the hair at its edge, a brim and a band. All of it moves with the head.
    func fittedHat(to body: FittingBody) throws -> FittedGarment {
        guard let head = body.skull else { throw PolyCoreError.invalidOperation("No head was found to put a hat on.") }
        let line = HatLine(head), n = body.points.count > 2000 ? 40 : 14, across = V(1, 0, 0), deep = body.height * 0.008 / line.size
        func own(_ p: V) -> V { let q = p - line.origin; return [simd_dot(q, across), simd_dot(q, line.up), simd_dot(q, line.forward)] }
        // The head from all sides, then the hair that comes out below the hat.
        var skin = [V]()
        for j in 0...24 { for i in 0..<48 {
            let way = HairHead.way(Double(i) / 48 * 2 * .pi, (Double(j) / 24 - 0.5) * .pi)
            skin.append(own(way * head.radius(way)))
        } }
        let top = skin.map(\.y).max() ?? 0.4
        let rim = skin.filter { $0.y > -0.06 }
        guard let left = rim.map(\.x).min(), let right = rim.map(\.x).max(), let back = rim.map(\.z).min(), let front = rim.map(\.z).max(), top > 0.05, right > left, front > back else {
            throw PolyCoreError.invalidOperation("The head has no room for a hat.")
        }
        let middle = SIMD2((left + right) / 2, (back + front) / 2), half = SIMD2((right - left) / 2, (front - back) / 2)
        func wide(_ p: V) -> Double { simd_length((SIMD2(p.x, p.z) - middle) / half) }
        // A bun or a tail may stand out further than a hat can go around, and comes out below it instead.
        let hair = body.hair.map { own(line.inside.transformPoint($0)) }.filter { (-0.05...max(deep * 3, 0.06)).contains($0.y) }.map(wide).filter { $0 < 1.3 }.max() ?? 0
        let room = 0.03 + 0.05 * looseness, girth = max(rim.map(wide).max() ?? 1, hair) + room, tall = top + 0.07 + 0.05 * looseness
        /// How wide the crown is at a height: as drawn, and never closer to the head than it should be.
        func crown(_ y: Double, _ drawn: Double) -> Double { max(girth * drawn, (skin.filter { $0.y > y - 0.04 }.map(wide).max() ?? 0) + 0.02) }

        var cloth = FittedGarment()
        func ring(_ scale: Double, _ out: Double, _ y: (SIMD2<Double>) -> Double) -> [Int] {
            (0..<n).map { i in
                let turn = (Double(i) + 0.5) / Double(n) * 2 * .pi, way = SIMD2(sin(turn), cos(turn)), flat = middle + way * half * scale + way * out
                let p = line.origin + across * flat.x + line.up * y(way) + line.forward * flat.y
                cloth.points.append(head.place.transformPoint(p))
                return cloth.points.count - 1
            }
        }
        func strip(_ low: [Int], _ high: [Int], _ slot: UInt32) {
            for i in 0..<n { let j = (i + 1) % n; cloth.faces.append([low[i], low[j], high[j], high[i]]); cloth.slots.append(slot) }
        }
        func lid(_ ring: [Int], isUp: Bool, sink: Double, _ slot: UInt32) {
            let center = ring.reduce(V.zero) { $0 + cloth.points[$1] } / Double(n), up = simd_normalize(head.place.transformDirection(line.up))
            cloth.points.append(center - up * sink * line.size)
            let hub = cloth.points.count - 1
            // Four sides where it can be.
            for i in stride(from: 0, to: n, by: 2) {
                let a = ring[i], b = ring[(i + 1) % n], c = ring[(i + 2) % n]
                cloth.faces.append(isUp ? [hub, a, b, c] : [hub, c, b, a])
                cloth.slots.append(slot)
            }
        }
        let reach = 0.26 * length, thick = 0.022, band = min(0.11, tall * 0.3)
        func curl(_ share: Double) -> (SIMD2<Double>) -> Double { { way in (0.10 * way.x * way.x - 0.05 * way.y * way.y) * share * share } }
        let inner = ring(girth, 0, { _ in 0 }), rows = n > 20 ? [0.35, 0.7, 1.0] : [0.5, 1.0]
        // The brim: out along the top, around the edge and back below.
        var last = inner
        for share in rows { let next = ring(girth, reach * share, curl(share)); strip(next, last, 0); last = next }
        for share in rows.reversed() { let next = ring(girth, reach * share, { curl(share)($0) - thick }); strip(next, last, 0); last = next }
        let below = ring(girth * 0.99, 0, { _ in -thick }), up = ring(girth * 0.97, 0, { _ in deep })
        strip(below, last, 0)
        strip(up, below, 0)
        lid(up, isUp: false, sink: 0, 0)
        // The band around the crown, a little thicker than the cloth.
        let foot = ring(girth, 0.014, { _ in 0 }), rise = ring(girth * 0.99, 0.014, { _ in band }), start = ring(crown(band, 0.985), 0, { _ in band })
        strip(inner, foot, 1)
        strip(foot, rise, 1)
        strip(rise, start, 1)
        last = start
        for (level, drawn) in n > 20 ? [(0.55, 0.95), (0.75, 0.90), (0.90, 0.82), (0.98, 0.72), (1.0, 0.60)] : [(0.65, 0.93), (0.92, 0.80), (1.0, 0.60)] {
            // Lower along the middle, as if two fingers had pinched it.
            let next = ring(crown(tall * level, drawn) * (level == 1 ? drawn / max(drawn, 0.62) : 1), 0, { way in tall * level - (level > 0.95 ? 0.02 * way.y * way.y : 0) })
            strip(last, next, 0)
            last = next
        }
        lid(last, isUp: true, sink: 0.035, 0)
        cloth.pulls = cloth.points.map { _ in VertexSkinInfluence(jointIndices: [UInt16(body.headBone), 0, 0, 0], weights: [1, 0, 0, 0]) }
        cloth.dropLoosePoints()
        return cloth
    }
}
