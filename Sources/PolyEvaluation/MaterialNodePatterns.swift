import Foundation
import simd

/// The mathematics of the visual material nodes. Projects from before 1.14 rely on the exact results of the
/// standard settings, so those paths keep their order of operations.
enum NodePattern {
    typealias Point = SIMD3<Float>
    typealias Lane = SIMD4<Float>

    @inline(__always) static func fract(_ x: Float) -> Float { x - floorf(x) }
    @inline(__always) static func unit(_ x: Float) -> Float { max(0, min(1, x)) }
    @inline(__always) static func safe(_ x: Float) -> Float { x.isFinite ? x : 0 }

    // MARK: Hashes and noise

    @inline(__always)
    static func hash(_ p: Point) -> Float {
        let q = Point(fract(p.x * 0.1031), fract(p.y * 0.1031), fract(p.z * 0.1031))
        let d = simd_dot(q, Point(q.y + 33.33, q.z + 33.33, q.x + 33.33))
        let r = q + Point(repeating: d)
        return fract((r.x + r.y) * r.z)
    }

    @inline(__always)
    static func hash3(_ p: Point) -> Point {
        var q = Point(fract(p.x * 0.1031), fract(p.y * 0.1030), fract(p.z * 0.0973))
        q += Point(repeating: simd_dot(q, Point(q.y + 33.33, q.z + 33.33, q.x + 33.33)))
        return Point(fract((q.x + q.y) * q.z), fract((q.x + q.z) * q.y), fract((q.y + q.z) * q.x))
    }

    static func noise(_ p: Point) -> Float {
        let i = Point(floorf(p.x), floorf(p.y), floorf(p.z)), f = p - i
        let u = f * f * (Point(repeating: 3) - 2 * f)
        let n000 = hash(i), n100 = hash(i + Point(1, 0, 0)), n010 = hash(i + Point(0, 1, 0)), n110 = hash(i + Point(1, 1, 0))
        let n001 = hash(i + Point(0, 0, 1)), n101 = hash(i + Point(1, 0, 1)), n011 = hash(i + Point(0, 1, 1)), n111 = hash(i + Point(1, 1, 1))
        let x00 = n000 + (n100 - n000) * u.x, x10 = n010 + (n110 - n010) * u.x
        let x01 = n001 + (n101 - n001) * u.x, x11 = n011 + (n111 - n011) * u.x
        let y0 = x00 + (x10 - x00) * u.y, y1 = x01 + (x11 - x01) * u.y
        return y0 + (y1 - y0) * u.z
    }

    enum Clouds: String { case fbm, turbulence, ridged }

    static func clouds(_ p: Point, detail: Int, roughness: Float = 0.5, lacunarity: Float = 2.02, type: Clouds = .fbm) -> Float {
        var sum: Float = 0, strength: Float = 0.5, frequency: Float = 1, total: Float = 0
        for _ in 0..<max(1, min(8, detail)) {
            var n = noise(p * frequency)
            switch type {
            case .fbm: break
            case .turbulence: n = abs(2 * n - 1)
            case .ridged: n = 1 - abs(2 * n - 1); n *= n
            }
            sum += strength * n
            total += strength
            strength *= roughness
            frequency *= lacunarity
        }
        return total > 0 ? unit(sum / total) : 0
    }

    static func warp(_ p: Point, _ amount: Float) -> Point {
        guard amount != 0 else { return p }
        let shift = Point(noise(p + Point(13.5, 7.1, 3.3)), noise(p + Point(41.7, 23.9, 11.1)), noise(p + Point(5.9, 61.3, 29.7)))
        return p + (shift - 0.5) * (2 * amount)
    }

    // MARK: Normalized 3D fBM

    /// Independent CPU sampler for the measured Blender 5.3 Noise Fac profile.
    /// The existing noise texture uses its own value noise and octave conventions.
    /// Gradient lattice method: Ken Perlin, "Improving Noise" (2002).
    /// Integer mixing: Bob Jenkins's public-domain lookup3 finalizer (2006).
    /// No Blender source or third-party implementation is included.
    struct BlenderNoiseFac: Sendable {
        enum Failure: Error {
            case unsupportedSettings, invalidScale, invalidRoughness, invalidCoordinate
        }

        private let scale: Float
        private let weights: Point
        private let weightSum: Float

        init(scale: Float, roughness: Float, detail: Float = 2, lacunarity: Float = 2, distortion: Float = 0,
             dimensions: Int = 3, normalized: Bool = true, mode: String = "FBM", output: String = "Fac") throws {
            guard dimensions == 3, normalized, mode == "FBM", output == "Fac",
                  detail == 2, lacunarity == 2, distortion == 0 else { throw Failure.unsupportedSettings }
            guard (0...1000).contains(scale) else { throw Failure.invalidScale }
            guard (0...1).contains(roughness) else { throw Failure.invalidRoughness }
            self.scale = scale
            // Detail 2 includes the base octave and two finer octaves.
            weights = Point(1, roughness, roughness * roughness)
            weightSum = weights.x + weights.y + weights.z
        }

        /// Supply the original Blender-space vector before Scale. A stored
        /// Float32 (1 - V) can lose bits, so reversing it cannot guarantee the source UV.
        func sample(at coordinate: Point) throws -> Float {
            let p = coordinate * scale
            // Bound all three octaves before converting lattice origins to integers.
            guard abs(p.x) <= 4096, abs(p.y) <= 4096, abs(p.z) <= 4096 else { throw Failure.invalidCoordinate }
            let bands = Point(Self.noise(p), Self.noise(p * 2), Self.noise(p * 4))
            let terms = bands * weights
            return 0.5 * ((terms.x + terms.y + terms.z) / weightSum) + 0.5
        }

        // The duplicate directions in the 16-way improved-noise basis are intentional.
        private static let gradients: [Point] = [
            [1, 1, 0], [-1, 1, 0], [1, -1, 0], [-1, -1, 0],
            [1, 0, 1], [-1, 0, 1], [1, 0, -1], [-1, 0, -1],
            [0, 1, 1], [0, -1, 1], [0, 1, -1], [0, -1, -1],
            [1, 1, 0], [0, -1, 1], [-1, 1, 0], [0, -1, -1]
        ]

        private static func gradient(_ x: Int32, _ y: Int32, _ z: Int32) -> Point {
            func step(_ word: UInt32, _ prior: UInt32, _ turn: Int) -> UInt32 {
                let rotated = (prior << turn) | (prior >> (32 - turn))
                return (word ^ prior) &- rotated
            }
            // Three signed lattice indices, 12 bytes, seed 13. Wrap in UInt32.
            let start: UInt32 = 0xdeadbeef &+ 12 &+ 13
            let i = UInt32(bitPattern: x) &+ start
            let j = UInt32(bitPattern: y) &+ start
            let k = UInt32(bitPattern: z) &+ start
            let k1 = step(k, j, 14), i1 = step(i, k1, 11), j1 = step(j, i1, 25)
            let k2 = step(k1, j1, 16), i2 = step(i1, k2, 4), j2 = step(j1, i2, 14)
            return gradients[Int(step(k2, j2, 24) & 15)]
        }

        private static func fade(_ t: Float) -> Float {
            // Blender 5.3 CPU readings match a Float cube and a Double quadratic.
            // Narrow ramps amplify a one-ULP change in Fac if the cube is promoted too early.
            let cube = t * t * t
            let d = Double(t)
            return Float(Double(cube) * (10 + d * (6 * d - 15)))
        }

        private static func noise(_ p: Point) -> Float {
            let cell = p.rounded(.down)
            let origin = SIMD3<Int32>(cell)
            let f = p - cell
            let wx = fade(f.x), wy = fade(f.y), wz = fade(f.z)

            func pair(_ y: Int32, _ z: Int32) -> Float {
                func projection(_ x: Int32) -> Float {
                    let slope = gradient(origin.x + x, origin.y + y, origin.z + z)
                    let terms = slope * (f - Point(Float(x), Float(y), Float(z)))
                    return terms.x + terms.y + terms.z
                }
                return (1 - wx) * projection(0) + wx * projection(1)
            }
            func plane(_ z: Int32) -> Float {
                (1 - wy) * pair(0, z) + wy * pair(1, z)
            }
            // Signed 3D noise gain, applied before octave weighting.
            return 0.982 * ((1 - wz) * plane(0) + wz * plane(1))
        }
    }

    // MARK: Cells

    enum Feature: String { case f1, f2, smooth, edge }
    enum Metric: String { case euclidean, manhattan, chebychev }

    struct Cell {
        var distance: Float
        var color: Point
        var position: Point
    }

    // Signed PCG3D with wrapping arithmetic. Blender 5.3 uses the lattice
    // sample for both the point's jitter and the color of the cell.
    @inline(__always)
    private static func cellSeed(_ index: SIMD3<Int32>) -> Point {
        @inline(__always) func mix(_ v: SIMD3<Int32>) -> SIMD3<Int32> {
            let x = v.x &+ v.y &* v.z
            let y = v.y &+ v.z &* x
            return SIMD3(x, y, v.z &+ x &* y)
        }
        let v = mix(index &* 1_664_525 &+ 1_013_904_223)
        return Point(mix(v ^ (v &>> 16)) & Int32.max) / Float(Int32.max)
    }

    static func blenderCells(_ p: Point, feature: Feature, metric: Metric, randomness: Float, softness: Float) -> Cell {
        let base = floor(p), fraction = p - base
        guard let ix = Int32(exactly: base.x), let iy = Int32(exactly: base.y), let iz = Int32(exactly: base.z) else {
            return Cell(distance: 0, color: .zero, position: .zero)
        }
        let index = SIMD3(ix, iy, iz)
        if feature == .edge {
            // The nearest point determines the first side of every candidate
            // bisector. Keep the 27 vectors on the stack for the second pass.
            return withUnsafeTemporaryAllocation(of: Point.self, capacity: 27) { offsets in
                var best = Cell(distance: .infinity, color: .zero, position: .zero)
                var i = 0
                for z in -1...1 {
                    for y in -1...1 {
                        for x in -1...1 {
                            let offset = SIMD3(Int32(x), Int32(y), Int32(z))
                            let seed = cellSeed(index &+ offset)
                            let r = Point(offset) + seed * randomness - fraction
                            offsets[i] = r
                            i += 1
                            let d = simd_length_squared(r)
                            if d < best.distance { best = Cell(distance: d, color: seed, position: r) }
                        }
                    }
                }
                var edge = Float.infinity
                for other in offsets {
                    let across = other - best.position, squared = simd_length_squared(across)
                    if squared > 0.0001 {
                        edge = min(edge, simd_dot((best.position + other) * 0.5, across / sqrtf(squared)))
                    }
                }
                return Cell(distance: edge, color: best.color, position: p + best.position)
            }
        }
        let width = min(0.5, softness * 0.5)
        let smooth = feature == .smooth && width > 0
        let radius = smooth ? 2 : 1
        var first = Cell(distance: .infinity, color: .zero, position: .zero), second = first
        for z in -radius...radius {
            for y in -radius...radius {
                for x in -radius...radius {
                    let offset = SIMD3(Int32(x), Int32(y), Int32(z))
                    let grid = Point(offset), color = cellSeed(index &+ offset)
                    let site = grid + color * randomness, r = site - fraction
                    let d: Float = switch metric {
                    case .euclidean: simd_length(r)
                    case .manhattan: abs(r.x) + abs(r.y) + abs(r.z)
                    case .chebychev: max(abs(r.x), abs(r.y), abs(r.z))
                    }
                    let sample = Cell(distance: d, color: color, position: site)
                    if smooth && first.distance.isFinite {
                        let t = 0.5 + 0.5 * (first.distance - d) / width
                        if t <= 0 { continue }
                        if t >= 1 { first = sample; continue }
                        let h = t * t * (3 - 2 * t), correction = width * h * (1 - h)
                        first.distance = first.distance * (1 - h) + d * h - correction
                        first.color = first.color * (1 - h) + color * h - correction / (1 + 3 * width)
                        first.position = first.position * (1 - h) + site * h - correction / (1 + 3 * width)
                    } else if d < first.distance {
                        second = first
                        first = sample
                    } else if d < second.distance {
                        second = sample
                    }
                }
            }
        }
        var result = feature == .f2 ? second : first
        result.position += base
        return result
    }

    static func cells(_ p: Point, feature: Feature, metric: Metric, randomness: Float, softness: Float) -> Cell {
        let n = Point(floorf(p.x), floorf(p.y), floorf(p.z)), f = p - n
        @inline(__always) func offset(_ cell: Point) -> Point {
            let o = hash3(cell)
            return randomness == 1 ? o : 0.5 + (o - 0.5) * randomness
        }
        @inline(__always) func measure(_ r: Point) -> Float {
            switch metric {
            case .euclidean: simd_dot(r, r)
            case .manhattan: abs(r.x) + abs(r.y) + abs(r.z)
            case .chebychev: max(abs(r.x), abs(r.y), abs(r.z))
            }
        }
        @inline(__always) func tint(_ cell: Point) -> Point { hash3(cell + Point(7.1, 13.7, 19.3)) }
        var first: Float = 8, second: Float = 8, best = n, next = n, toBest = Point.zero, toNext = Point.zero
        var sum: Float = 0, color = Point.zero, place = Point.zero
        let hardness = 24 / max(0.02, softness)
        for z in -1...1 {
            for y in -1...1 {
                for x in -1...1 {
                    let g = Point(Float(x), Float(y), Float(z)), cell = n + g
                    let r = g + offset(cell) - f, d = measure(r)
                    if feature == .smooth {
                        let length = metric == .euclidean ? sqrtf(d) : d
                        let share = expf(-hardness * length)
                        sum += share
                        color += tint(cell) * share
                        place += (p + r) * share
                    }
                    if d < first {
                        second = first; next = best; toNext = toBest
                        first = d; best = cell; toBest = r
                    } else if d < second {
                        second = d; next = cell; toNext = r
                    }
                }
            }
        }
        switch feature {
        case .f1:
            return Cell(distance: unit(metric == .euclidean ? sqrtf(first) : first), color: tint(best), position: p + toBest)
        case .f2:
            return Cell(distance: metric == .euclidean ? sqrtf(second) : second, color: tint(next), position: p + toNext)
        case .smooth:
            guard sum > 1e-30 else { return Cell(distance: 1, color: tint(best), position: p + toBest) }
            return Cell(distance: unit(-logf(sum) / hardness), color: color / sum, position: place / sum)
        case .edge:
            // Half the way to another cell point, measured straight across the border.
            @inline(__always) func border(_ r: Point) -> Float {
                let across = r - toBest, length = simd_length(across)
                return length > 1e-5 ? simd_dot(0.5 * (toBest + r), across / length) : 8
            }
            var nearest = border(toNext)
            let middle = best - n, reach = simd_length(toBest)
            for z in -2...2 {
                for y in -2...2 {
                    for x in -2...2 where x != 0 || y != 0 || z != 0 {
                        // A border is at least half as far as its cell is farther than the nearest one.
                        let g = middle + Point(Float(x), Float(y), Float(z)), low = g - f
                        guard simd_length(simd_max(simd_max(low, -(low + 1)), .zero)) - reach < 2 * nearest else { continue }
                        nearest = min(nearest, border(g + offset(n + g) - f))
                    }
                }
            }
            return Cell(distance: unit(nearest), color: tint(best), position: p + toBest)
        }
    }

    // MARK: Regular patterns

    static func checker(_ p: Point, scale: Float) -> Float {
        guard let x = Int(exactly: floorf(p.x * scale + 1e-4)), let y = Int(exactly: floorf(p.y * scale + 1e-4)),
              let z = Int(exactly: floorf(p.z * scale + 1e-4)) else { return 0 }
        return ((x &+ y &+ z) & 1) != 0 ? 1 : 0
    }

    struct Bricks {
        var mortar: Float, softness: Float, bias: Float, width: Float, height: Float, shift: Float, every: Float

        /// The mix between both brick colors, and how much mortar covers the point.
        func at(_ p: Point) -> (tint: Float, mortar: Float) {
            let row = floorf(p.y / height)
            let moved = p.x + (fmodf(abs(row), every) == 0 ? 0 : shift * width)
            let column = floorf(moved / width), x = moved - column * width, y = p.y - row * height
            let tint = unit(hash(Point(column, row, 17)) + bias)
            let border = min(min(x, y), min(width - x, height - y))
            guard border < mortar else { return (tint, 0) }
            guard softness > 0 else { return (tint, 1) }
            let t = unit((1 - border / mortar) / softness)
            return (tint, t * t * (3 - 2 * t))
        }
    }

    static func magic(_ q: Point, depth: Int, distortion: Float) -> Point {
        let turn = 2 * Float.pi, p = Point(fmodf(q.x, turn), fmodf(q.y, turn), fmodf(q.z, turn))
        var x = sinf((p.x + p.y + p.z) * 5), y = cosf((-p.x + p.y - p.z) * 5), z = -cosf((-p.x - p.y + p.z) * 5), d = distortion
        if depth > 0 {
            x *= d; y *= d; z *= d
            y = -cosf(x - y + z) * d
            if depth > 1 { x = cosf(x - y - z) * d }
            if depth > 2 { z = sinf(-x - y - z) * d }
            if depth > 3 { x = -cosf(-x + y - z) * d }
            if depth > 4 { y = -sinf(-x + y + z) * d }
            if depth > 5 { y = -cosf(-x + y + z) * d }
            if depth > 6 { x = cosf(x + y + z) * d }
            if depth > 7 { z = sinf(x + y - z) * d }
            if depth > 8 { x = -cosf(-x - y + z) * d }
            if depth > 9 { y = -sinf(x - y + z) * d }
        }
        if d != 0 { d *= 2; x /= d; y /= d; z /= d }
        return simd_clamp(Point(0.5 - x, 0.5 - y, 0.5 - z), .zero, .one)
    }

    // MARK: Color

    static func hsv(_ c: Point) -> Point {
        let high = max(c.x, c.y, c.z), range = high - min(c.x, c.y, c.z)
        guard high > 0, range > 0 else { return Point(0, 0, high) }
        var h = c.x == high ? (c.y - c.z) / range : c.y == high ? 2 + (c.z - c.x) / range : 4 + (c.x - c.y) / range
        h /= 6
        return Point(h < 0 ? h + 1 : h, range / high, high)
    }

    static func rgb(_ c: Point) -> Point {
        let h = c.x, k = Point(fract(h) * 6, fract(h + 2 / 3) * 6, fract(h + 1 / 3) * 6)
        let pure = simd_clamp(Point(abs(k.x - 3), abs(k.y - 3), abs(k.z - 3)) - 1, .zero, .one)
        return c.z * (1 + (pure - 1) * c.y)
    }

    enum Blend: String {
        case mix, multiply, add, screen, darken, lighten, burn, dodge, overlay, softLight
        case linearLight, difference, exclusion, subtract, divide, hue, saturation, color, value
    }

    static func mix(_ a: Lane, _ b: Lane, _ t: Float, mode: Blend) -> Lane {
        switch mode {
        case .mix: return a + (b - a) * t
        case .multiply: return a + (a * b - a) * t
        case .add: return simd_clamp(a + b * t, .zero, .one)
        case .screen: return a + ((.one - (.one - a) * (.one - b)) - a) * t
        default: break
        }
        let p = Point(a.x, a.y, a.z), q = Point(b.x, b.y, b.z)
        @inline(__always) func each(_ f: (Float, Float) -> Float) -> Point { Point(f(p.x, q.x), f(p.y, q.y), f(p.z, q.z)) }
        let blended: Point
        switch mode {
        case .darken: blended = simd_min(p, q)
        case .lighten: blended = simd_max(p, q)
        case .burn: blended = each { x, y in x >= 1 ? 1 : y <= 0 ? 0 : max(0, 1 - (1 - x) / y) }
        case .dodge: blended = each { x, y in x <= 0 ? 0 : y >= 1 ? 1 : min(1, x / (1 - y)) }
        case .overlay: blended = each { x, y in x < 0.5 ? 2 * x * y : 1 - 2 * (1 - x) * (1 - y) }
        case .softLight: blended = each { x, y in (1 - x) * x * y + x * (1 - (1 - x) * (1 - y)) }
        case .linearLight: blended = p + 2 * q - 1
        case .difference: blended = simd_abs(p - q)
        case .exclusion: blended = p + q - 2 * p * q
        case .subtract: blended = p - q
        case .divide: blended = each { x, y in abs(y) > 1e-6 ? x / y : x }
        case .hue, .saturation, .color, .value:
            let x = hsv(p), y = hsv(q)
            // A gray has no hue of its own, so it leaves the color alone.
            switch mode {
            case .hue: blended = y.y > 0 ? rgb(Point(y.x, x.y, x.z)) : p
            case .saturation: blended = x.y > 0 ? rgb(Point(x.x, y.y, x.z)) : p
            case .color: blended = y.y > 0 ? rgb(Point(y.x, y.y, x.z)) : p
            default: blended = rgb(Point(x.x, x.y, y.z))
            }
        default: blended = q
        }
        return Lane(p + (blended - p) * t, a.w + (b.w - a.w) * t)
    }

    // MARK: Numbers

    enum Sum: String {
        case add, subtract, multiply, divide, multiplyadd, power, logarithm, sqrt, inversesqrt, abs
        case exponent, min, max, lessthan, greaterthan, sign, compare, smoothmin, smoothmax, round
        case floor, ceil, truncate, fraction, modulo, flooredmodulo, wrap, snap, pingpong, sine
        case cosine, tangent, arcsine, arccosine, arctangent, arctan2, sinh, cosh, tanh, radians
        case degrees, invert, smoothstep
    }

    static let olderSums: [String: Sum] = ["sub": .subtract, "mul": .multiply, "div": .divide, "pow": .power, "sin": .sine, "cos": .cosine, "mod": .modulo]

    static func math(_ operation: Sum, _ a: Float, _ b: Float, _ c: Float) -> Float {
        switch operation {
        case .subtract: return a - b
        case .multiply: return a * b
        case .divide: return abs(b) > 1e-6 ? a / b : 0
        case .multiplyadd: return a * b + c
        case .power: return powf(max(a, 0), b)
        case .logarithm: return a > 0 && b > 0 && b != 1 ? logf(a) / logf(b) : 0
        case .sqrt: return a > 0 ? sqrtf(a) : 0
        case .inversesqrt: return a > 0 ? 1 / sqrtf(a) : 0
        case .abs: return abs(a)
        case .exponent: return expf(a)
        case .min: return min(a, b)
        case .max: return max(a, b)
        case .lessthan: return a < b ? 1 : 0
        case .greaterthan: return a > b ? 1 : 0
        case .sign: return a > 0 ? 1 : a < 0 ? -1 : 0
        case .compare: return abs(a - b) <= max(c, 1e-5) ? 1 : 0
        case .smoothmin, .smoothmax:
            let flip: Float = operation == .smoothmin ? 1 : -1, x = a * flip, y = b * flip
            guard c > 0 else { return min(x, y) * flip }
            let h = max(c - abs(x - y), 0) / c
            return (min(x, y) - h * h * h * c / 6) * flip
        case .round: return floorf(a + 0.5)
        case .floor: return floorf(a)
        case .ceil: return ceilf(a)
        case .truncate: return truncf(a)
        case .fraction: return fract(a)
        case .modulo: return abs(b) > 1e-6 ? fmodf(a, b) : 0
        case .flooredmodulo: return abs(b) > 1e-6 ? a - floorf(a / b) * b : 0
        case .wrap:
            let range = b - c
            return abs(range) > 1e-6 ? a - range * floorf((a - c) / range) : c
        case .snap: return abs(b) > 1e-6 ? floorf(a / b) * b : 0
        case .pingpong: return abs(b) > 1e-6 ? abs(fract((a - b) / (b * 2)) * b * 2 - b) : 0
        case .sine: return sinf(a)
        case .cosine: return cosf(a)
        case .tangent: return tanf(a)
        case .arcsine: return abs(a) <= 1 ? asinf(a) : 0
        case .arccosine: return abs(a) <= 1 ? acosf(a) : 0
        case .arctangent: return atanf(a)
        case .arctan2: return atan2f(a, b)
        case .sinh: return sinhf(a)
        case .cosh: return coshf(a)
        case .tanh: return tanhf(a)
        case .radians: return a * .pi / 180
        case .degrees: return a * 180 / .pi
        case .invert: return 1 - a
        case .smoothstep:
            let t = unit(a)
            return t * t * (3 - 2 * t)
        default: return a + b
        }
    }

    enum VectorSum: String {
        case add, subtract, multiply, divide, cross, project, reflect, dot, distance, length
        case scale, normalize, absolute, minimum, maximum, floor, ceil, fraction, sine, cosine
        case tangent, modulo, snap
    }

    /// The vector, and the number for operations that make one.
    static func vector(_ operation: VectorSum, _ a: Point, _ b: Point, _ scale: Float) -> (Point, Float?) {
        @inline(__always) func each(_ f: (Float, Float) -> Float) -> Point { Point(f(a.x, b.x), f(a.y, b.y), f(a.z, b.z)) }
        func number(_ x: Float) -> (Point, Float?) { (Point(repeating: x), x) }
        switch operation {
        case .subtract: return (a - b, nil)
        case .multiply: return (a * b, nil)
        case .divide: return (each { math(.divide, $0, $1, 0) }, nil)
        case .cross: return (simd_cross(a, b), nil)
        case .project:
            let length = simd_dot(b, b)
            return (length > 0 ? b * (simd_dot(a, b) / length) : .zero, nil)
        case .reflect:
            let length = simd_length(b), n = length > 0 ? b / length : .zero
            return (a - 2 * simd_dot(a, n) * n, nil)
        case .dot: return number(simd_dot(a, b))
        case .distance: return number(simd_distance(a, b))
        case .length: return number(simd_length(a))
        case .scale: return (a * scale, nil)
        case .normalize:
            let length = simd_length(a)
            return (length > 0 ? a / length : .zero, nil)
        case .absolute: return (simd_abs(a), nil)
        case .minimum: return (simd_min(a, b), nil)
        case .maximum: return (simd_max(a, b), nil)
        case .floor: return (floor(a), nil)
        case .ceil: return (ceil(a), nil)
        case .fraction: return (a - floor(a), nil)
        case .sine: return (each { x, _ in sinf(x) }, nil)
        case .cosine: return (each { x, _ in cosf(x) }, nil)
        case .tangent: return (each { x, _ in tanf(x) }, nil)
        case .modulo: return (each { math(.modulo, $0, $1, 0) }, nil)
        case .snap: return (each { math(.snap, $0, $1, 0) }, nil)
        default: return (a + b, nil)
        }
    }
}
