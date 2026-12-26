import Foundation
import PolyCore
import simd

private typealias Pixel = SIMD4<Float>
private typealias RGB = SIMD3<Float>

/// The reference for the effects. Every function here has a twin with the same name in `CompositeEffectsMetal.swift`.
enum CompositeEffectsCPU {
    static func render(_ effect: CompositeEffect, inputs: [CompositeTile], region: FilmRegion, canvas: CompositeCanvas, frame: Int) throws -> [SIMD4<Float>] {
        let program = CompositeEffectProgram(effect, canvas: canvas, frame: frame)
        try program.check(inputs, region: region)
        let areas = program.regions(for: region).passes
        var results = [CompositeTile?](repeating: nil, count: program.passes.count)
        for (i, pass) in program.passes.enumerated() {
            guard !Task.isCancelled else { throw CancellationError() }
            guard let area = areas[i] else { continue }
            let sources = pass.sources.map { $0 < inputs.count ? inputs[$0] : results[$0 - inputs.count]! }
            results[i] = CompositeTile(region: area, pixels: run(pass, table: program.table, sources: sources, area: area, canvas: canvas))
            // Later passes may still read earlier results. The rest can go.
            for j in 0..<i where results[j] != nil && !program.passes[(i + 1)...].contains(where: { $0.sources.contains(j + inputs.count) }) { results[j] = nil }
        }
        return results[results.count - 1]!.pixels
    }

    private static func run(_ pass: CompositePass, table: [SIMD4<Float>], sources: [CompositeTile], area: FilmRegion, canvas: CompositeCanvas) -> [SIMD4<Float>] {
        let w = area.width, h = area.height
        return [Pixel](unsafeUninitializedCapacity: w * h) { out, count in
            nonisolated(unsafe) let base = out.baseAddress!
            table.withUnsafeBufferPointer { table in
                nonisolated(unsafe) let entries = UnsafeBufferPointer(rebasing: table[pass.table])
                withPointers(sources) { given in
                    nonisolated(unsafe) let given = given
                    let rows = max(1, min(h, 4096 / max(1, w * pass.work / 256))), bands = (h + rows - 1) / rows
                    DispatchQueue.concurrentPerform(iterations: bands) { band in
                        let shader = Shader(mode: pass.mode, p: pass.p, table: entries, sources: given, canvas: canvas)
                        for y in (band * rows)..<min(h, (band + 1) * rows) {
                            for x in 0..<w { (base + y * w + x).initialize(to: shader.pixel(pass.code, area.x + x, area.y + y)) }
                        }
                    }
                }
            }
            count = w * h
        }
    }

    private static func withPointers(_ tiles: [CompositeTile], _ pointers: [Window] = [], _ body: ([Window]) -> Void) {
        guard pointers.count < tiles.count else { return body(pointers) }
        let tile = tiles[pointers.count]
        tile.pixels.withUnsafeBufferPointer { withPointers(tiles, pointers + [Window(region: tile.region, pixels: $0.baseAddress!)], body) }
    }
}

private struct Window {
    let region: FilmRegion
    let pixels: UnsafePointer<Pixel>
    /// Pixels outside repeat the edge.
    @inline(__always) func at(_ x: Int, _ y: Int) -> Pixel {
        pixels[max(0, min(region.height - 1, y - region.y)) * region.width + max(0, min(region.width - 1, x - region.x))]
    }
}

@inline(__always) private func unit(_ x: Float) -> Float { x > 0 ? (x < 1 ? x : 1) : 0 }
@inline(__always) private func smooth(_ x: Float) -> Float { let t = unit(x); return t * t * (3 - 2 * t) }
@inline(__always) private func positive(_ x: Float) -> Float { x > 0 ? x : 0 }
@inline(__always) private func positive(_ c: RGB) -> RGB { RGB(positive(c.x), positive(c.y), positive(c.z)) }
@inline(__always) private func highest(_ c: RGB) -> Float { max(max(c.x, c.y), c.z) }
@inline(__always) private func lowest(_ c: RGB) -> Float { min(min(c.x, c.y), c.z) }
@inline(__always) private func luma(_ c: RGB) -> Float { c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
@inline(__always) private func power(_ c: RGB, _ e: RGB) -> RGB { RGB(powf(c.x, e.x), powf(c.y, e.y), powf(c.z, e.z)) }
@inline(__always) private func rgb(_ p: Pixel) -> RGB { RGB(p.x, p.y, p.z) }
/// Light on transparent pixels, such as a glow, has no opacity to divide by and stays as it is.
@inline(__always) private func straight(_ p: Pixel) -> RGB { p.w > 1e-6 ? rgb(p) / p.w : rgb(p) }
@inline(__always) private func covered(_ c: RGB, _ w: Float) -> Pixel { Pixel(w > 1e-6 ? c * w : c, w) }

/// Hue in sixths of the wheel, saturation, highest channel.
private func hsv(_ c: RGB) -> RGB {
    let v = highest(c), range = v - lowest(c)
    guard range > 0, v > 0 else { return RGB(0, 0, v) }
    var h: Float
    if v == c.x { h = (c.y - c.z) / range } else if v == c.y { h = (c.z - c.x) / range + 2 } else { h = (c.x - c.y) / range + 4 }
    if h < 0 { h += 6 }
    return RGB(h, range / v, v)
}

private func colors(_ c: RGB) -> RGB {
    func part(_ n: Float) -> Float {
        var k = n + c.x
        k -= 6 * floorf(k / 6)
        return c.z - c.z * c.y * unit(min(k, 4 - k))
    }
    return RGB(part(5), part(3), part(1))
}

private func hash(_ x: Int32, _ y: Int32, _ seed: UInt32) -> Float {
    var h = UInt32(bitPattern: x) &* 0x9E37_79B1 ^ UInt32(bitPattern: y) &* 0x85EB_CA77 ^ seed
    h = (h ^ (h >> 15)) &* 0x2C1B_3C6D
    h = (h ^ (h >> 12)) &* 0x297A_2D39
    h ^= h >> 15
    return Float(h >> 8) / 8_388_608 - 1
}

private struct Shader {
    let mode: SIMD2<Int32>
    let p0, p1, p2, p3: Pixel
    let table: UnsafeBufferPointer<Pixel>
    let sources: [Window]
    let canvas: CompositeCanvas

    init(mode: SIMD2<Int32>, p: [Pixel], table: UnsafeBufferPointer<Pixel>, sources: [Window], canvas: CompositeCanvas) {
        self.mode = mode
        (p0, p1, p2, p3) = (p[0], p[1], p[2], p[3])
        self.table = table
        self.sources = sources
        self.canvas = canvas
    }

    @inline(__always) func at(_ i: Int, _ x: Int, _ y: Int) -> Pixel { sources[i].at(x, y) }
    @inline(__always) func inside(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < canvas.width && y < canvas.height }

    /// Between pixels. `x` and `y` count from the center of the first pixel.
    func sample(_ i: Int, _ x: Float, _ y: Float, isEmptyOutside: Bool) -> Pixel {
        let x = max(-2, min(16386, x)), y = max(-2, min(16386, y))
        let l = floorf(x), t = floorf(y), fx = x - l, fy = y - t, ix = Int(l), iy = Int(t)
        func read(_ x: Int, _ y: Int) -> Pixel { isEmptyOutside && !inside(x, y) ? .zero : at(i, x, y) }
        let a = read(ix, iy) * (1 - fx) + read(ix + 1, iy) * fx, b = read(ix, iy + 1) * (1 - fx) + read(ix + 1, iy + 1) * fx
        return a * (1 - fy) + b * fy
    }

    func offset(_ i: Int, _ scale: Float) -> (x: Int, y: Int, distance: Float) {
        let dx = floorf(table[i].x * scale + 0.5), dy = floorf(table[i].y * scale + 0.5)
        return (Int(dx), Int(dy), (dx * dx + dy * dy).squareRoot())
    }

    func curve(_ value: Float, _ channel: Int) -> Float {
        let x = powf(positive(value), 1 / 2.2), last = table.count - 1
        let y: Float
        if x < 1 {
            let at = x * Float(last), i = min(last - 1, Int(at)), t = at - Float(i)
            y = table[i][channel] * (1 - t) + table[i + 1][channel] * t
        } else { y = table[last][channel] * x }
        return powf(positive(y), 2.2)
    }

    func ramp(_ x: Float) -> Pixel {
        let count = table.count / 2
        if !(x > table[0].x) { return table[1] }
        for i in 1..<count where x < table[2 * i].x {
            let start = table[2 * i - 2].x, t = (x - start) / (table[2 * i].x - start)
            let k = mode.x == 2 ? 0 : mode.x == 1 ? smooth(t) : t
            return table[2 * i - 1] * (1 - k) + table[2 * i + 1] * k
        }
        return table[2 * count - 1]
    }

    func mixed(_ b: RGB, _ s: RGB) -> RGB {
        func overlay(_ b: Float, _ s: Float) -> Float { b >= 1 ? b : b <= 0.5 ? 2 * b * s : 1 - 2 * (1 - b) * (1 - s) }
        switch mode.x {
        case 1: return b * s
        case 2: return b + s * RGB(1 - unit(b.x), 1 - unit(b.y), 1 - unit(b.z))
        case 3: return positive(RGB(overlay(b.x, s.x), overlay(b.y, s.y), overlay(b.z, s.z)))
        case 4: return b + s
        case 5: return positive(b - s)
        case 6:
            let l = luma(b), c = s + (l - luma(s)), low = lowest(c)
            return low < 0 && l > low ? l + (c - l) * (positive(l) / (l - low)) : c
        default: return s
        }
    }

    /// Films average distances, and count nothing as 0. Where a surface ends before the empty background, the average is too small.
    /// Neighbors tell how far the surface really is, and with it how much of the pixel it covers.
    func surface(_ x: Int, _ y: Int) -> (depth: Float, cover: Float) {
        let d = at(0, x, y).x
        guard d > 0, d.isFinite else { return (0, 0) }
        var most = d, isEdge = false
        for j in -1...1 { for i in -1...1 {
            let n = at(0, x + i, y + j).x
            if n > 0, n.isFinite { most = max(most, n) } else { isEdge = true }
        } }
        return isEdge ? (most, d / most) : (d, 1)
    }

    func gather(_ x: Int, _ y: Int) -> Pixel {
        let own = at(0, x, y), size = at(1, x, y).x * p0.x
        guard size > 0 else { return own }
        var sum = own, total: Float = 1
        for i in 0..<table.count {
            let o = offset(i, size)
            guard inside(x + o.x, y + o.y) else { continue }
            let w = unit(at(1, x + o.x, y + o.y).x - o.distance + 1)
            sum += at(0, x + o.x, y + o.y) * w
            total += w
        }
        return sum / total
    }

    /// How much each point in front of the focus covers this pixel. A point spreads its light evenly over its own circle.
    func near(_ x: Int, _ y: Int, color: Int?, sizes: Int, widest: Int) -> Pixel {
        let reach = at(widest, x, y).x
        guard reach > 0 else { return .zero }
        let radius = reach + 1, area = 3.1415927 * radius * radius / Float(table.count)
        var sum = Pixel.zero
        for i in 0..<table.count {
            let o = offset(i, radius)
            let s = at(sizes, x + o.x, y + o.y).y
            guard s > 0 else { continue }
            let w = unit(s - o.distance + 1) * area / (3.1415927 * (s * s + s + 0.33333334))
            sum += (color.map { at($0, x + o.x, y + o.y) } ?? .one) * w
        }
        return sum
    }

    func grain(_ x: Int, _ y: Int, _ seed: UInt32) -> Float {
        let u = (Float(x) + 0.5) / p0.y, v = (Float(y) + 0.5) / p0.y, l = floorf(u), t = floorf(v)
        let fx = smooth(u - l), fy = smooth(v - t), i = Int32(l), j = Int32(t)
        let a = hash(i, j, seed) * (1 - fx) + hash(i + 1, j, seed) * fx, b = hash(i, j + 1, seed) * (1 - fx) + hash(i + 1, j + 1, seed) * fx
        return a * (1 - fy) + b * fy
    }

    func pixel(_ code: CompositePassCode, _ x: Int, _ y: Int) -> Pixel {
        switch code {
        case .copy: return at(0, x, y)
        // Blender 5.3 grades the stored linear channels, including at partial coverage.
        case .liftGammaGain:
            let a = at(0, x, y)
            let lifted = (rgb(a) - RGB.one) * rgb(p0) + RGB.one
            return Pixel(power(positive(lifted * rgb(p2)), rgb(p1)), a.w)
        case .offsetPowerSlope:
            let a = at(0, x, y)
            return Pixel(power(positive(rgb(a) * rgb(p2) + rgb(p0)), rgb(p1)), a.w)
        case .colorBalance:
            let a = at(0, x, y), one = RGB.one
            let c = power(positive(straight(a)), RGB(repeating: 1 / 2.2))
            return covered(power(positive(((c - one) * rgb(p0) + one) * rgb(p1)), rgb(p2)), a.w)
        case .hueSaturation:
            let a = at(0, x, y)
            var c = positive(straight(a))
            if p0.x != 0 {
                var h = hsv(c)
                h.x += p0.x
                h.x -= 6 * floorf(h.x / 6)
                c = colors(h)
            }
            let l = luma(c)
            return covered(positive(l + (c - l) * p0.y) * p0.z, a.w)
        case .contrast:
            let a = at(0, x, y)
            return covered(power(positive(straight(a)) * p0.x / 0.18, RGB(repeating: p0.y)) * 0.18, a.w)
        case .curves:
            let a = at(0, x, y), c = straight(a)
            return covered(RGB(curve(c.x, 0), curve(c.y, 1), curve(c.z, 2)), a.w)
        case .ramp:
            let c = ramp(mode.y == 1 ? (Float(x) + 0.5) / Float(canvas.width) : at(0, x, y).x)
            return Pixel(rgb(c) * c.w, c.w)
        case .blend:
            let b = at(0, x, y), amount = unit(p0.x * (mode.y == 1 ? unit(at(2, x, y).x) : 1)), s = at(1, x, y) * amount
            let sharp = mixed(straight(b), s.w > 1e-6 ? rgb(s) / s.w : rgb(s))
            let c = rgb(b) * (1 - s.w) + rgb(s) * (1 - b.w) + sharp * (s.w * b.w)
            return Pixel(c, s.w + b.w - s.w * b.w)
        case .blurLine:
            var sum = at(0, x, y) * table[0].x
            let dx = Int(mode.x), dy = Int(mode.y)
            for i in 1..<max(1, table.count) { sum += (at(0, x + i * dx, y + i * dy) + at(0, x - i * dx, y - i * dy)) * table[i].x }
            return sum
        case .filter:
            let original = at(0, x, y)
            let amount = p3.x * (mode.y == 1 ? unit(at(1, x, y).x) : 1)
            var a = Pixel.zero, b = Pixel.zero
            for row in 0..<3 {
                let weights = row == 0 ? p0 : row == 1 ? p1 : p2
                for col in 0..<3 {
                    let sample = at(0, x + col - 1, y + 1 - row)
                    a += sample * weights[col]
                    if mode.x == 1 { b += sample * (col == 0 ? p0 : col == 1 ? p1 : p2)[row] }
                }
            }
            if mode.x == 1 {
                let edges = (a * a + b * b).squareRoot()
                return Pixel(rgb(original) * (1 - amount) + rgb(edges) * amount, original.w)
            }
            return simd.max(.zero, original * (1 - amount) + a * amount)
        case .sharpen:
            let a = at(0, x, y), soft = at(1, x, y)
            return Pixel(positive(rgb(a) + (rgb(a) - rgb(soft)) * p0.x), a.w)
        case .vignette:
            let a = at(0, x, y), dx = (Float(x) + 0.5 - p0.x) * p0.z, dy = Float(y) + 0.5 - p0.y
            let ex = dx * p1.x, ey = dy * p1.y
            let oval = (ex * ex + ey * ey).squareRoot(), circle = (dx * dx + dy * dy).squareRoot() * p1.z
            let d = oval * (1 - p0.w) + circle * p0.w, dark = 1 - p1.w * smooth((d - p2.x) / max(1e-4, p2.y - p2.x))
            return Pixel(rgb(a) * dark, a.w)
        case .lens:
            let w = Float(canvas.width), h = Float(canvas.height)
            let qx = (Float(x) + 0.5 - w / 2) * p0.w * p0.z, qy = (Float(y) + 0.5 - h / 2) * p0.z, r2 = (qx * qx + qy * qy) * p1.x
            func read(_ fringe: Float) -> (color: Pixel, cover: Float) {
                let k = (1 + p0.x * r2) * (1 + fringe * r2), sx = qx * k / p0.w + w / 2, sy = qy * k + h / 2
                let edge = min(min(sx, w - sx), min(sy, h - sy))
                return (sample(0, max(0, min(w - 1, sx - 0.5)), max(0, min(h - 1, sy - 0.5)), isEmptyOutside: false), unit(edge + 1))
            }
            let g = read(0), r = read(p0.y), b = read(-p0.y)
            return Pixel(r.color.x, g.color.y, b.color.z, g.color.w) * g.cover
        case .brightPart:
            let a = positive(rgb(at(0, x, y))), m = highest(a)
            return m > p0.x ? Pixel(a * ((m - p0.x) / m) * rgb(p1), 0) : .zero
        case .sum:
            var sum = Pixel.zero
            for i in sources.indices { sum += at(i, x, y) * p0[i] }
            return sum
        case .addLight:
            let a = at(0, x, y)
            return Pixel(rgb(a) + rgb(at(1, x, y)) * p0.x, a.w)
        case .streak:
            var sum = at(0, x, y) * p1.x
            for i in 1..<4 { sum += sample(0, Float(x) - p0.x * Float(i), Float(y) - p0.y * Float(i), isEmptyOutside: true) * p1[i] }
            return sum
        case .blurSize:
            let d = surface(x, y).depth
            guard d > 0 else { return Pixel(min(p0.z, p0.w), 0, 0, 0) }
            let away = d - p0.x, size = min(p0.w, p0.z * positive(abs(away) - p0.y) / d)
            return away > 0 ? Pixel(size, 0, 0, 0) : Pixel(0, size, 0, 0)
        case .widest:
            var most: Float = 0
            let reach = Int(p0.x)
            for i in -reach...reach {
                let nx = x + i * Int(mode.x), ny = y + i * Int(mode.y)
                guard inside(nx, ny) else { continue }
                let s = mode.y == 0 ? at(0, nx, ny).y : at(0, nx, ny).x
                most = max(most, s * unit(s - Float(abs(i)) + 1))
            }
            return Pixel(most, 0, 0, 0)
        case .gather: return gather(x, y)
        case .gatherNear: return near(x, y, color: 0, sizes: 1, widest: 2)
        case .coverNear: return Pixel(near(x, y, color: nil, sizes: 0, widest: 1).x, 0, 0, 0)
        case .fillNear:
            let size = at(2, x, y).x * p0.x
            var sum = Pixel.zero
            for i in 0..<table.count {
                let o = offset(i, size)
                sum += at(0, x + o.x, y + o.y)
            }
            return sum / Float(table.count)
        case .layNear:
            let far = at(0, x, y), near = at(1, x, y), cover = at(2, x, y).x
            return cover < 1 ? far * (1 - cover) + near : near / cover
        case .greenScreen:
            let a = at(0, x, y)
            var c = positive(straight(a))
            let root = c.squareRoot(), l = root.x * 0.25 + root.y * 0.5 + root.z * 0.25, bright = l + 0.1
            let u = (root.z - l) / bright - p0.x, v = (root.x - l) / bright - p0.y
            let keep = smooth(((u * u + v * v).squareRoot() - p0.z) / p0.w)
            let k = Int(mode.x), others = max(c[(k + 1) % 3], c[(k + 2) % 3])
            c[k] -= p1.x * positive(c[k] - others)
            return covered(c, a.w) * keep
        case .brightnessKey:
            let a = at(0, x, y), t = smooth((luma(straight(a)) - p0.x) / p0.y)
            return a * (mode.x == 1 ? 1 - t : t)
        case .combineMasks:
            let a = unit(at(0, x, y).x), b = unit(at(1, x, y).x)
            return Pixel(repeating: mode.x == 0 ? max(a, b) : mode.x == 1 ? a * (1 - b) : mode.x == 2 ? min(a, b) : abs(a - b))
        case .extreme:
            var now = at(0, x, y).x
            for entry in table {
                let v = at(0, x + Int(entry.x), y + Int(entry.y)).x
                now = mode.x == 1 ? max(now, v) : min(now, v)
            }
            return Pixel(repeating: now)
        case .separate:
            let a = at(0, x, y), c = straight(a)
            switch mode.x {
            case 0, 1, 2: return Pixel(repeating: c[Int(mode.x)])
            case 3: return Pixel(repeating: a.w)
            case 5: return Pixel(repeating: hsv(positive(c)).x / 6)
            case 6: return Pixel(repeating: hsv(positive(c)).y)
            default: return Pixel(repeating: luma(c))
            }
        case .combineChannels:
            var c = p0, next = 0
            for i in 0..<4 where mode.x & (1 << Int32(i)) != 0 {
                c[i] = at(next, x, y).x
                next += 1
            }
            let w = unit(c.w)
            return Pixel(rgb(c) * w, w)
        case .grain:
            let a = at(0, x, y), seed = UInt32(bitPattern: mode.x), n = grain(x, y, seed)
            let noise = mode.y == 1 ? RGB(n, grain(x, y, seed ^ 0x51F1_5E31), grain(x, y, seed ^ 0xA3C5_9AC3)) : RGB(repeating: n)
            return Pixel(rgb(a) * positive(RGB.one + noise * p0.x), a.w)
        case .depthMask:
            let s = surface(x, y), t = unit((s.depth - p0.x) / p0.y) * s.cover + (1 - s.cover)
            return Pixel(repeating: mode.x == 1 ? 1 - t : t)
        case .even: return Pixel(repeating: p0.x)
        case .invert: return Pixel(repeating: 1 - unit(at(0, x, y).x))
        case .limit:
            let t = unit(p0.x) * (mode.x == 1 ? unit(at(2, x, y).x) : 1), a = at(0, x, y), b = at(1, x, y)
            // Mixing equal values could still change the last bit.
            return a == b ? a : a * (1 - t) + b * t
        case .show:
            let a = at(0, x, y)
            switch mode.x {
            case 1: return Pixel(RGB(repeating: a.x > 0 && a.x.isFinite ? 5 / (a.x + 5) : 0), 1)
            case 2: return a.x == 0 && a.y == 0 && a.z == 0 ? Pixel(0, 0, 0, 1) : Pixel(rgb(a) * 0.5 + 0.5, 1)
            case 3: return Pixel(rgb(a), 1)
            case 4: return Pixel(0.5 + a.x / (abs(a.x) + 8) * 0.5, 0.5 + a.y / (abs(a.y) + 8) * 0.5, 0.5, 1)
            case 5:
                guard a.x > 0 else { return Pixel(0, 0, 0, 1) }
                let id = UInt32(min(a.x, 4_294_967_040))
                func part(_ n: UInt32) -> Float { hash(Int32(bitPattern: id), 0, n) * 0.4 + 0.5 }
                return Pixel(part(1), part(2), part(3), 1)
            default: return Pixel(RGB(repeating: unit(a.x)), 1)
            }
        }
    }
}
