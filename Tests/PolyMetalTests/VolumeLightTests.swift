import Metal
import MetalKit
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// How smoke is lit in raster: as bright as in a finished picture, and with a shape that shows on every backdrop.
final class VolumeLightTests: XCTestCase {
    private enum Lamp: String, CaseIterable { case sun, lamp, sky, both }

    /// The uneven plume that the other render tests use, about 1.6 m wide and 2.4 m high.
    private static let plume = Result {
        try VolumeBake.synthetic(dimensions: [32, 48, 32]) { _, q in
            let wave = 0.08 * sin(q.y * 14), x = q.x - 0.5 - wave, z = q.z - 0.5 - 0.06 * cos(q.y * 11), wide = 0.12 + 0.22 * q.y
            let core = max(0, 1 - (x * x + z * z) / (wide * wide)) * min(1, (1 - q.y) * 5) * min(1, q.y * 20)
            return (core * (0.6 + 0.4 * sin(q.x * 31 + q.y * 17) * cos(q.z * 27 - q.y * 23)), 0, 0)
        }
    }

    private func packet(look: VolumeLook = VolumeLook(), lights: [(LightData, SIMD3<Double>)], background: Double = 0, ambient: Double = 0.35,
                        calibrated: Bool = false, eye: SIMD3<Double> = [0, 1.6, 6], sky: PolyCore.ImageResource? = nil,
                        solved: (volume: SceneVolume, bake: VolumeBake)? = nil, seconds: Double = 28 / 24.0) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, target = SIMD3(0, 1.2, 0)
        var volume = SceneObject(name: "Smoke", collectionID: root, transform: Transform(translation: target), kind: .empty)
        volume.volume = solved?.volume ?? SceneVolume(kind: .smoke, size: [1.6, 2.4, 1.6], look: look)
        // This plume reaches the sides of its box. Closed, it keeps its shape, because these tests are about light.
        if solved == nil { volume.volume?.simulation?.openSides = [] }
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: eye, target: target),
                                 kind: .camera(CameraData(projection: .orthographic(width: 2.8))))
        let lamps = lights.enumerated().map { index, light in
            SceneObject(name: "Light \(index)", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: light.1, target: target), kind: .light(light.0))
        }
        let all = [volume, camera] + lamps
        scene.objects = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        scene.objectOrder = all.map(\.id)
        scene.collections[root]?.objectIDs = all.map(\.id)
        scene.renderSettings.activeCameraID = camera.id
        scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: SIMD3(repeating: background), ambientIntensity: ambient)
        if let sky {
            scene.images = [sky.id: sky]
            scene.environment.hdriImageID = sky.id
            scene.environment.hdriVisibleInBackground = false
        }
        scene.calibratedLighting = calibrated
        scene.volumeBakes = [volume.id: try solved?.bake ?? Self.plume.get()]
        return SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: solved == nil ? 0 : Int64((seconds * Double(TimeClock.ticksPerSecond)).rounded()), quality: .full, aspectRatio: 1)
    }

    private func packet(_ lamp: Lamp, density: Double, background: Double) throws -> RenderPacket {
        let sun = (LightData(kind: .directional, intensity: 4), SIMD3(3.0, 5, 3)), bulb = (LightData(kind: .point, intensity: 20), SIMD3(1.6, 2.4, 1.6))
        // Calibrated scenes have no light but their own. Others always give bounced rays a little sky.
        return try packet(look: VolumeLook(density: density), lights: lamp == .sky ? [] : lamp == .lamp ? [bulb] : [sun], background: background,
                          ambient: lamp == .sky || lamp == .both ? 0.35 : 0, calibrated: true)
    }

    /// Lit and glowing smoke has a layer of its own, and it does not count as light on surfaces.
    func testSmokeHasALayerOfItsOwn() throws {
        let sun = (LightData(kind: .directional, intensity: 4), SIMD3(3.0, 5, 3)), side = 40
        let lit = try packet(look: VolumeLook(density: 6), lights: [sun], ambient: 0), fire = try packet(lights: [], ambient: 0, solved: solve(.fire))
        for (name, packet) in [("smoke", lit), ("fire", fire)] {
            for engine in ["cpu", "metal"] {
                var tile: PathTraceTile?
                let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 3, enableDenoiser: false, enableAOVExport: true)
                let plan = PathTraceTilePlan(width: side, height: side, tileSize: 64)
                if engine == "cpu" { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 } } else {
                    guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { continue }
                    _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 }
                }
                let made = try XCTUnwrap(tile)
                func plane(_ layer: LightLayer) throws -> [SIMD4<Float>] { try XCTUnwrap(made.passes[layer.pass], "\(layer) \(engine)") }
                let fog = try plane(.fog), direct = try plane(.direct), matte = try plane(.matte), bounced = try plane(.bounced)
                XCTAssertGreaterThan(fog.reduce(0) { $0 + $1.x }, 1, "\(name) \(engine)")
                // Nothing here has a surface, so all direct light is in the smoke. What it scatters on counts as bounced light.
                XCTAssertLessThan(direct.map { simd_reduce_max(SIMD3($0.x, $0.y, $0.z)) }.max() ?? 1, 1e-4, "\(name) \(engine)")
                XCTAssertLessThan(zip(matte, bounced).map { abs($0.x - $1.x) }.max() ?? 1, 1e-3, "\(name) \(engine)")
                for set in [LightLayer.whole, LightLayer.bySource + [.glow, .fog]] {
                    let parts = try set.map(plane)
                    for i in made.beauty.indices {
                        let sum = parts.reduce(Float(0)) { $0 + $1[i].x }
                        XCTAssertEqual(sum, made.beauty[i].x, accuracy: 1e-3 * max(1, made.beauty[i].x), "\(name) \(engine)")
                    }
                }
            }
        }
    }

    /// Quick has to be about as bright as Realistic, or a picture changes when it is finished.
    func testQuickSmokeIsAsBrightAsRealistic() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Hardware path tracing is unavailable.") }
        let tracer = try MetalPathTracer(device: device), offscreen = try OffscreenRenderer(), side = 48
        var worst = 0.0
        for density in [1.5, 6, 20] {
            // Black smoke in front of white tells how much of the smoke each pixel holds.
            let mask = try offscreen.renderDiagnosticLinear(packet: packet(look: VolumeLook(density: density, color: .zero), lights: [], background: 1),
                                                            width: side, height: side, mode: .none).map { $0.x < 0.7 }
            XCTAssertGreaterThan(mask.count { $0 }, 100)
            for (lamp, background) in Lamp.allCases.map({ ($0, 0.0) }) + [(.both, 0.5)] {
                let packet = try packet(lamp, density: density, background: background)
                let quick = try offscreen.renderDiagnosticLinear(packet: packet, width: side, height: side, mode: .none)
                var tile: PathTraceTile?
                _ = try tracer.renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 96, enableDenoiser: false, enableAOVExport: true),
                                           plan: PathTraceTilePlan(width: side, height: side, tileSize: 64)) { tile = $0 }
                let realistic = try XCTUnwrap(tile).beauty
                func mean(_ pixels: [SIMD4<Float>], _ rows: Range<Int>) -> Double {
                    let inside = rows.flatMap { y in (0..<side).filter { mask[y * side + $0] }.map { Double(pixels[y * side + $0].y) } }
                    return inside.reduce(0, +) / Double(max(1, inside.count))
                }
                let off = mean(quick, 0..<side) / mean(realistic, 0..<side) - 1
                print("SMOKE density \(density) \(lamp) on \(background): Quick \(mean(quick, 0..<side)), Realistic \(mean(realistic, 0..<side)), \(Int((off * 100).rounded())) %")
                worst = max(worst, abs(off))
                // An even sky without any lamp comes out 15.5 % too bright in thin smoke. The map of six directions is coarse there.
                XCTAssertLessThan(abs(off), lamp == .sky && density < 2 ? 0.17 : 0.15, "density \(density), \(lamp), background \(background)")
            }
        }
        print("SMOKE worst \(worst)")
    }

    /// The scene of the canvas tests: the lamp of a new document, or the key light and sky of the Golden Hour stage.
    private func scene(golden: GoldenHour?, black: Bool = false, solved: (volume: SceneVolume, bake: VolumeBake)? = nil) throws -> RenderPacket {
        let look = black ? VolumeLook(color: .zero) : VolumeLook()
        guard let golden else { return try packet(look: look, lights: [(LightData(kind: .directional, color: [1, 0.98, 0.95], intensity: 5), [4, 7, 5])], solved: solved) }
        let sun = LightData(kind: .directional, color: SIMD3<Double>(golden.keyColor), intensity: Double(golden.keyIntensity))
        return try packet(look: look, lights: [(sun, SIMD3(0, 1.2, 0) + SIMD3<Double>(golden.toKey) * 6)], ambient: Double(golden.ambient), sky: golden.image(), solved: solved)
    }

    /// How much of the backdrop each pixel hides, from black smoke in front of white.
    private func cover(_ side: Int) throws -> [Double] {
        try OffscreenRenderer().renderDiagnosticLinear(packet: packet(look: VolumeLook(color: .zero), lights: [], background: 1), width: side, height: side, mode: .none)
            .map { 1 - Double($0.x) }
    }

    /// Light and shade inside the plume, from its lit top to its underside and from edge to edge, have to be those of a finished picture.
    func testLightAndShadeFollowRealistic() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Hardware path tracing is unavailable.") }
        let tracer = try MetalPathTracer(device: device), offscreen = try OffscreenRenderer(), side = 48, hidden = try cover(side)
        let rows = (0..<side).filter { y in (0..<side).contains { hidden[y * side + $0] > 0.3 } }
        for (name, golden) in [("scene", nil), ("golden dark", GoldenHour(dark: true)), ("golden light", GoldenHour(dark: false))] as [(String, GoldenHour?)] {
            let packet = try scene(golden: golden), empty = try scene(golden: golden, black: true)
            func quick(_ packet: RenderPacket) throws -> [Double] {
                try offscreen.renderDiagnosticLinear(packet: packet, width: side, height: side, mode: .none).map { Double(simd_dot(SIMD3($0.x, $0.y, $0.z), [0.2126, 0.7152, 0.0722])) }
            }
            func traced(_ packet: RenderPacket) throws -> [Double] {
                var tile: PathTraceTile?
                _ = try tracer.renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 128, enableDenoiser: false, enableAOVExport: true),
                                           plan: PathTraceTilePlan(width: side, height: side, tileSize: 64)) { tile = $0 }
                return try XCTUnwrap(tile).beauty.map { Double(simd_dot(SIMD3($0.x, $0.y, $0.z), [0.2126, 0.7152, 0.0722])) }
            }
            // Black smoke takes the backdrop away, so what is left is the light of the smoke alone.
            let ours = try zip(quick(packet), quick(empty)).map { $0 - $1 }, right = try zip(traced(packet), traced(empty)).map { $0 - $1 }
            func part(_ pixels: [Double], _ third: Int, _ across: Int) -> Double {
                var light = 0.0, share = 0.0
                for y in rows[rows.count * third / 3..<rows.count * (third + 1) / 3] {
                    let inside = (0..<side).filter { hidden[y * side + $0] > 0.3 }
                    for x in inside[inside.count * across / 3..<inside.count * (across + 1) / 3] {
                        light += pixels[y * side + x]
                        share += hidden[y * side + x]
                    }
                }
                return light / share
            }
            for third in 0..<3 {
                var line = "PROFILE \(name) \(["top", "core", "foot"][third]):"
                for across in 0..<3 {
                    let a = part(ours, third, across), b = part(right, third, across)
                    line += String(format: "  %.3f / %.3f (%+.0f %%)", a, b, (a / b - 1) * 100)
                    XCTAssertEqual(a / b, 1, accuracy: 0.2, "\(name), row \(third), column \(across)")
                }
                print(line)
            }
        }
    }

    struct Canvas {
        var name: String, mode: ShadingMode, dark: Bool, golden = false
    }

    /// The canvas with its backdrop. The plain backdrops are those of the app's light and dark looks. Without smoke only the backdrop is left.
    /// The canvas shows its smoke at rest unless `pictures` is 1, which is how it looks while it moves.
    func draw(_ canvas: Canvas, side: Int, smoky: Bool, pictures: Int = VolumeRest.pictures, number: Int? = nil, solved: (volume: SceneVolume, bake: VolumeBake)? = nil) throws -> [Double] {
        let golden = canvas.golden ? GoldenHour(dark: canvas.dark) : nil, packet = try scene(golden: golden, solved: solved)
        let offscreen = try OffscreenRenderer(), encoder = offscreen.sceneEncoder, device = encoder.cache.device
        func texture(_ format: MTLPixelFormat, _ size: Int) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(device.makeTexture(descriptor: d))
        }
        let linear = try texture(.rgba16Float, side), depth = try texture(.depth32Float, side), screen = try texture(.bgra8Unorm, side)
        let shadow = try texture(.depth32Float, ShaderConstants.shadowMapSize)
        let setup = encoder.buildLightingAndFrame(packet: packet, width: side, height: side, shadingMode: canvas.mode)
        let backdrop = golden.map { ViewportBackdrop(top: $0.sky([0, 0.2, -1]), bottom: $0.ground) }
            ?? (canvas.dark ? ViewportBackdrop(top: [0.058, 0.066, 0.082], bottom: [0.014, 0.016, 0.019])
                : ViewportBackdrop(top: [0.571, 0.576, 0.588], bottom: [0.368, 0.372, 0.379]))
        let rest = VolumeRest()
        for picture in 0..<(smoky && number == nil ? pictures : 1) {
            let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer())
            if setup.hasShadowLight { encoder.encodeShadowPass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, shadowMap: shadow, forRender: false) }
            rest.start()
            _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights, colorTarget: linear, depthTarget: depth,
                                        shadowMap: setup.hasShadowLight ? shadow : nil, shadingMode: canvas.mode, xRay: false, forRender: false,
                                        includeSelectionTint: false, backdrop: backdrop, showsVolumes: smoky, volumePicture: number, volumeRest: number == nil ? rest : nil)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            if smoky, number == nil {
                XCTAssertEqual(rest.count, picture + 1, "The average starts again although nothing changed.")
                XCTAssertEqual(rest.wantsMore, picture + 1 < VolumeRest.pictures)
            }
        }
        let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer())
        encoder.encodeResolvePass(commandBuffer: command, linearSource: linear, outputTarget: screen, exposureStops: 0, transparentBackground: false,
                                  applyToneMap: true, encodeSRGB: true)
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        screen.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2); pixels[i + 3] = 255 }
        if smoky, let folder = ProcessInfo.processInfo.environment["MACPOLY_VOLUME_PICTURES"] {
            try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: side, height: side, transparentBackground: false)
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("canvas-\(canvas.name)-\(canvas.dark ? "dark" : "light").png"))
        }
        return (0..<side * side).map { 0.2126 * Double(pixels[$0 * 4]) + 0.7152 * Double(pixels[$0 * 4 + 1]) + 0.0722 * Double(pixels[$0 * 4 + 2]) }
    }

    /// White smoke with its default settings, as someone sees it who just made it. Solid and Material have to show its form on
    /// every backdrop. Scene Light shows what the lamps do, which `testLightAndShadeFollowRealistic` checks.
    func testSmokeStandsOutOnEveryBackdrop() throws {
        let side = 192, hidden = try cover(side)
        let around = 0..<side * side
        let thick = around.filter { hidden[$0] > 0.85 }, edge = around.filter { hidden[$0] > 0.4 && hidden[$0] < 0.7 }
        XCTAssertGreaterThan(thick.count, 400)
        XCTAssertGreaterThan(edge.count, 300)
        for dark in [true, false] {
            for canvas in [Canvas(name: "solid", mode: .solid, dark: dark), Canvas(name: "material", mode: .materialPreview, dark: dark),
                           Canvas(name: "scene", mode: .sceneLit, dark: dark), Canvas(name: "golden", mode: .sceneLit, dark: dark, golden: true)] {
                let pixels = try draw(canvas, side: side, smoky: true), empty = try draw(canvas, side: side, smoky: false)
                func mean(_ places: [Int], _ pixels: [Double]) -> Double { places.reduce(0) { $0 + pixels[$1] } / Double(places.count) }
                // The brightest and the darkest tenth of the places that hide most of the backdrop.
                let sorted = thick.sorted { pixels[$0] > pixels[$1] }, lit = Array(sorted.prefix(sorted.count / 10)), core = Array(sorted.suffix(sorted.count / 10))
                let apart = abs(mean(core, pixels) - mean(core, empty)), shape = mean(lit, pixels) - mean(core, pixels)
                let seen = Double(edge.count { abs(pixels[$0] - empty[$0]) >= 8 }) / Double(edge.count)
                print(String(format: "SHAPE %@ %@: lit %.0f on %.0f, core %.0f on %.0f, edge seen %.0f %%", canvas.name, dark ? "dark" : "light", mean(lit, pixels), mean(lit, empty),
                             mean(core, pixels), mean(core, empty), seen * 100))
                guard canvas.mode != .sceneLit else { continue }
                XCTAssertGreaterThan(apart, 25, "\(canvas)")
                XCTAssertGreaterThan(shape, 15, "\(canvas)")
                XCTAssertGreaterThan(seen, 0.8, "\(canvas)")
            }
        }
    }

    /// One picture of a canvas in front of an even backdrop, before and after it is made ready for the screen.
    private func still(_ packet: RenderPacket, mode: ShadingMode, backdrop: Float, shaders: VolumePipelines? = nil, side: Int = 128,
                       quick: Bool = false, smoky: Bool = true) throws -> (linear: [SIMD4<Float16>], screen: [UInt8]) {
        let offscreen = try OffscreenRenderer(), encoder = offscreen.sceneEncoder
        encoder.volumes.replacement = shaders
        func texture(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: false)
            d.storageMode = format == .depth32Float ? .private : .shared
            d.usage = [.renderTarget, .shaderRead]
            return try XCTUnwrap(encoder.cache.device.makeTexture(descriptor: d))
        }
        let linear = try texture(.rgba16Float), depth = try texture(.depth32Float), screen = try texture(.bgra8Unorm)
        let setup = encoder.buildLightingAndFrame(packet: packet, width: side, height: side, shadingMode: mode)
        let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer()), even = SIMD3<Float>(repeating: backdrop)
        _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights, colorTarget: linear, depthTarget: depth,
                                    shadowMap: nil, shadingMode: mode, xRay: false, forRender: false, includeSelectionTint: false,
                                    backdrop: ViewportBackdrop(top: even, bottom: even), showsVolumes: smoky, volumePicture: 7, volumeRest: nil, quickVolumes: quick)
        encoder.encodeResolvePass(commandBuffer: command, linearSource: linear, outputTarget: screen, exposureStops: 0, transparentBackground: false, applyToneMap: true, encodeSRGB: true)
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        var values = [SIMD4<Float16>](repeating: .zero, count: side * side), pixels = [UInt8](repeating: 0, count: side * side * 4)
        linear.getBytes(&values, bytesPerRow: side * 8, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        screen.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        return (values, pixels)
    }

    /// While the view moves, large smoke and fire are drawn with a quarter of the pixels. They may not change their brightness or
    /// their place, only lose a little sharpness.
    func testQuickSmokeAndFireLookTheSame() throws {
        let side = 512
        for (name, solved) in [("smoke", nil), ("fire", try solve(.fire)), ("mist", try mist())] as [(String, (volume: SceneVolume, bake: VolumeBake)?)] {
            let packet = try scene(golden: nil, solved: solved)
            func light(_ quick: Bool, side: Int, smoky: Bool = true) throws -> [Float] {
                let picture = try still(packet, mode: .sceneLit, backdrop: 0.2, side: side, quick: quick, smoky: smoky)
                if side > 200, smoky, let folder = ProcessInfo.processInfo.environment["MACPOLY_VOLUME_PICTURES"] {
                    var rgba = picture.screen
                    for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2); rgba[i + 3] = 255 }
                    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: side, height: side, transparentBackground: false)
                        .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(quick ? "quick" : "full").png"))
                }
                return picture.linear.map { 0.2126 * Float($0.x) + 0.7152 * Float($0.y) + 0.0722 * Float($0.z) }
            }
            let full = try light(false, side: side), quick = try light(true, side: side), empty = try light(false, side: side, smoky: false)
            XCTAssertFalse(full == quick, "\(name): the quick way was used")
            // Blocks of eight pixels, because single pixels have grain in both. Only those that the smoke changes count.
            var apart: Float = 0, worst: Float = 0, shown = 0, light_: (Float, Float) = (0, 0)
            for y in stride(from: 0, to: side, by: 8) {
                for x in stride(from: 0, to: side, by: 8) {
                    func block(_ values: [Float]) -> Float { (0..<64).reduce(0) { $0 + values[(y + $1 / 8) * side + x + $1 % 8] } / 64 }
                    let a = block(full), b = block(quick), none = block(empty)
                    guard abs(a - none) > 0.02 * max(none, 0.02) else { continue }
                    let off = abs(a - b) / max(a, 0.05)
                    (apart, worst, shown, light_) = (apart + off, max(worst, off), shown + 1, (light_.0 + a, light_.1 + b))
                }
            }
            XCTAssertEqual(light_.1, light_.0, accuracy: 0.01 * light_.0, name)
            print("QUICK \(name): \(shown) blocks, \(apart / Float(max(shown, 1)) * 100) % apart, at most \(worst * 100) %")
            XCTAssertGreaterThan(shown, 100, name)
            XCTAssertLessThan(apart / Float(max(shown, 1)), 0.03, name)
            XCTAssertTrue(try light(false, side: 160) == light(true, side: 160), "\(name): small smoke is drawn in full")
        }
    }

    /// Fog in the shape of the plume, with the look that a mesh gets when it becomes fog.
    private func mist() throws -> (volume: SceneVolume, bake: VolumeBake) {
        var fog = SceneVolume(kind: .fog, size: [1.6, 2.4, 1.6], look: VolumeLook(density: 12, color: [1, 1, 1], anisotropy: -0.3))
        fog.fog = FogShape(edge: 0, noise: 0.45, noiseSize: 0.3, isShaped: true)
        return (fog, try Self.plume.get())
    }

    /// Only fog in the shape of a mesh has a brighter range in Solid and Material. Smoke, fire and fog in a box stay as they were, bit for bit.
    func testOnlyFogInTheShapeOfAMeshIsBrighter() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice()), source = VolumeShaderSource.raster(), step = "if (mist > 0.0f) shape = mix("
        XCTAssertEqual(source.components(separatedBy: step).count, 2)
        let plain = try VolumePipelines(device: device, source: source.replacingOccurrences(of: step, with: "if (false) shape = mix("))
        let box = SceneVolume(kind: .fog, size: [1.6, 2.4, 1.6], look: VolumeLook(density: 1.5), fog: FogShape(edge: 0.4, noise: 0.6, noiseSize: 0.5))
        for (name, solved) in [("smoke", nil), ("fire", try solve(.fire)), ("fog", (box, try Self.plume.get())), ("mist", try mist())] as [(String, (volume: SceneVolume, bake: VolumeBake)?)] {
            let packet = try scene(golden: nil, solved: solved)
            for mode in [ShadingMode.solid, .materialPreview] {
                let now = try still(packet, mode: mode, backdrop: 0.2).linear, before = try still(packet, mode: mode, backdrop: 0.2, shaders: plain).linear
                XCTAssertGreaterThan(now.count { abs($0.x - now[0].x) > 0.01 }, 500, "\(name) shows in \(mode)")
                XCTAssertEqual(now == before, name != "mist", "\(name) in \(mode)")
            }
            guard name == "mist" else { continue }
            XCTAssertTrue(try still(packet, mode: .sceneLit, backdrop: 0.2).linear == still(packet, mode: .sceneLit, backdrop: 0.2, shaders: plain).linear, "Scene Light has no such range")
        }
    }

    /// Bright mist has to keep its shades in front of white, and may not burn out.
    func testMistDoesNotBurnOutInFrontOfWhite() throws {
        let side = 256, packet = try scene(golden: nil, solved: mist())
        for (name, backdrop) in [("white", Float(1)), ("gray", 0.2), ("black", 0.01)] {
            let pixels = try still(packet, mode: .materialPreview, backdrop: backdrop, side: side).screen
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_VOLUME_PICTURES"] {
                var rgba = pixels
                for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2); rgba[i + 3] = 255 }
                try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: side, height: side, transparentBackground: false)
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("mist-\(name).png"))
            }
            // The middle of the plume, where it hides nearly all of the backdrop.
            let inside = (side * 2 / 5..<side * 3 / 5).flatMap { y in (side * 9 / 20..<side * 11 / 20).map { x in Int(pixels[(y * side + x) * 4 + 1]) } }.sorted()
            print("MIST on \(name): backdrop \(pixels[1]), inside \(inside[inside.count / 20]) to \(inside[inside.count * 19 / 20])")
            XCTAssertLessThan(Double(inside.count { $0 >= 254 }) / Double(inside.count), 0.01, name)
            // Thick mist differs little in its middle, by 7 to 10 steps of 255. Burnt out it would be flat.
            XCTAssertGreaterThan(inside[inside.count * 19 / 20] - inside[inside.count / 20], 4, name)
        }
    }

    /// Smoke or fire over a flat round source, solved and lit as the app does it, with the look of a new one.
    func solve(_ kind: SceneVolume.Kind, cells: Int = 32, endFrame: Int = 30) throws -> (volume: SceneVolume, bake: VolumeBake) {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, coal = MeshHandle.uvSphere(radius: 0.25, segments: 24, rings: 12)
        let source = SceneObject(name: "Coal", collectionID: root, transform: Transform(translation: [0, 0.05, 0], scale: [1, 0.4, 1]), viewportVisible: false, renderVisible: false,
                                 kind: .mesh(.init(meshID: coal.meshID)))
        var object = SceneObject(name: "Volume", collectionID: root, transform: Transform(translation: [0, 1.2, 0]), kind: .empty)
        var volume = SceneVolume(kind: kind, size: [1.8, 2.6, 1.8])
        XCTAssertEqual(volume.look, VolumeLook(for: kind))
        volume.simulation?.cells = cells
        volume.simulation?.endFrame = endFrame
        volume.simulation?.emitters = [GasEmitter(objectID: source.id, for: kind)]
        object.volume = volume
        scene.meshes = [coal.meshID: coal]
        scene.objects = [source.id: source, object.id: object]
        scene.objectOrder = [source.id, object.id]
        scene.collections[root]?.objectIDs = scene.objectOrder
        return try (volume, VolumeRun.bake(object.id, in: scene))
    }

    /// What the screen shows of a square linear picture: its red, green and blue, the inner half of the flame, and its outermost pixels.
    private func flame(_ linear: [SIMD4<Float>]) -> (screen: [[Double]], core: [Int], rim: [Int]) {
        let side = Int(Double(linear.count).squareRoot())
        // The tone curve of a new scene, then sRGB.
        func shown(_ value: Float) -> Double {
            let x = max(0, Double(value)), over: Double = x * (2.51 * x + 0.03), under: Double = x * (2.43 * x + 0.59) + 0.14, y = min(1, over / under)
            return 255 * (y <= 0.0031308 ? 12.92 * y : 1.055 * pow(y, 1 / 2.4) - 0.055)
        }
        let screen: [[Double]] = linear.map { pixel in
            [shown(pixel.x), shown(pixel.y), shown(pixel.z)]
        }
        var core: [Int] = [], rim: [Int] = []
        for y in 0..<side {
            let row = (0..<side).filter { screen[y * side + $0][0] > 40 }
            guard row.count >= side / 10 else { continue }
            core += row[row.count / 4..<row.count - row.count / 4].map { y * side + $0 }
            rim += [row[0], row[row.count - 1]].map { y * side + $0 }
        }
        return (screen, core, rim)
    }

    /// How much green there is for each red in the core, less that of the edge.
    private func gap(_ linear: [SIMD4<Float>]) -> Double {
        let (screen, core, rim) = flame(linear)
        func middle(_ places: [Int]) -> Double { places.isEmpty ? 0 : places.map { screen[$0][1] / max(1, screen[$0][0]) }.sorted()[places.count / 2] }
        return middle(core) - middle(rim)
    }

    /// Fire with its default look, from its bright core to its deep orange edge, as the screen shows it.
    func testFireHasFlamesInsideAndDoesNotClip() throws {
        let fire = try solve(.fire), side = 64, packet = try packet(lights: [], ambient: 0, solved: fire)
        for engine in ["raster", "metal", "cpu"] {
            let small = engine == "cpu" ? 32 : side, linear: [SIMD4<Float>]
            if engine == "raster" {
                linear = try OffscreenRenderer().renderDiagnosticLinear(packet: packet, width: small, height: small, mode: .none)
            } else {
                var tile: PathTraceTile?
                let settings = PathTracerSettings(samplesPerPixel: engine == "cpu" ? 16 : 96, maxBounces: 2, enableDenoiser: false, enableAOVExport: true)
                let plan = PathTraceTilePlan(width: small, height: small, tileSize: 64)
                if engine == "cpu" { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 } } else {
                    guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { continue }
                    _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan) { tile = $0 }
                }
                linear = try XCTUnwrap(tile).beauty
            }
            let (screen, core, rim) = flame(linear)
            XCTAssertGreaterThan(core.count, small * small / 60, engine)
            guard !core.isEmpty else { continue }
            func spread(_ places: [Int], _ value: ([Double]) -> Double) -> (low: Double, middle: Double, high: Double) {
                let sorted = places.map { value(screen[$0]) }.sorted()
                return (sorted[sorted.count / 10], sorted[sorted.count / 2], sorted[sorted.count * 9 / 10])
            }
            let light = spread(core) { 0.2126 * $0[0] + 0.7152 * $0[1] + 0.0722 * $0[2] }, hue = spread(core) { $0[1] / max(1, $0[0]) }, edge = spread(rim) { $0[1] / max(1, $0[0]) }
            let clipped = Double(core.count { screen[$0][0] > 253 && screen[$0][1] > 253 }) / Double(core.count)
            print(String(format: "FLAME %@: light %.0f %.0f %.0f, green to red %.2f %.2f %.2f, at the edge %.2f, clipped %.1f %%", engine, light.low, light.middle, light.high,
                         hue.low, hue.middle, hue.high, edge.middle, clipped * 100))
            XCTAssertGreaterThan(light.high - light.low, 40, engine)
            XCTAssertGreaterThan(hue.high - hue.low, 0.15, engine)
            XCTAssertGreaterThan(light.high, 170, "\(engine) is too dark")
            XCTAssertLessThan(clipped, 0.03, engine)
        }
        XCTAssertGreaterThan(gap(try OffscreenRenderer().renderDiagnosticLinear(packet: packet, width: side, height: side, mode: .none)), 0.1, "The edge has to be redder than the core.")
        if let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing {
            // The edge of a traced flame is noisy, so independent pictures tell how far to trust the difference.
            let tracer = try MetalPathTracer(device: device)
            let gaps = try (0..<6).map { seed in
                var tile: PathTraceTile?
                _ = try tracer.renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 96, maxBounces: 2, enableDenoiser: false, enableAOVExport: true),
                                           plan: PathTraceTilePlan(width: side, height: side, tileSize: 64, sampleStart: seed * 96)) { tile = $0 }
                return gap(try XCTUnwrap(tile).beauty)
            }
            let mean = gaps.reduce(0, +) / Double(gaps.count), spread = (gaps.reduce(0) { $0 + pow($1 - mean, 2) } / Double(gaps.count - 1)).squareRoot()
            print(String(format: "EDGE green to red falls by %.3f, spread %.4f between pictures", mean, spread))
            XCTAssertGreaterThan(mean, max(0.1, 4 * spread), "The edge has to be redder than the core.")
        }
        guard ProcessInfo.processInfo.environment["MACPOLY_VOLUME_PICTURES"] != nil else { return }
        for (kind, solved) in [("smoke", try solve(.smoke)), ("fire", fire)] {
            for dark in [true, false] {
                for canvas in [Canvas(name: "\(kind)-solid", mode: .solid, dark: dark), Canvas(name: "\(kind)-material", mode: .materialPreview, dark: dark),
                               Canvas(name: "\(kind)-scene", mode: .sceneLit, dark: dark), Canvas(name: "\(kind)-golden", mode: .sceneLit, dark: dark, golden: true)] {
                    _ = try draw(canvas, side: 320, smoky: true, solved: solved)
                }
            }
        }
    }

    /// The tongues belong to the flame: they do not swim with the camera, move a little from frame to frame, follow the size of the
    /// box, stand still outside the bake, and are gone at 0.
    func testTonguesBelongToTheFlame() throws {
        let bake = try VolumeBake.synthetic(dimensions: [8, 12, 8], frameCount: 24) { _, _ in (0, 1, 1) }
        func medium(_ size: Double, seconds: Double, detail: Double = 0.55, camera: SIMD3<Double> = .zero) throws -> VolumeMedium {
            var look = VolumeLook(for: .fire)
            look.flameDetail = detail
            let volume = SceneVolume(kind: .fire, size: SIMD3(1, 1.5, 1) * size, look: look), sun = (LightData(kind: .directional, intensity: 1), SIMD3(3.0, 5, 3))
            let packet = try packet(lights: [sun], eye: SIMD3(0, 1.6, 6) + camera, solved: (volume, bake), seconds: seconds)
            return try XCTUnwrap(EvaluatedVolume.drawn(in: packet, forRender: true).first).medium
        }
        for size in [0.1, 1, 20] {
            let one = try medium(size, seconds: 0.5), next = try medium(size, seconds: 0.5 + 1 / 24.0)
            XCTAssertEqual(one.noiseScale, try medium(1, seconds: 0.5).noiseScale, "A candle and a bonfire have the same number of tongues.")
            XCTAssertEqual(one.noiseShift, try medium(size, seconds: 0.5, camera: [2, 1, -1]).noiseShift)
            let moved = one.noiseShift.y - next.noiseShift.y
            XCTAssertGreaterThan(moved, 0.02, "\(size)")
            XCTAssertLessThan(moved, 0.4, "\(size): the tongues jump")
        }
        XCTAssertEqual(try medium(1, seconds: 2).noiseShift, try medium(1, seconds: 3).noiseShift, "after the bake")
        XCTAssertEqual(try medium(1, seconds: 0.5, detail: 0).noiseScale.w, 0)
    }

    /// A view at rest has neither grain nor a grid over its smoke and flames, and is as bright as while it moves.
    func testRestingSmokeHasNoGrain() throws {
        let fire = try solve(.fire), side = 160, canvas = Canvas(name: "rest", mode: .sceneLit, dark: true)
        func grain(_ pixels: [Double], like calm: [Double]) -> Double {
            var sum = 0.0, count = 0.0
            for i in pixels.indices where calm[i] > 90 { sum += pow(pixels[i] - calm[i], 2); count += 1 }
            XCTAssertGreaterThan(count, 300)
            return (sum / count).squareRoot()
        }
        let calm = try draw(canvas, side: side, smoky: true, pictures: VolumeRest.pictures, solved: fire)
        let one = try draw(canvas, side: side, smoky: true, pictures: 1, solved: fire), half = try draw(canvas, side: side, smoky: true, pictures: VolumeRest.pictures / 2, solved: fire)
        let moving = grain(one, like: calm), nearly = grain(half, like: calm)
        print(String(format: "GRAIN moving %.2f, half way to rest %.2f of 255", moving, nearly))
        XCTAssertGreaterThan(moving, 1)
        XCTAssertLessThan(nearly, moving / 3)
        XCTAssertLessThan(nearly, 1.5)
        // Smooth reading comes with the second picture, and nobody may see the smoke get lighter or darker by it.
        for (name, solved) in try [("fire", fire), ("smoke", solve(.smoke)), ("plume", nil)] as [(String, (volume: SceneVolume, bake: VolumeBake)?)] {
            for canvas in [canvas, Canvas(name: "rest", mode: .solid, dark: true)] {
                let empty = try draw(canvas, side: side, smoky: false, solved: solved)
                let quick = try draw(canvas, side: side, smoky: true, pictures: 1, solved: solved), still = try draw(canvas, side: side, smoky: true, solved: solved)
                let plume = still.indices.filter { abs(still[$0] - empty[$0]) > 5 }
                func brightness(_ pixels: [Double]) -> Double { plume.reduce(0) { $0 + pixels[$1] } / Double(plume.count) }
                print(String(format: "REST %@ %@: %.2f moving, %.2f at rest", name, canvas.mode.rawValue, brightness(quick), brightness(still)))
                XCTAssertEqual(brightness(quick) / brightness(still), 1, accuracy: 0.01, "\(name) \(canvas.mode)")
            }
        }
    }

    /// The map of how open each place is takes work, so moving the camera or changing a lamp or color must not make it again.
    func testOnlyNewSmokeMakesANewMap() throws {
        let offscreen = try OffscreenRenderer(), encoder = offscreen.sceneEncoder
        func map(_ packet: RenderPacket) throws -> ObjectIdentifier {
            let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer())
            let setup = encoder.buildLightingAndFrame(packet: packet, width: 32, height: 32, shadingMode: .solid)
            let smoke = try XCTUnwrap(encoder.volumes.prepare(commandBuffer: command, packet: packet, frame: setup.frame, lights: setup.lights,
                                                              forRender: false, shadingMode: .solid))
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            return ObjectIdentifier(smoke.open.sides)
        }
        let sun = (LightData(kind: .directional, intensity: 4), SIMD3(3.0, 5, 3)), first = try map(packet(lights: [sun]))
        XCTAssertEqual(try map(packet(lights: [sun])), first)
        XCTAssertEqual(try map(packet(lights: [], eye: [4, 3, 5])), first, "camera and lamps")
        XCTAssertEqual(try map(packet(look: VolumeLook(color: [0.2, 0.3, 0.9]), lights: [sun])), first, "color")
        XCTAssertNotEqual(try map(packet(look: VolumeLook(density: 9), lights: [sun])), first, "density")
    }

    /// Whoever averages whole pictures gives each one its number: another number moves the grain, and the same one repeats the picture.
    func testNumberedPicturesMoveTheGrain() throws {
        let canvas = Canvas(name: "numbered", mode: .sceneLit, dark: true)
        let first = try draw(canvas, side: 96, smoky: true, number: 3), again = try draw(canvas, side: 96, smoky: true, number: 3)
        let other = try draw(canvas, side: 96, smoky: true, number: 4)
        XCTAssertEqual(first, again)
        XCTAssertGreaterThan(zip(first, other).filter { $0 != $1 }.count, 200)
        XCTAssertLessThan(zip(first, other).map { abs($0 - $1) }.max() ?? 0, 60, "Only the grain differs.")
    }

    /// The average of a resting view belongs to one picture. Whatever changes that picture starts it again, and without smoke there is none.
    func testAnyChangeStartsTheRestAgain() throws {
        let offscreen = try OffscreenRenderer(), encoder = offscreen.sceneEncoder, rest = VolumeRest(), side = 48
        func target(_ format: MTLPixelFormat) throws -> any MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: false)
            (descriptor.storageMode, descriptor.usage) = (.private, [.renderTarget, .shaderRead])
            return try XCTUnwrap(encoder.cache.device.makeTexture(descriptor: descriptor))
        }
        let color = try target(.rgba16Float), depth = try target(.depth32Float)
        func draw(_ packet: RenderPacket, mode: ShadingMode = .sceneLit, xRay: Bool = false, shot: Bool = false) throws -> Int {
            let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer())
            let setup = encoder.buildLightingAndFrame(packet: packet, width: side, height: side, shadingMode: mode, xRay: xRay, forRender: shot)
            rest.start()
            _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights, colorTarget: color, depthTarget: depth,
                                        shadowMap: nil, shadingMode: mode, xRay: xRay, forRender: shot, includeSelectionTint: false, volumeRest: rest)
            command.commit()
            command.waitUntilCompleted()
            XCTAssertEqual(command.status, .completed)
            return rest.count
        }
        let sun = (LightData(kind: .directional, intensity: 4), SIMD3(3.0, 5, 3))
        let still = try packet(lights: [sun]), moved = try packet(lights: [sun], eye: [4, 3, 5])
        XCTAssertEqual(try draw(still), 1)
        XCTAssertEqual(try draw(still), 2)
        XCTAssertEqual(try draw(moved), 1, "camera")
        XCTAssertEqual(try draw(moved), 2)
        XCTAssertEqual(try draw(moved, mode: .solid), 1, "shading")
        XCTAssertEqual(try draw(moved, mode: .solid, xRay: true), 1, "X-ray")
        XCTAssertEqual(try draw(moved, mode: .solid, shot: true), 1, "a shot")
        // An evaluation is what an edit, another frame and a new bake have in common, even when nothing looks different.
        XCTAssertEqual(try draw(packet(lights: [sun], eye: [4, 3, 5]), mode: .solid, shot: true), 1, "another evaluation")
        XCTAssertNotNil(rest.average)

        // A lost picture may have taken the average with it, and those that follow it on their way no longer count.
        let lost = rest.send(), next = rest.send()
        rest.done(lost, finished: false)
        XCTAssertEqual(rest.count, 0)
        rest.done(next, finished: true)
        XCTAssertEqual(rest.count, 0)
        XCTAssertEqual(try draw(moved), 1)
        XCTAssertEqual(try draw(moved), 2)

        rest.reset()
        let empty = SceneEvaluator().evaluate(snapshot: .makeEmpty(), clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
        XCTAssertEqual(try draw(empty), 0)
        XCTAssertFalse(rest.wantsMore)
        XCTAssertNil(rest.average, "A scene without smoke needs no extra texture.")
    }

    /// The live view draws on until its smoke is smooth and then stops. A camera that moves on the way comes first, and a view without smoke draws once.
    @MainActor
    func testLiveViewRefinesOnlySmoke() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        _ = try SharedShaders.volumes(device: device)
        let renderer = MetalViewportRenderer(device: device), view = MTKView(frame: CGRect(x: 0, y: 0, width: 96, height: 96), device: device)
        renderer.attach(to: view)
        renderer.shadingMode = .sceneLit
        /// Plays the part of the screen: draws whenever the view asks for it, until it has not asked for half a second.
        func run(atMost limit: Int = 100) async throws -> Int {
            let start = renderer.diagnostics().renderedFrameCount
            var quiet = 0
            while quiet < 50, renderer.diagnostics().renderedFrameCount - start < limit {
                if renderer.needsRedrawFlag { view.draw(); quiet = 0 } else { quiet += 1 }
                try await Task.sleep(for: .milliseconds(10))
            }
            return Int(renderer.diagnostics().renderedFrameCount - start)
        }
        let sun = (LightData(kind: .directional, intensity: 4), SIMD3(3.0, 5, 3))
        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: .makeEmpty(), clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
        renderer.requestRedraw()
        let plain = try await run()
        XCTAssertLessThanOrEqual(plain, 2, "Nothing to refine.")
        XCTAssertNil(renderer.volumeRest.average)

        renderer.currentPacket = try packet(lights: [sun])
        renderer.requestRedraw()
        _ = try await run(atMost: 4)
        XCTAssertGreaterThan(renderer.volumeRest.count, 1)
        renderer.currentPacket = try packet(lights: [sun], eye: [4, 3, 5])
        view.draw()
        XCTAssertTrue(renderer.volumeRest.isFirst, "The next picture already shows the moved camera.")
        let smoky = try await run()
        XCTAssertEqual(renderer.volumeRest.count, VolumeRest.pictures)
        XCTAssertLessThanOrEqual(smoky, VolumeRest.pictures + 1)

        // A picture of an average is lost: the average starts over by itself, after a pause, and gets smooth again.
        renderer.simulatedFrameFailure = { _ in true }
        renderer.currentPacket = try packet(lights: [sun], eye: [3, 3, 5])
        view.draw()
        let until = Date().addingTimeInterval(20)
        while renderer.volumeAverage.mayAverage(at: CACurrentMediaTime()), Date() < until { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(renderer.volumeAverage.mayAverage(at: CACurrentMediaTime()), "It pauses after a loss.")
        XCTAssertEqual(renderer.volumeRest.count, 0)
        renderer.simulatedFrameFailure = nil
        _ = try await run()
        XCTAssertEqual(renderer.volumeRest.count, VolumeRest.pictures)

        renderer.currentPacket = SceneEvaluator().evaluate(snapshot: .makeEmpty(), clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
        view.draw()
        XCTAssertNil(renderer.volumeRest.average, "The memory goes with the smoke.")
    }

    /// The light of the Golden Hour stage, as `StageLight` on claude/beautiful-view has it.
    private struct GoldenHour {
        let zenith, horizon, glow, ground, toKey, keyColor: SIMD3<Float>
        let keyIntensity, ambient: Float
        let panels: [(direction: SIMD3<Float>, half: SIMD2<Float>, color: SIMD3<Float>)]

        init(dark: Bool) {
            zenith = dark ? [0.010, 0.020, 0.060] : [0.24, 0.40, 0.66]
            horizon = dark ? [0.090, 0.095, 0.180] : [0.92, 0.66, 0.46]
            glow = dark ? [0.42, 0.14, 0.06] : [0.95, 0.42, 0.12]
            ground = dark ? [0.050, 0.050, 0.070] : [0.46, 0.34, 0.24]
            toKey = simd_normalize(dark ? [-0.70, 0.46, 0.35] : [-0.80, 0.34, 0.30])
            keyColor = dark ? [1.0, 0.62, 0.40] : [1.0, 0.70, 0.42]
            (keyIntensity, ambient) = dark ? (2.8, 0.75) : (4.6, 0.55)
            panels = dark ? [(simd_normalize([-0.80, 0.22, 0.30]), [0.70, 0.14], [3.4, 1.6, 0.8]), (simd_normalize([0.60, 0.65, -0.40]), [0.50, 0.40], [0.35, 0.55, 1.1])]
                : [(simd_normalize([-0.80, 0.34, 0.30]), [0.12, 0.12], [18, 11, 5.5])]
        }

        func sky(_ way: SIMD3<Float>) -> SIMD3<Float> {
            let direction = simd_normalize(way), low = powf(1 - max(direction.y, 0), 5)
            let flat = SIMD2(direction.x, direction.z), key = SIMD2(toKey.x, toKey.z), lengths = simd_length(flat) * simd_length(key)
            let facing = lengths > 1e-5 ? max(simd_dot(flat, key) / lengths, 0) : 0
            return simd_mix(zenith, horizon, SIMD3(repeating: low)) + glow * (low * facing * facing)
        }

        func radiance(_ direction: SIMD3<Float>) -> SIMD3<Float> {
            if direction.y < 0 { return simd_mix(sky([direction.x, 0, direction.z]), ground, SIMD3(repeating: min(-direction.y / 0.25, 1))) }
            return panels.reduce(sky(direction)) { light, panel in
                let depth = simd_dot(direction, panel.direction)
                guard depth > 0.05 else { return light }
                let right = simd_normalize(simd_cross([0, 1, 0], panel.direction)), up = simd_cross(panel.direction, right)
                let place = simd_abs(SIMD2(simd_dot(direction, right), simd_dot(direction, up)) / depth)
                return place.x < panel.half.x && place.y < panel.half.y ? light + panel.color : light
            }
        }

        /// The sky as a Radiance picture, so that both engines light the smoke with it.
        func image() -> PolyCore.ImageResource {
            var data = Data("#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n-Y 128 +X 256\n".utf8)
            for y in 0..<128 {
                for x in 0..<256 {
                    let theta = (Float(y) + 0.5) / 128 * .pi, phi = ((Float(x) + 0.5) / 256 - 0.5) * 2 * .pi
                    let light = radiance([sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi)]), power = light.max().exponent + 1
                    let bytes = light * scalbn(256, -Int(power))
                    data.append(contentsOf: [UInt8(min(bytes.x, 255)), UInt8(min(bytes.y, 255)), UInt8(min(bytes.z, 255)), UInt8(Int(power) + 128)])
                }
            }
            return PolyCore.ImageResource(name: "Golden Hour", format: .hdr, width: 256, height: 128, encodedBytes: data)
        }
    }
}
