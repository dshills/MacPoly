import MetalKit
import PolyCore
import PolyEvaluation
import simd
import XCTest
@testable import PolyMetal

final class SkyLightTests: XCTestCase {
    private final class Canvas: MTKView {
        var shown: (any CAMetalDrawable)?
        override var currentDrawable: (any CAMetalDrawable)? {
            let next = super.currentDrawable
            if let next { shown = next }
            return next
        }
    }

    /// Rows of spheres from mirror to matte, in metal, plastic, lacquer and glass.
    private func spheres(_ preset: EnvironmentPreset) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let old = scene.objects.values.first { $0.kind.meshData != nil }!
        scene.objects[old.id] = nil
        scene.objectOrder.removeAll { $0 == old.id }
        scene.collections[scene.rootCollectionID]?.objectIDs.removeAll { $0 == old.id }
        scene.environment.preset = preset
        for row in 0..<4 { for column in 0..<8 {
            var material = MaterialResource(name: "\(row) \(column)")
            material.roughnessFactor = Double(column) / 7
            material.metallicFactor = row == 0 ? 1 : 0
            material.clearcoatFactor = row == 2 ? 1 : 0
            material.clearcoatRoughness = Double(column) / 7
            material.transmissionFactor = row == 3 ? 0.9 : 0
            scene.materials[material.id] = material
            let mesh = MeshID()
            scene.meshes[mesh] = .uvSphere(id: mesh, radius: 0.45, segments: 32, rings: 16)
            let object = SceneObject(id: ObjectID(), name: material.name, collectionID: scene.rootCollectionID, parentID: nil, childOrder: row * 8 + column,
                transform: Transform(translation: SIMD3(Double(column) - 3.5, Double(row) - 1.5, 0), rotation: .identity, scale: SIMD3(1, 1, 1)),
                kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [material.id], modifiers: [])))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        } }
        return scene
    }

    @MainActor
    private func shoot(_ packet: RenderPacket, prepared: Bool) throws -> [UInt8] {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = MetalViewportRenderer(device: device)
        let view = Canvas(frame: CGRect(x: 0, y: 0, width: 480, height: 240), device: device)
        renderer.attach(to: view)
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 960, height: 480)
        renderer.shadingMode = .sceneLit
        renderer.preparesSkyLight = prepared
        renderer.overlayContext = ViewportOverlayContext(options: .none, selection: SelectionState(), show3DCursor: false)
        renderer.currentPacket = packet
        view.draw()
        XCTAssertEqual(renderer.diagnostics().renderedFrameCount, 1)
        let target = try XCTUnwrap(view.shown?.texture)
        let buffer = try XCTUnwrap(device.makeBuffer(length: 960 * 480 * 4, options: .storageModeShared))
        let commands = try XCTUnwrap(renderer.commandQueue?.makeCommandBuffer()), copy = try XCTUnwrap(commands.makeBlitCommandEncoder())
        copy.copy(from: target, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: 960, height: 480, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: 960 * 4, destinationBytesPerImage: buffer.length)
        copy.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        return [UInt8](UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length))
    }

    /// Every direction gets the light of a sun of a few pixels, as much as it should and without edges.
    @MainActor
    /// The gentle northern lights have the same shapes at a tenth of the strength, and both kinds can be in use at once.
    func testGentleNorthernLightsAreASkyOfTheirOwn() throws {
        let bright = HDRILoader.generateProceduralHDRI(preset: .auroraNight), gentle = HDRILoader.generateProceduralHDRI(preset: .auroraNight, softAurora: true)
        func greenest(_ sky: HDRIImageBuffer) -> Float { stride(from: 1, to: sky.float32RGBA.count, by: 4).map { index in
            // Leave out the moon, which is as bright as before.
            sky.float32RGBA[index] > sky.float32RGBA[index + 1] ? sky.float32RGBA[index] : 0
        }.max() ?? 0 }
        XCTAssertGreaterThan(greenest(bright), 2)
        XCTAssertEqual(greenest(gentle) / greenest(bright), 0.1, accuracy: 0.03)
        XCTAssertEqual(HDRILoader.generateProceduralHDRI(preset: .auroraNight).float32RGBA, bright.float32RGBA)
        XCTAssertEqual(HDRILoader.generateProceduralHDRI(preset: .sunset, softAurora: true).float32RGBA, HDRILoader.generateProceduralHDRI(preset: .sunset).float32RGBA)

        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cache = try GPUResourceCache(device: device)
        XCTAssertFalse(cache.proceduralHDRITexture(preset: .auroraNight) === cache.proceduralHDRITexture(preset: .auroraNight, softAurora: true))
    }

    func testSoftLightCountsTheWholeSky() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw XCTSkip("No Metal device") }
        let width = 512, height = 256, sun = (x: 300, y: 90), base: Float = 0.2, bright: Float = 4000
        var pixels = [SIMD4<Float>](repeating: SIMD4(base, base, base, 1), count: width * height)
        for y in 0..<2 { for x in 0..<2 { pixels[(sun.y + y) * width + sun.x + x] = SIMD4(bright, bright, bright, 1) } }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        let sky = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        pixels.withUnsafeBytes { sky.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 16) }

        let start = Date()
        let light = try XCTUnwrap(SkyLight().texture(for: sky, queue: queue, pipelines: PipelineCatalog(device: device), cache: GPUResourceCache(device: device)))
        let copy = try XCTUnwrap(device.makeBuffer(length: SkyLight.width * SkyLight.height * 8, options: .storageModeShared))
        let commands = try XCTUnwrap(queue.makeCommandBuffer()), encoder = try XCTUnwrap(commands.makeBlitCommandEncoder())
        encoder.copy(from: light, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: SkyLight.width, height: SkyLight.height, depth: 1),
                     to: copy, destinationOffset: 0, destinationBytesPerRow: SkyLight.width * 8, destinationBytesPerImage: copy.length)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        print("SkyLight ready after \(Date().timeIntervalSince(start) * 1000) ms, pipelines included")
        let found = copy.contents().bindMemory(to: SIMD4<Float16>.self, capacity: SkyLight.width * SkyLight.height)

        func direction(_ x: Double, _ y: Double) -> SIMD3<Double> {
            let phi = (x - 0.5) * 2 * .pi, theta = y * .pi
            return SIMD3(sin(theta) * cos(phi), cos(theta), sin(theta) * sin(phi))
        }
        let row = (Double(sun.y) + 1) / Double(height), angle = sin(row * .pi) * (.pi / Double(height)) * (2 * .pi / Double(width)) * 4
        let toSun = direction((Double(sun.x) + 1) / Double(width), row), strongest = Double(bright - base) * angle / .pi
        XCTAssertGreaterThan(strongest, 0.3, "The sun must matter")
        for y in stride(from: 4, to: SkyLight.height, by: 12) { for x in stride(from: 4, to: SkyLight.width, by: 12) {
            let normal = direction((Double(x) + 0.5) / Double(SkyLight.width), (Double(y) + 0.5) / Double(SkyLight.height))
            let right = Double(base) + strongest * max(0, simd_dot(normal, toSun))
            XCTAssertEqual(Double(found[y * SkyLight.width + x].x), right, accuracy: strongest * 0.05, "\(x) \(y)")
        } }
    }

    /// Pictures of the old light, read from a few places for every pixel, beside the new, for people to look at.
    @MainActor
    func testPreparedLightKeepsTheBrightnessOfTheSky() throws {
        for preset in [EnvironmentPreset.studio, .imperialTwilight, .auroraNight, .alpineDawn] {
            var scene = spheres(preset)
            scene.environment.hdriRotationDegrees = 40
            let packet = SceneEvaluator().evaluate(snapshot: scene, cameraOverride: .lookAt(eye: SIMD3(0, 0, 9), target: .zero, aspectRatio: 2))
            let direct = try shoot(packet, prepared: false), prepared = try shoot(packet, prepared: true)
            XCTAssertGreaterThan(Set(direct).count, 60)
            let off = zip(direct, prepared).map { abs(Int($0) - Int($1)) }
            // The old light missed or doubled small bright spots, so only the overall brightness can be compared.
            func brightness(_ bytes: [UInt8]) -> Double { Double(bytes.reduce(0) { $0 + Int($1) }) / Double(bytes.count) }
            print("SkyLight \(preset): brightness \(brightness(direct)) then \(brightness(prepared)), mean change \(Double(off.reduce(0, +)) / Double(off.count))")
            XCTAssertEqual(brightness(direct), brightness(prepared), accuracy: 6, "\(preset)")
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_SKY_PICTURES"] {
                for (name, bytes) in [("direct", direct), ("prepared", prepared)] {
                    var rgba = bytes
                    for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) }
                    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: 960, height: 480, transparentBackground: false)
                        .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(preset)-\(name).png"))
                }
            }
        }
    }

    /// The ray traced picture is the measure of what is right.
    @MainActor
    func testPreparedLightIsCloserToTheTracer() throws {
        guard let device = MTLCreateSystemDefaultDevice(), MetalPathTracer.isSupported(device: device) else { throw XCTSkip("No ray tracing") }
        let tracer = try MetalPathTracer(device: device)
        for preset in [EnvironmentPreset.imperialTwilight, .auroraNight] {
            var scene = spheres(preset)
            // Only the sky lights the spheres, so that nothing else can hide a difference.
            for id in scene.objects.keys { if case .light = scene.objects[id]!.kind { scene.objects[id]!.viewportVisible = false; scene.objects[id]!.renderVisible = false } }
            let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, cameraOverride: .lookAt(eye: SIMD3(0, 0, 9), target: .zero, aspectRatio: 2))
            let traced = try tracer.renderFrame(packet: packet, width: 960, height: 480, settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 6, enableDenoiser: false)).rgba8SRGBBytes
            // Squares of 10 pixels are averaged first, because the traced picture has grain. Only squares inside the four roughest spheres count. Rows count from the top of the picture, so glass comes first.
            func off(_ bytes: [UInt8], row: Int) -> Double {
                var sum = 0.0, count = 0
                for column in 4..<8 { for y in -3..<3 { for x in -3..<3 { for c in 0..<3 {
                    let left = 105 + Int(Double(column) * 107) + x * 10, top = 79 + row * 107 + y * 10
                    var canvas = 0, right = 0
                    for v in top..<(top + 10) { for u in left..<(left + 10) {
                        canvas += Int(bytes[(v * 960 + u) * 4 + 2 - c]); right += Int(traced[(v * 960 + u) * 4 + c])
                    } }
                    sum += abs(Double(canvas - right)) / 100; count += 1
                } } } }
                return sum / Double(count)
            }
            let direct = try shoot(packet, prepared: false), prepared = try shoot(packet, prepared: true)
            for (name, row) in [("glass", 0), ("lacquer", 1), ("matte", 2), ("metal", 3)] {
                let before = off(direct, row: row), after = off(prepared, row: row)
                print("SkyLight \(preset) \(name): \(before) from the tracer, then \(after)")
                // The canvas bends light in glass once and the tracer twice, so neither light can come close.
                if name != "glass" { XCTAssertLessThan(after, before, "\(preset) \(name)") }
            }
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_SKY_PICTURES"] {
                for (name, bytes, swap) in [("sky-direct", direct, true), ("sky-prepared", prepared, true), ("sky-traced", traced, false)] {
                    var rgba = bytes
                    if swap { for i in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(i, i + 2) } }
                    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: 960, height: 480, transparentBackground: false)
                        .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(preset)-\(name).png"))
                }
            }
        }
    }
}
