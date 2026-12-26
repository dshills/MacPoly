import Foundation
import PolyCore
import simd

/// One loop over pixels. The numbers are shared with `CompositeEffectsMetal.swift`.
enum CompositePassCode: Int32, CaseIterable {
    case copy = 0, colorBalance, hueSaturation, contrast, curves, ramp, blend, blurLine, sharpen, vignette, lens, brightPart, sum, addLight, streak
    case blurSize, widest, gather, gatherNear, coverNear, fillNear, layNear
    case greenScreen, brightnessKey, combineMasks, extreme, separate, combineChannels, grain, depthMask, even, invert, limit, show, filter, liftGammaGain, offsetPowerSlope
}

struct CompositePass {
    var code: CompositePassCode
    /// Inputs of the operation first, then the results of earlier passes.
    var sources: [Int]
    /// How far around a pixel this pass reads.
    var halo = 0
    var mode = SIMD2<Int32>.zero
    var p = [SIMD4<Float>](repeating: .zero, count: 4)
    var table = 0..<0
    /// Reads for each pixel, roughly.
    var work: Int { max(4, table.count, halo > 0 && code == .widest ? 2 * halo + 1 : 0) }
}

/// What an effect does, as passes that both processors follow. Everything that needs sines, exponents or random placement is
/// worked out here once, so that they agree.
struct CompositeEffectProgram {
    private(set) var passes = [CompositePass]()
    private(set) var table = [SIMD4<Float>]()
    let inputCount: Int
    private let canvas: CompositeCanvas

    init(_ effect: CompositeEffect, canvas: CompositeCanvas, frame: Int) {
        let ports = effect.ports.map(\.name)
        inputCount = ports.count
        self.canvas = canvas
        func number(_ key: String) -> Float { Float(effect.number(key)) }
        func rgb(_ key: String) -> SIMD4<Float> { SIMD4<Float>(effect.color(key)) }
        let image = 0, mask = ports.firstIndex(of: "Mask")
        var result: Int

        switch effect.kind {
        case .liftGammaGain, .offsetPowerSlope:
            func channels(_ key: String) -> SIMD4<Float> {
                SIMD4(SIMD3<Float>(effect.value(key).vec3Value ?? .zero), 0)
            }
            if effect.kind == .liftGammaGain {
                let gamma = channels("gamma")
                let power = SIMD4<Float>(1 / gamma.x, 1 / gamma.y, 1 / gamma.z, 0)
                result = add(.liftGammaGain, [image], p: [2 - channels("lift"), power, channels("gain")])
            } else {
                result = add(.offsetPowerSlope, [image], p: [channels("offset"), channels("power"), channels("slope")])
            }
        case .colorBalance:
            let shadows = rgb("shadows"), middle = rgb("midtones"), warmth = number("warmth"), one = SIMD3<Float>.one
            let high = rgb("highlights") * SIMD4(1 + warmth / 2, 1, 1 - warmth / 2, 1)
            func same(_ c: SIMD4<Float>) -> Bool { SIMD3(c.x, c.y, c.z) == one }
            if same(shadows), same(middle), same(high) { result = add(.copy, [image]) } else {
                let power = SIMD3<Float>(repeating: 2.2) / SIMD3(middle.x, middle.y, middle.z)
                result = add(.colorBalance, [image], p: [2 - shadows, high, SIMD4(power, 0)])
            }
        case .hueSaturation:
            let turn = number("hue") / 60, saturation = number("saturation"), brightness = number("brightness")
            result = turn == 0 && saturation == 1 && brightness == 1 ? add(.copy, [image]) : add(.hueSaturation, [image], p: [[turn, saturation, brightness, 0]])
        case .brightnessContrast:
            let gain = exp2f(number("brightness")), power = exp2f(number("contrast"))
            result = gain == 1 && power == 1 ? add(.copy, [image]) : add(.contrast, [image], p: [[gain, power, 0, 0]])
        case .curves:
            let straight = CompositeEffect.Channel.allCases.allSatisfy { effect[curve: $0] == [[0, 0], [1, 1]] }
            if straight { result = add(.copy, [image]); break }
            let first = table.count, n = 1024
            for i in 0..<n {
                let x = effect.curveValue(Double(i) / Double(n - 1), .combined)
                table.append([Float(effect.curveValue(x, .red)), Float(effect.curveValue(x, .green)), Float(effect.curveValue(x, .blue)), 0])
            }
            result = add(.curves, [image], table: first..<table.count)
        case .colorRamp:
            let first = table.count
            for stop in effect.stops { table += [[Float(stop.position), 0, 0, 0], SIMD4<Float>(stop.color)] }
            let blend: Int32 = switch effect.text("interpolation") { case "ease": 1; case "constant": 2; default: 0 }
            result = add(.ramp, ports.isEmpty ? [] : [0], mode: [blend, ports.isEmpty ? 1 : 0], table: first..<table.count)
        case .blend:
            let mode = PaintBlend.allCases.firstIndex { $0.rawValue == effect.text("mode") } ?? 0
            result = add(.blend, [image, 1] + (mask.map { [$0] } ?? []), mode: [Int32(mode), mask == nil ? 0 : 1], p: [[number("amount"), 0, 0, 0]])
        case .filter:
            // Rows run bottom to top, matching Blender's image coordinates. Edge filters
            // take the length of two responses, using the transposed matrix for the second.
            let rows: [SIMD4<Float>]
            let edge: Bool
            switch effect.text("type") {
            case "prewitt": rows = [[1, 1, 1, 0], .zero, [-1, -1, -1, 0]]; edge = true
            case "kirsch": rows = [[5, 5, 5, 0], [-3, -3, -3, 0], [-2, -2, -2, 0]]; edge = true
            case "laplace": rows = [SIMD4<Float>(-1, -1, -1, 0), [-1, 8, -1, 0], [-1, -1, -1, 0]].map { $0 / 8 }; edge = true
            case "shadow": rows = [[1, 2, 1, 0], [0, 1, 0, 0], [-1, -2, -1, 0]]; edge = false
            case "soften": rows = [SIMD4<Float>(1, 2, 1, 0), [2, 4, 2, 0], [1, 2, 1, 0]].map { $0 / 16 }; edge = false
            case "boxSharpen": rows = [[-1, -1, -1, 0], [-1, 9, -1, 0], [-1, -1, -1, 0]]; edge = false
            case "diamondSharpen": rows = [[0, -1, 0, 0], [-1, 5, -1, 0], [0, -1, 0, 0]]; edge = false
            default: rows = [[1, 2, 1, 0], .zero, [-1, -2, -1, 0]]; edge = true
            }
            result = add(.filter, [image] + (mask.map { [$0] } ?? []), halo: 1,
                         mode: [edge ? 1 : 0, mask == nil ? 0 : 1], p: rows + [[number("amount"), 0, 0, 0]])
        case .gaussianBlur:
            let x = effect.number("radiusX"), y = effect.number("radiusY")
            // A disabled direction needs no pass. A fully disabled node still produces an output.
            let across = gaussian(image, radius: x, axis: [1, 0])
            let down = gaussian(across, radius: y, axis: [0, 1])
            result = down == image ? add(.copy, [image]) : down
        case .sharpen:
            let soft = blur(image, size: effect.number("radius"))
            result = add(.sharpen, [image, soft], p: [[number("strength"), 0, 0, 0]])
        case .vignette:
            let w = Float(canvas.width) * Float(canvas.pixelAspect), h = Float(canvas.height)
            let half = SIMD2(w, h) / 2, size = number("size")
            result = add(.vignette, [image], p: [[number("centerX") * Float(canvas.width), number("centerY") * h, Float(canvas.pixelAspect), number("roundness")],
                                                 [1 / (half.x * Float(2).squareRoot()), 1 / (half.y * Float(2).squareRoot()), 1 / simd_length(half), number("strength")],
                                                 [size * (1 - number("softness")), size, 0, 0]])
        case .lens:
            // More than 0.3 inward would fold the corners over.
            let bend = number("distortion") * (number("distortion") < 0 ? 0.3 : 0.5), fringe = number("fringing") * 0.02, fit = effect.flag("fit")
            guard bend != 0 || fringe != 0 else { result = add(.copy, [image]); break }
            let w = Float(canvas.width) * Float(canvas.pixelAspect), h = Float(canvas.height)
            result = add(.lens, [image], halo: 16384, mode: [fit ? 1 : 0, 0],
                         p: [[bend, fringe, fit && bend > 0 ? 1 / (1 + bend) : 1, Float(canvas.pixelAspect)], [4 / (w * w + h * h), 0, 0, 0]])
        case .glare:
            let bright = add(.brightPart, [image], p: [[number("threshold"), 0, 0, 0], rgb("tint")])
            let size = effect.number("size"), light: Int
            var strength = number("strength")
            if effect.text("type") == "bloom" {
                // A bright core inside a wide veil.
                light = add(.sum, [blur(bright, size: size / 6), blur(bright, size: size / 2.5), blur(bright, size: size)], p: [[0.4, 0.35, 0.25, 0]])
            } else {
                let isStar = effect.text("type") == "star", rays = isStar ? effect.value("points").intValue ?? 4 : 2
                let start = effect.number("angle") * .pi / 180 + (isStar ? .pi / 2 : 0)
                var ends = (0..<rays).map { streak(bright, angle: start + 2 * .pi * Double($0) / Double(rays), size: size) }
                while ends.count > 1 {
                    ends = stride(from: 0, to: ends.count, by: 4).map { first in
                        let some = Array(ends[first..<min(first + 4, ends.count)])
                        return some.count == 1 ? some[0] : add(.sum, some, p: [.one])
                    }
                }
                light = ends[0]
                strength *= 0.5
            }
            result = add(.addLight, [image, light], p: [[strength, 0, 0, 0]])
        case .defocus:
            result = defocus(image, 1, focus: number("focus"), sharp: number("sharp"), blur: number("blur"), limit: number("limit"))
        case .greenScreen:
            let key = rgb("key"), root = SIMD3(key.x, key.y, key.z).squareRoot(), y = root.x * 0.25 + root.y * 0.5 + root.z * 0.25, bright = y + 0.1
            let strongest: Int32 = root.y >= root.x && root.y >= root.z ? 1 : root.z >= root.x ? 2 : 0
            result = add(.greenScreen, [image], mode: [strongest, 0],
                         p: [[(root.z - y) / bright, (root.x - y) / bright, number("tolerance"), max(0.005, number("softness"))], [number("spill"), 0, 0, 0]])
        case .brightnessKey:
            let low = number("low")
            result = add(.brightnessKey, [image], mode: [effect.text("keep") == "dark" ? 1 : 0, 0], p: [[low, max(0.001, number("high") - low), 0, 0]])
        case .combineMasks:
            let modes = ["add", "subtract", "intersect", "difference"]
            result = add(.combineMasks, [0, 1], mode: [Int32(modes.firstIndex(of: effect.text("mode")) ?? 0), 0])
        case .refineMask:
            result = 0
            let grow = Int(effect.number("grow").rounded())
            if grow != 0 { result = extreme(result, radius: abs(grow), isMaximum: grow > 0) }
            result = blur(result, size: effect.number("soften"))
            if effect.flag("invert") { result = add(.invert, [result]) }
            if passes.isEmpty { result = add(.copy, [result]) }
        case .separateChannel:
            let names = ["red", "green", "blue", "alpha", "brightness", "hue", "saturation"]
            result = add(.separate, [image], mode: [Int32(names.firstIndex(of: effect.text("channel")) ?? 4), 0])
        case .combineChannels:
            // Bits say which numbers a connected mask replaces.
            var bits: Int32 = 0
            for (i, name) in ["Red", "Green", "Blue", "Alpha"].enumerated() where ports.contains(name) { bits |= 1 << Int32(i) }
            result = add(.combineChannels, Array(0..<inputCount), mode: [bits, 0], p: [[number("red"), number("green"), number("blue"), number("alpha")]])
        case .filmGrain:
            let seed = UInt32(truncatingIfNeeded: frame) &* 0x9E37_79B9 ^ UInt32(truncatingIfNeeded: effect.value("seed").intValue ?? 0) &* 0x85EB_CA6B
            result = add(.grain, [image], mode: [Int32(bitPattern: seed), effect.flag("colored") ? 1 : 0], p: [[number("strength"), max(0.25, number("size")), 0, 0]])
        case .depthMask:
            let near = number("near"), far = number("far")
            result = add(.depthMask, [0], halo: 1, mode: [effect.flag("invert") ? 1 : 0, 0], p: [[near, max(1e-4, far - near), 0, 0]])
        case .evenMask:
            result = add(.even, [], p: [[number("value"), 0, 0, 0]])
        case .objectMask, .materialMask:
            // `CompositeGraph.resolution` replaced these. On their own they mean everywhere.
            result = add(.even, [], p: [[1, 0, 0, 0]])
        case .toColor:
            let kinds = ["mask", "depth", "normal", "albedo", "motion", "id"]
            result = add(.show, [0], mode: [Int32(kinds.firstIndex(of: effect.text("from")) ?? 0), 0])
        }
        // Filter applies the mask before clamping negative channels.
        if effect.kind.isLimited && effect.kind != .filter {
            let amount = number("amount")
            if amount != 1 || mask != nil {
                result = add(.limit, [image, result] + (mask.map { [$0] } ?? []), mode: [mask == nil ? 0 : 1, 0], p: [[amount, 0, 0, 0]])
            }
        }
    }

    @discardableResult
    private mutating func add(_ code: CompositePassCode, _ sources: [Int], halo: Int = 0, mode: SIMD2<Int32> = .zero, p: [SIMD4<Float>] = [], table: Range<Int> = 0..<0) -> Int {
        passes.append(CompositePass(code: code, sources: sources, halo: halo, mode: mode, p: p + [SIMD4<Float>](repeating: .zero, count: 4 - p.count), table: table))
        return inputCount + passes.count - 1
    }

    /// A round, soft blur whose weights fade to nothing at `size` pixels. A wide one first blurs a little and then skips pixels,
    /// which gives the same result for a fraction of the reads.
    private mutating func blur(_ source: Int, size: Double) -> Int {
        let reach = CompositeEffect.blurReach(size)
        guard reach > 0 else { return source }
        let sigma = size * 0.4
        guard reach >= 12 else { return line(source, sigma: sigma, count: reach, step: 1) }
        let step = max(2, Int((Double(reach) / 8).squareRoot() * 2)), small = Double(step) * 0.8, first = Int((small * 2.5).rounded(.up))
        let soft = line(source, sigma: small, count: first, step: 1)
        return line(soft, sigma: (sigma * sigma - small * small).squareRoot(), count: (reach - first) / step, step: step)
    }

    /// Blender's separable Gaussian uses a three-sigma radius. Fractional sizes
    /// extend to the next whole pixel while retaining the original sigma.
    private mutating func gaussian(_ source: Int, radius: Double, axis: SIMD2<Int32>) -> Int {
        let count = CompositeEffect.blurReach(radius)
        guard count > 0 else { return source }
        var weights = [1.0]
        for i in 1...count {
            let z = Double(i) * 3 / radius
            weights.append(exp(-0.5 * z * z))
        }
        let entries = normalizedTable(weights)
        return add(.blurLine, [source], halo: count, mode: axis, table: entries)
    }

    private mutating func normalizedTable(_ weights: [Double]) -> Range<Int> {
        let total = weights[0] + 2 * weights.dropFirst().reduce(0, +)
        let first = table.count
        table += weights.map { [Float($0 / total), 0, 0, 0] }
        return first..<table.count
    }

    private mutating func line(_ source: Int, sigma: Double, count: Int, step: Int) -> Int {
        func bell(_ i: Int) -> Double { exp(-pow(Double(i * step), 2) / (2 * sigma * sigma)) }
        let weights = (0...count).map { max(0, bell($0) - bell(count + 1)) }
        let entries = normalizedTable(weights), n = Int32(step)
        let across = add(.blurLine, [source], halo: count * step, mode: [n, 0], table: entries)
        return add(.blurLine, [across], halo: count * step, mode: [0, n], table: entries)
    }

    /// Light that runs out along one direction. Every step reaches four times as far as the one before.
    private mutating func streak(_ source: Int, angle: Double, size: Double) -> Int {
        let squeeze = min(1, canvas.pixelAspect), direction = SIMD2(Float(cos(angle) / canvas.pixelAspect * squeeze), Float(-sin(angle) * squeeze)), fade = pow(0.02, 1 / size)
        var now = source, step = 1.0
        for _ in 0..<CompositeEffect.streakSteps(size) {
            let weights = (0..<4).map { pow(fade, step * Double($0)) }, total = weights.reduce(0, +)
            now = add(.streak, [now], halo: 3 * Int(step) + 1,
                      p: [[direction.x * Float(step), direction.y * Float(step), 0, 0],
                          [Float(weights[0] / total), Float(weights[1] / total), Float(weights[2] / total), Float(weights[3] / total)]])
            step *= 4
        }
        return now
    }

    /// The largest or smallest value in a circle. A small full circle and then a sparse large one cover the same area.
    private mutating func extreme(_ source: Int, radius: Int, isMaximum: Bool) -> Int {
        let small = radius <= 4 ? radius : max(3, Int(Double(radius).squareRoot().rounded()))
        func circle(_ r: Int) -> [SIMD4<Float>] {
            let edge = (Double(r) + 0.4) * (Double(r) + 0.4)
            return (-r...r).flatMap { y in (-r...r).compactMap { x in Double(x * x + y * y) <= edge ? [Float(x), Float(y), 0, 0] : nil } }
        }
        let mode: SIMD2<Int32> = [isMaximum ? 1 : 0, 0]
        var first = table.count
        table += circle(small)
        let now = add(.extreme, [source], halo: small, mode: mode, table: first..<table.count)
        let rest = radius - small
        guard rest > 0 else { return now }
        first = table.count
        table.append(.zero)
        // Rings no further apart than the small circle is wide, the outermost close enough together for a smooth border.
        let rings = Int((Double(rest) / (Double(small) * 1.2)).rounded(.up))
        for ring in 1...rings {
            let r = Double(rest) * Double(ring) / Double(rings), gap = ring == rings ? max(1.5, Double(small) * 0.5) : Double(small)
            let count = max(8, Int((2 * .pi * r / gap).rounded(.up)))
            for i in 0..<count {
                let angle = 2 * .pi * Double(i) / Double(count)
                table.append([Float((r * cos(angle)).rounded()), Float((r * sin(angle)).rounded()), 0, 0])
            }
        }
        return add(.extreme, [now], halo: rest + 1, mode: mode, table: first..<table.count)
    }

    /// Everything blurs by its own distance. What lies in front of the focus spreads over what lies behind it.
    private mutating func defocus(_ image: Int, _ depth: Int, focus: Float, sharp: Float, blur: Float, limit: Float) -> Int {
        guard limit > 0, blur > 0 else { return add(.copy, [image]) }
        let reach = Int(limit.rounded(.up)), count = min(256, max(48, Int(limit * limit * 0.4)))
        let sizes = add(.blurSize, [depth], halo: 1, p: [[focus, sharp / 2, blur, limit]])
        // Sunflower seeds cover a circle evenly.
        func seeds(_ n: Int) -> [SIMD4<Float>] {
            (0..<n).map { i in
                let r = ((Double(i) + 0.5) / Double(n)).squareRoot(), angle = Double(i) * 2.399963229728653
                return [Float(r * cos(angle)), Float(r * sin(angle)), 0, 0]
            }
        }
        let wide = table.count..<(table.count + count)
        table += seeds(count)
        let fine = table.count..<(table.count + 24)
        table += seeds(24)
        // The second round fills the gaps between the seeds of the first.
        let gap = min(0.25, (Float.pi / Float(count)).squareRoot()), small = Int((limit * gap).rounded(.up)) + 1
        var far = add(.gather, [image, sizes], halo: reach + 1, p: [[1, 0, 0, 0]], table: wide)
        far = add(.gather, [far, sizes], halo: small, mode: [1, 0], p: [[gap, 0, 0, 0]], table: fine)
        let across = add(.widest, [sizes], halo: reach, mode: [1, 0], p: [[Float(reach), 0, 0, 0]])
        let widest = add(.widest, [across], halo: reach, mode: [0, 1], p: [[Float(reach), 0, 0, 0]])
        var near = add(.gatherNear, [image, sizes, widest], halo: reach + 1, table: wide)
        var cover = add(.coverNear, [sizes, widest], halo: reach + 1, table: wide)
        near = add(.fillNear, [near, cover, widest], halo: small, p: [[gap, 0, 0, 0]], table: fine)
        cover = add(.fillNear, [cover, cover, widest], halo: small, mode: [1, 0], p: [[gap, 0, 0, 0]], table: fine)
        return add(.layNear, [far, near, cover])
    }

    /// The part of each pass that has to be calculated for `region`, and of each input that has to be there.
    func regions(for region: FilmRegion) -> (passes: [FilmRegion?], inputs: [FilmRegion?]) {
        var wanted = [FilmRegion?](repeating: nil, count: inputCount + passes.count)
        wanted[wanted.count - 1] = region
        for (i, pass) in passes.enumerated().reversed() {
            guard let out = wanted[inputCount + i] else { continue }
            // These two look along one direction only.
            let isLine = pass.code == .blurLine || pass.code == .widest
            let across = isLine && pass.mode.x == 0 ? 0 : pass.halo, down = isLine && pass.mode.y == 0 ? 0 : pass.halo
            let l = max(0, out.x - across), t = max(0, out.y - down)
            let r = min(canvas.width, out.x + out.width + across), b = min(canvas.height, out.y + out.height + down)
            for source in pass.sources {
                guard let old = wanted[source] else { wanted[source] = FilmRegion(x: l, y: t, width: r - l, height: b - t); continue }
                let x = min(old.x, l), y = min(old.y, t)
                wanted[source] = FilmRegion(x: x, y: y, width: max(old.x + old.width, r) - x, height: max(old.y + old.height, b) - y)
            }
        }
        return (Array(wanted[inputCount...]), Array(wanted[..<inputCount]))
    }

    /// Checks that every input covers what `region` needs.
    func check(_ inputs: [CompositeTile], region: FilmRegion) throws {
        guard (1...16384).contains(canvas.width), (1...16384).contains(canvas.height), (0.01...100).contains(canvas.pixelAspect),
              region.fits(canvas.width, canvas.height), inputs.count == inputCount else { throw CompositeError("Invalid compositor region or inputs.") }
        for (tile, needed) in zip(inputs, regions(for: region).inputs) {
            let have = tile.region
            guard have.fits(canvas.width, canvas.height), tile.pixels.count == have.width * have.height else { throw CompositeError("Invalid compositor region or inputs.") }
            guard let needed else { continue }
            guard have.x <= needed.x, have.y <= needed.y, have.x + have.width >= needed.x + needed.width, have.y + have.height >= needed.y + needed.height else {
                throw CompositeError("A compositor input is truncated or lacks its required halo.")
            }
        }
    }
}
