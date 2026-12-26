import Foundation
import simd

/// A detailed, clothed person on the same skeleton and proportions as the low-poly bodies, with a face and separate fingers.
/// `Shape` describes the smooth surface, `Cage` lays clean loops of quads over it, and finer levels of the cage settle onto the shape.
enum DetailedBody {
    typealias V = SIMD3<Double>

    /// Smooth union and difference: `k` is the width of the blend.
    static func smin(_ a: Double, _ b: Double, _ k: Double) -> Double { let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k * 0.25 }
    static func smax(_ a: Double, _ b: Double, _ k: Double) -> Double { -smin(-a, -b, k) }
    static func mixd(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
    static func ease(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }

    /// The first place where the ray from inside leaves the shape.
    static func hit(_ f: (V) -> Double, _ o: V, _ d: V, _ far: Double) -> V {
        var a = 0.0, b = far
        for i in 1...48 { let t = far * Double(i) / 48; if f(o + d * t) > 0 { b = t; break }; a = t }
        for _ in 0..<24 { let m = (a + b) / 2; if f(o + d * m) > 0 { b = m } else { a = m } }
        return o + d * a
    }

    /// A capsule whose radius changes along the way. `flat` squeezes it along `side`.
    struct Limb { var a: V, b: V, ra: Double, rb: Double, side = V(0, 0, 1), flat = 1.0
        func d(_ p: V) -> Double {
            let ab = b - a, t = min(max(simd_dot(p - a, ab) / simd_length_squared(ab), 0), 1)
            var q = p - (a + ab * t)
            let r = mixd(ra, rb, t)
            if flat != 1 { let s = simd_dot(q, side); q += side * (s / flat - s); let l = simd_length(q); return (l - r) * (l > 1e-9 ? min(1, max(flat, 0.35 + 0.65 * flat)) : 1) }
            return simd_length(q) - r
        } }
    struct Egg {
        // Most ellipsoids are axis-aligned. Rotate only the ones that tilt.
        var c: V, r: V, turn: simd_quatd? = nil
        func d(_ p: V) -> Double {
            let delta = p - c
            let q = turn?.inverse.act(delta) ?? delta
            let k0 = simd_length(q / r), k1 = simd_length(q / (r * r))
            return k1 > 1e-9 ? k0 * (k0 - 1) / k1 : -r.min()
        } }

    /// The measures of a figure, in meters, from the same rules as the low-poly bodies.
    struct Size: Sendable {
        var h = 1.0, head = 0.135, legs = 0.5, w = 0.95
        /// The drawn figures have finer limbs than their width alone would give.
        var slim = false
        var bareLegs = false
        var chin: Double { h * (1 - head) }
        var hip: Double { h * legs }
        var neck: Double { chin - h * 0.022 }
        var trunk: Double { neck - hip }
        var hh: Double { h * head }
        var bulk: Double { w.squareRoot() }
        var armR: Double { h * (slim ? 0.0245 : 0.030) * bulk }
        var legR: Double { h * (slim ? 0.0445 : 0.050) * bulk }
        var half: Double { min(h * 0.112 * w, trunk * 0.62) }
        var sx: Double { half * 0.92 }
        var sy: Double { neck - trunk * 0.135 }
        var arm: Double { hip * 0.40 + trunk * 0.42 }
        var ax: Double { max(h * 0.052 * w, legR * 1.12) }
        var ay: Double { h * 0.050 }
        var footZ: Double { h * 0.06 }
        var ex: Double { sx + arm * 0.52 }
        var wx: Double { sx + arm }
        var kx: Double { ax * 0.98 }
        var ky: Double { ay + (hip - ay) * 0.5 }
        var palm: Double { h * (slim ? 0.0195 : 0.0215) * (1 + head) }
    }

    /// The smooth shape of a clothed person. Negative inside.
    struct Shape: Sendable {
        let s: Size, face: FaceForm
        /// A full hand, which the cage brings along with its own surface.
        let hand: HandModel?
        var fingerAxis: [(V, V, V, Double)] = [] // base, middle joint, tip, radius
        var thumb: (V, V, V, Double)
        init(_ s: Size, face: FaceForm = .init(.init()), hand: HandModel? = nil) {
            self.s = s
            self.face = face
            self.hand = hand
            let p = s.palm, x = s.wx, y = s.sy
            // Index at the front, little finger at the back.
            let lengths = [1.88, 2.06, 1.94, 1.52], spread = [0.86, 0.29, -0.28, -0.83], base = [1.58, 1.66, 1.58, 1.42]
            for i in 0..<4 {
                let a = V(x + p * base[i], y, p * spread[i]), end = V(x + p * (base[i] + lengths[i]), y - p * 0.03, p * spread[i] * 1.10)
                fingerAxis.append((a, a + (end - a) * 0.5 + V(0, p * 0.02, 0), end, p * (i == 3 ? 0.205 : 0.235)))
            }
            thumb = (V(x + p * 0.42, y - p * 0.12, p * 0.80), V(x + p * 1.12, y - p * 0.30, p * 1.42), V(x + p * 1.85, y - p * 0.36, p * 1.72), p * 0.265)
        }

        func trunk(_ q: V) -> Double {
            let p = V(abs(q.x), q.y, q.z), h = s.h, w = s.w, b = s.bulk, t = s.trunk, hip = s.hip
            var d = Egg(c: [0, hip + t * 0.72, -h * 0.002], r: [s.half * (s.slim ? 0.90 : 0.94), t * (s.slim ? 0.32 : 0.36), h * 0.066 * b]).d(p)                       // rib cage
            let slim = s.slim
            d = smin(d, Egg(c: [0, hip + t * (slim ? 0.44 : 0.34), h * 0.002], r: [h * (slim ? 0.062 : 0.074) * w, t * 0.30, h * (slim ? 0.047 : 0.052) * b]).d(p), h * (slim ? 0.035 : 0.05))           // waist
            // On a slim figure the hips begin at the waist and widen in one slope down to the thighs.
            d = smin(d, slim ? Egg(c: [0, hip + h * 0.002, 0], r: [h * 0.112 * w, h * 0.100, h * 0.062 * b]).d(p) : Egg(c: [0, hip + t * 0.02, 0], r: [h * 0.092 * w, h * 0.075, h * 0.060 * b]).d(p), h * 0.05)                 // pelvis
            d = smin(d, Egg(c: [h * 0.042 * w, hip - h * 0.012, -h * 0.034 * b], r: [h * 0.047, h * 0.052, h * 0.042]).d(p), h * 0.03) // seat
            d = smin(d, Egg(c: [s.half * 0.46, hip + t * 0.76, h * 0.042 * b], r: [s.half * 0.50, t * 0.135, h * 0.030]).d(p), h * (s.slim ? 0.036 : 0.022)) // chest
            d = smin(d, Egg(c: [s.half * 0.50, hip + t * 0.76, -h * 0.040 * b], r: [s.half * 0.44, t * 0.20, h * 0.026]).d(p), h * 0.03)  // shoulder blade
            d = smin(d, Limb(a: [s.sx * 0.05, s.neck - h * (slim ? 0.030 : 0.004), -h * 0.014], b: [s.sx * 0.98, s.sy + s.armR * 0.32, -h * 0.004], ra: h * (slim ? 0.018 : 0.030) * b, rb: s.armR * 0.80).d(p), h * 0.030) // trapezius
            // A groove down the middle of the chest and of the back.
            d += h * (slim ? 0.0010 : 0.0035) * exp(-pow(p.x / (h * (slim ? 0.016 : 0.010)), 2)) * (ease(hip + t * 0.25, hip + t * 0.5, p.y) * (1 - ease(hip + t * 0.85, hip + t * 0.95, p.y)))
            return d
        }
        func throat(_ p: V) -> Double {
            let r = min(s.h * 0.0285 * s.bulk, s.hh * 0.22) * (face.isAnime ? 0.70 : 1)
            var d = Limb(a: [0, s.neck - s.h * 0.03, -s.h * 0.008], b: [0, s.chin + s.hh * 0.22, s.hh * -0.02], ra: r * 1.12, rb: r).d(p)
            let q = V(abs(p.x), p.y, p.z)
            d = smin(d, Limb(a: [r * 0.22, s.neck - s.h * 0.018, r * 0.75], b: [r * 0.95, s.chin + s.hh * 0.18, -r * 0.45], ra: r * 0.20, rb: r * 0.22).d(q), r * 0.35)
            return d
        }
        func arm(_ q: V) -> Double {
            let h = s.h, r = s.armR, y = s.sy, a = s.arm
            var d = Limb(a: [s.sx * 0.96, y, 0], b: [s.ex, y, 0], ra: r * 1.02, rb: r * 0.74).d(q)
            d = smin(d, Egg(c: [s.sx + a * 0.045, y + r * 0.20, 0], r: [a * 0.145, r * 1.16, r * 1.24]).d(q), r * 0.5)      // deltoid
            d = smin(d, Egg(c: [s.sx + a * 0.31, y - r * 0.02, r * 0.34], r: [a * 0.135, r * 0.78, r * 0.72]).d(q), r * 0.4)  // biceps
            d = smin(d, Egg(c: [s.sx + a * 0.29, y - r * 0.05, -r * 0.40], r: [a * 0.150, r * 0.78, r * 0.68]).d(q), r * 0.4) // triceps
            d = smin(d, Limb(a: [s.ex, y, 0], b: [s.wx, y, 0], ra: r * 0.76, rb: r * 0.54, side: [0, 1, 0], flat: 0.92).d(q), r * 0.35)
            d = smin(d, Egg(c: [s.ex + a * 0.115, y + r * 0.02, r * 0.10], r: [a * 0.150, r * 0.82, r * 0.92]).d(q), r * 0.45) // forearm
            d = smin(d, Egg(c: [s.ex - r * 0.05, y, -r * 0.42], r: [r * 0.55, r * 0.42, r * 0.42]).d(q), r * 0.3)             // elbow
            _ = h
            return d
        }
        func simpleHand(_ q: V) -> Double {
            let p = s.palm, x = s.wx, y = s.sy
            var d = Limb(a: [x - p * 0.3, y, 0], b: [x + p * 0.55, y, 0], ra: p * 0.60, rb: p * 0.72, side: [0, 1, 0], flat: 0.72).d(q)
            d = smin(d, Egg(c: [x + p * 0.95, y + p * 0.02, 0], r: [p * 0.98, p * 0.40, p * 1.06]).d(q), p * 0.25)
            d = smin(d, Egg(c: [x + p * 0.62, y - p * 0.20, p * 0.62], r: [p * 0.62, p * 0.33, p * 0.42], turn: simd_quatd(angle: -0.45, axis: [0, 1, 0])).d(q), p * 0.2) // ball of the thumb
            d = smin(d, Egg(c: [x + p * 0.70, y - p * 0.18, -p * 0.62], r: [p * 0.62, p * 0.28, p * 0.32]).d(q), p * 0.2)
            var f = 1e9
            for a in fingerAxis {
                // Slightly thicker at the joints.
                var one = smin(Limb(a: a.0, b: a.1, ra: a.3 * 1.05, rb: a.3 * 0.98).d(q), Limb(a: a.1, b: a.2, ra: a.3 * 0.98, rb: a.3 * 0.78).d(q), p * 0.03)
                one = smin(one, Egg(c: a.1 + V(0, a.3 * 0.12, 0), r: V(repeating: a.3 * 1.02)).d(q), p * 0.10)
                f = smin(f, one, p * 0.05)
                d = smin(d, Egg(c: a.0 + V(0, p * 0.10, 0), r: V(p * 0.26, p * 0.24, p * 0.24)).d(q), p * 0.12) // knuckle
            }
            d = smin(d, f, p * 0.16)
            let t = smin(Limb(a: thumb.0, b: thumb.1, ra: thumb.3 * 1.25, rb: thumb.3).d(q), Limb(a: thumb.1, b: thumb.2, ra: thumb.3 * 1.02, rb: thumb.3 * 0.78).d(q), p * 0.06)
            return smin(d, t, p * 0.20)
        }
        func leg(_ q: V) -> Double {
            let h = s.h, r = s.legR, k = V(s.kx, s.ky, h * 0.004), top = V(max(s.kx, r * 0.98), s.hip - h * 0.01, 0)
            var d = Limb(a: top, b: k + V(0, r * 0.3, 0), ra: r * 1.12, rb: r * 0.76).d(q)
            let mid = (top + k) / 2
            d = smin(d, Egg(c: mid + V(r * 0.12, h * 0.02, r * 0.32), r: [r * 0.78, h * 0.115, r * 0.70]).d(q), r * 0.4)      // front of the thigh
            d = smin(d, Egg(c: k + V(-r * 0.42, h * 0.036, r * 0.20), r: [r * 0.40, h * 0.032, r * 0.40]).d(q), r * 0.35)       // inner knee muscle
            d = smin(d, Egg(c: mid + V(-r * 0.05, 0, -r * 0.34), r: [r * 0.72, h * 0.105, r * 0.62]).d(q), r * 0.4)
            d = smin(d, Egg(c: k + V(0, 0, r * 0.26), r: [r * 0.54, r * 0.66, r * 0.56]).d(q), r * 0.35)                        // kneecap
            d = smin(d, Limb(a: k, b: [s.ax, s.ay + h * 0.02, -h * 0.004], ra: r * 0.74, rb: r * 0.50).d(q), r * 0.35)
            d = smin(d, Egg(c: [s.kx + r * 0.12, s.ky - h * 0.062, -r * 0.30], r: [r * 0.66, h * 0.064, r * 0.66]).d(q), r * 0.4) // calf
            return d
        }
        /// Cross sections in knee-relative coordinates. Local +X is lateral
        /// on either side of the body. The medial calf peaks lower than the
        /// lateral head and the shin stays much straighter than the back.
        func bareLeg(_ q: V, clothed: Double) -> Double {
            let t = (q.y - s.ky) / (s.ky - s.ay)
            guard t > -0.91, t < 0.70 else { return clothed }
            let r = s.legR
            func bell(_ at: Double, _ spread: Double) -> Double {
                let a = (t - at) / spread
                return exp(-a * a)
            }
            let x = (q.x - mixd(s.kx, s.ax, ease(0, -1, t))) / r
            let outer = ease(-0.28, 0.28, x)
            let thigh = ease(0.04, 0.61, t)
            let calf = bell(mixd(-0.38, -0.30, outer), 0.196)
            let shin = ease(-0.02, -0.76, t)
            let knee = bell(0, 0.075)
            let inner = bell(0.135, 0.084) * (1 - outer)
            let width = 0.595 + 0.465 * thigh + 0.064 * knee + 0.074 * inner
                      + 0.212 * calf - 0.185 * shin - 0.052 * bell(-0.116, 0.065)
            let front = 0.66 + 0.49 * thigh - 0.34 * shin + 0.07 * inner
            let rear = 0.61 + 0.43 * thigh + 0.43 * calf - 0.18 * shin - 0.105 * knee
            let depth = (front + rear) * 0.5
            let z = q.z / r - (front - rear) * 0.5
            let cap = 0.208 * bell(0.007, 0.072) * exp(-pow(x / 0.39, 2))
            let ridge = 0.052 * bell(-0.32, 0.25) * exp(-pow((x + 0.06) / 0.24, 2))
            let longitudinal = (z - (cap + ridge) * ease(0, 0.45, z)) / depth
            let radial = x / width
            let skin = (sqrt(radial * radial + longitudinal * longitudinal) - 1) * min(width, depth) * r
            return mixd(clothed, skin, ease(-0.91, -0.77, t) * ease(0.70, 0.51, t))
        }

        func foot(_ q: V) -> Double {
            let h = s.h, b = s.bulk, x = s.ax
            var d = Egg(c: [x, h * 0.026, -h * 0.012], r: [h * 0.029 * b, h * 0.040, h * 0.036]).d(q)
            d = smin(d, Limb(a: [x, h * 0.046, h * 0.002], b: [x + h * 0.003, h * 0.022, s.footZ], ra: h * 0.029 * b, rb: h * 0.026 * b, side: [0, 1, 0], flat: 0.86).d(q), h * 0.02)
            d = smin(d, Egg(c: [x + h * 0.003, h * 0.016, s.footZ + h * 0.016], r: [h * 0.034 * b, h * 0.025, h * 0.042]).d(q), h * 0.015)
            d = smin(d, Egg(c: [x + h * 0.002, h * 0.004, h * 0.024], r: [h * 0.030 * b, h * 0.022, h * 0.072]).d(q), h * 0.012)
            d -= h * 0.0022 * (1 - ease(h * 0.010, h * 0.0125, q.y)) // sole
            return smax(d, -q.y, h * 0.002)
        }

        // The face, in head units: x and z in shares of the head's height, y from the chin (0) to the crown (1).
        func head(_ q: V) -> Double {
            let u = s.hh, p = V(abs(q.x) / u, (q.y - s.chin) / u, q.z / u)
            if face.isAnime { return face.head(p) * u * 0.9 }
            var d = Egg(c: [0, 0.625, -0.045], r: [0.325, 0.372, 0.425]).d(p)                                         // skull
            d = smin(d, Egg(c: [0, 0.37, 0.09], r: [0.272, 0.31, 0.285]).d(p), 0.12)                                  // face
            d = smin(d, Limb(a: [0.205, 0.225, 0.0], b: [0.060, 0.070, 0.268], ra: 0.048, rb: 0.052).d(p), 0.12)        // jaw
            d = smin(d, Egg(c: [0, 0.062, 0.300], r: [0.068, 0.056, 0.056]).d(p), 0.07)                               // chin
            d = smin(d, Egg(c: [0.165, 0.375, 0.215], r: [0.090, 0.085, 0.085]).d(p), 0.09)                            // cheek
            d = smin(d, Limb(a: [0.03, 0.585, 0.352], b: [0.205, 0.600, 0.245], ra: 0.026, rb: 0.024).d(p), 0.07)        // brow
            d = smax(d, -Egg(c: [0.142, 0.505, 0.410], r: [0.074, 0.046, 0.070]).d(p), 0.06)                          // eye socket
            d = smin(d, Limb(a: [0, 0.520, 0.310], b: [0, 0.385, 0.370], ra: 0.040, rb: 0.050).d(p), 0.05)
            d = smin(d, Limb(a: [0, 0.560, 0.345], b: [0, 0.395, 0.432], ra: 0.022, rb: 0.027).d(p), 0.045)              // nose
            d = smin(d, Egg(c: [0, 0.375, 0.432], r: [0.036, 0.032, 0.036]).d(p), 0.030)
            d = smin(d, Egg(c: [0.036, 0.362, 0.392], r: [0.024, 0.024, 0.036]).d(p), 0.026)
            d += 0.006 * exp(-(pow((p.x - 0.020) / 0.010, 2) + pow((p.y - 0.338) / 0.012, 2) + pow((p.z - 0.410) / 0.018, 2)))   // nostril
            d = smin(d, Egg(c: [0, 0.225, 0.290], r: [0.125, 0.095, 0.080]).d(p), 0.06)                                // around the mouth
            d = smin(d, Limb(a: [0.014, 0.243, 0.362], b: [0.080, 0.228, 0.326], ra: 0.0165, rb: 0.007).d(p), 0.022)      // upper lip
            d = smin(d, Limb(a: [0.0, 0.199, 0.358], b: [0.074, 0.214, 0.326], ra: 0.0205, rb: 0.007).d(p), 0.022)        // lower lip
            return d * u * 0.9
        }
        /// How far the hair stands off the head, in strands that are combed back from a parting.
        func hair(_ q: V) -> Double {
            let u = s.hh, p = V(q.x / u, (q.y - s.chin) / u, q.z / u)
            // A smooth cap that locks of hair can stand on.
            if face.isAnime { return u * 0.012 }
            let top = ease(0.62, 0.95, p.y), front = ease(0.05, 0.36, p.z), part = p.x - 0.10
            // Strands run front to back over the top and downward at the sides and the back.
            let across = mixd(atan2(p.x, -p.z + 0.02) * 1.15, part * 5.2 + 0.7 * sin(p.z * 5), top), flow = across * 7 + 1.4 * sin(p.y * 7 + across * 2) * (1 - top) + 1.1 * sin(p.z * 6) * top
            let relief = 0.020 * (1 - abs(sin(flow))) + 0.009 * (1 - abs(sin(flow * 2.3 + 1)))
            return u * (0.040 + 0.030 * top + 0.045 * top * front + relief)
        }

        /// Everything at once, with the thickness and hems of the clothes.
        func whole(_ q: V) -> Double {
            let h = s.h, p = V(abs(q.x), q.y, q.z), t = s.trunk, r = s.armR
            var d = 1e9
            let hipTop = s.hip + t * 0.197
            if q.y > s.hip - h * 0.12, p.x < s.half * 2, q.y < s.chin + s.hh * 0.3 {
                var b = trunk(q)
                // The shirt hangs over the belt with a soft fold.
                let shirt = ease(hipTop, hipTop + h * 0.004, q.y) * (1 - ease(s.neck - h * 0.004, s.neck + h * 0.002, q.y))
                let ripple = 0.0016 * h * sin(q.y / h * 190 + 5 * sin(atan2(q.x, q.z) * 2) + 2 * sin(atan2(q.x, q.z) * 5)) * (1 - ease(s.hip + t * 0.20, s.hip + t * 0.55, q.y))
                b -= shirt * (h * 0.0045 + max(0, ripple))
                let belt = ease(s.hip + t * 0.124, s.hip + t * 0.132, q.y) * (1 - ease(hipTop - h * 0.002, hipTop, q.y))
                b -= belt * h * 0.0065
                d = b
            }
            if q.y > s.neck - h * 0.05 { d = smin(d, throat(q), h * 0.022) }
            if p.x > s.sx * 0.6, q.y > s.hip {
                var a = arm(p)
                let sleeve = 1 - ease(s.sx + s.arm * 0.352, s.sx + s.arm * 0.360, p.x)
                a -= sleeve * h * (0.0040 + 0.0012 * max(0, sin(p.x / h * 260 + 2 * sin(atan2(q.z, q.y - s.sy) * 2))))
                let hem = ease(s.sx + s.arm * 0.325, s.sx + s.arm * 0.330, p.x) * sleeve
                a -= hem * h * 0.0014
                d = smin(d, a, h * 0.018)
                if hand == nil, p.x > s.wx - s.palm * 2 { d = smin(d, simpleHand(p), r * 0.35) }
            }
            if q.y < s.hip + h * 0.06 {
                func one(_ q: V) -> Double {
                    var l = leg(q)
                    let bootTop = s.ky - h * 0.085, boot = 1 - ease(bootTop - h * 0.0015, bootTop + h * 0.0015, q.y)
                    let angle = atan2(q.x - s.kx, q.z)
                    // Folds around the knee and above the boots.
                    let near = exp(-pow((q.y - s.ky) / (h * 0.030), 2)) + exp(-pow((q.y - bootTop - h * 0.018) / (h * 0.018), 2)) + 0.7 * exp(-pow((q.y - s.hip + h * 0.05) / (h * 0.02), 2))
                    l -= (1 - boot) * h * (0.0050 + 0.0024 * near * max(-0.3, sin(q.y / h * 230 + 2.8 * sin(angle + 0.6) + 1.5 * sin(angle * 2 + q.y / h * 40))) * (0.55 + 0.45 * sin(angle * 1.5 + q.y / h * 90)))
                    l -= boot * h * (0.0060 + 0.0022 * ease(bootTop - h * 0.012, bootTop - h * 0.010, q.y))
                    if s.bareLegs { l = bareLeg(q, clothed: l) }
                    if q.y < s.ay + h * 0.07 { l = smin(l, foot(q), h * 0.012) }
                    return l
                }
                d = smin(d, smin(one(q), one([-q.x, q.y, q.z]), h * (s.slim ? 0.004 + 0.016 * ease(s.hip - h * 0.09, s.hip - h * 0.02, q.y) : 0.004)), h * (s.slim ? 0.022 : 0.012))
            }
            if q.y > s.neck - h * 0.03 { d = smin(d, head(q), s.hh * 0.035) }
            return d
        }
        func out(_ p: V) -> V { let e = s.h * 1e-3; return simd_normalize(V(head(p + V(e, 0, 0)) - head(p - V(e, 0, 0)), head(p + V(0, e, 0)) - head(p - V(0, e, 0)), head(p + V(0, 0, e)) - head(p - V(0, 0, e)))) }
        func pull(_ q: V, far: Double) -> V {
            var p = q; let e = s.h * 1e-4
            for _ in 0..<7 {
                let f = whole(p)
                if abs(f) < s.h * 1e-6 { break }
                let g = V(whole(p + V(e, 0, 0)) - whole(p - V(e, 0, 0)), whole(p + V(0, e, 0)) - whole(p - V(0, e, 0)), whole(p + V(0, 0, e)) - whole(p - V(0, 0, e))) / (2 * e)
                let l = simd_length_squared(g); if l < 0.05 { break }
                p -= g * (min(max(f, -far), far) / max(l, 0.35))
            }
            // The nose is found from the front, because its points start deep inside.
            let u = s.hh, a = q / u, y = (q.y - s.chin) / u
            let near = q.z > 0 ? ease(0.105, 0.060, abs(a.x)) * ease(0.300, 0.335, y) * ease(0.56, 0.48, y) : 0
            if near > 0 { p += (hit(head, [q.x, q.y, u * 0.2], [0, 0, 1], u * 0.4) - p) * near }
            let m = p - q, l = simd_length(m)
            return l > far ? q + m * (far / l) : p
        }
    }
}
