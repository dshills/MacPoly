import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Smoke, fire and fog for the portable path tracer. The mathematics follow `VolumeShaderSource.common` line by line.
struct CPUVolumeTracer: Sendable {
    private struct Cells: Sendable {
        /// As stored for bounces and shadows, and sharpened for rays from the camera, which read along a smooth curve.
        var plain: [SIMD4<Float>] = [], sharp: [SIMD4<Float>] = []

        init() {}
        init(_ bake: VolumeBake, frame: Int, foot: Int) throws {
            plain = try VolumeTextures.values(of: bake, frame: frame, foot: foot)
            sharp = VolumeTextures.sharp(plain, size: bake.dimensions)
        }
    }

    private struct Volume: Sendable {
        let medium: VolumeMedium
        let object: ObjectID
        let size: SIMD3<Int32>
        /// The two stored frames around the moment. The second is empty when only the first counts.
        let first, second: Cells
        var glows: Bool { medium.hot.x > 0 || medium.hot.y > 0 || medium.hot.z > 0 }
    }

    struct Hit { var distance = Float.infinity, index = -1, glow = SIMD3<Float>.zero }

    private let volumes: [Volume]
    static let steps = 128, shadowSteps = 48

    /// Nil without visible volumes, so that other scenes run their usual code.
    init?(packet: RenderPacket) throws {
        let drawn = EvaluatedVolume.drawn(in: packet, forRender: true, origin: .zero)
        guard !drawn.isEmpty else { return nil }
        volumes = try drawn.map { volume, medium in
            guard let bake = volume.bake, volume.volume.holdsCells else {
                return Volume(medium: medium, object: volume.objectID, size: .one, first: Cells(), second: Cells())
            }
            let place = bake.place(at: volume.frame), foot = VolumeTextures.foot(of: volume.volume)
            return Volume(medium: medium, object: volume.objectID, size: bake.dimensions, first: try Cells(bake, frame: place.first, foot: foot),
                          second: place.blend > 0 ? try Cells(bake, frame: place.second, foot: foot) : Cells())
        }
    }

    func color(_ index: Int) -> SIMD3<Float> { volumes[index].medium.color.xyz }
    func object(_ index: Int) -> ObjectID { volumes[index].object }

    static func random(_ state: inout UInt32) -> Float {
        state = state &* 747796405 &+ 2891336453
        let word = ((state >> ((state >> 28) + 4)) ^ state) &* 277803737
        return Float(((word >> 22) ^ word) >> 8) / 16777216
    }

    /// A loop count from any number. Zero, negative and NaN give one step, and infinity gives `cap`.
    static func count(_ wanted: Float, _ cap: Int) -> Int {
        guard wanted > 1 else { return 1 }
        return wanted < Float(cap) ? min(Int(wanted.rounded(.up)), cap) : cap
    }

    // MARK: - Density

    private static func lattice(_ x: Int32, _ y: Int32, _ z: Int32, _ seed: UInt32) -> Float {
        let u = UInt32(bitPattern: x) & 1023, v = UInt32(bitPattern: y) & 1023, w = UInt32(bitPattern: z) & 1023
        var h = (u &* 0x8da6b343) ^ (v &* 0xd8163841) ^ (w &* 0xcb1ab31f) ^ (seed &* 0x9e3779b9)
        h = (h ^ (h >> 15)) &* 0x2c1b3c6d
        h = (h ^ (h >> 12)) &* 0x297a2d39
        return Float((h ^ (h >> 15)) >> 8) / 16777216
    }

    private static func noise(_ p: SIMD3<Float>, _ seed: UInt32) -> Float {
        let base = p.rounded(.down)
        var f = p - base
        f = f * f * (3 - 2 * f)
        let i = SIMD3<Int32>(base)
        func line(_ y: Int32, _ z: Int32) -> Float {
            let a = lattice(i.x, i.y &+ y, i.z &+ z, seed), b = lattice(i.x &+ 1, i.y &+ y, i.z &+ z, seed)
            return a + (b - a) * f.x
        }
        func plane(_ z: Int32) -> Float { let a = line(0, z), b = line(1, z); return a + (b - a) * f.y }
        let a = plane(0), b = plane(1)
        return a + (b - a) * f.z
    }

    static func smoothstep(_ low: Float, _ high: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    static func fog(_ v: VolumeMedium, _ place: SIMD3<Float>) -> Float {
        let q = simd_clamp(place, .zero, .one)
        var amount: Float = 1
        if v.fog.y > 0 {
            for axis in 0..<3 { amount *= smoothstep(0, v.fog.y, 1 - abs(2 * q[axis] - 1)) }
        }
        if v.fog.x > 0 { amount *= exp(-q.y * v.fog.x) }
        if v.fog.z > 0 {
            let p = q * v.noiseScale.xyz + v.noiseShift.xyz
            let n = (noise(p, v.mask.y) * 2 + noise(p * 2 + 17, v.mask.y)) / 3
            amount *= 1 - v.fog.z * smoothstep(0.25, 0.75, n)
        }
        return amount
    }

    /// Straight lines between the eight cells around a place, as the sampler of a texture reads them.
    private static func line(_ cells: [SIMD4<Float>], _ size: SIMD3<Int32>, _ q: SIMD3<Float>) -> SIMD4<Float> {
        let top = SIMD3<Float>(Float(size.x), Float(size.y), Float(size.z)), p = simd_clamp(q * top - 0.5, .zero, top - 1)
        let base = simd_min(p.rounded(.down), simd_max(top - 2, .zero)), f = p - base
        let right = size.x > 1 ? 1 : 0, up = size.y > 1 ? Int(size.x) : 0, front = size.z > 1 ? Int(size.x) * Int(size.y) : 0
        let at = Int(base.x) + Int(size.x) * (Int(base.y) + Int(size.y) * Int(base.z))
        func row(_ i: Int) -> SIMD4<Float> { cells[i] + (cells[i + right] - cells[i]) * f.x }
        func plane(_ i: Int) -> SIMD4<Float> { let a = row(i); return a + (row(i + up) - a) * f.y }
        let a = plane(at)
        return a + (plane(at + front) - a) * f.z
    }

    /// A smooth curve through the nearest four cells along each side, as `smokeCells` reads them.
    private static func curve(_ cells: [SIMD4<Float>], _ size: SIMD3<Int32>, _ q: SIMD3<Float>) -> SIMD4<Float> {
        let top = SIMD3<Float>(Float(size.x), Float(size.y), Float(size.z)), p = simd_clamp(q, .zero, .one) * top - 0.5
        let base = p.rounded(.down), f = p - base, n = 1 - f, low = SIMD3<Int32>(base) &- 1
        let w0 = n * n * n / 6, w1 = 2 / 3 - f * f * (1 - 0.5 * f), w3 = f * f * f / 6, w2 = 1 - w0 - w1 - w3
        func weight(_ step: Int32) -> SIMD3<Float> { step == 0 ? w0 : step == 1 ? w1 : step == 2 ? w2 : w3 }
        var sum = SIMD4<Float>.zero
        for z in 0..<4 as Range<Int32> {
            let k = Int(min(max(low.z &+ z, 0), size.z &- 1))
            for y in 0..<4 as Range<Int32> {
                let j = Int(min(max(low.y &+ y, 0), size.y &- 1)), row = Int(size.x) * (j + Int(size.y) * k), share = weight(y).y * weight(z).z
                for x in 0..<4 as Range<Int32> {
                    sum += cells[row + Int(min(max(low.x &+ x, 0), size.x &- 1))] * (weight(x).x * share)
                }
            }
        }
        return sum
    }

    /// Gas thins out in front of open sides, as in `smokeRim`.
    static func rim(_ v: VolumeMedium, _ q: SIMD3<Float>) -> Float {
        let foot = v.foot.w > 0 ? Self.foot(v, q) : 1
        guard v.mask.w != 0 else { return foot }
        let wide = simd_max(v.fog.xyz, SIMD3(repeating: 1e-6)), room = simd_min(q, 1 - q)
        if all(room .>= wide + v.fog.w) { return foot }
        let bump = v.fog.w * noise(q * 5, 7)
        var share: Float = 1
        for axis in 0..<3 {
            if v.mask.w & (1 << UInt32(axis * 2)) != 0 { share *= smoothstep(0, wide[axis], q[axis] - bump) }
            if v.mask.w & (2 << UInt32(axis * 2)) != 0 { share *= smoothstep(0, wide[axis], 1 - q[axis] - bump) }
        }
        return share * share * foot
    }

    private static func footHeight(_ v: VolumeMedium, _ q: SIMD3<Float>) -> Float { (q.y - v.foot.y) * v.noiseScale.y * 6.6 / (v.foot.w * 1.3) }

    /// The round foot of a small flame, as in `smokeFoot`.
    private static func foot(_ v: VolumeMedium, _ q: SIMD3<Float>) -> Float {
        let t = max(0, footHeight(v, q) + 0.05), away = simd_length(SIMD2(q.x - v.foot.x, q.z - v.foot.z) * SIMD2(v.noiseScale.x, v.noiseScale.z))
        let wide = 1.25 * v.foot.w * (t < 1 ? (t * (2 - t)).squareRoot() : 1 + 3 * (t - 1) * (t - 1))
        return 1 - smoothstep(0.65, 1.2, away / max(wide, 0.01))
    }

    /// The tongues at a place in the box, which are even at a small foot.
    static func gaps(_ v: VolumeMedium, _ q: SIMD3<Float>) -> SIMD2<Float> {
        let gap = tongues(q * v.noiseScale.xyz + v.noiseShift.xyz)
        return v.foot.w > 0 ? gap * (1 - SIMD2(0.6, 0.8) * (1 - smoothstep(0.3, 1.3, footHeight(v, q)))) : gap
    }

    private func sample(_ volume: Volume, _ q: SIMD3<Float>, _ smooth: Bool) -> SIMD4<Float> {
        func read(_ cells: Cells) -> SIMD4<Float> { smooth ? Self.curve(cells.sharp, volume.size, q) : Self.line(cells.plain, volume.size, q) }
        let first = read(volume.first)
        guard !volume.second.plain.isEmpty else { return first }
        return first + (read(volume.second) - first) * volume.medium.cool.w
    }

    private func density(_ volume: Volume, _ q: SIMD3<Float>, _ smooth: Bool) -> Float {
        var full = volume.medium.color.w
        if volume.medium.cells.w > 0.5 {
            full *= Self.fog(volume.medium, q)
            if volume.medium.cells.w < 1.5 || !(full > 0) { return full }
        }
        let now = sample(volume, q, smooth).x
        return now > 0 ? full * min(now, 65_504) * Self.rim(volume.medium, q) : 0
    }

    /// Waves that are even over a patch or two, as in `smokeWave`.
    private static func wave(_ p: SIMD3<Float>) -> Float {
        let base = p.rounded(.down), t = p - base, f = t * t * t * (t * (t * 6 - 15) + 10), i = SIMD3<Int32>(base)
        func corner(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
            let u = SIMD3<UInt32>(truncatingIfNeeded: i &+ SIMD3(x, y, z)) & 1023
            var h = (u.x &* 0x8da6b343) ^ (u.y &* 0xd8163841) ^ (u.z &* 0xcb1ab31f)
            h = (h ^ (h >> 15)) &* 0x2c1b3c6d
            h = (h ^ (h >> 12)) &* 0x297a2d39
            h ^= h >> 15
            return simd_dot(SIMD3(Float(h & 1023), Float(h >> 10 & 1023), Float(h >> 20 & 1023)) / 511.5 - 1, t - SIMD3(Float(x), Float(y), Float(z)))
        }
        func line(_ y: Int32, _ z: Int32) -> Float { let a = corner(0, y, z); return a + (corner(1, y, z) - a) * f.x }
        func plane(_ z: Int32) -> Float { let a = line(0, z); return a + (line(1, z) - a) * f.y }
        let a = plane(0)
        return a + (plane(1) - a) * f.z
    }

    /// Bent and turned away from the sides of the box, as in `smokeTongues`.
    static func tongues(_ place: SIMD3<Float>) -> SIMD2<Float> {
        var p = place
        let bend = 2.0985 * p.y
        p.x += 0.35 * sin(bend + p.z)
        p.z += 0.35 * sin(bend + 1.7)
        let a = SIMD3(0.8253 * p.x - 0.5646 * p.z, p.y, 0.5646 * p.x + 0.8253 * p.z), b = SIMD3(0.3624 * p.x + 0.9320 * p.z, p.y, 0.3624 * p.z - 0.9320 * p.x)
        let fine = wave(b * 2 + 17)
        return SIMD2(smoothstep(0.25, 0.75, 0.5 + 0.4743 * (wave(a) + fine)), smoothstep(0.25, 0.75, 0.5 + 0.9 * fine))
    }

    private func glow(_ volume: Volume, _ q: SIMD3<Float>, _ smooth: Bool, lit: Float = 0) -> SIMD4<Float> {
        let cells = simd_max(sample(volume, q, smooth), .zero), v = volume.medium
        guard cells.z > 0 else { return .zero }
        var flame = cells.z * Self.rim(v, q), warm = min(cells.y / max(cells.z, 1e-4), 1)
        guard flame > 0 else { return .zero }
        if v.noiseScale.w > 0 {
            let gap = Self.gaps(v, q), drop = v.noiseScale.w * (0.105 + 0.595 * gap.y) / v.noiseScale.y
            warm *= 1 - v.noiseScale.w * Self.smoothstep(0, 0.2, q.y) * gap.x
            func below(_ drop: Float) -> Float {
                func read(_ cells: Cells) -> Float { Self.line(smooth ? cells.sharp : cells.plain, volume.size, q - SIMD3(0, drop, 0)).z }
                var found = read(volume.first)
                if !volume.second.plain.isEmpty { found += (read(volume.second) - found) * v.cool.w }
                return min(max(found / min(max(cells.z, 1e-3), 1), 0), 1) * min(max((q.y - drop) * v.cells.y, 0), 1)
            }
            flame *= below(drop)
            warm *= 0.6 + 0.4 * below(2.5 * drop)
        }
        let fade = v.cool.xyz * (1 / (0.45 + 0.55 * warm) - 1)
        var seen = v.hot.xyz * SIMD3(exp(-fade.x), exp(-fade.y), exp(-fade.z))
        // More light for what is around than the picture shows, in the color of the hottest part.
        if lit > 0, v.around.w > 0 { seen += (v.around.xyz * exp(-fade.x) - seen) * lit }
        return SIMD4(seen, v.noiseShift.w) * flame
    }

    // MARK: - Rays

    private struct Span {
        var start, step: SIMD3<Float>, from, to, cells: Float
        func count(_ cap: Int) -> Int { CPUVolumeTracer.count((to - from) * cells, cap) }
    }

    private static func cross(_ medium: VolumeMedium, _ origin: SIMD3<Float>, _ direction: SIMD3<Float>, _ limit: Float) -> Span? {
        let start = (medium.toBox * SIMD4(origin, 1)).xyz, step = (medium.toBox * SIMD4(direction, 0)).xyz
        let inverse = 1 / step.replacing(with: SIMD3(repeating: 1e-12), where: simd_abs(step) .< 1e-12)
        let a = -start * inverse, b = (1 - start) * inverse
        let from = max(0, simd_reduce_max(simd_min(a, b))), to = min(limit, simd_reduce_min(simd_max(a, b)))
        guard to > from, to.isFinite, (0..<3).allSatisfy({ start[$0].isFinite && step[$0].isFinite }) else { return nil }
        return Span(start: start, step: step, from: from, to: to, cells: simd_reduce_max(simd_abs(step) * medium.cells.xyz))
    }

    /// The share of light that gets through every volume.
    func through(origin: SIMD3<Float>, direction: SIMD3<Float>, limit: Float, random: inout UInt32) -> Float {
        var depth: Float = 0
        for volume in volumes {
            guard let span = Self.cross(volume.medium, origin, direction, limit) else { continue }
            let steps = span.count(Self.shadowSteps), size = (span.to - span.from) / Float(steps), offset = Self.random(&random)
            for s in 0..<steps {
                depth += density(volume, span.start + span.step * (span.from + (Float(s) + offset) * size), false) * size
                if depth > 24 { return 0 }
            }
        }
        return exp(-depth)
    }

    /// Mirrors and clear glass show flames as they are. Rough surfaces are lit by them.
    static func away(_ roughness: Float) -> Float { smoothstep(0.15, 0.45, roughness) }

    /// Chooses where a ray scatters, in proportion to the light removed there, and adds up the glow on its way.
    /// `away` is the share of light that falls on something else than the eye. `own` is the smoke that turned a ray from the camera, which
    /// sees the flames beside it as they are drawn, or -1.
    func travel(smooth: Bool, origin: SIMD3<Float>, direction: SIMD3<Float>, limit: Float, random: inout UInt32, away: Float = 0, own: Int = -1) -> Hit {
        var hit = Hit()
        var events = SIMD8<Float>(repeating: .infinity)
        for (i, volume) in volumes.enumerated() {
            guard let span = Self.cross(volume.medium, origin, direction, limit) else { continue }
            let steps = span.count(Self.steps), size = (span.to - span.from) / Float(steps), offset = Self.random(&random)
            var left = -log(max(1 - Self.random(&random), 1e-8))
            for s in 0..<steps {
                let removed = density(volume, span.start + span.step * (span.from + (Float(s) + offset) * size), smooth)
                if removed * size > left {
                    events[i] = span.from + Float(s) * size + left / removed
                    break
                }
                left -= removed * size
            }
            if events[i] < hit.distance { (hit.distance, hit.index) = (events[i], i) }
        }
        for (i, volume) in volumes.enumerated() where volume.glows {
            var end = limit
            for k in volumes.indices where k != i { end = min(end, events[k]) }
            guard let span = Self.cross(volume.medium, origin, direction, end) else { continue }
            let steps = span.count(Self.steps), size = (span.to - span.from) / Float(steps), offset = Self.random(&random)
            var through: Float = 1, veil: Float = 1
            for s in 0..<steps where through > 1e-4 {
                let q = span.start + span.step * (span.from + (Float(s) + offset) * size)
                let removed = density(volume, q, smooth), passes = exp(-removed * size)
                let flame = glow(volume, q, smooth, lit: own < 0 || own == i ? away : 1), taken = flame.w * size, left = exp(-taken)
                hit.glow += flame.xyz * (through * (removed * size > 1e-4 ? (1 - passes) / removed : size) * veil * (taken > 1e-4 ? (1 - left) / taken : 1))
                veil *= left
                through *= passes
            }
        }
        return hit
    }

    func phase(_ index: Int, along: Float) -> Float {
        let g = volumes[index].medium.hot.w, d = max(1 + g * g - 2 * g * along, 1e-6)
        return (1 - g * g) / (4 * .pi * d * d.squareRoot())
    }

    func turn(_ index: Int, _ direction: SIMD3<Float>, random: inout UInt32) -> SIMD3<Float> {
        let g = volumes[index].medium.hot.w, u = Self.random(&random), angle = 2 * Float.pi * Self.random(&random)
        var along = 1 - 2 * u
        if abs(g) > 1e-3 {
            let r = (1 - g * g) / (1 - g + 2 * g * u)
            along = max(-1, min(1, (1 + g * g - r * r) / (2 * g)))
        }
        let side = max(0, 1 - along * along).squareRoot()
        let x = simd_normalize(simd_cross(abs(direction.x) < 0.8 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0), direction))
        return simd_normalize(direction * along + (x * cos(angle) + simd_cross(direction, x) * sin(angle)) * side)
    }
}
