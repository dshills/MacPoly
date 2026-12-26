import Metal
import PolyCore
import PolyEvaluation
import XCTest
import simd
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

    private func night(_ elevation: Double, starry: Bool = true, moonInView: Bool = false) -> DocumentSnapshot {
        sky(.studio) { scene in
            // The camera looks 36 degrees up and 17 degrees east of north. A full moon stands across from the sun.
            scene.environment.sunSky = SunSky(placement: .angles(elevation: elevation, azimuth: moonInView ? 197 : 17), starryNight: starry)
        }
    }

    func testACalculatedNightHasStarsThatComeOutThroughDusk() throws {
        let numbers = [30.0, -3, -4, -6, -8, -10, -12, -40].map { NightStars.number(of: SunSky(placement: .angles(elevation: $0, azimuth: 40))) }
        XCTAssertEqual(Array(numbers.prefix(3)), [0, 0, 0])
        let strength = numbers.dropFirst(3).map { ($0 >> 17) & 31 }
        XCTAssertEqual(strength, strength.sorted())
        XCTAssertLessThan(strength[0], 10)
        XCTAssertEqual(strength.last, 31)
        for number in numbers.dropFirst(3) {
            // The shaders read it back from a Float with one half taken off.
            XCTAssertEqual(UInt32(1 + Float(number) - 0.5), number)
        }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device), width = 640, height = 400
        func draw(_ scene: DocumentSnapshot) throws -> [Int] {
            brightness(try renderer.renderRGBA8SRGB(packet: packet(scene, width, height), width: width, height: height, samplesPerPixel: 1, shadingMode: .sceneLit))
        }
        let old = try draw(night(-32, starry: false)), new = try draw(night(-32))
        XCTAssertEqual(stars(old, width: width, height: height, over: 40).count, 0, "an older project got stars")
        XCTAssertGreaterThan(stars(new, width: width, height: height, over: 60).count, 20)
        XCTAssertGreaterThan(new.reduce(0, +), old.reduce(0, +) * 3 / 2, "the night is not brighter")
    }

    func testTheMoonStandsWhereItsLightComesFromInBothPictures() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let scene = night(-36, moonInView: true), width = 480, height = 300, packet = packet(scene, width, height)
        let way = try XCTUnwrap(scene.environment.sunSky).directionToMoon
        let projected = NightStarsTests.project(way, packet)
        let live = brightness(try OffscreenRenderer(device: device).renderRGBA8SRGB(packet: packet, width: width, height: height, samplesPerPixel: 1, shadingMode: .sceneLit))
        let final = brightness(try MetalPathTracer(device: device).renderFrame(packet: packet, width: width, height: height, settings: PathTracerSettings(samplesPerPixel: 16)).rgba8SRGBBytes)
        for (name, light) in [("live", live), ("final", final)] {
            let x = Int(projected.x * Double(width)), y = Int(projected.y * Double(height))
            XCTAssertGreaterThan(light[y * width + x], 450, name)
            XCTAssertLessThan(light[y * width + x + 40], 300, name)
        }
    }

    /// The place of a far direction in the picture, from the top left corner.
    private static func project(_ way: SIMD3<Double>, _ packet: RenderPacket) -> SIMD2<Double> {
        let eye = packet.activeCamera.viewMatrix.transformDirection(way), clip = packet.activeCamera.projMatrix.transformPoint(eye * 100)
        return SIMD2(clip.x * 0.5 + 0.5, 0.5 - clip.y * 0.5)
    }

    func testNightSkiesLightObjectsMoreStronglyAndOtherSkiesStayAsTheyWere() {
        func glow(_ ambient: Double, _ change: (inout EnvironmentSettings) -> Void) -> Double {
            var environment = EnvironmentSettings(ambientIntensity: ambient)
            change(&environment)
            return environment.forRendering.ambientIntensity
        }
        func angle(_ elevation: Double, starry: Bool = true) -> (inout EnvironmentSettings) -> Void {
            { $0.sunSky = SunSky(placement: .angles(elevation: elevation, azimuth: 40), starryNight: starry) }
        }
        let aurora: (inout EnvironmentSettings) -> Void = { $0.preset = .auroraNight; $0.softAurora = true }
        for deep in [angle(-40), aurora] {
            XCTAssertEqual(glow(0.35, deep), 0.875, accuracy: 1e-9)
            XCTAssertEqual(glow(0.6, deep), 1, accuracy: 1e-9)
            XCTAssertEqual(glow(1.7, deep), 1.7, accuracy: 1e-9)
            XCTAssertEqual(glow(0, deep), 0)
        }
        XCTAssertEqual(glow(0.35, angle(-8)), 0.6125, accuracy: 1e-9)
        XCTAssertEqual(glow(0.35, angle(-40, starry: false)), 0.35)
        XCTAssertEqual(glow(0.35, angle(20)), 0.35)
        XCTAssertEqual(glow(0.35) { $0.preset = .auroraNight }, 0.35, "Projects from before the gentle aurora keep their light.")
        XCTAssertEqual(glow(0.35) { $0.preset = .daylight }, 0.35)
        func lift(_ ambient: Double, _ change: (inout EnvironmentSettings) -> Void) -> Double {
            var environment = EnvironmentSettings(ambientIntensity: ambient)
            change(&environment)
            return environment.forRendering.nightLift
        }
        for deep in [angle(-40), aurora] {
            XCTAssertEqual(lift(0.35, deep), 4, accuracy: 1e-9)
            XCTAssertEqual(lift(14, deep), 1, accuracy: 1e-9)
            XCTAssertEqual(lift(0, deep), 1)
        }
        for other in [angle(20), angle(-40, starry: false), { $0.preset = .daylight }, { $0.preset = .auroraNight }] { XCTAssertEqual(lift(0.35, other), 1) }
    }

    /// White, gray and orange balls whose dark sides face the camera. Set MACPOLY_NIGHT_PICTURES to a folder to keep the pictures.
    func testTheDarkSidesOfObjectsShowTheGlowOfTheNightSky() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let folder = ProcessInfo.processInfo.environment["MACPOLY_NIGHT_PICTURES"].map { URL(fileURLWithPath: $0) }
        let width = folder == nil ? 192 : 480, height = width * 9 / 16
        let raster = try OffscreenRenderer(device: device), tracer = device.supportsRaytracing ? try MetalPathTracer(device: device) : nil
        // A new project has calibrated light, an older one may not have it.
        let colors: [SIMD4<Double>] = [[0.8, 0.8, 0.8, 1], [0.2, 0.2, 0.2, 1], [0.8, 0.28, 0.06, 1]]
        for name in ["moon", "aurora"] {
            let scene = sky(.auroraNight) { scene in
                if name == "moon" {
                    scene.environment.sunSky = SunSky(placement: .angles(elevation: -40, azimuth: 197), starryNight: true)
                } else {
                    scene.environment.softAurora = true
                }
                let ball = MeshHandle.uvSphere(radius: 0.55, segments: 64, rings: 32)
                scene.meshes[ball.meshID] = ball
                for (n, color) in colors.enumerated() {
                    let material = MaterialResource(name: "Ball \(n)", baseColorFactor: color, roughnessFactor: 0.6)
                    scene.materials[material.id] = material
                    let object = SceneObject(name: "Ball \(n)", collectionID: scene.rootCollectionID,
                                             transform: Transform(translation: [Double(n) * 1.35 - 1.35 + 0.3 * 4, 0.75 * 4, -4]),
                                             kind: .mesh(.init(meshID: ball.meshID, materialSlots: [material.id])))
                    scene.objects[object.id] = object
                    scene.objectOrder.append(object.id)
                    scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
                }
            }
            let shot = packet(scene, width, height)
            let live = try raster.renderFrame(packet: shot, settings: RenderSettings(width: width, height: height))
            var frames = [(kind: "live", png: live.pngData, bytes: live.rgba8SRGBBytes)]
            if let tracer {
                let final = try tracer.renderFrame(packet: shot, width: width, height: height,
                                                   settings: PathTracerSettings(samplesPerPixel: 64, maxBounces: 3, enableDenoiser: false))
                frames.append((kind: "final", png: final.pngData, bytes: final.rgba8SRGBBytes))
            }
            for (kind, png, bytes) in frames {
                if let folder { try png.write(to: folder.appendingPathComponent("\(name)-\(kind).png")) }
                let light = brightness(bytes)
                let balls = shot.instances.map { instance -> Int in
                    let p = Self.project(simd_normalize(SIMD3<Double>(instance.worldMatrix.columns.3.x, instance.worldMatrix.columns.3.y, instance.worldMatrix.columns.3.z)), shot)
                    return light[Int(p.y * Double(height)) * width + Int(p.x * Double(width))]
                }
                print("NIGHT \(name) \(kind): balls \(balls)")
                XCTAssertEqual(balls.count, 3)
                // Red, green and blue together.
                // Before the night light the gray ball measured 8 to 14 and could not be seen. It is about 57 to 60 now.
                XCTAssertGreaterThan(balls.min() ?? 0, 45, "\(name) \(kind) has a black object: \(balls)")
                XCTAssertLessThan(balls.max() ?? 0, 420, "\(name) \(kind) looks like day: \(balls)")
            }
        }
    }

    func testOnlyNightSkiesHaveStars() {
        XCTAssertEqual(EnvironmentPreset.allCases.filter { NightStars.number(of: $0) > 0 }.count, 5)
        var dusk = sky(.studio).environment
        dusk.sunSky = SunSky(placement: .angles(elevation: -10, azimuth: 270), starryNight: false)
        XCTAssertEqual(dusk.forRendering.preset, .imperialTwilight)
        XCTAssertEqual(NightStars.visible(true, dusk.forRendering, images: [:]), 1)
        XCTAssertEqual(NightStars.visible(false, sky(.auroraNight).environment, images: [:]), 0)
        XCTAssertEqual(NightStars.visible(true, sky(.daylight).environment, images: [:]), 1)
        XCTAssertEqual(NightStars.visible(true, sky(.auroraNight).environment, images: [:]), 2)
    }
}
