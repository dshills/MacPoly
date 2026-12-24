import Foundation
import PolyCore
import simd

/// The shapes that USD describes with a few numbers instead of points.
enum USDShapes {
    static let types: Set = ["Sphere", "Cube", "Cylinder", "Cone", "Capsule", "Plane", "Cylinder_1", "Capsule_1"]
    /// The numbers that give each shape its size.
    static let sizes = ["radius", "height", "size", "width", "length", "radiusTop", "radiusBottom"]
    private static let segments = 32

    /// `value` looks up a number, and `axis` is the letter of the shape's spine.
    static func geometry(_ type: String, name: String, axis: String?, value: (String) -> Double?) -> FBXGeometry? {
        func size(_ key: String, _ usual: Double) -> Double { abs(value(key) ?? usual) }
        var shape = FBXGeometry(name: name)
        shape.normals = []
        shape.maps = [("st", [])]
        let half = Double.pi / 2, steps = 8
        switch type {
        case "Sphere":
            let r = size("radius", 1)
            revolve((0...2 * steps).map { let a = Double($0) / Double(2 * steps) * .pi - half; return (r * cos(a), r * sin(a), cos(a), sin(a)) }, into: &shape)
        case "Cylinder", "Cylinder_1", "Cone":
            let h = size("height", 2) / 2, plain = size("radius", 1)
            let low = type == "Cylinder_1" ? size("radiusBottom", 1) : plain, high = type == "Cone" ? 0 : type == "Cylinder_1" ? size("radiusTop", 1) : plain
            let slope = simd_normalize(SIMD2(2 * h, low - high))
            guard slope.x.isFinite else { return nil }
            revolve([(low, -h, slope.x, slope.y), (high, h, slope.x, slope.y)], into: &shape)
        case "Capsule", "Capsule_1":
            let h = size("height", 1) / 2, plain = size("radius", 0.5), low = type == "Capsule" ? plain : size("radiusBottom", 0.5), high = type == "Capsule" ? plain : size("radiusTop", 0.5)
            let below = (0...steps).map { let a = Double($0) / Double(steps) * half - half; return (low * cos(a), low * sin(a) - h, cos(a), sin(a)) }
            let above = (0...steps).map { let a = Double($0) / Double(steps) * half; return (high * cos(a), high * sin(a) + h, cos(a), sin(a)) }
            revolve(h > 0 ? below + above : below + above.dropFirst(), into: &shape)
        case "Cube":
            let h = size("size", 2) / 2
            for face in 0..<6 {
                let i = face / 2, sign = face % 2 == 0 ? 1.0 : -1
                var n = SIMD3<Double>.zero, u = n, v = n
                n[i] = sign; u[(i + 1) % 3] = sign; v[(i + 2) % 3] = 1
                square(n * h, u * h, v * h, n, into: &shape)
            }
            weld(&shape)
        case "Plane":
            let w = size("width", 2) / 2, l = size("length", 2) / 2
            // Width and length lie along fixed directions for each spine.
            let (n, u, v): (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>) = switch axis { case "X": ([1, 0, 0], [0, 0, w], [0, l, 0]); case "Y": ([0, 1, 0], [w, 0, 0], [0, 0, l]); default: ([0, 0, 1], [w, 0, 0], [0, l, 0]) }
            square(.zero, simd_dot(simd_cross(u, v), n) < 0 ? -u : u, v, n, into: &shape)
            return shape
        default: return nil
        }
        if axis == "X" || axis == "Y", type != "Sphere", type != "Cube" {
            func turn(_ p: SIMD3<Double>) -> SIMD3<Double> { axis == "X" ? [p.z, p.x, p.y] : [p.y, p.z, p.x] }
            shape.points = shape.points.map(turn)
            shape.normals = shape.normals?.map(turn)
        }
        return shape.points.allSatisfy(\.isFinite) ? shape : nil
    }

    private static func square(_ center: SIMD3<Double>, _ u: SIMD3<Double>, _ v: SIMD3<Double>, _ normal: SIMD3<Double>, into shape: inout FBXGeometry) {
        let start = UInt32(shape.points.count)
        shape.points += [center - u - v, center + u - v, center + u + v, center - u + v]
        shape.corners += (0..<4).map { start + $0 }
        shape.counts.append(4)
        shape.normals? += Array(repeating: normal, count: 4)
        shape.maps[0].values += [[0, 1], [1, 1], [1, 0], [0, 0]]
    }

    /// Points in the same place become one.
    private static func weld(_ shape: inout FBXGeometry) {
        var known = [SIMD3<Double>: UInt32](), kept = [SIMD3<Double>]()
        let map = shape.points.map { p -> UInt32 in
            if let old = known[p] { return old }
            known[p] = UInt32(kept.count)
            kept.append(p)
            return UInt32(kept.count - 1)
        }
        shape.points = kept
        shape.corners = shape.corners.map { map[Int($0)] }
    }

    /// Turns an outline around Z, from the bottom up: distance, height and the direction it faces. Open ends get a flat lid.
    private static func revolve(_ outline: [(r: Double, z: Double, nr: Double, nz: Double)], into shape: inout FBXGeometry) {
        let n = segments
        func direction(_ i: Int) -> SIMD2<Double> { let a = Double(i % n) / Double(n) * 2 * .pi; return [cos(a), sin(a)] }
        // A ring without size is a single point.
        let isPoint = outline.map { $0.r < 1e-12 }
        var starts = [UInt32]()
        for (i, ring) in outline.enumerated() {
            starts.append(UInt32(shape.points.count))
            if isPoint[i] { shape.points.append([0, 0, ring.z]) } else { for s in 0..<n { let d = direction(s); shape.points.append([ring.r * d.x, ring.r * d.y, ring.z]) } }
        }
        func corner(_ ring: Int, _ s: Int, turn: Double) {
            let d = direction(s), o = outline[ring], middle = Double(s) + turn
            shape.corners.append(starts[ring] + (isPoint[ring] ? 0 : UInt32(s % n)))
            shape.normals?.append(isPoint[ring] && abs(o.nz) > 0.999 ? [0, 0, o.nz > 0 ? 1 : -1] : [o.nr * d.x, o.nr * d.y, o.nz])
            shape.maps[0].values.append([Float(middle / Double(n)), 1 - Float(ring) / Float(outline.count - 1)])
        }
        for ring in 0..<outline.count - 1 where !(isPoint[ring] && isPoint[ring + 1]) {
            for s in 0..<n {
                if isPoint[ring] { corner(ring, s, turn: 0.5) } else { corner(ring, s, turn: 0); corner(ring, s + 1, turn: 0) }
                if isPoint[ring + 1] { corner(ring + 1, s, turn: 0.5) } else { corner(ring + 1, s + 1, turn: 0); corner(ring + 1, s, turn: 0) }
                shape.counts.append(isPoint[ring] || isPoint[ring + 1] ? 3 : 4)
            }
        }
        for (ring, up) in [(0, -1.0), (outline.count - 1, 1.0)] where !isPoint[ring] {
            for i in 0..<n {
                let s = up > 0 ? i : n - 1 - i, d = direction(s)
                shape.corners.append(starts[ring] + UInt32(s))
                shape.normals?.append([0, 0, up])
                shape.maps[0].values.append([Float(0.5 + d.x / 2), Float(0.5 - d.y / 2)])
            }
            shape.counts.append(UInt32(n))
        }
    }
}
