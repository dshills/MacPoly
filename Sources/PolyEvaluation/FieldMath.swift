import Foundation
import PolyCore
import simd

/// The arithmetic of field operations that came with scene graphs. The
/// validator has already checked every type.
enum FieldMath {
    static func value(_ node: GeometryFieldNode, _ a: [NodeValue], easing: FieldEasing) throws -> NodeValue {
        func n(_ i: Int) -> Double { a[i].floatValue! }
        func v(_ i: Int) -> SIMD3<Double> { a[i].vec3Value! }
        switch node.op {
        case .sine: return .float(sin(n(0)))
        case .cosine: return .float(cos(n(0)))
        case .floor: return .float(floor(n(0)))
        case .absolute: return .float(abs(n(0)))
        case .power:
            let result = pow(n(0), n(1))
            guard result.isFinite else {
                throw PolyCoreError.invalidOperation("Power on “\(node.id)” has no usable result. Raise only positive numbers to a fraction.")
            }
            return .float(result)
        case .modulo:
            guard n(1) != 0 else { throw PolyCoreError.invalidOperation("Division by zero at '\(node.id).b'.") }
            // The result takes the sign of the divisor, so a pattern repeats across zero.
            return .float(n(0) - n(1) * floor(n(0) / n(1)))
        case .clamp: return .float(min(max(n(1), n(2)), max(min(n(1), n(2)), n(0))))
        case .mapRange:
            let span = n(2) - n(1)
            var t = span == 0 ? (n(0) < n(1) ? 0 : 1) : min(1, max(0, (n(0) - n(1)) / span))
            switch easing {
            case .linear: break
            case .smooth: t = t * t * (3 - 2 * t)
            case .smoother: t = t * t * t * (t * (t * 6 - 15) + 10)
            }
            return .float(n(3) + (n(4) - n(3)) * t)
        case .dot: return .float(simd_dot(v(0), v(1)))
        case .cross: return .vec3(simd_cross(v(0), v(1)))
        case .normalize:
            let length = simd_length(v(0))
            return .vec3(length > 0 ? v(0) / length : .zero)
        case .scaleVector: return .vec3(v(0) * n(1))
        case .addVectors: return .vec3(v(0) + v(1))
        case .subtractVectors: return .vec3(v(0) - v(1))
        case .combine: return .vec3(SIMD3(n(0), n(1), n(2)))
        case .noise:
            return .float(GeometryNodeEvaluator.fbmNoise3D(v(0) * n(1), seed: UInt64(bitPattern: Int64(a[2].intValue!)), octaves: 3))
        default:
            return .float(voronoi(v(0) * n(1), seed: UInt64(bitPattern: Int64(a[2].intValue!))))
        }
    }

    /// Distance to the nearest of one random point per unit cell.
    static func voronoi(_ p: SIMD3<Double>, seed: UInt64) -> Double {
        let cell = SIMD3(floor(p.x), floor(p.y), floor(p.z))
        guard cell.isFinite, simd_abs(cell).max() < 0x1p52 else { return 0 }
        var nearest = Double.infinity
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 {
                    let corner = cell + SIMD3(Double(x), Double(y), Double(z))
                    let key = SIMD3<Int64>(Int64(corner.x), Int64(corner.y), Int64(corner.z))
                    let random = SIMD3(GeometryNodeEvaluator.hash3D(key.x, key.y, key.z, seed: seed),
                                       GeometryNodeEvaluator.hash3D(key.x, key.y, key.z, seed: seed &+ 0x9E37),
                                       GeometryNodeEvaluator.hash3D(key.x, key.y, key.z, seed: seed &+ 0x79B9))
                    nearest = min(nearest, simd_distance_squared(p, corner + random * 0.5 + 0.5))
                }
            }
        }
        return nearest.squareRoot()
    }
}
