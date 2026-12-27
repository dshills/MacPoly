import Metal
import PolyCore
import PolyEvaluation
import XCTest
@testable import PolyMetal

/// How strongly a visible sky lights matte ground, in the live view and in final pictures.
final class SkyStrengthTests: XCTestCase {
    private func ground(_ preset: EnvironmentPreset, strength: Double, realistic: Bool,
                        metallic: Double = 0, roughness: Double = 1, light: BakedLight? = nil,
                        change: (inout DocumentSnapshot) -> Void = { _ in }) -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty(name: "Ground")
        scene.realisticSurfaces = realistic
        scene.environment.preset = preset
        scene.environment.hdriVisibleInBackground = true
        scene.environment.ambientIntensity = strength
        var paint = MaterialResource(name: "Matte", baseColorFactor: SIMD4(0.5, 0.5, 0.5, 1), metallicFactor: metallic, roughnessFactor: roughness)
        paint.bakedLight = light
        scene.materials[paint.id] = paint
        let mesh = MeshHandle.plane(id: MeshID(), width: 40, depth: 40)
        scene.meshes[mesh.meshID] = mesh
        let camera = SceneObject(name: "Camera", collectionID: scene.rootCollectionID,
                                 transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 4, 0.5), target: .zero), kind: .camera(CameraData()))
        for object in [camera, SceneObject(name: "Ground", collectionID: scene.rootCollectionID,
                                           kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [paint.id])))] {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        scene.renderSettings.activeCameraID = camera.id
        change(&scene)
        return SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
    }

    /// Mean linear light of the picture.
    private func traced(_ packet: RenderPacket, _ device: any MTLDevice) throws -> Double {
        var beauty: [SIMD4<Float>] = []
        _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 256, enableDenoiser: false),
                                                            plan: PathTraceTilePlan(width: 48, height: 48)) { beauty += $0.beauty }
        return beauty.reduce(0) { $0 + Double($1.x + $1.y + $1.z) / 3 } / Double(beauty.count)
    }

    func testMatteGroundFollowsTheStrengthOfTheSky() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        for preset in [EnvironmentPreset.auroraNight, .sunset] {
            let full = try traced(ground(preset, strength: 1, realistic: true), device)
            let faint = try traced(ground(preset, strength: 0.12, realistic: true), device)
            XCTAssertGreaterThan(full, 0.005)
            XCTAssertEqual(faint / full, 0.12, accuracy: 0.01, "\(preset)")
            // Projects from before keep their brightness.
            let before = try traced(ground(preset, strength: 0.12, realistic: false), device)
            let beforeFull = try traced(ground(preset, strength: 1, realistic: false), device)
            XCTAssertEqual(before / beforeFull, 1, accuracy: 0.1, "\(preset)")
        }
    }

    func testRoughMetalFollowsTheSkyAndMirrorsShowIt() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        for (roughness, share) in [(1.0, 0.12), (0.1, 1.0)] {
            let full = try traced(ground(.sunset, strength: 1, realistic: true, metallic: 1, roughness: roughness), device)
            let faint = try traced(ground(.sunset, strength: 0.12, realistic: true, metallic: 1, roughness: roughness), device)
            XCTAssertGreaterThan(full, 0.005)
            XCTAssertEqual(faint / full, share, accuracy: 0.01, "roughness \(roughness)")
        }
    }

    func testTheLiveViewAgreesWithFinalPictures() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        for preset in [EnvironmentPreset.auroraNight, .sunset] {
            let packet = ground(preset, strength: 0.35, realistic: true)
            let live = try OffscreenRenderer(device: device).renderDiagnosticLinear(packet: packet, width: 48, height: 48, mode: .none)
            let quick = live.reduce(0) { $0 + Double($1.x + $1.y + $1.z) / 3 } / Double(live.count)
            let final = try traced(packet, device)
            print(String(format: "SKYSTRENGTH \(preset): live %.4f, final %.4f", quick, final))
            XCTAssertEqual(quick / final, 1, accuracy: 0.35, "\(preset)")
        }
    }

    // MARK: - Reflections under faint ambient light

    /// What is left of a reflection at an ambient light of 0.27: all of it on polished metal, half of the difference in between, and
    /// 0.27 on rough metal.
    private static let reflections = [(roughness: 0.29, share: 1.0), (0.5, 0.635), (0.71, 0.27)]

    private static func evenSky() throws -> PolyCore.ImageResource {
        let data = try HDRILoader.encodeRadianceHDR(width: 16, height: 8, float32RGBA: [Float](repeating: 0.5, count: 16 * 8 * 4))
        return PolyCore.ImageResource(name: "Even.hdr", format: .hdr, width: 16, height: 8, encodedBytes: data)
    }

    private static func use(_ sky: PolyCore.ImageResource) -> (inout DocumentSnapshot) -> Void {
        { $0.images[sky.id] = sky; $0.environment.hdriImageID = sky.id }
    }

    private struct Case {
        var name: String, shows: Bool, preset = EnvironmentPreset.sunset, realistic = true, shading = ShadingMode.sceneLit
        var change: (inout DocumentSnapshot) -> Void = { _ in }
    }

    private static func cases() throws -> [Case] {
        let picture = use(try evenSky())
        return EnvironmentPreset.allCases.map { Case(name: "\($0) in sight", shows: true, preset: $0) } + [
            Case(name: "calculated sky", shows: true) { $0.environment.sunSky = SunSky(placement: .angles(elevation: 35, azimuth: 135)) },
            Case(name: "gentle aurora", shows: true, preset: .auroraNight) { $0.environment.softAurora = true },
            Case(name: "sky picture", shows: true, change: picture),
            Case(name: "hidden sky picture", shows: true) { picture(&$0); $0.environment.hdriVisibleInBackground = false },
            Case(name: "hidden sunset", shows: false) { $0.environment.hdriVisibleInBackground = false },
            Case(name: "hidden studio", shows: false, preset: .studio) { $0.environment.hdriVisibleInBackground = false },
            Case(name: "hidden calculated sky", shows: false) {
                $0.environment.sunSky = SunSky(placement: .angles(elevation: 35, azimuth: 135))
                $0.environment.hdriVisibleInBackground = false
            },
            Case(name: "studio light", shows: false) { $0.environment.studioPreviewOverride = true },
            Case(name: "studio light with a sky picture", shows: false) { picture(&$0); $0.environment.studioPreviewOverride = true },
            Case(name: "Material Preview", shows: false, shading: .materialPreview),
            Case(name: "calibrated", shows: false) { $0.calibratedLighting = true },
            Case(name: "calibrated sky picture", shows: false) { picture(&$0); $0.calibratedLighting = true },
            Case(name: "older project", shows: false, realistic: false),
            Case(name: "older project with a sky picture", shows: false, realistic: false, change: picture)
        ]
    }

    /// Needs no graphics card.
    func testSkiesInSightAreReflectedInFull() throws {
        for one in try Self.cases() {
            let packet = ground(one.preset, strength: 0.27, realistic: one.realistic, change: one.change)
            let studio = one.shading == .materialPreview || packet.environment.studioPreviewOverride
            XCTAssertEqual(SceneRenderEncoder.showsFullSky(packet, studio: studio), one.shows, one.name)
        }
    }

    func testFramesCarryTheRuleForReflections() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let encoder = try OffscreenRenderer(device: device).sceneEncoder
        for one in try Self.cases() {
            let packet = ground(one.preset, strength: 0.27, realistic: one.realistic, change: one.change)
            for baked in [false, true] {
                let flags = encoder.buildLightingAndFrame(packet: packet, width: 48, height: 48, shadingMode: one.shading, bakedLight: baked).frame.flags
                XCTAssertEqual(flags & FrameUniforms.flagSurfaceSky != 0, one.shows, one.name)
                XCTAssertEqual(flags & FrameUniforms.flagBakedLight != 0, baked, one.name)
            }
        }
    }

    /// Mean linear light of the live view.
    private func live(_ packet: RenderPacket, _ renderer: OffscreenRenderer, baked: Bool = false) throws -> Double {
        let picture = try renderer.renderDiagnosticLinear(packet: packet, width: 48, height: 48, mode: .none, bakedLight: baked)
        return picture.reduce(0) { $0 + Double($1.x + $1.y + $1.z) / 3 } / Double(picture.count)
    }

    func testFaintAmbientLightLeavesTheSameReflectionsInBothViews() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        let renderer = try OffscreenRenderer(device: device), picture = Self.use(try Self.evenSky())
        // Calibrated light and hidden built-in skies follow the ambient light whatever the roughness.
        let skies: [(name: String, preset: EnvironmentPreset, follows: Bool, change: (inout DocumentSnapshot) -> Void)] = [
            ("sunset", .sunset, false, { _ in }), ("aurora", .auroraNight, false, { _ in }), ("sky picture", .sunset, false, picture),
            ("studio in sight", .studio, false, { _ in }),
            ("hidden studio", .studio, true, { $0.environment.hdriVisibleInBackground = false }),
            ("hidden sunset", .sunset, true, { $0.environment.hdriVisibleInBackground = false }),
            ("calibrated sunset", .sunset, true, { $0.calibratedLighting = true })
        ]
        for sky in skies {
            for (roughness, share) in Self.reflections {
                let expected = sky.follows ? 0.27 : share
                let full = ground(sky.preset, strength: 1, realistic: true, metallic: 1, roughness: roughness, change: sky.change)
                let faint = ground(sky.preset, strength: 0.27, realistic: true, metallic: 1, roughness: roughness, change: sky.change)
                let quick = try live(full, renderer), final = try traced(full, device)
                XCTAssertGreaterThan(min(quick, final), 0.001, "\(sky.name), roughness \(roughness)")
                let shares = (live: try live(faint, renderer) / quick, final: try traced(faint, device) / final)
                print(String(format: "SKYREFLECTION \(sky.name) roughness %.2f: live %.4f, final %.4f", roughness, shares.live, shares.final))
                XCTAssertEqual(shares.live, expected, accuracy: 0.01, "live, \(sky.name), roughness \(roughness)")
                XCTAssertEqual(shares.final, expected, accuracy: 0.01, "final, \(sky.name), roughness \(roughness)")
            }
        }
    }

    /// The random numbers are fixed, so every final picture of one scene is the same to the last bit. A batch of samples that misses the
    /// ground shows up here, even when it moves the mean by less than the other tests allow. With two batches in flight about one small
    /// picture in fifty had one, so this many leave little to luck.
    func testRepeatedFinalPicturesAreIdentical() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing") }
        let packet = ground(.sunset, strength: 0.27, realistic: true, metallic: 1, roughness: 0.71) { $0.environment.hdriVisibleInBackground = false }
        let tracer = try MetalPathTracer(device: device), settings = PathTracerSettings(samplesPerPixel: 256, enableDenoiser: false)
        let cleaning = PathTracerSettings(samplesPerPixel: 256, enableDenoiser: true)
        func tile() throws -> Data {
            var bytes = Data()
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: 48, height: 48)) { tile in
                tile.beauty.withUnsafeBytes { bytes.append(contentsOf: $0) }
                tile.depth.withUnsafeBytes { bytes.append(contentsOf: $0) }
            }
            return bytes
        }
        func frame() throws -> Data {
            Data(try tracer.renderFrame(packet: packet, width: 48, height: 48, settings: settings).rgba8SRGBBytes)
        }
        // The filter compares two halves of the samples, which are traced in a loop of their own.
        func cleaned() throws -> Data {
            Data(try tracer.renderFrame(packet: packet, width: 48, height: 48, settings: cleaning).rgba8SRGBBytes)
        }
        for (name, count, picture) in [("tile", 300, tile), ("whole picture", 150, frame), ("cleaned picture", 400, cleaned)] {
            var kinds: [Data: Int] = [:]
            for _ in 0..<count { try autoreleasepool { kinds[try picture(), default: 0] += 1 } }
            XCTAssertEqual(kinds.count, 1, "\(name): \(count - (kinds.values.max() ?? 0)) of \(count) pictures differ")
        }
    }

    /// Baked light takes the place of the sky, so a sky in sight must not shine on top of it. Other things in the same view still reflect it.
    func testBakedLightLeavesTheSkyOut() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let white = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(repeating: 255, count: 4 * 4 * 4), width: 4, height: 4).get()
        let map = PolyCore.ImageResource(name: "Light", format: .png, width: 4, height: 4, encodedBytes: white)
        let light = BakedLight(texture: TextureBinding(imageID: map.id), strength: 0.8)
        for preset in [EnvironmentPreset.auroraNight, .sunset] {
            for (roughness, share) in Self.reflections {
                func picture(_ strength: Double, _ light: BakedLight?) throws -> Double {
                    try live(ground(preset, strength: strength, realistic: true, metallic: 1, roughness: roughness, light: light) { $0.images[map.id] = map },
                             renderer, baked: true)
                }
                for strength in [0.27, 1] {
                    XCTAssertEqual(try picture(strength, light), 0.4, accuracy: 0.005, "\(preset), roughness \(roughness), ambient \(strength)")
                }
                XCTAssertEqual(try picture(0.27, nil) / picture(1, nil), share, accuracy: 0.01, "\(preset), roughness \(roughness), not baked")
            }
        }
    }
}
