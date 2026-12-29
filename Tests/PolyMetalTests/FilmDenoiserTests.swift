import Metal
@testable import PolyMetal
import simd
import XCTest

final class FilmDenoiserTests: XCTestCase {
    private let width = 96, height = 64

    override func setUpWithError() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "Needs a graphics device.")
    }

    /// Left: a lit wall with thin dark lettering-like stripes in its surface color. Right: a second wall
    /// that faces another way. The top rows are open sky.
    private func scene(noise: Float, seed: UInt64) -> (half: FilmHalf, truth: [SIMD4<Float>]) {
        var state = seed
        func random() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
        var truth = [SIMD4<Float>](), color = [SIMD4<Float>](), albedo = [SIMD4<Float>]()
        var normal = [SIMD4<Float>](), depth = [Float]()
        for y in 0..<height { for x in 0..<width {
            if y < 8 {
                truth.append([0.3, 0.5, 0.9, 1]); color.append([0.3, 0.5, 0.9, 1])
                albedo.append(.zero); normal.append(.zero); depth.append(0)
                continue
            }
            let left = x < width / 2
            let surface: SIMD3<Float> = left && x % 6 < 2 ? [0.1, 0.1, 0.1] : [0.8, 0.7, 0.6]
            let light = (left ? 0.4 : 1.0) + 0.4 * Float(y) / Float(height)
            let value = surface * light
            let factor = 1 + noise * (random() + random() + random() - 1.5) * 2
            truth.append(SIMD4(value, 1)); color.append(SIMD4(value * factor, 1))
            albedo.append(SIMD4(surface, 1)); normal.append(left ? [0, 0, 1, 0] : [1, 0, 0, 0])
            depth.append(4 + Float(x) / 50)
        } }
        return (FilmHalf(color: color, albedo: albedo, normal: normal, depth: depth), truth)
    }

    private func error(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
        (zip(a, b).reduce(0) { $0 + simd_length_squared($1.0 - $1.1) } / Float(a.count)).squareRoot()
    }

    func testRemovesNoiseAndKeepsStripes() throws {
        let a = scene(noise: 0.5, seed: 1), b = scene(noise: 0.5, seed: 2)
        let result = try FilmDenoiser().denoise(a.half, b.half, width: width, height: height)
        let noisy = zip(a.half.color, b.half.color).map { ($0 + $1) / 2 }
        XCTAssertLessThan(error(result, a.truth), error(noisy, a.truth) / 4)
        // The stripes keep their contrast.
        let row = 40 * width
        XCTAssertGreaterThan(result[row + 4].x / result[row + 0].x, 6.5)
        // Brightness stays the same overall.
        let ratio = result.reduce(0) { $0 + $1.x } / a.truth.reduce(0) { $0 + $1.x }
        XCTAssertEqual(ratio, 1, accuracy: 0.02)
    }

    /// Smoke in front of nothing has no surface color, direction or distance to go by.
    func testCleansSmokeWithoutSurface() throws {
        var state: UInt64 = 7
        func random() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
        let empty = [SIMD4<Float>](repeating: .zero, count: width * height)
        var truth = empty
        for y in 0..<height { for x in 0..<width {
            let dx = Float(x - width / 2) / 20, dy = Float(y - height / 2) / 14
            let density = exp(-dx * dx - dy * dy)
            truth[y * width + x] = [0.8 * density, 0.5 * density, 0.3 * density, density]
        } }
        func half() -> FilmHalf {
            FilmHalf(color: truth.map { value in
                let factor = 1 + (random() + random() + random() - 1.5)
                return SIMD4(value.x * factor, value.y * factor, value.z * factor, value.w)
            }, albedo: empty, normal: empty, depth: .init(repeating: 0, count: width * height))
        }
        let a = half(), b = half()
        let result = try FilmDenoiser().denoise(a, b, width: width, height: height)
        XCTAssertLessThan(error(result, truth), error(zip(a.color, b.color).map { ($0 + $1) / 2 }, truth) / 4)
    }

    /// The processor measures pictures in strips, the graphics chip whole ones. Both have to clean with the same numbers.
    func testBothWaysOfMeasuringAgree() throws {
        let denoiser = try FilmDenoiser()
        for seed in 1...40 as ClosedRange<UInt64> {
            let a = scene(noise: 0.3, seed: seed).half, b = scene(noise: 0.3, seed: seed + 1000).half
            let measured = try denoiser.measureScale(first: denoiser.uploadRawHalf(a, width: width, height: height),
                                                     second: denoiser.uploadRawHalf(b, width: width, height: height), width: width, height: height)
            XCTAssertEqual(measured, FilmScale(a, b), "Picture \(seed)")
        }
    }

    func testLeavesCleanPictureAlone() throws {
        let clean = scene(noise: 0, seed: 1)
        let result = try FilmDenoiser().denoise(clean.half, clean.half, width: width, height: height)
        XCTAssertLessThan(error(result, clean.truth), 0.002)
    }

    func testStrayBrightSampleDoesNotSpread() throws {
        var a = scene(noise: 0.2, seed: 1)
        let b = scene(noise: 0.2, seed: 2)
        a.half.color[40 * width + 70] = [500, 500, 500, 1]
        let result = try FilmDenoiser().denoise(a.half, b.half, width: width, height: height)
        XCTAssertLessThan(result.map(\.x).max()!, 1.6)
    }

    /// A lamp far brighter than the room stays as bright as it was, and the wall beside it stays dark.
    func testKeepsVeryBrightLight() throws {
        var a = scene(noise: 0, seed: 1).half
        let lamp = 24..<40
        for y in lamp { for x in lamp {
            a.color[y * width + x] = [20_000, 15_000, 10_000, 1]
            a.albedo[y * width + x] = [1, 1, 1, 1]
        } }
        let result = try FilmDenoiser().denoise(a, a, width: width, height: height)
        for y in lamp { for x in lamp {
            XCTAssertEqual(result[y * width + x].x, 20_000, accuracy: 200)
        } }
        XCTAssertLessThan(result[32 * width + 60].x, 2)
    }

    /// Identical light over correlated guide channels has an exact constant solution.
    /// A near-singular half-precision fit used to turn isolated pixels black.
    func testConstantLightAcrossCorrelatedGuides() throws {
        let side = 160, count = side * side
        var input = FilmHalf(color: .init(repeating: [0.25, 0.25, 0.25, 1], count: count),
                             albedo: .init(repeating: .zero, count: count),
                             normal: .init(repeating: [0, 0, 1, 0], count: count),
                             depth: .init(repeating: 4, count: count))
        for y in 0..<16 { for x in 0..<16 {
            let t = Float(16 * y + x + 1) / 512
            input.albedo[(10 * y + 5) * side + 10 * x + 5] = [t, t, t, 1]
        } }
        let denoiser = try FilmDenoiser()
        for radius in [4, 5] { // cooperative and general kernels
            var settings = FilmDenoiserSettings()
            settings.windowRadius = radius
            let result = try denoiser.denoise(input, input, width: side, height: side, settings: settings,
                                             scale: FilmScale(gain: 4, distance: 4))
            XCTAssertEqual(result.count, count)
            XCTAssertTrue(result.allSatisfy { simd_distance($0, [0.25, 0.25, 0.25, 1]) < 0.001 }, "radius \(radius)")
        }
    }

    func testBadNumbersAndSizes() throws {
        var a = scene(noise: 0.2, seed: 1)
        let b = scene(noise: 0.2, seed: 2)
        a.half.color[2000] = [.nan, .infinity, 0, 1]
        let denoiser = try FilmDenoiser()
        XCTAssertTrue(try denoiser.denoise(a.half, b.half, width: width, height: height).allSatisfy {
            $0.x.isFinite && $0.y.isFinite && $0.z.isFinite
        })
        XCTAssertThrowsError(try denoiser.denoise(a.half, b.half, width: width + 1, height: height))
        XCTAssertThrowsError(try denoiser.denoise(a.half, b.half, width: width, height: height, isCancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}
