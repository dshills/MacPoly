import Metal
@testable import PolyCore
@testable import PolyMetal
import XCTest
import simd

final class CompositeEffectsTests: XCTestCase {
    private typealias Pixel = SIMD4<Float>
    private let cpu = CompositeCPUKernel()

    private func tile(_ width: Int, _ height: Int, _ body: (Int, Int) -> SIMD4<Float>) -> CompositeTile {
        CompositeTile(region: FilmRegion(x: 0, y: 0, width: width, height: height), pixels: (0..<(width * height)).map { body($0 % width, $0 / width) })
    }

    /// Bright spots, soft and hard edges, partly and fully transparent pixels, and light on nothing.
    private func picture(_ width: Int, _ height: Int) -> CompositeTile {
        tile(width, height) { x, y in
            let u = Float(x) / Float(width), v = Float(y) / Float(height)
            var c = SIMD3<Float>(0.5 + 0.45 * sin(u * 17), 0.4 + 0.35 * cos(v * 11 + u * 3), (x / 8 + y / 8) % 2 == 0 ? 0.08 : 0.7)
            if (x * 7 + y * 13) % 97 == 0 { c *= 9 }
            let a: Float = v > 0.8 ? 0 : v > 0.6 ? 0.4 : 1
            if a == 0 { return x % 5 == 0 ? Pixel(0.2, 0.1, 0.4, 0) : .zero }
            return Pixel(c * a, a)
        }
    }
    private func depth(_ width: Int, _ height: Int) -> CompositeTile {
        tile(width, height) { x, y in Pixel(y < 6 ? 0 : x > width / 3 && x < width / 2 ? 1.5 : 3 + Float(x + y) * 0.2, 0, 0, 0) }
    }
    private func shape(_ width: Int, _ height: Int) -> CompositeTile {
        tile(width, height) { x, y in
            let d = hypotf(Float(x) - Float(width) * 0.45, Float(y) - Float(height) * 0.5)
            return Pixel(repeating: min(1, max(0, Float(height) * 0.3 - d)))
        }
    }

    private func crop(_ pixels: [SIMD4<Float>], _ width: Int, _ part: FilmRegion) -> [SIMD4<Float>] {
        var out = [SIMD4<Float>]()
        for y in part.y..<(part.y + part.height) { out += pixels[(y * width + part.x)..<(y * width + part.x + part.width)] }
        return out
    }

    private func inputs(_ effect: CompositeEffect, _ width: Int, _ height: Int) -> [CompositeTile] {
        effect.ports.map { port in
            switch port.socket {
            case .mask: shape(width, height)
            case .depth: depth(width, height)
            default: port.name == "Blend" ? tile(width, height) { x, y in let a = Float(x % 11) / 10; return Pixel(Float(y % 7) / 4 * a, 0.3 * a, Float(x % 13) / 13 * a, a) } : picture(width, height)
            }
        }
    }

    private func run(_ effect: CompositeEffect, _ inputs: [CompositeTile], frame: Int = 0, aspect: Double = 1, on kernel: (any CompositeKernel)? = nil) throws -> [SIMD4<Float>] {
        let region = inputs.first?.region ?? FilmRegion(x: 0, y: 0, width: 32, height: 32)
        return try XCTUnwrap((kernel ?? cpu).process(operation: .effect(effect), inputs: inputs, region: region,
                                                     canvas: CompositeCanvas(width: region.width, height: region.height, pixelAspect: aspect), frame: frame))
    }

    private func worst(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
        XCTAssertEqual(a.count, b.count)
        return zip(a, b).reduce(0) { most, pair in
            (0..<4).reduce(most) { m, i in
                let d = abs(pair.0[i] - pair.1[i]) / max(1, abs(pair.0[i]))
                return d.isNaN ? .infinity : max(m, d)
            }
        }
    }

    private static let variants: [CompositeEffect] = {
        var list = CompositeEffectKind.allCases.map { CompositeEffect($0) }
        func add(_ kind: CompositeEffectKind, _ values: [String: NodeValue]) { list.append(.init(kind, values)) }
        add(.liftGammaGain, ["lift": .vec3([1.04, 1, 0.96]), "gamma": .vec3([1.2, 0.94, 1]), "gain": .vec3([1.4, 1, 0.9])])
        add(.offsetPowerSlope, ["offset": .vec3([-0.025, 0.03, 0]), "power": .vec3([0.9, 1.04, 1.06]), "slope": .vec3([1.2, 0.95, 1])])
        add(.colorBalance, ["warmth": .float(0.6), "shadows": .color([0.6, 1.2, 1.7, 1]), "midtones": .color([0.4, 1.5, 3, 1]), "highlights": .color([2, 0.7, 1.1, 1])])
        for hue in [-170.0, -60, 20, 120] { add(.hueSaturation, ["hue": .float(hue), "saturation": .float(1.7), "brightness": .float(1.3), "amount": .float(0.7)]) }
        for contrast in [-1.0, 0.6, 1] { add(.brightnessContrast, ["contrast": .float(contrast), "brightness": .float(-1.5)]) }
        for mode in PaintBlend.allCases { add(.blend, ["mode": .string(mode.rawValue), "amount": .float(0.8)]) }
        for (x, y) in [(12.5, 3.25), (9, 0), (0, 17), (128, 128)] {
            add(.gaussianBlur, ["radiusX": .float(x), "radiusY": .float(y)])
        }
        for type in ["sobel", "prewitt", "kirsch", "laplace", "shadow", "boxSharpen", "diamondSharpen", "soften"] {
            add(.filter, ["type": .string(type), "amount": .float(0.75)])
        }
        add(.sharpen, ["strength": .float(4), "radius": .float(9)])
        add(.vignette, ["strength": .float(1), "softness": .float(0), "centerX": .float(0.2), "roundness": .float(1)])
        for bend in [-1.0, 1] { for fit in [true, false] { add(.lens, ["distortion": .float(bend), "fringing": .float(1), "fit": .bool(fit)]) } }
        for size in [2.0, 20, 60, 256] { add(.glare, ["size": .float(size), "threshold": .float(0.4), "tint": .color([1, 0.5, 2, 1])]) }
        add(.glare, ["type": .string("streaks"), "angle": .float(33), "size": .float(50), "threshold": .float(0.5)])
        for points in [3, 6, 16] { add(.glare, ["type": .string("star"), "points": .int(points), "size": .float(30), "threshold": .float(0.5)]) }
        for (blur, limit) in [(0.4, 0.4), (6, 10), (64, 64)] { add(.defocus, ["focus": .float(5), "sharp": .float(1), "blur": .float(blur), "limit": .float(limit)]) }
        add(.greenScreen, ["key": .color([0.1, 0.1, 0.7, 1]), "softness": .float(0)])
        add(.brightnessKey, ["keep": .string("dark"), "low": .float(0.3), "high": .float(0.3)])
        for mode in ["subtract", "intersect", "difference"] { add(.combineMasks, ["mode": .string(mode)]) }
        for grow in [-40.0, -3, 5, 64] { add(.refineMask, ["grow": .float(grow), "soften": .float(3), "invert": .bool(grow < 0)]) }
        for channel in ["red", "green", "blue", "alpha", "hue", "saturation"] { add(.separateChannel, ["channel": .string(channel)]) }
        add(.filmGrain, ["colored": .bool(true), "size": .float(4), "strength": .float(1), "seed": .int(42)])
        add(.depthMask, ["near": .float(1), "far": .float(1), "invert": .bool(true)])
        for from in ["depth", "normal", "albedo", "motion", "id"] { add(.toColor, ["from": .string(from)]) }
        var curves = CompositeEffect(.curves)
        curves[curve: .combined] = [[0, 0.1], [0.4, 0.2], [1, 0.95]]
        curves[curve: .blue] = [[0, 0], [0.5, 0.8], [1, 1]]
        var ramp = CompositeEffect(.colorRamp, ["interpolation": .string("ease")])
        ramp.stops = [.init(0.1, [1, 0, 0, 1]), .init(0.6, [0, 2, 0, 0.3]), .init(0.6, [0, 0, 1, 1]), .init(0.9, [0, 1, 1, 0])]
        return list + [curves, ramp]
    }()

    func testMetalMatchesTheReference() throws {
        let metal = try MetalCompositeKernel()
        for effect in Self.variants {
            for (w, h, aspect) in [(96, 64, 1.0), (37, 90, 2.0)] {
                let given = inputs(effect, w, h)
                let a = try run(effect, given, frame: 7, aspect: aspect), b = try run(effect, given, frame: 7, aspect: aspect, on: metal)
                XCTAssertTrue(a.allSatisfy { p in (0..<4).allSatisfy { p[$0].isFinite } }, "\(effect)")
                XCTAssertLessThanOrEqual(worst(a, b), 1e-4, "\(effect) \(w)×\(h)")
            }
        }
        XCTAssertEqual(metal.statistics.fallbacks, 0)
    }

    func testPartsOfAPictureMatchTheWhole() throws {
        let metal = try MetalCompositeKernel(), w = 96, h = 64, part = FilmRegion(x: 31, y: 17, width: 40, height: 25)
        for effect in Self.variants {
            let given = inputs(effect, w, h), canvas = CompositeCanvas(width: w, height: h)
            let whole = effect.ports.isEmpty ? try XCTUnwrap(cpu.process(operation: .effect(effect), inputs: [], region: FilmRegion(x: 0, y: 0, width: w, height: h), canvas: canvas, frame: 3))
                : try run(effect, given, frame: 3)
            let expected = crop(whole, w, part)
            for kernel in [cpu, metal] as [any CompositeKernel] {
                // Each input is cut down to exactly what the operation says that it needs.
                let halo = effect.halo, x0 = max(0, part.x - halo), y0 = max(0, part.y - halo)
                let need = FilmRegion(x: x0, y: y0, width: min(w, part.x + part.width + halo) - x0, height: min(h, part.y + part.height + halo) - y0)
                let cut = given.map { tile in CompositeTile(region: need, pixels: crop(tile.pixels, w, need)) }
                let made = try XCTUnwrap(kernel.process(operation: .effect(effect), inputs: cut, region: part, canvas: canvas, frame: 3))
                XCTAssertLessThanOrEqual(worst(expected, made), kernel is CompositeCPUKernel ? 0 : 1e-4, "\(effect)")
            }
        }
        let blur = CompositeEffect(.refineMask, ["soften": .float(8)])
        let short = CompositeTile(region: part, pixels: [SIMD4<Float>](repeating: .one, count: part.width * part.height))
        for kernel in [cpu, metal] as [any CompositeKernel] {
            XCTAssertThrowsError(try kernel.process(operation: .effect(blur), inputs: [short], region: part, canvas: .init(width: w, height: h), frame: 0), "A missing surrounding is refused.")
            XCTAssertThrowsError(try kernel.process(operation: .effect(blur), inputs: [], region: part, canvas: .init(width: w, height: h), frame: 0))
        }
    }

    func testSettingsThatChangeNothingKeepEveryBit() throws {
        let neutral: [CompositeEffect] = [.init(.colorBalance), .init(.hueSaturation), .init(.brightnessContrast), .init(.curves), .init(.glare, ["strength": .float(0)]),
            .init(.lens, ["fringing": .float(0)]), .init(.defocus, ["blur": .float(0)]), .init(.vignette, ["strength": .float(0)]), .init(.sharpen, ["strength": .float(0)]),
            .init(.gaussianBlur, ["radiusX": .float(0), "radiusY": .float(0)]),
            .init(.filmGrain, ["strength": .float(0)])]
        // Black masks and an Amount of 0 stop every limited effect.
        for effect in neutral + CompositeEffectKind.allCases.filter(\.isLimited).map({ CompositeEffect($0, ["amount": .float(0)]) }) {
            var given = inputs(effect, 48, 40)
            given[0] = tile(48, 40) { x, y in Pixel(Float(x) / 20, Float(y) / 20, 0.3, 1) }
            XCTAssertTrue(try run(effect, given) == given[0].pixels, "\(effect)")
        }
        for kind in CompositeEffectKind.allCases where kind.isLimited {
            let effect = CompositeEffect(kind, kind == .hueSaturation ? ["saturation": .float(0)] : [:])
            var given = inputs(effect, 48, 40)
            given[given.count - 1] = tile(48, 40) { x, _ in Pixel(repeating: x < 24 ? 0 : 1) }
            let made = try run(effect, given)
            for i in made.indices where i % 48 < 24 { XCTAssertEqual(made[i], given[0].pixels[i], "\(kind)") }
        }
    }

    private func flat(_ c: SIMD4<Float>, _ n: Int = 41) -> CompositeTile { tile(n, n) { _, _ in c } }
    private func near(_ a: SIMD4<Float>, _ b: SIMD4<Float>, _ accuracy: Float = 1e-4, _ message: String = "", line: UInt = #line) {
        XCTAssertLessThanOrEqual(simd_reduce_max(simd_abs(a - b)), accuracy, "\(a) is not \(b) \(message)", line: line)
    }
    /// Without the Mask input, as the resolver leaves an open one.
    private func plain(_ kind: CompositeEffectKind, _ values: [String: NodeValue], _ first: CompositeTile, _ more: CompositeTile..., line: UInt = #line) throws -> [SIMD4<Float>] {
        let effect = CompositeEffect(kind, values)
        let white = tile(first.region.width, first.region.height) { _, _ in .one }
        return try run(effect, [first] + more + (kind.isLimited || kind == .blend ? [white] : []))
    }

    func testLinearGradesWithPartialCoverageAndMasks() throws {
        let chart = flat([0.25, 0.125, 2, 0.5])
        let lift = try plain(.liftGammaGain, ["lift": .vec3([1, 1.25, 0.5]), "gamma": .vec3([2, 1, 1]),
                                                "gain": .vec3([1, 2, 1])], chart)
        near(lift[0], [0.5, 0.6875, 2.5, 0.5])
        let cdl = CompositeEffect(.offsetPowerSlope, ["offset": .vec3([-0.5, 0.25, 0]),
                                                     "power": .vec3([1, 2, 0.5]), "slope": .vec3([1, 2, 2]),
                                                     "amount": .float(0.5)])
        near(try run(cdl, [chart, flat(Pixel(repeating: 0.5))])[0], [0.1875, 0.15625, 2, 0.5])
        var grade = CompositeEffect(.liftGammaGain)
        XCTAssertThrowsError(try grade.set("gamma", .vec3([0, 1, 1])))
    }

    func testFilterImpulseAndMask() throws {
        let chart = tile(9, 9) { x, y in
            x == 4 && y == 4 ? [0.2, 0.2, 0.5, 0.5] : [0.1, 0.3, 0.5, 0.9]
        }
        func output(_ type: String) throws -> [Pixel] {
            try plain(.filter, ["type": .string(type), "amount": .float(0.75)], chart)
        }
        // Blender image coordinates run upwards. These samples use MacPoly's top-left origin.
        let mid = 40
        near(try output("sobel")[mid + 1], [0.175, 0.225, 0.125, 0.9])
        near(try output("prewitt")[mid + 1], [0.1, 0.15, 0.125, 0.9])
        near(try output("kirsch")[mid - 10], [0.428887, 0.478887, 0.125, 0.9])
        near(try output("laplace")[mid], [0.156066, 0.156066, 0.125, 0.5])
        near(try output("shadow")[mid - 9], [0.25, 0.15, 0.5, 0.3])
        near(try output("shadow")[mid + 9], [0, 0.45, 0.5, 1.5])
        near(try output("boxSharpen")[mid], [0.8, 0, 0.5, 0])
        near(try output("diamondSharpen")[mid], [0.5, 0, 0.5, 0])
        near(try output("soften")[mid], [0.14375, 0.25625, 0.5, 0.725])
        let mask = flat(Pixel(repeating: 0.5), 9)
        let masked = try run(.init(.filter, ["type": .string("boxSharpen"), "amount": .float(0.25)]), [chart, mask])
        near(masked[mid], [0.3, 0.1, 0.5, 0.1])
    }

    func testGaussianImpulseAndClampedEdge() throws {
        // Blender 5.3.0 CPU compositor, Separable Gaussian, Extend Bounds off.
        let chart = tile(31, 31) { x, y in
            let impulse: Float = x == 15 && y == 15 ? 1 : 0
            return Pixel(impulse, x == 0 ? 1 : 0, 2 * impulse, 0.5 * impulse)
        }
        let round = try plain(.gaussianBlur, ["radiusX": .float(3), "radiusY": .float(3)], chart)
        let mid = 31 * 15 + 15
        near(round[mid], Pixel(1, 0, 2, 0.5) * 0.159241155, 1e-6)
        XCTAssertEqual(round[mid + 1].x, 0.159241155 * 0.60653065, accuracy: 1e-6)
        XCTAssertEqual(round[mid + 4].x, 0)
        XCTAssertEqual(round[0].y, 0.69952524, accuracy: 1e-6)
        let line = try plain(.gaussianBlur, ["radiusX": .float(8.7), "radiusY": .float(0)], chart)
        XCTAssertEqual(line[mid + 9].x / line[mid].x, 0.00810159, accuracy: 1e-6)
        XCTAssertEqual(line[mid + 10].x, 0)
        XCTAssertEqual(line[mid + 31].x, 0)
    }

    func testColorOperations() throws {
        let red = flat([0.8, 0, 0, 1]), gray = flat([0.18, 0.18, 0.18, 1])
        near(try plain(.hueSaturation, ["hue": .float(120)], red)[0], [0, 0.8, 0, 1])
        near(try plain(.hueSaturation, ["hue": .float(-120)], red)[0], [0, 0, 0.8, 1])
        near(try plain(.hueSaturation, ["saturation": .float(0)], red)[0], [0.17008, 0.17008, 0.17008, 1])
        near(try plain(.brightnessContrast, ["brightness": .float(1)], gray)[0], [0.36, 0.36, 0.36, 1])
        near(try plain(.brightnessContrast, ["contrast": .float(1)], gray)[0], gray.pixels[0], 1e-4, "Middle gray stays.")
        near(try plain(.brightnessContrast, ["contrast": .float(1)], flat([0.36, 0.09, 0.18, 1]))[0], [0.72, 0.045, 0.18, 1])
        near(try plain(.colorBalance, ["highlights": .color([2, 1, 1, 1])], gray)[0], [0.18 * powf(2, 2.2), 0.18, 0.18, 1])
        near(try plain(.colorBalance, ["warmth": .float(0.5)], gray)[0], [0.18 * powf(1.25, 2.2), 0.18, 0.18 * powf(0.75, 2.2), 1], 1e-4, "Warmth turns gray to orange.")
        near(try plain(.colorBalance, ["warmth": .float(-0.5)], gray)[0], [0.18 * powf(0.75, 2.2), 0.18, 0.18 * powf(1.25, 2.2), 1], 1e-4, "And to blue.")
        near(try plain(.colorBalance, ["shadows": .color([0, 1, 1, 1])], flat([1, 0.5, 0.5, 1]))[0], [1, 0.5, 0.5, 1], 1e-4, "Shadows leave white alone.")
        let half = try plain(.brightnessContrast, ["contrast": .float(1)], flat([0.18, 0.045, 0.09, 0.5]))[0]
        near(half, [0.36, 0.0225, 0.09, 0.5], 1e-4, "Opacity is taken out first.")

        var curves = CompositeEffect(.curves)
        curves[curve: .combined] = [[0, 1], [1, 0]]
        let white = flat(.one)
        near(try run(curves, [flat([0, 1, powf(0.5, 2.2), 1]), white])[0], [1, 0, powf(0.5, 2.2), 1], 1e-3)
        var ramp = CompositeEffect(.colorRamp)
        ramp.stops = [.init(0.25, [1, 0, 0, 1]), .init(0.75, [0, 0, 1, 0.5])]
        let steps = tile(5, 1) { x, _ in Pixel(repeating: Float(x) / 4) }, made = try run(ramp, [steps])
        near(made[0], [1, 0, 0, 1])
        near(made[2], [0.375, 0, 0.375, 0.75])
        near(made[4], [0, 0, 0.5, 0.5])
        ramp.values["interpolation"] = .string("constant")
        near(try run(ramp, [steps])[2], [1, 0, 0, 1])
    }

    func testBlendModes() throws {
        let b = SIMD4<Float>(0.2, 0.5, 0.7, 1), s = SIMD4<Float>(0.6, 0.4, 0.9, 1)
        let expected: [(PaintBlend, SIMD3<Float>)] = [(.normal, [0.6, 0.4, 0.9]), (.multiply, [0.12, 0.2, 0.63]), (.screen, [0.68, 0.7, 0.97]), (.overlay, [0.24, 0.4, 0.94]),
                                                      (.add, [0.8, 0.9, 1.6]), (.subtract, [0, 0.1, 0])]
        for (mode, c) in expected {
            let made = try plain(.blend, ["mode": .string(mode.rawValue)], flat(b), flat(s))[0]
            near(made, SIMD4(c, 1), 1e-5, mode.rawValue)
            near(try plain(.blend, ["mode": .string(mode.rawValue), "amount": .float(0.25)], flat(b), flat(s))[0], b * 0.75 + made * 0.25, 1e-5, mode.rawValue)
        }
        let color = try plain(.blend, ["mode": .string("color")], flat(b), flat(s))[0], weights = SIMD3<Float>(0.2126, 0.7152, 0.0722)
        XCTAssertEqual(simd_dot(SIMD3(color.x, color.y, color.z), weights), simd_dot(SIMD3(b.x, b.y, b.z), weights), accuracy: 1e-5)
        let over = try plain(.blend, [:], flat([0.1, 0, 0, 0.5]), flat([0, 0.2, 0, 0.4]))[0]
        near(over, [0.06, 0.2, 0, 0.7])
    }

    func testDetailEdgesAndLens() throws {
        let edge = tile(41, 41) { x, _ in x < 20 ? Pixel(0.2, 0.2, 0.2, 1) : Pixel(0.6, 0.6, 0.6, 1) }
        let sharp = try plain(.sharpen, ["strength": .float(1), "radius": .float(3)], edge)
        XCTAssertLessThan(sharp[20 * 41 + 19].x, 0.19)
        XCTAssertGreaterThan(sharp[20 * 41 + 20].x, 0.61)
        near(sharp[20 * 41 + 3], edge.pixels[3])
        XCTAssertEqual(sharp[5].w, 1)

        let dark = try plain(.vignette, ["strength": .float(0.8), "size": .float(1), "softness": .float(0.5)], flat(.one, 101))
        near(dark[50 * 101 + 50], .one)
        XCTAssertEqual(dark[0].x, 0.2, accuracy: 0.01)
        XCTAssertEqual(dark[0].w, 1)
        near(dark[3], dark[100 - 3], 1e-6)

        for bend in [-1.0, 0.7, 1] {
            let full = try plain(.lens, ["distortion": .float(bend), "fringing": .float(0)], flat([0.3, 0.2, 0.1, 1], 60))
            XCTAssertTrue(full.allSatisfy { $0.w > 0.9999 }, "Fill the Frame leaves no empty corners.")
        }
        XCTAssertEqual(try plain(.lens, ["distortion": .float(1), "fit": .bool(false)], flat(.one, 60))[0], .zero)
        let dot = tile(61, 61) { x, _ in x == 50 ? .one : Pixel(0, 0, 0, 1) }
        let row = try plain(.lens, ["fringing": .float(1)], dot)[(30 * 61)..<(31 * 61)]
        func middle(_ c: Int) -> Float { var sum: Float = 0, at: Float = 0; for (x, p) in row.enumerated() { sum += p[c]; at += p[c] * Float(x) }; return at / sum }
        XCTAssertLessThan(middle(0), middle(1) - 0.05)
        XCTAssertGreaterThan(middle(2), middle(1) + 0.05)
    }

    func testGlare() throws {
        let n = 121, spark = tile(n, n) { x, y in x == 60 && y == 60 ? Pixel(101, 101, 101, 1) : Pixel(0.1, 0.1, 0.1, 1) }
        func light(_ values: [String: NodeValue]) throws -> [Float] { zip(try plain(.glare, values.merging(["strength": .float(1)]) { a, _ in a }, spark), spark.pixels).map { $0.x - $1.x } }
        for size in [6.0, 50] {
            let bloom = try light(["size": .float(size)])
            XCTAssertEqual(bloom.reduce(0, +), 100, accuracy: 0.5, "Bloom spreads the light above the threshold and adds none.")
            XCTAssertEqual(bloom[60 * n + 60 + Int(size) + 2], 0, accuracy: 1e-5, "Nothing beyond its size.")
            XCTAssertGreaterThan(bloom[60 * n + 60 + Int(size * 0.7)], 0)
            let along = bloom[60 * n + 60 + Int(size / 2)], diagonal = bloom[(60 + Int((size / 2 * 0.7071).rounded())) * n + 60 + Int((size / 2 * 0.7071).rounded())]
            XCTAssertEqual(along, diagonal, accuracy: along * 0.4, "Round")
        }
        let across = try light(["type": .string("streaks"), "size": .float(40)])
        XCTAssertGreaterThan(across[60 * n + 85], 0.01)
        XCTAssertGreaterThan(across[60 * n + 35], 0.01)
        XCTAssertEqual(across[85 * n + 60], 0, accuracy: 1e-3)
        let star = try light(["type": .string("star"), "points": .int(4), "size": .float(40)])
        for i in [60 * n + 85, 60 * n + 35, 85 * n + 60, 35 * n + 60] { XCTAssertGreaterThan(star[i], 0.01) }
        XCTAssertEqual(star[80 * n + 80], 0, accuracy: 1e-3)
        XCTAssertEqual(try plain(.glare, ["threshold": .float(1)], flat([0.9, 0.9, 0.9, 1]))[0], [0.9, 0.9, 0.9, 1])
    }

    func testDefocus() throws {
        let n = 101, values: [String: NodeValue] = ["focus": .float(5), "blur": .float(20), "limit": .float(20)]
        let even = flat([0.4, 0.3, 0.2, 1], n)
        let mixed = tile(n, n) { x, y in Pixel(x < 30 ? 2 : x < 60 ? 5 : y < 50 ? 40 : 0, 0, 0, 0) }
        for p in try plain(.defocus, values, even, mixed) { near(p, even.pixels[0], 2e-4, "An even picture stays even.") }
        let detail = tile(n, n) { x, y in (x + y) % 2 == 0 ? .one : Pixel(0, 0, 0, 1) }
        XCTAssertEqual(try plain(.defocus, values, detail, flat([5, 0, 0, 0], n)), detail.pixels, "In focus nothing changes.")

        let spark = tile(n, n) { x, y in x == 50 && y == 50 ? Pixel(400, 0, 0, 1) : Pixel(0, 0, 0, 1) }
        // At 10 meters with the focus at 5, the blur is half as wide as far away.
        let disc = try plain(.defocus, values, spark, flat([10, 0, 0, 0], n))
        let lit = disc.indices.filter { disc[$0].x > 0.3 }.map { hypot(Double($0 % n - 50), Double($0 / n - 50)) }
        XCTAssertEqual(lit.max() ?? 0, 10, accuracy: 1.8)
        XCTAssertGreaterThan(lit.count, 200)
        XCTAssertEqual(disc.reduce(0) { $0 + $1.x }, 400, accuracy: 60)

        // A white wall close by reaches over the sharp black background. A blurred background does not reach over a sharp wall.
        let wall = tile(n, n) { x, _ in x < 50 ? .one : Pixel(0, 0, 0, 1) }
        let close = try plain(.defocus, values, wall, tile(n, n) { x, _ in Pixel(x < 50 ? 2.5 : 5, 0, 0, 0) })
        XCTAssertGreaterThan(close[50 * n + 55].x, 0.1)
        XCTAssertEqual(close[50 * n + 75].x, 0, accuracy: 1e-5)
        let behind = try plain(.defocus, values, wall, tile(n, n) { x, _ in Pixel(x < 50 ? 100 : 5, 0, 0, 0) })
        XCTAssertEqual(behind[50 * n + 52].x, 0, accuracy: 1e-5)
        let front = try plain(.defocus, values, wall, tile(n, n) { x, _ in Pixel(x < 50 ? 5 : 100, 0, 0, 0) })
        XCTAssertLessThan(front[50 * n + 56].x, 0.12, "A sharp wall does not smear into the blur behind it.")
    }

    func testKeysAndMasks() throws {
        func keyed(_ c: SIMD3<Float>, _ values: [String: NodeValue] = [:]) throws -> SIMD4<Float> { try plain(.greenScreen, values, flat(SIMD4(c, 1)))[0] }
        XCTAssertEqual(try keyed([0.03, 0.45, 0.06]).w, 0, accuracy: 1e-5)
        XCTAssertEqual(try keyed([0.012, 0.18, 0.024]).w, 0, accuracy: 0.05, "The screen in shadow goes too.")
        for c in [SIMD3<Float>(0.6, 0.35, 0.25), [0.9, 0.9, 0.9], [0.02, 0.02, 0.02], [0.7, 0.6, 0.05], [0.1, 0.1, 0.5]] { XCTAssertEqual(try keyed(c).w, 1, accuracy: 1e-5, "\(c)") }
        near(try keyed([0.4, 0.5, 0.3]), [0.4, 0.4, 0.3, 1], 1e-4, "Green reflections go.")
        near(try keyed([0.4, 0.5, 0.3], ["spill": .float(0)]), [0.4, 0.5, 0.3, 1])
        let bars = tile(5, 1) { x, _ in Pixel(SIMD3(repeating: Float(x) / 4), 1) }
        XCTAssertEqual(try plain(.brightnessKey, ["low": .float(0.25), "high": .float(0.75)], bars).map(\.w), [0, 0, 0.5, 1, 1])
        XCTAssertEqual(try plain(.brightnessKey, ["low": .float(0.25), "high": .float(0.75), "keep": .string("dark")], bars).map(\.w), [1, 1, 0.5, 0, 0])

        let a = flat(SIMD4(repeating: 0.75)), b = flat(SIMD4(repeating: 0.5))
        for (mode, value) in [("add", Float(0.75)), ("subtract", 0.375), ("intersect", 0.5), ("difference", 0.25)] {
            XCTAssertEqual(try plain(.combineMasks, ["mode": .string(mode)], a, b)[0], SIMD4(repeating: value), mode)
        }
        let n = 161, dot = tile(n, n) { x, y in Pixel(repeating: x == 80 && y == 80 ? 1 : 0) }
        for radius in [1, 4, 7, 23, 64] {
            let grown = try plain(.refineMask, ["grow": .float(Double(radius)), "soften": .float(0)], dot)
            var wrong = 0
            for y in 0..<n { for x in 0..<n {
                let d = hypot(Double(x - 80), Double(y - 80)), on = grown[y * n + x].x == 1
                // A pixel of leeway at the border.
                if (d <= Double(radius) - 1 && !on) || (d > Double(radius) + 1.5 && on) { wrong += 1 }
            } }
            XCTAssertEqual(wrong, 0, "Radius \(radius)")
            let back = try plain(.refineMask, ["grow": .float(-Double(radius)), "soften": .float(0)], CompositeTile(region: dot.region, pixels: grown))
            XCTAssertLessThan(back.reduce(0) { $0 + $1.x }, 30)
        }
        let soft = try plain(.refineMask, ["soften": .float(10), "invert": .bool(true)], tile(n, n) { x, _ in Pixel(repeating: x < 80 ? 1 : 0) })
        XCTAssertEqual(soft[60].x, 0, accuracy: 1e-5)
        XCTAssertEqual(soft[80].x, 0.5, accuracy: 0.08)
        XCTAssertEqual(soft[100].x, 1, accuracy: 1e-5)
        let reach = try plain(.depthMask, ["near": .float(2), "far": .float(10)], tile(5, 1) { x, _ in Pixel([1, 2, 6, 20, 0][x], 0, 0, 0) })
        XCTAssertEqual(reach.map(\.x), [0, 0, 0.5, 1, 1], "Where nothing is, it is far away.")
        // A ball 4 meters away covers a quarter of the pixel beside it. The film averages that to 1 meter.
        let edge = try plain(.depthMask, ["near": .float(2), "far": .float(10)], tile(5, 3) { x, _ in Pixel([4, 4, 1, 0, 0][x], 0, 0, 0) })
        XCTAssertEqual(edge[5..<10].map(\.x), [0.25, 0.25, 0.8125, 1, 1], "No nearby rim around things before an empty background.")
    }

    func testChannelsAndGrain() throws {
        let source = picture(48, 40)
        var parts = [CompositeTile]()
        for name in ["red", "green", "blue", "alpha"] { parts.append(CompositeTile(region: source.region, pixels: try plain(.separateChannel, ["channel": .string(name)], source))) }
        let whole = try run(.init(.combineChannels), parts)
        for (a, b) in zip(whole, source.pixels) where b.w > 0 { near(a, b, 1e-5) }
        near(try plain(.separateChannel, ["channel": .string("hue")], flat([0, 1, 0, 1]))[0], .init(repeating: 1.0 / 3))

        let gray = flat([0.4, 0.4, 0.4, 1], 100), white = flat(.one, 100), grain = CompositeEffect(.filmGrain, ["strength": .float(0.3)])
        let one = try run(grain, [gray, white], frame: 1), two = try run(grain, [gray, white], frame: 2)
        XCTAssertEqual(one, try run(grain, [gray, white], frame: 1))
        XCTAssertNotEqual(one, two)
        XCTAssertNotEqual(one, try run(.init(.filmGrain, ["strength": .float(0.3), "seed": .int(1)]), [gray, white], frame: 1))
        XCTAssertEqual(one.reduce(0) { $0 + $1.x } / 10_000, 0.4, accuracy: 0.005, "Grain does not change the overall brightness.")
        XCTAssertTrue(one.allSatisfy { $0.x == $0.y && $0.y == $0.z && $0.w == 1 })
        XCTAssertGreaterThan(zip(one, two).reduce(0) { $0 + abs($1.0.x - $1.1.x) } / 10_000, 0.01)
    }

    func testExtremeValuesStayInBounds() throws {
        let metal = try MetalCompositeKernel(), odd: [Float] = [.nan, .infinity, -.infinity, -5, 1e30, 0, 1e-40]
        for effect in Self.variants {
            let given = effect.ports.enumerated().map { i, _ in tile(16, 12) { x, y in Pixel(odd[(x + y + i) % 7], odd[(x * 3 + i) % 7], odd[(y * 5 + x) % 7], odd[(x + 2 * y) % 7]) } }
            // Nonsense may stay nonsense, but nothing may stop the app.
            _ = try run(effect, given)
            _ = try run(effect, given, on: metal)
        }
        for size in [(1, 1), (1, 9), (9, 1)] {
            for effect in Self.variants { _ = try run(effect, inputs(effect, size.0, size.1)); _ = try run(effect, inputs(effect, size.0, size.1), on: metal) }
        }
    }
}
