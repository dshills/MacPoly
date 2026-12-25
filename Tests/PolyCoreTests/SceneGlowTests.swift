@testable import PolyCore
import simd
import XCTest

final class SceneGlowTests: XCTestCase {
    private func look(_ spread: Double = 0, intensity: Double = 1) -> PostProcessSettings {
        PostProcessSettings(bloomEnabled: true, bloomThreshold: 1, bloomIntensity: intensity, bloomSpread: spread)
    }

    /// A bright ball in the middle of a dim picture, with soft pixels at its edge.
    private func ball(_ width: Int, _ height: Int, light: Float = 8) -> [SIMD4<Float>] {
        (0..<width * height).map { i in
            let x = (Float(i % width) + 0.5 - Float(width) / 2) / Float(height), y = (Float(i / width) + 0.5) / Float(height) - 0.5
            let inside = min(max((0.1 - (x * x + y * y).squareRoot()) * Float(height) + 0.5, 0), 1)
            return SIMD4(SIMD3(repeating: 0.1) + SIMD3(light, light / 2, light / 4) * inside, 1)
        }
    }

    func testNoGlowWithoutTheLook() {
        XCTAssertNil(SceneGlow(PostProcessSettings(), exposureStops: 0))
        XCTAssertNil(SceneGlow(look(intensity: 0), exposureStops: 0))
        XCTAssertNotNil(SceneGlow(look(), exposureStops: 0))
    }

    func testLightAppearsAroundTheBallAndNowhereElse() throws {
        let glow = try XCTUnwrap(SceneGlow(look(0.1), exposureStops: 0)), before = ball(160, 90)
        var after = before
        glow.add(to: &after, width: 160, height: 90)
        let near = 45 * 160 + 80 + 14, far = 2 * 160 + 2
        XCTAssertGreaterThan(after[near].x, before[near].x + 0.05)
        XCTAssertEqual(after[far].x, before[far].x, accuracy: 0.002)
        XCTAssertTrue(zip(before, after).allSatisfy { $0.w == $1.w })
        // Nothing here is brighter than the threshold.
        var dim = ball(160, 90, light: 0.3)
        let same = dim
        glow.add(to: &dim, width: 160, height: 90)
        XCTAssertEqual(dim, same)
    }

    /// The same scene looks the same at every size, with and without extra reach.
    func testTheGlowIsAsWideInASmallAndALargePicture() throws {
        for spread in [0, 0.05, 0.3] {
            let glow = try XCTUnwrap(SceneGlow(look(spread), exposureStops: 0))
            func light(_ scale: Int) -> [Float] {
                let width = 427 * scale, height = 240 * scale, before = ball(width, height)
                var after = before
                glow.add(to: &after, width: width, height: height)
                let added = zip(after, before).map { $0.x - $1.x }
                return (0..<427 * 240).map { i in
                    var sum: Float = 0
                    for y in 0..<scale { for x in 0..<scale { sum += added[(i / 427 * scale + y) * width + i % 427 * scale + x] } }
                    return sum / Float(scale * scale)
                }
            }
            let small = light(1), peak = small.max()!
            for scale in [2, 12] {
                let worst = zip(small, light(scale)).map { abs($0 - $1) }.max()!
                XCTAssertLessThan(worst / peak, 0.06, "Reach \(spread), \(scale) times as large")
            }
        }
    }

    /// Rows that arrive in pieces of any height give the same glow as the whole picture, to the last bit.
    func testPiecesShowNoSeams() throws {
        let glow = try XCTUnwrap(SceneGlow(look(0.2), exposureStops: 1)), width = 157, height = 121, picture = ball(width, height)
        var whole = picture
        glow.add(to: &whole, width: width, height: height)
        for rows in [1, 7, 23, 64] {
            var gatherer = GlowGatherer(glow, width: width, height: height), pieces = [SIMD4<Float>]()
            for top in stride(from: 0, to: height, by: rows) { gatherer.append(Array(picture[top * width..<min(top + rows, height) * width])) }
            let light = gatherer.finish()
            for top in stride(from: 0, to: height, by: rows) {
                var part = Array(picture[top * width..<min(top + rows, height) * width])
                light.add(to: &part, from: top)
                pieces += part
            }
            XCTAssertEqual(pieces, whole, "\(rows) rows at a time")
        }
    }

    /// What a region is traced with beyond its border is enough, to the last bit.
    func testNothingBeyondTheReachMatters() throws {
        for spread in [0, 0.02, 0.08] {
            let glow = try XCTUnwrap(SceneGlow(look(spread), exposureStops: 0)), width = 400, height = 240, reach = glow.reach(width: width, height: height)
            let edge = 390, picture = [SIMD4<Float>](repeating: SIMD4(9, 9, 9, 1), count: width * height)
            XCTAssertLessThan(reach, edge)
            var whole = picture, part = picture
            for i in part.indices where i % width < edge - reach { part[i] = .zero }
            glow.add(to: &whole, width: width, height: height)
            glow.add(to: &part, width: width, height: height)
            for i in whole.indices where i % width >= edge { XCTAssertEqual(whole[i], part[i]) }
        }
    }

    func testBrokenPixelsDoNotSpread() throws {
        let glow = try XCTUnwrap(SceneGlow(look(0.2), exposureStops: 0))
        var picture = ball(64, 48)
        picture[100].x = .nan
        picture[500].y = .infinity
        glow.add(to: &picture, width: 64, height: 48)
        XCTAssertEqual(picture.filter { !($0.x + $0.y + $0.z).isFinite }.count, 2)
        var tiny = [SIMD4<Float>(9, 9, 9, 1)]
        glow.add(to: &tiny, width: 1, height: 1)
        XCTAssertGreaterThan(tiny[0].x, 9)
    }

    /// Glow over nothing looks on black as it does with a black background, and never darkens white.
    func testGlowShowsOverASeeThroughBackground() {
        var bytes: [UInt8] = [0, 0, 0, 0, 200, 100, 50, 255, 100, 100, 100, 128, 0, 0, 0, 0]
        let light: [UInt8] = [120, 60, 30, 255, 210, 110, 60, 255, 90, 90, 90, 255, 0, 0, 0, 255]
        let covered = Array(bytes[4..<8])
        GlowPicture.uncover(&bytes, light: light)
        XCTAssertEqual(bytes[3], 120)
        for c in 0..<3 { XCTAssertEqual(Double(bytes[c]) * Double(bytes[3]) / 255, Double(light[c]), accuracy: 1) }
        XCTAssertEqual(bytes[0], 255) // Over white nothing gets darker in its strongest color.
        XCTAssertEqual(Array(bytes[4..<8]), covered)
        XCTAssertGreaterThan(bytes[11], 128)
        XCTAssertEqual(Array(bytes[12...]), [0, 0, 0, 0])
    }

    func testTheSwitchIsSavedOnlyWhenItIsOff() throws {
        let on = String(decoding: try JSONEncoder().encode(PathTracerSettings()), as: UTF8.self)
        XCTAssertFalse(on.contains("sceneGlow"))
        XCTAssertTrue(try JSONDecoder().decode(PathTracerSettings.self, from: Data(on.utf8)).sceneGlow)
        let off = try JSONDecoder().decode(PathTracerSettings.self, from: JSONEncoder().encode(PathTracerSettings(sceneGlow: false)))
        XCTAssertFalse(off.sceneGlow)
        var settings = RenderSettings()
        settings.realistic = off
        XCTAssertFalse(settings.pathTracing().sceneGlow)
        XCTAssertTrue(settings.pathTracing(glow: true).sceneGlow)
        var scene = DocumentSnapshot.makeDefault()
        scene.renderSettings.realistic = PathTracerSettings()
        let hash = scene.semanticHash()
        scene.renderSettings.realistic = off
        XCTAssertNotEqual(scene.semanticHash(), hash)
    }
}
