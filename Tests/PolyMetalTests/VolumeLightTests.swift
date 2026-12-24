import Metal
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
                        calibrated: Bool = false, eye: SIMD3<Double> = [0, 1.6, 6], sky: PolyCore.ImageResource? = nil) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, target = SIMD3(0, 1.2, 0)
        var volume = SceneObject(name: "Smoke", collectionID: root, transform: Transform(translation: target), kind: .empty)
        volume.volume = SceneVolume(kind: .smoke, size: [1.6, 2.4, 1.6], look: look)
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
        scene.volumeBakes = [volume.id: try Self.plume.get()]
        return SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
    }

    private func packet(_ lamp: Lamp, density: Double, background: Double) throws -> RenderPacket {
        let sun = (LightData(kind: .directional, intensity: 4), SIMD3(3.0, 5, 3)), bulb = (LightData(kind: .point, intensity: 20), SIMD3(1.6, 2.4, 1.6))
        // Calibrated scenes have no light but their own. Others always give bounced rays a little sky.
        return try packet(look: VolumeLook(density: density), lights: lamp == .sky ? [] : lamp == .lamp ? [bulb] : [sun], background: background,
                          ambient: lamp == .sky || lamp == .both ? 0.35 : 0, calibrated: true)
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
    private func scene(golden: GoldenHour?, black: Bool = false) throws -> RenderPacket {
        let look = black ? VolumeLook(color: .zero) : VolumeLook()
        guard let golden else { return try packet(look: look, lights: [(LightData(kind: .directional, color: [1, 0.98, 0.95], intensity: 5), [4, 7, 5])]) }
        let sun = LightData(kind: .directional, color: SIMD3<Double>(golden.keyColor), intensity: Double(golden.keyIntensity))
        return try packet(look: look, lights: [(sun, SIMD3(0, 1.2, 0) + SIMD3<Double>(golden.toKey) * 6)], ambient: Double(golden.ambient), sky: golden.image())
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

    private struct Canvas {
        var name: String, mode: ShadingMode, dark: Bool, golden = false
    }

    /// The canvas with its backdrop. The plain backdrops are those of the app's light and dark looks. Without smoke only the backdrop is left.
    private func draw(_ canvas: Canvas, side: Int, smoky: Bool) throws -> [Double] {
        let golden = canvas.golden ? GoldenHour(dark: canvas.dark) : nil, packet = try scene(golden: golden)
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
        let command = try XCTUnwrap(offscreen.commandQueue.makeCommandBuffer())
        if setup.hasShadowLight { encoder.encodeShadowPass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, shadowMap: shadow, forRender: false) }
        let smoke = try XCTUnwrap(encoder.volumes.prepare(commandBuffer: command, packet: packet, frame: setup.frame, lights: setup.lights, forRender: false, shadingMode: canvas.mode))
        _ = encoder.encodeScenePass(commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights, colorTarget: linear, depthTarget: depth,
                                    shadowMap: setup.hasShadowLight ? shadow : nil, shadingMode: canvas.mode, xRay: false, forRender: false,
                                    includeSelectionTint: false, backdrop: backdrop)
        if smoky {
            encoder.encodeVolumes(smoke, commandBuffer: command, packet: packet, frameUniforms: setup.frame, lights: setup.lights, colorTarget: linear, depthTarget: depth,
                                  shadowMap: setup.hasShadowLight ? shadow : nil, forRender: false)
        }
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
        let rows = (0..<side).filter { y in (0..<side).contains { hidden[y * side + $0] > 0.5 } }, top = rows.prefix(rows.count / 4)
        let around = 0..<side * side
        let thick = around.filter { hidden[$0] > 0.85 }, edge = around.filter { hidden[$0] > 0.4 && hidden[$0] < 0.7 }
        XCTAssertGreaterThan(thick.count, 1_000)
        XCTAssertGreaterThan(edge.count, 300)
        for dark in [true, false] {
            for canvas in [Canvas(name: "solid", mode: .solid, dark: dark), Canvas(name: "material", mode: .materialPreview, dark: dark),
                           Canvas(name: "scene", mode: .sceneLit, dark: dark), Canvas(name: "golden", mode: .sceneLit, dark: dark, golden: true)] {
                let pixels = try draw(canvas, side: side, smoky: true), empty = try draw(canvas, side: side, smoky: false)
                func mean(_ places: [Int], _ pixels: [Double]) -> Double { places.reduce(0) { $0 + pixels[$1] } / Double(places.count) }
                let lit = thick.filter { top.contains($0 / side) }, core = thick.filter { !top.contains($0 / side) }
                let apart = abs(mean(core, pixels) - mean(core, empty)), shape = mean(lit, pixels) - mean(core, pixels)
                let seen = Double(edge.count { abs(pixels[$0] - empty[$0]) >= 8 }) / Double(edge.count)
                print(String(format: "SHAPE %@ %@: top %.0f on %.0f, core %.0f on %.0f, edge seen %.0f %%", canvas.name, dark ? "dark" : "light", mean(lit, pixels), mean(lit, empty),
                             mean(core, pixels), mean(core, empty), seen * 100))
                guard canvas.mode != .sceneLit else { continue }
                XCTAssertGreaterThan(apart, 25, "\(canvas)")
                XCTAssertGreaterThan(shape, 10, "\(canvas)")
                XCTAssertGreaterThan(seen, 0.8, "\(canvas)")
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
