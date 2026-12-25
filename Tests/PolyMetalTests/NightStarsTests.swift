import Metal
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

final class NightStarsTests: XCTestCase {
    private func sky(_ preset: EnvironmentPreset, _ change: (inout DocumentSnapshot) -> Void = { _ in }) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Night")
        scene.environment.preset = preset
        scene.environment.hdriVisibleInBackground = true
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID,
                                 transform: CameraMath.cameraWorldTransform(eye: .zero, target: SIMD3(0.3, 0.75, -1)),
                                 kind: .camera(CameraData(projection: .perspective(focalLengthMM: 35))))
        scene.objects[camera.id] = camera
        scene.objectOrder.append(camera.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(camera.id)
        scene.renderSettings.activeCameraID = camera.id
        change(&scene)
        return scene
    }

    private func packet(_ scene: DocumentSnapshot, _ width: Int, _ height: Int) -> RenderPacket {
        SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
    }

    private func brightness(_ pixels: [UInt8]) -> [Int] {
        stride(from: 0, to: pixels.count, by: 4).map { Int(pixels[$0]) + Int(pixels[$0 + 1]) + Int(pixels[$0 + 2]) }
    }

    /// Pixels that are clearly brighter than the sky eight pixels to each side.
    private func stars(_ light: [Int], width: Int, height: Int, over limit: Int) -> [SIMD2<Int>] {
        var found: [SIMD2<Int>] = []
        for y in 8..<(height - 8) {
            for x in 8..<(width - 8) {
                let here = light[y * width + x]
                let around = max(light[y * width + x - 8], light[y * width + x + 8], light[(y - 8) * width + x], light[(y + 8) * width + x])
                if here > around + limit { found.append(SIMD2(x, y)) }
            }
        }
        return found
    }

    func testBothShadersHoldTheSameStars() {
        let live = NightStars.text(in: ShaderSources.macPolyShadersMSL)
        XCTAssertGreaterThan(live.count, 1000)
        XCTAssertEqual(live, NightStars.text(in: PathTracerShaderSources.pathTracerMSL))
    }

    /// The same star covers about as many pixels in a large picture as in a small one.
    func testStarsStaySmallAtAnySize() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        for preset in [EnvironmentPreset.auroraNight, .cosmicNebula, .imperialTwilight, .bioluminescentTwilight] {
            var shares: [Double] = []
            for width in [640, 2560] {
                let height = width * 5 / 8
                let pixels = try renderer.renderRGBA8SRGB(packet: packet(sky(preset), width, height), width: width, height: height, samplesPerPixel: 1, shadingMode: .sceneLit)
                let found = stars(brightness(pixels), width: width, height: height, over: 60)
                XCTAssertGreaterThan(found.count, 20, "\(preset) at \(width)")
                shares.append(Double(found.count))
            }
            // Painted stars would grow with the picture, to sixteen times as many pixels.
            XCTAssertLessThan(shares[1], shares[0] * 4, "\(preset)")
        }
    }

    func testFinalPicturesHaveTheStarsInTheSamePlaces() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let width = 480, height = 300, packet = packet(sky(.auroraNight), width, height)
        let live = try OffscreenRenderer(device: device).renderRGBA8SRGB(packet: packet, width: width, height: height, samplesPerPixel: 1, shadingMode: .sceneLit)
        let final = try MetalPathTracer(device: device).renderFrame(packet: packet, width: width, height: height, settings: PathTracerSettings(samplesPerPixel: 32)).rgba8SRGBBytes
        let a = stars(brightness(live), width: width, height: height, over: 150), b = brightness(final)
        XCTAssertGreaterThan(a.count, 8)
        let missing = a.filter { star in
            let nearby = (-1...1).flatMap { y in (-1...1).map { x in b[(star.y + y) * width + star.x + x] } }.max() ?? 0
            let around = b[star.y * width + star.x + 8]
            return nearby < around + 40
        }
        XCTAssertLessThan(missing.count, max(1, a.count / 10) + 1, "\(missing.count) of \(a.count) stars are not in the final picture")
    }

    func testOnlyNightSkiesHaveStars() {
        XCTAssertEqual(EnvironmentPreset.allCases.filter { NightStars.number(of: $0) > 0 }.count, 5)
        var dusk = sky(.studio).environment
        dusk.sunSky = SunSky(placement: .angles(elevation: -10, azimuth: 270))
        XCTAssertEqual(dusk.forRendering.preset, .imperialTwilight)
        XCTAssertEqual(NightStars.visible(true, dusk.forRendering, images: [:]), 1)
        XCTAssertEqual(NightStars.visible(false, sky(.auroraNight).environment, images: [:]), 0)
        XCTAssertEqual(NightStars.visible(true, sky(.daylight).environment, images: [:]), 1)
        XCTAssertEqual(NightStars.visible(true, sky(.auroraNight).environment, images: [:]), 2)
    }
}
