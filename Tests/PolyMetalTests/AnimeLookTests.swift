import CryptoKit
import Metal
import PolyCore
import PolyEvaluation
import PolyGeometry
@testable import PolyMetal
import simd
import XCTest

/// Clean tones and ink lines. MACPOLY_ANIME_PICTURES keeps pictures of a small scene in that folder, and MACPOLY_ANIME_TRACE=1 also traces it.
final class AnimeLookTests: XCTestCase {
    func testOffscreenCatalogCanBeWarmedForTheViewport() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let bundle = try XCTUnwrap(Bundle(url: url))
        XCTAssertFalse(SharedShaders.offscreenIsReady(device: device, bundle: bundle))
        let export = try OffscreenRenderer(device: device, bundle: bundle)
        XCTAssertTrue(SharedShaders.offscreenIsReady(device: device, bundle: bundle))
        XCTAssertFalse(export.pipelines.stageIsReady)
        XCTAssertFalse(SharedShaders.rasterIsReady(device: device, bundle: bundle))
        let viewport = try SharedShaders.raster(device: device, bundle: bundle, warmStage: true)
        XCTAssertTrue(viewport === export.pipelines)
        XCTAssertTrue(SharedShaders.rasterIsReady(device: device, bundle: bundle))
        XCTAssertTrue(try viewport.stagePipelines().opaque === export.pipelines.stagePipelines().opaque)
    }

    func testInkGuideIncludesTheVisibleBackOfAnOpenSheet() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let live = try OffscreenRenderer(device: device)
        let sheet = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1)
        var material = drawn("Sheet", [0.4, 0.4, 0.4], .cloth) {
            ($0.ink, $0.line, $0.paper, $0.contact) = ([1, 0, 0], 2, 0, 0)
        }
        func picture(_ both: Bool) throws -> [UInt8] {
            material.doubleSided = both
            let doc = scene([(sheet, .identity, material)], sun: [0, -6, 1])
            let shot = packet(doc, from: [0, -6, 0.6], to: .zero, lens: 65, aspect: 1)
            return try live.renderRGBA8SRGB(packet: shot, width: 128, height: 128)
        }
        let reference = try picture(true)
        let red = stride(from: 0, to: reference.count, by: 4).filter { Int(reference[$0]) > Int(reference[$0 + 1]) + 60 }
        XCTAssertGreaterThan(red.count, 32)
        XCTAssertTrue(try picture(false) == reference)
    }

    func testOffCameraLineWeightCannotChangeVisibleContactShading() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let live = try OffscreenRenderer(device: device)
        func picture(_ weight: Double, contact: Double = 1) throws -> [UInt8] {
            let part = drawn("Groove", [0.9, 0.7, 0.4], .hair) {
                ($0.shine, $0.paper, $0.folds, $0.gradient, $0.rim, $0.receivedShadow, $0.bounce, $0.shadowEdge) = (.none, 0, 0, 0, 0, 0, 0, -1)
                ($0.line, $0.contact, $0.contactSize, $0.shadow) = (0, contact, 0.5, [0.2, 0.1, 0.1])
            }
            let other = drawn("Outside", .one, .cloth) { $0.line = weight }
            let doc = scene([(.cube(size: [6, 9, 0.1]), .identity, part),
                             (.cube(size: [2, 9, 0.5]), Transform(translation: [-1.25, 0, 0.25]), part),
                             (.cube(size: .one), Transform(translation: [50, 0, 0]), other)], sun: [0, 1, 6])
            let shot = packet(doc, from: [0, 0, 9], to: .zero, lens: 90, aspect: 1)
            XCTAssertEqual(shot.materials[other.id]?.anime?.line, weight)
            return try live.renderRGBA8SRGB(packet: shot, width: 160, height: 160)
        }
        let reference = try picture(1)
        XCTAssertTrue(try picture(1, contact: 0) != reference)
        XCTAssertTrue(try picture(0) == reference)
        XCTAssertTrue(try picture(4) == reference)
    }

    func testFoldInkFollowsContributionInsteadOfPackedMaterialOrder() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let library = try ShaderLibraryLoader.loadLibrary(device: device).library
        let function = try XCTUnwrap(library.makeFunction(name: "ink_lines_kernel"))
        let pipeline = try device.makeComputePipelineState(function: function)
        for swapped in [false, true] {
            for (red, blue) in [(1.0, 0.0), (1.0, 0.5), (1.0, 1.0), (0.5, 1.0)] {
                let pixel = try foldPixel(device, pipeline, swapped: swapped, firstStrength: red, secondStrength: blue)
                let coverage = Float((red + blue) / 2)
                let expected: SIMD4<Float> = red >= blue ? [coverage, 0, 0, coverage] : [0, 0, coverage, coverage]
                XCTAssertEqual(pixel, expected, "red \(red), blue \(blue), swapped \(swapped)")
            }
        }
    }

    // At 2× one output pixel samples two different materials. Keep the guide
    // spatially identical while reversing their one-based offsets in the table.
    private func foldPixel(_ device: any MTLDevice, _ pipeline: any MTLComputePipelineState,
                           swapped: Bool, firstStrength: Double, secondStrength: Double) throws -> SIMD4<Float> {
        func texture(_ format: MTLPixelFormat, _ side: Int) throws -> any MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: false)
            d.storageMode = .shared
            d.usage = [.shaderRead, .shaderWrite]
            return try XCTUnwrap(device.makeTexture(descriptor: d))
        }
        var red = AnimeLook()
        red.ink = [1, 0, 0]
        red.innerTint = 0
        red.innerLine = firstStrength
        red.folds = 1
        red.contact = 0
        red.paper = 0
        red.illustrated = false
        var blue = red
        blue.ink = [0, 0, 1]
        blue.innerLine = secondStrength
        let a = red.record(center: .zero, half: .one)
        let b = blue.record(center: .zero, half: .one)
        let tiles = swapped ? b + a : a + b
        let first = UInt32(swapped ? b.count + 1 : 1)
        let second = UInt32(swapped ? 1 : a.count + 1)
        var pixels = [SIMD4<UInt32>](repeating: .zero, count: 64)
        // The left and right normals turn toward the center of each crease.
        for (x, y, look) in [(2, 2, first), (3, 3, second)] {
            for dx in -1...1 {
                let nx = UInt32(truncatingIfNeeded: -5000 * dx) & 0x3fff
                pixels[8 * y + x + dx] = [Float(1).bitPattern, nx, 1, look | 0xff000000]
            }
        }
        let guide = try texture(.rgba32Uint, 8), edges = try texture(.rg32Uint, 8)
        let source = try texture(.rgba32Float, 4), target = try texture(.rgba32Float, 4)
        guide.replace(region: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0, withBytes: pixels, bytesPerRow: 128)
        let zeros = [UInt32](repeating: 0, count: 128)
        edges.replace(region: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0, withBytes: zeros, bytesPerRow: 64)
        source.replace(region: MTLRegionMake2D(0, 0, 4, 4), mipmapLevel: 0, withBytes: zeros, bytesPerRow: 64)
        var ink = InkUniforms(view: [1,1,0,0], more: [0,0,0,0.625], size: [8,8,2,2],
                              paper: .zero, up: .zero, fog: .zero, fogHeight: .zero, film: [1,-1,0,0])
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let buffer = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(buffer.makeComputeCommandEncoder())
        encoder.setComputePipelineState(pipeline)
        encoder.setBytes(&ink, length: MemoryLayout<InkUniforms>.stride, index: 0)
        tiles.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 1) }
        for (index, image) in [guide, edges, source, target].enumerated() { encoder.setTexture(image, index: index) }
        let size = MTLSize(width: 4, height: 4, depth: 1)
        encoder.dispatchThreads(size, threadsPerThreadgroup: size)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        XCTAssertEqual(buffer.status, .completed)
        var pixel = SIMD4<Float>.zero
        target.getBytes(&pixel, bytesPerRow: 16, from: MTLRegionMake2D(1, 1, 1, 1), mipmapLevel: 0)
        return pixel
    }

    func testInkGuideKeepsItsMaterialTableAcrossSceneEviction() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let cache = try GPUResourceCache(device: device)
        let encoder = try SceneRenderEncoder(device: device, pipelines: PipelineCatalog(device: device), cache: cache)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let shot = packet(scene([
            (.cube(size: .one), Transform(translation: [-0.6, 0, 0]), drawn("Left", .one, .cloth) { $0.ink = [1, 0, 0] }),
            (.cube(size: .one), Transform(translation: [0.6, 0, 0]), drawn("Right", .one, .cloth) { $0.ink = [0, 0, 1] })
        ], sun: [6, 1, 2]), from: [0, 0, 6], to: .zero, lens: 60, aspect: 1)
        let other = packet(scene([], sun: [1, 1, 1]), from: [0, 0, 6], to: .zero, lens: 60, aspect: 1)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba32Float, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        let source = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let region = MTLRegionMake2D(0, 0, 64, 64)
        let blank = [SIMD4<Float>](repeating: .one, count: 64 * 64)
        source.replace(region: region, mipmapLevel: 0, withBytes: blank, bytesPerRow: 64 * 16)
        let ink = InkRenderer(), part = InkPart(source)
        func render(evict: Bool) throws -> [SIMD4<Float>] {
            let buffer = try XCTUnwrap(queue.makeCommandBuffer())
            XCTAssertNotNil(try ink.prepare(part, packet: shot, encoder: encoder, commandBuffer: buffer, forRender: true))
            let cached = try XCTUnwrap(cache.maps(evict ? other : shot))
            let image = try ink.draw(over: source, part: part, packet: shot, encoder: encoder, commandBuffer: buffer, forRender: true)
            XCTAssertTrue(cache.maps(evict ? other : shot) === cached, "Drawing must use the guide's table without repopulating the scene cache")
            buffer.commit()
            buffer.waitUntilCompleted()
            XCTAssertEqual(buffer.status, .completed)
            var pixels = blank
            image.getBytes(&pixels, bytesPerRow: 64 * 16, from: region, mipmapLevel: 0)
            return pixels
        }
        let uninterrupted = try render(evict: false)
        XCTAssertTrue(uninterrupted.contains { $0.x > $0.z })
        XCTAssertTrue(uninterrupted.contains { $0.z > $0.x })
        XCTAssertTrue(try render(evict: true) == uninterrupted)
    }

    private func scene(_ parts: [(MeshHandle, Transform, MaterialResource)], sun: SIMD3<Double>) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Anime")
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        for (mesh, transform, material) in parts {
            doc.meshes[mesh.meshID] = mesh
            doc.materials[material.id] = material
            add(SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: transform,
                            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
        }
        add(SceneObject(name: "Sun", collectionID: doc.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: sun, target: .zero),
                        kind: .light(LightData(kind: .directional, color: [1, 0.9, 0.75], intensity: 3))))
        return doc
    }

    private func packet(_ doc: DocumentSnapshot, from eye: SIMD3<Double>, to target: SIMD3<Double>, lens: Double, aspect: Double) -> RenderPacket {
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x)
        let view = simd_double4x4(columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
                                            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
        let camera = CameraOverride(position: eye, viewMatrix: view, projection: .perspective(focalLengthMM: lens), near: 0.05, far: 100, aspectRatio: aspect)
        return SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: aspect)
    }

    private func drawn(_ name: String, _ color: SIMD3<Double>, _ preset: AnimeLook.Preset, _ edit: (inout AnimeLook) -> Void = { _ in }) -> MaterialResource {
        var material = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1), roughnessFactor: 0.8), look = AnimeLook(preset)
        edit(&look)
        material.anime = look
        return material
    }

    /// A ball in front of a wall: a light side, a dark side with the chosen color, and a line around it, alike in both views.
    func testBothViewsShowTheSameTonesAndLines() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let ball = drawn("Ball", [0.5, 0.5, 0.5], .cloth) { ($0.tones, $0.rim, $0.gradient, $0.paper, $0.shadow, $0.ink) = (2, 0, 0, 0, [0.2, 0.2, 0.9], [1, 0, 0]) }
        let wall = MaterialResource(name: "Wall", baseColorFactor: [0, 0, 0, 1], roughnessFactor: 1, emissiveFactor: [0.4, 0.4, 0.4])
        let shot = packet(scene([(.uvSphere(radius: 1, segments: 96, rings: 48), .identity, ball),
                                 (.cube(size: [12, 12, 0.1]), Transform(translation: [0, 0, -3]), wall)], sun: [6, 1, 2]),
                          from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
        let size = 240
        let live = try OffscreenRenderer(device: device).renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
        let final = try MetalPathTracer(device: device).renderFrame(packet: shot, width: size, height: size,
            settings: .init(samplesPerPixel: 16, maxBounces: 3, enableDenoiser: false)).rgba8SRGBBytes
        func pixel(_ bytes: [UInt8], _ x: Int, _ y: Int) -> SIMD3<Int> { SIMD3((0..<3).map { Int(bytes[(y * size + x) * 4 + $0]) }) }
        for (name, bytes) in [("live", live), ("final", final)] {
            let light = pixel(bytes, 150, 120), dark = pixel(bytes, 80, 120)
            print("ANIME \(name): light \(light) dark \(dark)")
            XCTAssertGreaterThan(light.x, dark.x + 60, "\(name) has a light and a dark side")
            XCTAssertGreaterThan(dark.z, dark.x + 60, "\(name) has the chosen shadow color")
            let red = (0..<size).filter { let p = pixel(bytes, $0, 120); return p.x > p.y + 50 && p.x > p.z + 50 }
            XCTAssertGreaterThanOrEqual(red.count, 2, "\(name) has a line on both sides")
            XCTAssertLessThanOrEqual(red.count, 12, "\(name) has no lines across the ball")
        }
        for x in [80, 100, 140, 150] { for c in 0..<3 { XCTAssertEqual(pixel(live, x, 120)[c], pixel(final, x, 120)[c], accuracy: 6, "x \(x)") } }
    }

    /// A graduated wash on the same two-tone sphere must be visible in both renderers.
    func testIllustratedShadingGraduatesTheShadowInBothViews() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device)
        let size = 192, sphere = MeshHandle.uvSphere(radius: 1, segments: 96, rings: 48)
        func shots(_ illustrated: Bool) throws -> [[UInt8]] {
            let ball = drawn("Ball", [0.68, 0.44, 0.24], .cloth) {
                ($0.tones, $0.gradient, $0.softness, $0.rim, $0.paper, $0.bounce) = (2, 0, 0, 0, 0, 0)
                $0.shadow = [0.25, 0.25, 0.25]
                $0.illustrated = illustrated
            }
            let shot = packet(scene([(sphere, .identity, ball)], sun: [1, 0, 0]), from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
            return [try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes,
                    try tracer.renderFrame(packet: shot, width: size, height: size,
                                           settings: .init(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes]
        }
        let ordinary = try shots(false), illustrated = try shots(true)
        func row(_ bytes: [UInt8]) -> [Int] { (60..<132).map { Int(bytes[(96 * size + $0) * 4]) } }
        for i in 0...1 {
            let before = Set(row(ordinary[i])).count, after = Set(row(illustrated[i])).count
            print("ANIME \(i == 0 ? "live" : "final") red levels through shadow: \(before) to \(after)")
            XCTAssertGreaterThan(after, before + 10)
        }
        let differences = zip(row(illustrated[0]), row(illustrated[1])).map { abs($0 - $1) }
        XCTAssertLessThan(differences.reduce(0, +), 6 * differences.count)
    }

    /// The fourth value of a painted color moves the shadow, not the color. Contact shading and tiles leave the drawing as it is.
    func testPaintedShadeContactShadingAndTiles() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 192
        let look = drawn("Card", [0.5, 0.5, 0.5], .cloth) { ($0.tones, $0.rim, $0.gradient, $0.paper, $0.shadow, $0.ink) = (2, 0, 0, 0, [0.1, 0.1, 1], [1, 0, 0]) }
        let plain = MeshHandle.cube(size: [2, 2, 0.2])
        let corners = plain.cornerCount
        func shot(_ shade: Float, shading: Bool = false) throws -> RenderPacket {
            let mesh = try plain.addingColorLayer(name: "Color", colors: Array(repeating: SIMD4(1, 1, 1, shade), count: corners))
            var doc = scene([(mesh, .identity, look), (.cube(size: [0.6, 0.6, 0.6]), Transform(translation: [0.5, 0.5, 0.3]), look)], sun: [1, 1, 6])
            doc.environment.postProcess.ssaoEnabled = shading
            doc.environment.postProcess.ssaoIntensity = 2
            return packet(doc, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
        }
        func bytes(_ packet: RenderPacket) throws -> [UInt8] {
            try live.renderFrame(packet: packet, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
        }
        let config = PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false), at = (120 * size + 70) * 4
        for (shade, dark) in [(Float(1), false), (0.4, true)] {
            let shot = try shot(shade)
            for picture in [try bytes(shot), try tracer.renderFrame(packet: shot, width: size, height: size, settings: config).rgba8SRGBBytes] {
                XCTAssertEqual(Int(picture[at + 2]) > Int(picture[at]) + 60, dark, "Shade \(shade)")
            }
        }
        let without = try bytes(shot(1)), with = try bytes(shot(1, shading: true))
        let changed = zip(without, with).filter { abs(Int($0) - Int($1)) > 6 }.count
        print("ANIME contact shading changes \(changed) values, by at most \(zip(without, with).map { abs(Int($0) - Int($1)) }.max() ?? 0)")
        XCTAssertLessThan(changed, 60, "Contact shading leaves drawn surfaces alone")

        let whole = try shot(1), picture = try tracer.renderFrame(packet: whole, width: size, height: size, settings: config).rgba8SRGBBytes
        var worst = 0
        _ = try tracer.renderTiles(packet: whole, settings: config, plan: PathTraceTilePlan(width: size, height: size, tileSize: 64)) { tile in
            for y in 0..<tile.height { for x in 0..<tile.width { for c in 0..<3 {
                worst = max(worst, abs(Int(tile.rgba8[(y * tile.width + x) * 4 + c]) - Int(picture[((tile.y + y) * size + tile.x + x) * 4 + c])))
            } } }
        }
        print("ANIME tiles differ by \(worst)")
        XCTAssertLessThanOrEqual(worst, 40, "Lines run on across tiles")
    }

    /// Lines follow marked edges, painted line weight takes lines away, and a narrow bar throws a shadow as clear as in the final picture
    /// although the scene around it is large.
    func testMarkedEdgesLineWeightAndNarrowShadows() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), size = 240
        func card(_ edit: (inout AnimeLook) -> Void) -> MaterialResource {
            drawn("Card", [0.6, 0.6, 0.6], .cloth) { ($0.tones, $0.rim, $0.gradient, $0.paper, $0.foldShade, $0.shadow, $0.ink) = (2, 0, 0, 0, 0, [0.1, 0.1, 1], [1, 0, 0])
                ($0.line, $0.innerTint) = (2, 0); edit(&$0) }
        }
        func red(_ mesh: MeshHandle, _ material: MaterialResource) throws -> Int {
            let shot = packet(scene([(mesh, .identity, material)], sun: [1, 1, 6]), from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
            let bytes = try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
            return (0..<size).filter { let at = (100 * size + $0) * 4; return Int(bytes[at]) > Int(bytes[at + 1]) + 50 && Int(bytes[at]) > Int(bytes[at + 2]) + 50 }.count
        }
        let ball = MeshHandle.uvSphere(radius: 1, segments: 24, rings: 12)
        let marked = try ball.setEdgeFlags(edgeIDs: ball.edges.map(\.id), setFlags: UInt32(PG_EDGE_SEAM.rawValue), clearFlags: 0).get().mesh
        let outer = try red(ball, card { $0.folds = 0 })
        XCTAssertGreaterThanOrEqual(outer, 2)
        XCTAssertEqual(try red(marked, card { $0.folds = 0 }), outer, "Marks show only when a material asks for them")
        XCTAssertEqual(try red(marked, card { ($0.folds, $0.sharpLines) = (0, true) }), outer, "A seam is no sharp edge")
        XCTAssertGreaterThan(try red(marked, card { ($0.folds, $0.seamLines) = (0, true) }), outer + 8)
        let gray = try red(marked, card { ($0.folds, $0.seamLines, $0.innerTint) = (0, true, 1) })
        XCTAssertLessThanOrEqual(gray, outer + 1, "Inner lines take the color of the surface, the outer one stays ink")
        let light = try ball.settingLineWeights(Array(repeating: 0, count: ball.cornerCount))
        XCTAssertNil(light.renderColorLayerID, "Line weight never tints the surface")
        XCTAssertEqual(try red(light, card { $0.folds = 0 }), 0, "Black takes the lines away")

        // A bar of 3 cm in a scene 40 m wide, where one pixel of the large shadow map is wider than the bar.
        let quiet = card { ($0.line, $0.innerLine) = (0, 0) }, far = MaterialResource(name: "Far")
        let shot = packet(scene([(.cube(size: [2, 2, 0.1]), .identity, quiet), (.cube(size: [0.03, 1, 0.03]), Transform(translation: [0.4, 0, 0.5]), quiet),
                                 (.cube(size: [1, 1, 1]), Transform(translation: [20, 0, -20]), far), (.cube(size: [1, 1, 1]), Transform(translation: [-20, 0, 20]), far)],
                                sun: [3, 0, 6]), from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
        let near = try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
        let traced = try MetalPathTracer(device: device).renderFrame(packet: shot, width: size, height: size,
            settings: .init(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes
        func blue(_ bytes: [UInt8]) -> Int { (0..<size).filter { let at = (120 * size + $0) * 4; return Int(bytes[at + 2]) > Int(bytes[at]) + 60 }.count }
        print("ANIME narrow shadow: working view \(blue(near)) pixels, final \(blue(traced))")
        XCTAssertGreaterThanOrEqual(blue(traced), 2)
        XCTAssertEqual(blue(near), blue(traced), accuracy: 2)
    }

    /// Haze hides lines as it hides surfaces, and flecks break up a flat color, alike in both views.
    func testHazeAndFlecks() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 240
        func both(_ haze: Double, _ edit: (inout AnimeLook) -> Void) throws -> [[UInt8]] {
            let ball = drawn("Ball", [0.5, 0.5, 0.5], .cloth) {
                ($0.tones, $0.rim, $0.gradient, $0.paper, $0.foldShade, $0.folds, $0.shadowEdge, $0.line, $0.ink) = (2, 0, 0, 0, 0, 0, -1, 3, [0, 0, 0]); edit(&$0)
            }
            var made = scene([(.uvSphere(radius: 1, segments: 96, rings: 48), .identity, ball)], sun: [0, 0, 6])
            made.environment.atmosphere = AtmosphereSettings(fogDensity: haze, fogColor: [0.5, 0.5, 0.5], fogHeightFalloff: 0, fogBaseHeight: 0,
                                                                  fogStartDistance: 0, fogMaxOpacity: 1)
            let shot = packet(made, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
            return [try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes,
                    try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 16, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes]
        }
        func row(_ bytes: [UInt8]) -> [Int] { (0..<size).map { Int(bytes[(120 * size + $0) * 4 + 1]) } }
        for (view, bytes) in zip(["live", "final"], try both(0) { _ in }) { XCTAssertLessThan(row(bytes).min()!, 60, view) }
        let lone = try both(0.25) { _ in }
        for (view, bytes) in zip(["live", "final"], lone) {
            print("ANIME haze \(view): darkest \(row(bytes)[30..<210].min()!)")
            XCTAssertEqual(row(bytes)[0], row(lone[view == "live" ? 1 : 0])[0], accuracy: 4, "Both views put haze over an empty background")
            XCTAssertGreaterThan(row(bytes)[30..<210].min()!, 110, "\(view): haze lies over the line too")
        }
        func spread(_ bytes: [UInt8]) -> Int { let middle = row(bytes)[100..<140]; return middle.max()! - middle.min()! }
        for (view, bytes) in zip(["live", "final"], try both(0) { _ in }) { XCTAssertLessThan(spread(bytes), 6, view) }
        for (view, bytes) in zip(["live", "final"], try both(0) { ($0.speckle, $0.speckleSize) = (1, 0.05) }) {
            print("ANIME flecks \(view): \(spread(bytes))")
            XCTAssertGreaterThan(spread(bytes), 25, view)
        }
    }

    /// A box on a floor gets soft dark along its foot, and the storybook look quiets colors, alike in both views.
    func testSoftShadeAndStorybook() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 240
        func both(_ contact: Double, _ look: ColorGradeLook = .neutral) throws -> [[UInt8]] {
            let part = drawn("Part", [0.7, 0.2, 0.2], .cloth) {
                ($0.tones, $0.rim, $0.gradient, $0.paper, $0.foldShade, $0.folds, $0.line, $0.shadowEdge, $0.receivedShadow, $0.bounce) = (2, 0, 0, 0, 0, 0, 0, -1, 0, 0)
                ($0.contact, $0.contactSize) = (contact, 0.4)
            }
            var made = scene([(.cube(size: [6, 0.1, 6]), .identity, part), (.cube(size: [1, 1, 1]), Transform(translation: [0, 0.55, 0]), part)], sun: [1, 6, 4])
            made.environment.postProcess.colorLook = look
            let shot = packet(made, from: [0, 2.5, 7], to: [0, 0.3, 0], lens: 60, aspect: 1)
            return [try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes,
                    try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes]
        }
        let plain = try both(0), shaded = try both(1), dark = try both(2), quiet = try both(0, .storybook)
        // The front edge of the floor, far away from the box.
        let open = try XCTUnwrap((0..<size).last { Int(plain[0][($0 * size + 120) * 4]) > Int(plain[0][($0 * size + 120) * 4 + 2]) + 40 }) - 12
        for (view, k) in [("live", 0), ("final", 1)] {
            let drops = (0..<size).map { Int(plain[k][($0 * size + 120) * 4]) - Int(shaded[k][($0 * size + 120) * 4]) }
            print("ANIME soft shade \(view): up to \(drops.max()!), in the foreground \(drops[open])")
            XCTAssertGreaterThan(drops.max()!, 15, view)
            XCTAssertLessThan(drops[open], 4, "\(view): open ground stays as it is")
            let deeper = (0..<size).map { Int(shaded[k][($0 * size + 120) * 4]) - Int(dark[k][($0 * size + 120) * 4]) }
            print("ANIME grooves \(view): up to \(deeper.max()!) darker, in the foreground \(deeper[open])")
            XCTAssertGreaterThan(deeper.max()!, 15, view)
            XCTAssertLessThan(deeper[open], 4, view)
            let at = (open * size + 120) * 4, was = plain[k], now = quiet[k]
            XCTAssertLessThan(Int(now[at]) - Int(now[at + 2]), Int(was[at]) - Int(was[at + 2]), "\(view): storybook is quieter")
        }
        let apart = zip(shaded[0], shaded[1]).filter { abs(Int($0) - Int($1)) > 12 }.count
        print("ANIME soft shade: \(apart) of \(size * size * 4) values differ between the views")
        XCTAssertLessThan(apart, size * size * 4 / 50)
        let foot = (open * size + 120) * 4
        for c in 0..<3 { XCTAssertEqual(Int(quiet[0][foot + c]), Int(quiet[1][foot + c]), accuracy: 6) }
    }

    /// A drawn card shows the color that was picked under every film curve, in both views. A realistic one keeps its curve.
    /// AgX cannot show the strongest colors at all, so it gets a little more room.
    func testDrawnColorsStayAsPicked() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 64
        func shown(_ v: Double) -> Int { Int((255 * (v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055)).rounded()) }
        for color in [SIMD3(0.89, 0.53, 0.37), SIMD3(0.75, 0.42, 0.07), SIMD3(0.45, 0.03, 0.05), SIMD3(0.9, 0.9, 0.9), SIMD3(0.97, 0.6, 0.42), SIMD3(1, 0.62, 0.45)] {
            for curve in ToneMapperMode.allCases {
                for preset in [AnimeLook.Preset.flat, .skin] {
                    let card = drawn("Card", color, preset) { ($0.gradient, $0.paper, $0.rim, $0.bounce, $0.line) = (0, 0, 0, 0, 0) }
                    var made = scene([(.cube(size: [6, 6, 0.1]), .identity, card)], sun: [0, 0, 6])
                    for (id, object) in made.objects {
                        if case .light(var light) = object.kind { light.color = [1, 1, 1]; made.objects[id]?.kind = .light(light) }
                    }
                    made.environment.postProcess.toneMapper = curve
                    let shot = packet(made, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1), at = (32 * size + 32) * 4
                    let pictures = [try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes,
                                    try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes]
                    for (view, bytes) in zip(["live", "final"], pictures) {
                        for c in 0..<3 { XCTAssertEqual(Int(bytes[at + c]), shown(color[c]), accuracy: curve == .agx ? 8 : 4, "\(view), \(curve), \(preset), \(color)") }
                    }
                }
            }
        }
    }

    /// A drawn card keeps its picked color behind clear glass too, where the film curve cannot be undone afterwards.
    func testDrawnColorsStayBehindGlass() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let tracer = try MetalPathTracer(device: device), size = 32
        func middle(glass: Bool, curve: ToneMapperMode) throws -> [Int] {
            let card = drawn("Card", [0.45, 0.2, 0.1], .flat), pane = MaterialResource(name: "Pane", baseColorFactor: .one, roughnessFactor: 0.04, transmissionFactor: 1)
            var made = scene([(.cube(size: [6, 6, 0.1]), .identity, card)] + (glass ? [(.cube(size: [6, 6, 0.05]), Transform(translation: [0, 0, 1]), pane)] : []), sun: [0, 0, 6])
            made.environment.postProcess.toneMapper = curve
            let bytes = try tracer.renderFrame(packet: packet(made, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1), width: size, height: size,
                                               settings: .init(samplesPerPixel: 128, maxBounces: 8, enableDenoiser: false)).rgba8SRGBBytes
            // The mean of the middle, because reflections on the glass are chosen by chance.
            return (0..<3).map { c in (12..<20).flatMap { y in (12..<20).map { Int(bytes[(y * size + $0) * 4 + c]) } }.reduce(0, +) / 64 }
        }
        for curve in ToneMapperMode.allCases {
            let plain = try middle(glass: false, curve: curve), seen = try middle(glass: true, curve: curve)
            print("ANIME behind glass, \(curve): \(plain) \(seen)")
            for c in 0..<3 { XCTAssertEqual(seen[c], plain[c], accuracy: 16, "\(curve)") }
        }
    }

    /// A drawn ball keeps its outline behind a pane of glass and in a mirror.
    func testLinesBehindGlassAndInMirrors() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let tracer = try MetalPathTracer(device: device), size = 160
        let ball = (MeshHandle.uvSphere(radius: 0.8, segments: 96, rings: 48), Transform.identity, drawn("Ball", [0.9, 0.75, 0.3], .cloth) { ($0.line, $0.tones) = (3, 1) })
        let wall = (MeshHandle.cube(size: [8, 8, 0.1]), Transform(translation: [0, 0, -1.5]), drawn("Wall", [0.7, 0.8, 0.9], .flat))
        /// The darkest place on the way across the edge of the ball.
        func darkest(_ parts: [(MeshHandle, Transform, MaterialResource)], from eye: SIMD3<Double>, to target: SIMD3<Double>, _ name: String) throws -> Int {
            let made = scene(parts, sun: [0, 2, 6])
            let picture = try tracer.renderFrame(packet: packet(made, from: eye, to: target, lens: 70, aspect: 1), width: size, height: size,
                                                 settings: .init(samplesPerPixel: 48, maxBounces: 8, enableDenoiser: false))
            if let folder = ProcessInfo.processInfo.environment["MACPOLY_ANIME_PICTURES"] { try picture.pngData.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")) }
            let bytes = picture.rgba8SRGBBytes
            return (0..<size / 2).map { x in Int(bytes[(size / 2 * size + x) * 4]) }.min()!
        }
        let pane = MaterialResource(name: "Pane", baseColorFactor: .one, roughnessFactor: 0.04, transmissionFactor: 1)
        let mirror = MaterialResource(name: "Mirror", baseColorFactor: .one, metallicFactor: 1, roughnessFactor: 0.01)
        let direct = try darkest([ball, wall], from: [0, 0, 7], to: .zero, "line-direct")
        let behind = try darkest([ball, wall, (.cube(size: [6, 6, 0.05]), Transform(translation: [0, 0, 1.6]), pane)], from: [0, 0, 7], to: .zero, "line-glass")
        // The camera looks away from the ball, into a mirror that shows it.
        let mirrored = try darkest([ball, wall, (.cube(size: [9, 9, 0.1]), Transform(translation: [0, 0, 6]), mirror)], from: [0, 0, 2.5], to: [0, 0, 6], "line-mirror")
        print("ANIME line: direct \(direct), behind glass \(behind), in a mirror \(mirrored)")
        XCTAssertLessThan(direct, 110)
        XCTAssertLessThan(behind, 130)
        // No mirror of the tracer is perfectly sharp, so a thin line six meters away gets softer. Without lines this is above 200.
        XCTAssertLessThan(mirrored, 175)
    }

    /// A thin plate on a wall has a line of the same strength through a short lens and through a long one from farther away.
    func testLinesAreTheSameThroughEveryLens() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device), size = 240
        let part = drawn("Part", [0.8, 0.8, 0.8], .cloth) {
            ($0.tones, $0.paper, $0.folds, $0.foldShade, $0.contact, $0.line, $0.innerLine) = (1, 0, 0, 0, 0, 3, 1)
        }
        let made = scene([(.cube(size: [6, 6, 0.1]), .identity, part), (.cube(size: [1, 1, 0.008]), Transform(translation: [0, 0, 0.054]), part)], sun: [0, 2, 6])
        /// How much ink lies on the way across the plate.
        func ink(_ away: Double, _ lens: Double) throws -> Int {
            let shot = packet(made, from: [0, 0, away], to: .zero, lens: lens, aspect: 1)
            let bytes = try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
            let row = (0..<size).map { Int(bytes[(size / 2 * size + $0) * 4]) }
            return row.map { row[5] - $0 }.reduce(0) { $0 + max($1, 0) }
        }
        let short = try ink(3, 52), long = try ink(9, 156)
        print("ANIME lens: ink \(short) with the short lens, \(long) with the long one")
        XCTAssertGreaterThan(short, 100)
        XCTAssertEqual(Double(long), Double(short), accuracy: Double(short) * 0.15)
    }

    /// Dark gaps belong into narrow grooves. A hollow that is wide compared with the reach of the shade gets no darker.
    func testDarkGapsAreNarrow() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device), size = 240
        /// How much darker the middle between two bars gets when the shade goes from 1 to 2.
        func darker(_ gap: Double) throws -> Int {
            func red(_ contact: Double) throws -> Int {
                let part = drawn("Part", [0.8, 0.5, 0.2], .hair) {
                    ($0.tones, $0.shine, $0.paper, $0.folds, $0.line, $0.gradient, $0.rim, $0.receivedShadow, $0.bounce) = (2, .none, 0, 0, 0, 0, 0, 0, 0)
                    ($0.shadowEdge, $0.contact, $0.contactSize, $0.shadow, $0.accent) = (-1, contact, 0.5, [0.62, 0.38, 0.27], [0.36, 0.19, 0.15])
                }
                let side = 1 + gap / 2
                let made = scene([(.cube(size: [6, 6, 0.1]), .identity, part), (.cube(size: [2, 6, 0.5]), Transform(translation: [-side, 0, 0.25]), part),
                                  (.cube(size: [2, 6, 0.5]), Transform(translation: [side, 0, 0.25]), part)], sun: [0, 1, 6])
                let bytes = try live.renderFrame(packet: packet(made, from: [0, 0, 9], to: .zero, lens: 90, aspect: 1), settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
                return Int(bytes[(size / 2 * size + size / 2) * 4])
            }
            return try red(1) - red(2)
        }
        let narrow = try darker(0.16), wide = try darker(0.9)
        print("ANIME gaps: \(narrow) darker in a narrow groove, \(wide) in a wide one")
        XCTAssertGreaterThan(narrow, 20)
        XCTAssertLessThan(wide, 6)
    }

    /// A golden light behind the figure gives a golden edge, a sun as well as a lamp. A light in front leaves the edge as it was.
    func testTheEdgeTakesTheColorOfTheLightBehind() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 200
        func ball(_ own: Bool, _ cloth: SIMD3<Double>) -> MaterialResource { drawn("Ball", cloth, .cloth) {
            $0.backLight = own
            ($0.paper, $0.folds, $0.gradient, $0.bounce, $0.contact, $0.line, $0.foldShade, $0.receivedShadow, $0.rim, $0.rimWidth, $0.lampLight) = (0, 0, 0, 0, 0, 0, 0, 0, 1, 0.6, 0)
        } }
        func edge(_ light: LightData?, at place: SIMD3<Double>, own: Bool = true, cloth: SIMD3<Double> = [0.3, 0.3, 0.3], final: Bool) throws -> SIMD3<Double> {
            var doc = scene([(.uvSphere(radius: 1, segments: 96, rings: 48), .identity, ball(own, cloth))], sun: [-3, 2, 6])
            for id in doc.objectOrder where doc.objects[id]?.name == "Sun" { doc.objects[id]?.kind = .light(LightData(kind: .directional, intensity: 3)) }
            if let light {
                let object = SceneObject(name: "Back", collectionID: doc.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: place, target: .zero), kind: .light(light))
                doc.objects[object.id] = object
                doc.objectOrder.append(object.id)
                doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            }
            let shot = packet(doc, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
            let bytes = final ? try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes
                : try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
            // The brightest place of the right half, a few pixels inside the outline.
            let start = size / 2 * size
            let row: [SIMD3<Double>] = (size / 2..<size).map { x in SIMD3((0..<3).map { Double(bytes[(start + x) * 4 + $0]) }) }
            guard let last = row.lastIndex(where: { ($0 - row[size / 2 - 3]).max() > 8 || ($0 - row[size / 2 - 3]).min() < -8 }), last > 12 else { XCTFail("No ball"); return .zero }
            return row[(last - 10)...(last - 2)].max { $0.sum() < $1.sum() } ?? .zero
        }
        let gold = SIMD3(1.0, 0.7, 0.2)
        for final in [false, true] {
            let name = final ? "final" : "live"
            let alone = try edge(nil, at: .zero, final: final)
            let sun = try edge(LightData(kind: .directional, color: gold, intensity: 3), at: [3, 1, -6], final: final)
            let lamp = try edge(LightData(kind: .point, color: gold, intensity: 150), at: [3, 1, -6], final: final)
            let front = try edge(LightData(kind: .directional, color: gold, intensity: 1), at: [1, 1, 6], final: final)
            let old = try edge(LightData(kind: .directional, color: gold, intensity: 3), at: [3, 1, -6], own: false, final: final)
            // On blue cloth the red channel is nearly absent. A warm backlight must still draw a gold rim.
            let navy = try edge(LightData(kind: .directional, color: gold, intensity: 3), at: [3, 1, -6],
                                cloth: [0.01, 0.025, 0.2], final: final)
            XCTAssertGreaterThan(navy.x, 100, name)
            XCTAssertGreaterThan(navy.x, navy.z, name)
            XCTAssertEqual(old.x, old.z, accuracy: 3, "\(name): switched off, the edge stays white")
            print("ANIME edge, \(name): alone \(alone), sun \(sun), lamp \(lamp), front \(front)")
            for (what, color) in [("sun", sun), ("lamp", lamp)] {
                XCTAssertLessThan(color.z, color.x * 0.75, "\(name), \(what): golden")
                XCTAssertGreaterThan(color.x, 100, "\(name), \(what): bright")
            }
            XCTAssertLessThan((alone - front).max(), 3, "\(name): a light in front changes nothing")
            XCTAssertGreaterThan((alone - front).min(), -3, "\(name): a light in front changes nothing")
        }
    }

    /// Glass is drawn after the solid things with inputs of its own. A drawn figure beside it, also one that fades, looks as it does alone.
    func testAGlassJarLeavesDrawnThingsAlone() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device), wide = 320, high = 160
        func ball(_ name: String, _ edit: (inout MaterialResource) -> Void = { _ in }) -> MaterialResource {
            var made = drawn(name, [0.7, 0.4, 0.35], .cloth) { ($0.paper, $0.line) = (0, 2) }
            edit(&made)
            return made
        }
        var glass = MaterialResource(name: "Glass")
        (glass.transmissionFactor, glass.roughnessFactor, glass.tintDepth, glass.baseColorFactor) = (1, 0, 0.5, [0.9, 0.6, 0.2, 1])
        // A small ball between the sun and each figure throws a shadow, so that a wrong shadow picture shows at once.
        func parts(_ figure: MaterialResource, jar: MaterialResource?) -> [(MeshHandle, Transform, MaterialResource)] {
            let shade = ball("Shade")
            var all: [(MeshHandle, Transform, MaterialResource)] = [
                (.uvSphere(radius: 1, segments: 64, rings: 32), Transform(translation: [-2, 0, 0]), figure),
                (.uvSphere(radius: 0.3, segments: 32, rings: 16), Transform(translation: [-2.6, 0.9, 1.4]), shade)]
            if let jar { all.insert((.uvSphere(radius: 0.8, segments: 64, rings: 32), Transform(translation: [2.4, 0, 0]), jar), at: 0) }
            return all
        }
        func half(_ parts: [(MeshHandle, Transform, MaterialResource)]) throws -> [Int] {
            let bytes = try renderer.renderFrame(packet: packet(scene(parts, sun: [-4, 5, 8]), from: [0, 0, 12], to: .zero, lens: 60, aspect: 2),
                                                 settings: RenderSettings(width: wide, height: high)).rgba8SRGBBytes
            return (0..<high).flatMap { y in (0..<wide / 2 - 8).flatMap { x in (0..<3).map { Int(bytes[(y * wide + x) * 4 + $0]) } } }
        }
        let figures = [ball("Solid"), ball("Fading") { ($0.alphaMode, $0.baseColorFactor.w) = (.blend, 0.8) }, ball("Drawn glass") { $0.transmissionFactor = 1 }]
        var pictures = [[Int]]()
        for figure in figures {
            let alone = try half(parts(figure, jar: nil)), beside = try half(parts(figure, jar: glass))
            let off = zip(alone, beside).filter { abs($0 - $1) > 2 }.count
            print("ANIME beside glass, \(figure.name): \(off) of \(alone.count) values differ")
            XCTAssertLessThan(off, alone.count / 500, "\(figure.name) changes beside glass")
            XCTAssertGreaterThan(Set(alone).count, 20, "\(figure.name) is there")
            pictures.append(beside)
        }
        XCTAssertLessThan(zip(pictures[0], pictures[2]).filter { abs($0 - $1) > 2 }.count, pictures[0].count / 500, "Drawn glass stays drawn")
    }

    /// A sleeve with eight flat sides takes shadow as one round shape. A box keeps its edges.
    func testFlatFacesTakeShadowAsOneShape() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 240
        func tiles(_ mesh: MeshHandle, round: Bool, turn: Double, final: Bool) throws -> Int {
            let part = drawn("Sleeve", [0.2, 0.5, 0.5], .cloth) {
                ($0.roundFaces, $0.paper, $0.folds, $0.gradient, $0.rim, $0.bounce, $0.contact, $0.line, $0.foldShade, $0.softness, $0.receivedShadow, $0.tones) = (round, 0, 0, 1, 0, 0, 0, 0, 0, 0.3, 0, 2)
            }
            let place = Transform(rotation: Quatd(x: 0, y: sin(turn / 2), z: 0, w: cos(turn / 2)))
            let shot = packet(scene([(mesh, place, part)], sun: [6, 1, 2]), from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
            let bytes = final ? try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes
                : try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
            // The largest step between neighbors inside the shape. Tiles give a jump, a round shape a slope.
            let start = size / 2 * size
            let row: [Int] = (0..<size).map { x in Int(bytes[(start + x) * 4 + 1]) }
            let inside = row.indices.filter { abs(row[$0] - row[2]) > 12 }
            guard let low = inside.first, let high = inside.last, high - low > 40 else { XCTFail("The sleeve is not in the picture"); return 0 }
            let steps: [Int] = ((low + 4)..<(high - 4)).map { x in abs(row[x + 1] - row[x]) }
            return steps.max() ?? 0
        }
        func flat(_ mesh: MeshHandle) throws -> MeshHandle { try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: false).get().mesh }
        let sleeve = try flat(.cylinder(radius: 1, height: 3, segments: 8)), box = try flat(.cube(size: [1.6, 3, 1.6]))
        for final in [false, true] {
            let before = try tiles(sleeve, round: false, turn: 0.2, final: final), after = try tiles(sleeve, round: true, turn: 0.2, final: final)
            let edge = try tiles(box, round: true, turn: 0.6, final: final), plain = try tiles(box, round: false, turn: 0.6, final: final)
            print("ANIME tiles, \(final ? "final" : "live"): sleeve \(before) to \(after), box \(plain) to \(edge)")
            XCTAssertGreaterThan(before, 12)
            XCTAssertLessThan(after, before / 2)
            XCTAssertEqual(edge, plain, "Steep edges stay hard")
        }
    }

    /// Hair of any color gets a shadow of its own hue: blue stays blue and red stays red, and white turns neither yellow nor brown.
    func testHairShadowsKeepTheirHue() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 160
        func hue(_ c: SIMD3<Double>) -> SIMD3<Double> { c / max(c.max(), 1) }
        for (name, color) in [("blue", SIMD3(0.034, 0.138, 0.672)), ("red", [0.434, 0.03, 0.014]), ("white", [0.807, 0.791, 0.839]), ("blond", [0.745, 0.418, 0.072])] {
            let part = drawn("Hair", color, .hair) { ($0.shine, $0.paper, $0.folds, $0.gradient, $0.rim, $0.bounce, $0.contact, $0.line, $0.tones) = (.none, 0, 0, 0, 0, 0, 0, 0, 2) }
            let shot = packet(scene([(.uvSphere(radius: 1, segments: 96, rings: 48), .identity, part)], sun: [6, 1, 2]), from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
            let views = [try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes,
                         try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes]
            func at(_ bytes: [UInt8], _ x: Int) -> SIMD3<Double> { SIMD3((0..<3).map { Double(bytes[(size / 2 * size + x) * 4 + $0]) }) }
            for (view, bytes) in zip(["live", "final"], views) {
                let light = at(bytes, 105), dark = at(bytes, 50)
                print("ANIME \(name) hair \(view): light \(light), shadow \(dark)")
                XCTAssertLessThan(dark.sum(), light.sum() * 0.95, "\(name), \(view): the shadow is darker")
                XCTAssertGreaterThan(dark.sum(), light.sum() * 0.6, "\(name), \(view): and calm")
                let a = hue(light), b = hue(dark), top = (0..<3).max { light[$0] < light[$1] }!
                if name == "white" { XCTAssertLessThan((a - b).max(), 0.12, "White stays white, \(view)") }
                else { XCTAssertEqual(dark[top], dark.max(), "\(name), \(view): the same color leads"); for c in 0..<3 where c != top { XCTAssertLessThanOrEqual(b[c], a[c] + 0.02, "\(name), \(view): the shadow is no paler") } }
            }
            for c in 0..<3 { XCTAssertEqual(at(views[0], 50)[c], at(views[1], 50)[c], accuracy: 6, name) }
        }
    }

    /// The soft shade is looked up in a pattern of pixels. None of it may show, however dark the tone is.
    func testSoftShadeHasNoDots() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device), size = 240
        for (contact, line) in [(1.0, 1.0), (1.7, 1.0), (2.0, 1.0), (1.7, 0.0), (1.7, 3.0)] {
            let part = drawn("Part", [0.9, 0.7, 0.4], .hair) {
                ($0.shine, $0.paper, $0.folds, $0.gradient, $0.rim, $0.receivedShadow, $0.bounce, $0.shadowEdge) = (.none, 0, 0, 0, 0, 0, 0, -1)
                ($0.contact, $0.contactSize, $0.line, $0.shadow, $0.accent) = (contact, 0.5, line, [0.62, 0.38, 0.27], [0.36, 0.19, 0.15])
            }
            // Everything is the same along the groove, so the picture must be too.
            let made = scene([(.cube(size: [6, 9, 0.1]), .identity, part), (.cube(size: [2, 9, 0.5]), Transform(translation: [-1.25, 0, 0.25]), part),
                              (.cube(size: [2, 9, 0.5]), Transform(translation: [1.25, 0, 0.25]), part)], sun: [0, 1, 6])
            let bytes = try live.renderFrame(packet: packet(made, from: [0, 0, 9], to: .zero, lens: 90, aspect: 1), settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
            var worst = 0
            for x in 112..<128 {
                let along = (100..<140).map { Int(bytes[($0 * size + x) * 4 + 1]) }
                worst = max(worst, along.max()! - along.min()!)
            }
            print("ANIME dots at \(contact), line \(line): \(worst)")
            XCTAssertLessThanOrEqual(worst, 2, "Contact \(contact), line \(line)")
        }
    }

    /// Broad folds get their shadows. Ripples much finer than the fold size, as in a frill, get none instead of grainy spots.
    func testFoldShadowsLeaveFrillsAlone() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device), size = 480
        /// The share of a rippled cloth that fold shadows make darker.
        func share(_ ripple: Double) throws -> Double {
            let flat = MeshHandle.plane(width: 2, depth: 2, segX: 800, segZ: 1)
            let mesh = try XCTUnwrap(flat.deformed(to: flat.vertices.map { SIMD3($0.position.x, 0.1 * ripple * sin($0.position.x * 2 * .pi / ripple), $0.position.z) }))
            func bytes(_ shade: Double) throws -> [UInt8] {
                let part = drawn("Cloth", [0.7, 0.6, 0.5], .cloth) {
                    ($0.tones, $0.paper, $0.folds, $0.line, $0.gradient, $0.rim, $0.receivedShadow, $0.bounce, $0.contact) = (2, 0, 0, 0, 0, 0, 0, 0, 0)
                    ($0.shadowEdge, $0.foldShade, $0.foldSize) = (-1, shade, 0.3)
                }
                let shot = packet(scene([(mesh, .identity, part)], sun: [0, 6, 1]), from: [0, 6, 0.6], to: .zero, lens: 110, aspect: 1)
                return try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
            }
            let plain = try bytes(0), shaded = try bytes(1), row = (size / 5..<size * 4 / 5).map { (size / 2 * size + $0) * 4 }
            return Double(row.filter { Int(plain[$0]) - Int(shaded[$0]) > 12 }.count) / Double(row.count)
        }
        let broad = try share(0.6), frill = try share(0.05)
        print("ANIME folds: \(broad) of a broad fold is darker, \(frill) of a frill")
        XCTAssertGreaterThan(broad, 0.1)
        XCTAssertLessThan(frill, 0.03)
    }

    /// The edges of a box wear off in both views, its faces and a round ball do not.
    func testWornEdges() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device), size = 240
        func both(_ mesh: MeshHandle, _ wear: Double) throws -> [[UInt8]] {
            let part = drawn("Part", [0.3, 0.16, 0.1], .wood) {
                ($0.tones, $0.paper, $0.folds, $0.line, $0.foldShade, $0.gradient, $0.rim, $0.receivedShadow, $0.bounce, $0.contact) = (2, 0, 0, 0, 0, 0, 0, 0, 0, 0)
                ($0.shadowEdge, $0.wear, $0.wearSize) = (-1, wear, 0.12)
            }
            let shot = packet(scene([(mesh, .identity, part)], sun: [2, 6, 4]), from: [3, 3, 5], to: .zero, lens: 90, aspect: 1)
            return [try live.renderFrame(packet: shot, settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes,
                    try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes]
        }
        let box = MeshHandle.cube(size: [1, 1, 1]), ball = MeshHandle.uvSphere(radius: 0.6, segments: 96, rings: 48)
        let newBox = try both(box, 0), oldBox = try both(box, 1), newBall = try both(ball, 0), oldBall = try both(ball, 1)
        for (view, k) in [("live", 0), ("final", 1)] {
            func lighter(_ a: [UInt8], _ b: [UInt8]) -> Int { stride(from: 0, to: a.count, by: 4).filter { Int(b[$0]) > Int(a[$0]) + 20 }.count }
            let edges = lighter(newBox[k], oldBox[k]), round = lighter(newBall[k], oldBall[k])
            print("ANIME wear \(view): \(edges) of \(size * size) places are lighter on the box, \(round) on the ball")
            XCTAssertGreaterThan(edges, size * size / 50, view)
            XCTAssertLessThan(edges, size * size / 10, "\(view): the faces keep their color")
            XCTAssertLessThan(round, edges / 5, "\(view): a ball has no edges")
        }
        let apart = zip(oldBox[0], oldBox[1]).filter { abs(Int($0) - Int($1)) > 20 }.count
        print("ANIME wear: \(apart) of \(size * size * 4) values differ between the views")
        XCTAssertLessThan(apart, size * size * 4 / 50)
    }

    /// The noise filter cleans the picture, and the lines come on top: in one piece, in strips, in tiles and in the color next to other layers.
    func testLinesStayWithTheNoiseFilter() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let tracer = try MetalPathTracer(device: device), size = 200
        let face = drawn("Face", [0.8, 0.6, 0.5], .cloth) { ($0.tones, $0.softness, $0.paper, $0.gradient, $0.rim, $0.line, $0.ink) = (2, 0, 0, 0, 0, 2, [1, 0, 0]) }
        let wall = MaterialResource(name: "Wall", baseColorFactor: [0.2, 0.3, 0.3, 1], roughnessFactor: 1)
        let shot = packet(scene([(.uvSphere(radius: 1, segments: 96, rings: 48), .identity, face),
                                 (.cube(size: [6, 6, 0.1]), Transform(translation: [0, 0, -2]), wall)], sun: [-3, 4, 5]), from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
        func settings(_ samples: Int, clean: Bool, layers: Bool = false) -> PathTracerSettings {
            .init(samplesPerPixel: samples, maxBounces: 2, enableDenoiser: clean, enableAOVExport: layers)
        }
        func lines(_ bytes: [UInt8]) -> Int { (0..<size * size).filter { Int(bytes[$0 * 4]) > 2 * Int(bytes[$0 * 4 + 1]) + 40 }.count }
        func lines(_ light: [SIMD4<Float>]) -> Int { light.filter { $0.x > 3 * $0.y + 0.05 }.count }
        final class Box { var linear = [SIMD4<Float>](), rgba8 = [UInt8]() }
        func large(_ rows: Int, _ across: Int, clean: Bool) throws -> Box {
            let box = Box()
            try tracer.renderLarge(packet: shot, plan: .init(width: size, height: size, rows: rows, tileWidth: across), settings: settings(8, clean: clean)) {
                box.linear += $0.linear
                box.rgba8 += $0.rgba8
            }
            return box
        }
        let plain = try tracer.renderFrame(packet: shot, width: size, height: size, settings: settings(64, clean: false)).rgba8SRGBBytes
        let clean = try tracer.renderFrame(packet: shot, width: size, height: size, settings: settings(8, clean: true)).rgba8SRGBBytes
        let wanted = lines(plain)
        XCTAssertGreaterThan(wanted, 200)
        XCTAssertEqual(lines(clean), wanted, accuracy: wanted / 10, "An ordinary picture")
        // The flat tones and their crisp edge stay as they are. The realistic wall behind them is there to be cleaned, so it does not count.
        let across = (0..<size).filter { x in let i = (size / 2 * size + x) * 4; return Int(plain[i]) > 2 * Int(plain[i + 1]) + 40 }
        let radius = Double(try XCTUnwrap(across.last) - (try XCTUnwrap(across.first))) / 2, middle = Double(size - 1) / 2
        XCTAssertGreaterThan(radius, 40)
        var onFace = 0, onLine = 0, behind = 0
        for i in 0..<size * size where (0..<3).contains(where: { abs(Int(plain[i * 4 + $0]) - Int(clean[i * 4 + $0])) > 12 }) {
            let away = simd_length(SIMD2(Double(i % size) - middle, Double(i / size) - middle))
            if away < radius - 5 { onFace += 1 } else if away < radius + 2 { onLine += 1 } else { behind += 1 }
        }
        print("ANIME filter: \(wanted) pixels of line, \(lines(clean)) with the filter, differences: face \(onFace), outline \(onLine), wall \(behind)")
        XCTAssertEqual(onFace, 0, "The filter leaves flat tones alone")
        XCTAssertLessThan(onLine, wanted / 10, "The filter leaves the outline alone")
        for filter in [true, false] {
            let one = try large(size, size, clean: filter), strips = try large(23, 41, clean: filter)
            XCTAssertEqual(lines(one.rgba8), wanted, accuracy: wanted / 10)
            XCTAssertGreaterThan(lines(one.linear), wanted / 2, "The linear picture has the lines")
            let apart = zip(one.rgba8, strips.rgba8).filter { abs(Int($0) - Int($1)) > 6 }.count
            print("ANIME strips, filter \(filter): \(apart) values differ")
            XCTAssertLessThan(apart, size * size * 4 / 1000, "Lines run on from strip to strip")
        }
        for (inColor, filter) in [(true, true), (true, false), (false, false)] {
            var light = [SIMD4<Float>](), shown = 0
            _ = try tracer.renderTiles(packet: shot, settings: settings(8, clean: filter, layers: true), plan: .init(width: size, height: size, tileSize: 64), linesInColor: inColor) { tile in
                light += tile.beauty
                shown += (0..<tile.width * tile.height).filter { Int(tile.rgba8[$0 * 4]) > 2 * Int(tile.rgba8[$0 * 4 + 1]) + 40 }.count
            }
            XCTAssertEqual(shown, wanted, accuracy: wanted / 10, "Tiles, filter \(filter)")
            if inColor { XCTAssertGreaterThan(lines(light), wanted / 2, "The color of tiles, filter \(filter)") } else { XCTAssertEqual(lines(light), 0, "Light to mix has no lines") }
        }
    }

    /// A film color of the project's own skips the lens step. The lines are there all the same.
    func testLinesStayWithAFilmColorOfItsOwn() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let tracer = try MetalPathTracer(device: device), size = 120, steps = 0..<17
        var made = scene([(.uvSphere(radius: 1, segments: 96, rings: 48), .identity,
                           drawn("Ball", [0.5, 0.5, 0.5], .cloth) { ($0.tones, $0.paper, $0.gradient, $0.rim, $0.line, $0.ink) = (1, 0, 0, 0, 2, [1, 0, 0]) })], sun: [-3, 4, 5])
        // A cube that leaves every color as it is.
        let values = steps.flatMap { b in steps.flatMap { g in steps.flatMap { r in [Float(r) / 16, Float(g) / 16, Float(b) / 16] } } }
        let cube = values.withUnsafeBytes { Data($0) }, digest = SHA256.hash(data: cube).map { String(format: "%02x", $0) }.joined()
        made.filmColor = try JSONDecoder().decode(FilmColorConfiguration.self, from: JSONSerialization.data(withJSONObject: [
            "version": 1, "workingSpace": "Linear Rec.709", "display": "sRGB", "view": "Test", "look": "", "configDigest": digest,
            "dependencyDigests": ["plain": digest], "dimension": 17, "roles": ["scene_linear": "Linear Rec.709", "data": "Non-Color"], "exposure": 0,
            "cubeDigest": digest, "cube": cube.base64EncodedString()] as [String: Any]))
        let shot = packet(made, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1)
        XCTAssertNotNil(shot.filmColor)
        let counts = try [false, true].map { clean in
            let bytes = try tracer.renderFrame(packet: shot, width: size, height: size, settings: .init(samplesPerPixel: 8, maxBounces: 2, enableDenoiser: clean)).rgba8SRGBBytes
            return (0..<size * size).filter { abs(Int(bytes[$0 * 4]) - Int(bytes[$0 * 4 + 2])) > 60 }.count
        }
        print("ANIME film color: \(counts) pixels of line without and with the filter")
        XCTAssertGreaterThan(counts[0], 100)
        XCTAssertEqual(counts[1], counts[0], accuracy: counts[0] / 10)
    }

    /// Outlines and the empty background are the same every time, whichever of two drawn materials comes first inside the program.
    func testOutlinesDoNotDependOnChance() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device), wide = 200, high = 100
        func picture(_ line: Double, _ paper: Double) throws -> [UInt8] {
            // New objects and materials get new names of their own, and with them another order.
            let parts = [("Large", 1.0, SIMD3(-1.0, 0, 0)), ("Small", 0.4, SIMD3(1.2, 0, 0))].map { name, radius, place in
                (MeshHandle.uvSphere(radius: radius, segments: 48, rings: 24), Transform(translation: place), drawn(name, [0.7, 0.4, 0.35], .cloth) { ($0.line, $0.paper) = (line, paper) })
            }
            return try renderer.renderFrame(packet: packet(scene(parts, sun: [-4, 5, 8]), from: [0, 0, 12], to: .zero, lens: 60, aspect: 2),
                                            settings: RenderSettings(width: wide, height: high)).rgba8SRGBBytes
        }
        let first = try picture(2, 0)
        for _ in 0..<7 { XCTAssertEqual(try picture(2, 0), first) }
        let bare = try picture(0, 0), grainy = try picture(0, 1)
        for y in 0..<8 { XCTAssertEqual(bare[(y * wide * 4)..<((y + 1) * wide * 4)], grainy[(y * wide * 4)..<((y + 1) * wide * 4)], "Paper stays on drawn things") }
        XCTAssertNotEqual(bare, grainy)
    }

    /// Glow makes a pane brighter than its paint, in both views alike.
    func testGlow() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        func light(_ glow: Double) throws -> [Int] {
            let made = scene([(.cube(size: [6, 6, 0.1]), .identity, drawn("Pane", [0.4, 0.2, 0.08], .flat) { $0.glow = glow })], sun: [0, 0, 6])
            let shot = packet(made, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1), at = (16 * 32 + 16) * 4
            return [Int(try OffscreenRenderer(device: device).renderFrame(packet: shot, settings: RenderSettings(width: 32, height: 32)).rgba8SRGBBytes[at]),
                    Int(try MetalPathTracer(device: device).renderFrame(packet: shot, width: 32, height: 32, settings: .init(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: false)).rgba8SRGBBytes[at])]
        }
        let plain = try light(0), glowing = try light(1)
        XCTAssertEqual(plain[0], plain[1], accuracy: 3)
        XCTAssertEqual(glowing[0], glowing[1], accuracy: 3)
        XCTAssertGreaterThan(glowing[0], plain[0] + 40)
    }

    /// A wide glow reaches as far in a small picture as in a large one, and a spread of 0 stays narrow.
    func testGlowReach() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device)
        func halo(_ spread: Double, _ size: Int) throws -> Int {
            var made = scene([(.cube(size: [1, 1, 0.1]), .identity, drawn("Pane", [0.9, 0.5, 0.2], .flat) { $0.glow = 3 })], sun: [0, 0, 6])
            made.environment.backgroundColor = SIMD3(0.01, 0.01, 0.01)
            made.environment.postProcess = PostProcessSettings(bloomEnabled: true, bloomIntensity: 1, bloomSpread: spread)
            let bytes = try live.renderFrame(packet: packet(made, from: [0, 0, 8], to: .zero, lens: 80, aspect: 1), settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
            return Int(bytes[(size / 2 * size + size * 22 / 100) * 4])
        }
        let narrow = try halo(0, 512), small = try halo(0.2, 256), large = try halo(0.2, 1024)
        print("ANIME halo: narrow \(narrow), small \(small), large \(large)")
        XCTAssertGreaterThan(large, narrow + 15)
        XCTAssertEqual(small, large, accuracy: 8)
    }

    /// A tiny face with a nose: calm shading leaves no shadow beside the nose.
    func testPictures() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["MACPOLY_ANIME_PICTURES"].map(URL.init(fileURLWithPath:)) else { throw XCTSkip("Only draws pictures") }
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let ball = MeshHandle.uvSphere(radius: 0.5, segments: 128, rings: 64), box = MeshHandle.cube(size: [1, 1, 1])
        func at(_ x: Double, _ y: Double, _ z: Double, _ s: SIMD3<Double> = .one) -> Transform { Transform(translation: [x, y, z], scale: s) }
        let skin = drawn("Face", [0.82, 0.50, 0.36], .face), hair = drawn("Hair", [0.80, 0.48, 0.13], .hair)
        let cloth = drawn("Cloth", [0.10, 0.26, 0.55], .cloth), white = drawn("White", [0.85, 0.80, 0.72], .cloth)
        let brass = drawn("Brass", [0.72, 0.42, 0.12], .metal), leather = drawn("Leather", [0.24, 0.10, 0.05], .leather)
        let ground = drawn("Ground", [0.42, 0.34, 0.20], .scenery)
        let doc = scene([(ball, at(0, 1.55, 0, [0.9, 1, 0.9]), skin), (ball, at(0, 1.5, 0.45, [0.1, 0.16, 0.14]), skin),
                         (ball, at(0, 1.72, -0.10, [1.12, 1.0, 1.05]), hair), (ball, at(0.62, 1.2, -0.05, [0.3, 0.9, 0.3]), hair),
                         (ball, at(0, 0.45, 0, [0.85, 1.3, 0.7]), cloth), (ball, at(0, 0.35, 0.18, [0.6, 1.0, 0.5]), white),
                         (box, at(0, 0.45, 0, [0.9, 0.1, 0.75]), leather), (box, at(1.35, 0.55, 0.1, [0.8, 0.5, 0.5]), brass),
                         (box, at(1.35, 0.55, 0.1, [0.3, 0.56, 0.56]), leather), (ball, at(-1.25, 0.32, 0.3, [0.64, 0.64, 0.64]), brass),
                         (ball, at(-1.7, 0.4, -0.5, [0.8, 0.8, 0.8]), leather), (box, at(0, -0.25, 0, [9, 0.1, 9]), ground)], sun: [-3, 4, 2.5])
        let shot = packet(doc, from: [0.3, 1.3, 6.5], to: [0, 0.85, 0], lens: 62, aspect: 1.6)
        try OffscreenRenderer(device: device).renderFrame(packet: shot, settings: RenderSettings(width: 1440, height: 900, samplesPerPixel: 4))
            .pngData.write(to: folder.appendingPathComponent("shapes-live.png"))
        guard environment["MACPOLY_ANIME_TRACE"] == "1" else { return }
        try MetalPathTracer(device: device).renderFrame(packet: shot, width: 480, height: 300, settings: .init(samplesPerPixel: 64, maxBounces: 4, enableDenoiser: true))
            .pngData.write(to: folder.appendingPathComponent("shapes-final.png"))
    }
}
