import Metal
import PolyCore
import PolyEvaluation
@testable import PolyJobs
@testable import PolyMetal
import simd
import XCTest

/// The glow of a small, very bright lamp: Quick pictures, which are drawn like the view, beside finished Realistic ones.
final class LampGlowTests: XCTestCase {
    private static let tracer = Result { () throws -> MetalPathTracer in
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires Metal ray tracing.") }
        return try MetalPathTracer(device: device)
    }

    /// A square lamp in the middle of a dark picture. `side` counts pixels of a picture 270 rows high.
    private func scene(side: Double, light: Double, glow: Bool, units: Bool = false) throws -> DocumentSnapshot {
        let made = try CompositeFixture.panel(emission: SIMD3(1, 0.8, 0.6) * light)
        var scene = made.scene
        let meters = side * 4 / 480
        scene.objects[made.panel]?.transform.scale = [meters, meters / 2, 1]
        scene.calibratedLighting = units
        scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: SIMD3(repeating: 0.004), ambientIntensity: 0)
        if glow { scene.environment.postProcess = PostProcessSettings(bloomEnabled: true, bloomThreshold: 1, bloomIntensity: 0.4) }
        return scene
    }

    /// Brightness beside the lamp, at distances in pixels of a picture 270 rows high, over the same patch at every size.
    private func brightness(_ scene: DocumentSnapshot, _ backend: any FrameRenderBackend, rows: Int, samples: Int = 16, region: FilmRegion? = nil, at distances: [Int]) throws -> [Double] {
        let width = rows * 16 / 9, step = Double(rows) / 270
        let pixels = try CompositeFixture.pixels(CompositeFixture.render(scene, backend, width: width, height: rows, samples: samples, region: region))
        XCTAssertEqual(pixels.count, width * rows)
        return distances.map { distance in
            let from = Int((Double(distance) * step).rounded()), size = max(Int(step.rounded()), 1)
            var sum = 0.0
            for away in from..<from + size { for along in -size..<size {
                for (x, y) in [(away, along), (-1 - away, along), (along, away), (along, -1 - away)] {
                    sum += Double(pixels[(rows / 2 + y) * width + width / 2 + x].y)
                }
            } }
            return sum / Double(size * size * 2 * 4)
        }
    }

    private func compare(_ name: String, side: Double, light: Double, rows: Int, denoise: Bool = true, units: Bool = false) throws -> [(live: Double, final: Double, plain: Double)] {
        // Beyond 270 rows only a square around the lamp is traced.
        let region = rows > 270 ? FilmRegion(x: rows * 8 / 9 - 80, y: rows / 2 - 80, width: 160, height: 160) : nil, distances = [2, 4, 6, 10]
        let final = try PathTracedFrameRenderBackend(pathTracer: Self.tracer.get(), settings: .init(samplesPerPixel: 16, maxBounces: 2, enableDenoiser: denoise))
        let glowing = try scene(side: side, light: light, glow: true, units: units), plain = try scene(side: side, light: light, glow: false, units: units)
        let live = try brightness(glowing, CompositeFixture.quick.get(), rows: rows, samples: 4, at: distances)
        let traced = try brightness(glowing, final, rows: rows, region: region, at: distances)
        let without = try brightness(plain, final, rows: rows, region: region, at: distances)
        let list = zip(distances, zip(live, zip(traced, without))).map { String(format: "%d px: live %.1f final %.1f without %.1f", $0, $1.0, $1.1.0, $1.1.1) }
        print("LAMP \(name), \(rows) rows, noise filter \(denoise): " + list.joined(separator: " | "))
        return zip(live, zip(traced, without)).map { ($0, $1.0, $1.1) }
    }

    func testLiveAndFinishedGlowAgreeAtEverySize() throws {
        for rows in [270, 135, 1080] {
            let points = try compare("4 px, 40 times white", side: 4, light: 40, rows: rows), clear = points.filter { $0.final > $0.plain + 25 }
            XCTAssertGreaterThanOrEqual(clear.count, 1, "The glow shows at \(rows) rows")
            // At odd height the two-pixel lamp straddles a row. MSAA and jittered
            // paths cover its edge differently. Compare the whole sampled profile.
            if rows % 2 == 1 {
                let live = clear.reduce(0) { $0 + $1.live }, final = clear.reduce(0) { $0 + $1.final }
                XCTAssertEqual(live, final, accuracy: final * 0.1)
            } else {
                for point in clear { XCTAssertEqual(point.live, point.final, accuracy: point.final * 0.1, "\(rows) rows") }
            }
        }
    }

    /// The live view shows the same glow at every size too.
    func testTheLiveGlowGoesByTheHeight() throws {
        let scene = try scene(side: 4, light: 40, glow: true), engine = try CompositeFixture.quick.get()
        // Compare the lit halo inside the support of both finite blur kernels.
        let small = try brightness(scene, engine, rows: 270, samples: 4, at: [4, 5]), large = try brightness(scene, engine, rows: 1080, samples: 4, at: [4, 5])
        XCTAssertGreaterThan(small[0], 30)
        for (a, b) in zip(small, large) { XCTAssertEqual(a, b, accuracy: max(b * 0.1, 3)) }
    }

    /// Whether the limit on bright dots or the noise filter takes light from tiny lamps before the glow reads it. Prints only.
    func testTinyLampsAsNumbers() throws {
        for (side, light, units) in [(1.0, 40.0, false), (1, 400, false), (0.5, 400, false), (4, 6, false), (4, 400, false), (0.5, 400, true)] {
            for denoise in [true, false] {
                for rows in [270, 1080] { _ = try compare("\(side) px, \(light) times white\(units ? ", real units" : "")", side: side, light: light, rows: rows, denoise: denoise, units: units) }
            }
        }
    }
}
