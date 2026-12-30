import XCTest
import Metal
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class SurfaceMapMetalTests: XCTestCase {
    func testSkinDetailWithUVAndRealSizeNormals() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Metal RT required") }
        let tracer = try MetalPathTracer(device: device), raster = try OffscreenRenderer(device: device)
        let mesh = try quad(), normal = try image(195, 128, 236)
        for sized in [false, true] {
            func frame(_ detail: Double) throws -> (Data, Float) {
                var mat = MaterialResource(name: "Detail", metallicFactor: 0, normalTexture: .init(imageID: normal.id),
                                           subsurfaceFactor: 0.45)
                if sized { mat.realSize = RealSize(meters: 1) }
                try mat.setSkin(radiusMM: nil, mask: nil, detail: detail)
                let shot = packet(mesh, mat, [normal], lit: true)
                let preview = try raster.renderFrame(packet: shot, settings: RenderSettings(width: 64, height: 64))
                let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 1, enableDenoiser: false)
                let pt = try tracer.cleanedPlanes(packet: shot, width: 32, height: 32, settings: settings,
                                                  transparentBackground: false, isCancelled: { false })
                return (Data(preview.rgba8SRGBBytes), pt.beauty[16*32+16].x)
            }
            let a = try frame(0), b = try frame(1)
            XCTAssertNotEqual(a.0, b.0)
            XCTAssertNotEqual(a.1, b.1, accuracy: 0.001)
        }
    }

    func testSkinWedgeAndOpenSurface() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Metal RT required") }
        let tracer = try MetalPathTracer(device: device)
        let face: [SIMD3<Double>] = [[-0.02,-0.02,0],[0.02,-0.02,0],[0.02,0.02,0],[-0.02,0.02,0]]
        let back = face.map { $0 - SIMD3(0, 0, $0.x < 0 ? 0.0003 : 0.013) }
        let wedge = try MeshHandle.buildFromRaw(positions: face + back, faceCornerCounts: [4,4,4,4,4,4],
            faceVertexIndices: [0,1,2,3, 7,6,5,4, 4,5,1,0, 5,6,2,1, 6,7,3,2, 7,4,0,3],
            cornerUVs: Array(repeating: .zero, count: 24)).get().mesh
        let sheet = try MeshHandle.buildFromRaw(positions: face, faceCornerCounts: [4],
            faceVertexIndices: [0,1,2,3], cornerUVs: Array(repeating: .zero, count: 4)).get().mesh
        let black = try image(0, 255, 0)
        func samples(open: Bool = false, blocker: Bool = false, masked: Bool = false,
                     radius: Double = 2.4, strength: Double = 0.8, quick: Bool = true) throws -> (Float, Float, Float) {
            var doc = DocumentSnapshot.makeEmpty(name: "Backlight")
            let mesh = open ? sheet : wedge
            var mat = MaterialResource(name: "Ear", baseColorFactor: .one, metallicFactor: 0, roughnessFactor: 0.6,
                                       subsurfaceFactor: strength)
            if masked {
                doc.images[black.id] = black
                mat.metallicRoughnessTexture = .init(imageID: black.id)
            }
            try mat.setSkin(radiusMM: [radius, 0.95, 0.5], mask: masked, detail: 1)
            doc.materials[mat.id] = mat
            func add(_ kind: ObjectKind, _ transform: Transform = .identity) -> ObjectID {
                let obj = SceneObject(name: "Item", collectionID: doc.rootCollectionID, transform: transform, kind: kind)
                doc.objects[obj.id] = obj
                doc.objectOrder.append(obj.id)
                doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
                return obj.id
            }
            doc.meshes[mesh.meshID] = mesh
            _ = add(.mesh(.init(meshID: mesh.meshID, materialSlots: [mat.id])))
            if blocker {
                // An unattached piece with the same material cannot act as the open sheet's exit.
                let block = MeshHandle.cube(size: [0.05, 0.05, 0.001])
                doc.meshes[block.meshID] = block
                _ = add(.mesh(.init(meshID: block.meshID, materialSlots: [mat.id])),
                        Transform(translation: [0, 0, open ? -0.002 : -0.015]))
            }
            _ = add(.light(LightData(kind: .directional, intensity: 3, castsShadows: true)),
                    CameraMath.cameraWorldTransform(eye: [0,0,-1], target: .zero))
            doc.renderSettings.activeCameraID = add(.camera(.init(projection: .orthographic(width: 0.038))),
                CameraMath.cameraWorldTransform(eye: [0,0,1], target: .zero))
            doc.environment = .init(backgroundColor: .zero, ambientIntensity: 0)
            let scene = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
            tracer.usesQuickKernels = quick
            let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 2, enableDenoiser: false)
            let pixels = try tracer.cleanedPlanes(packet: scene, width: 32, height: 32, settings: settings,
                                                  transparentBackground: false, isCancelled: { false }).beauty
            func mean(_ x: Int) -> SIMD4<Float> {
                var total = SIMD4<Float>.zero
                for y in 8..<24 { total += pixels[32 * y + x] }
                return total / 16
            }
            let thin = mean(2), thick = mean(29)
            return (thin.x, thin.y, thick.x)
        }
        // Isolate the change due to scattering. Even with a dark background,
        // reflected light from the default world can reach the visible surface.
        let reference = try samples(strength: 0)
        func scatter(_ v: (Float, Float, Float)) -> (Float, Float, Float) {
            (v.0 - reference.0, v.1 - reference.1, v.2 - reference.2)
        }
        let a = scatter(try samples()), b = scatter(try samples(quick: false))
        print("Skin wedge, thin red / green / thick red", a, b)
        XCTAssertGreaterThan(a.0, 0.01)
        XCTAssertGreaterThan(a.0, a.1 * 2)
        XCTAssertGreaterThan(a.0, a.2 * 10)
        XCTAssertEqual(a.0, b.0, accuracy: a.0 * 0.05)
        XCTAssertGreaterThan(scatter(try samples(radius: 6)).2, a.2)
        for off in [try samples(open: true), try samples(open: true, blocker: true),
                    try samples(blocker: true), try samples(masked: true)] {
            let delta = scatter(off)
            XCTAssertLessThan(max(abs(delta.0), abs(delta.1), abs(delta.2)), a.0 * 0.01)
        }
    }

    func testReusableEdgeFinishKeepsTheExistingColorInput() throws {
        let source = ShaderNodeKind.rgb.fresh(), output = ShaderNodeKind.principledOutput.fresh()
        var graph = ShaderNodeGraph(nodes: [source, output], links: [
            .init(fromNodeID: source.id, fromSocket: "Color", toNodeID: output.id, toSocket: "BaseColor")
        ])
        let finish = ShaderNodeGraph.EdgeFinish(tint: [0.04, 0.78, 0.66, 1], ior: 1.8)
        graph.addEdgeFinish(finish)
        graph.addEdgeFinish(finish)
        try graph.validateNodes()
        XCTAssertEqual(graph.nodes.count, 4)
        XCTAssertEqual(graph.links.first { $0.fromNodeID == source.id }?.toSocket, "ColorA")
        let reopened = try JSONDecoder().decode(ShaderNodeGraph.self, from: JSONEncoder().encode(graph))
        XCTAssertEqual(reopened.edgeFinish, finish)
        var other = ShaderNodeGraph(nodes: [ShaderNodeKind.principledOutput.fresh()])
        let unused = ShaderNodeKind.noiseTexture.fresh()
        graph.nodes.append(unused)
        try other.reuseColorNodes(from: graph)
        XCTAssertEqual(other.edgeFinish, finish)
        XCTAssertEqual(other.nodes.count, 4)
        XCTAssertFalse(other.nodes.contains { $0.kind == .noiseTexture })
        try other.validateNodes()
        XCTAssertTrue(Set(graph.nodes.map(\.id)).isDisjoint(with: other.nodes.map(\.id)))
        let mix = try XCTUnwrap(other.nodes.firstIndex { $0.kind == .mixColor })
        other.nodes[mix].parameters["mode"] = .string("multiply")
        XCTAssertNil(other.edgeFinish)
        XCTAssertEqual(graph.edgeFinish, finish)
    }

    func testFresnelMixChangesWithViewingAngle() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var graph = ShaderNodeGraph(nodes: [ShaderNodeKind.principledOutput.fresh()])
        graph.addEdgeFinish(.init(tint: [1, 0, 0, 1]))
        let material = MaterialResource(name: "Ruby", baseColorFactor: [0, 0, 0, 1], shaderGraph: graph)
        let renderer = try OffscreenRenderer(device: device)
        func sample(_ z: Double) throws -> SIMD4<Float> {
            let mesh = try MeshHandle.buildFromRaw(
                positions: [SIMD3(-0.25, -1, -z), SIMD3(0.25, -1, z), SIMD3(0.25, 1, z), SIMD3(-0.25, 1, -z)],
                faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                cornerUVs: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]).get().mesh
            let scene = packet(mesh, material, [])
            let preview = try renderer.renderDiagnosticLinear(packet: scene, width: 64, height: 64, mode: .unlitBaseColor)[32 * 64 + 32]
            let plan = PathTraceTilePlan(width: 32, height: 32, tileSize: 32)
            let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
            func check(_ tile: PathTraceTile) {
                XCTAssertEqual(tile.albedo[16 * 32 + 16].x, preview.x, accuracy: 0.015)
            }
            _ = try CPUPathTracer().renderTiles(packet: scene, settings: settings, plan: plan, consume: check)
            if device.supportsRaytracing {
                _ = try MetalPathTracer(device: device).renderTiles(packet: scene, settings: settings, plan: plan, consume: check)
            }
            return preview
        }
        XCTAssertEqual(try sample(0).x, 0, accuracy: 0.01)
        let grazing = try sample(1)
        XCTAssertEqual(grazing.x, pow(1 - 1 / sqrt(Float(17)), 5), accuracy: 0.015)
        XCTAssertEqual(grazing.y, 0, accuracy: 0.01)
    }

    func testCPUCheckpointFollowsRepaintedMapAndUDIMButIgnoresUnboundImages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mesh = try quad()
        let layer = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Tiles" }).id
        var base = try image(255, 0, 0), other = try image(0, 255, 0), unused = try image(0, 0, 255)
        let binding = TextureBinding(imageID: base.id, uvLayerID: layer,
                                     udimTiles: [1002: other.id, 1011: base.id, 1012: other.id])
        let material = MaterialResource(baseColorFactor: .one, baseColorTexture: binding)
        let plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16, sourceIdentity: "stable")
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false)
        func check(reused: Int = 0, line: UInt = #line) throws -> [SIMD4<Float>] {
            let shot = packet(mesh, material, [base, other, unused], lit: true)
            var cached = [SIMD4<Float>](), fresh = [SIMD4<Float>]()
            let result = try CPUPathTracer().renderTiles(packet: shot, settings: settings, plan: plan,
                                                           checkpointDirectory: folder) { cached += $0.beauty }
            _ = try CPUPathTracer().renderTiles(packet: shot, settings: settings, plan: plan) { fresh += $0.beauty }
            XCTAssertEqual(result.resumedTiles, reused, line: line)
            XCTAssertTrue(cached == fresh, "Repainted image did not reach the checkpoint", line: line)
            return fresh
        }
        func repaint(_ old: PolyCore.ImageResource, with patch: PolyCore.ImageResource) -> PolyCore.ImageResource {
            .init(id: old.id, name: old.name, format: old.format, width: old.width,
                  height: old.height, encodedBytes: patch.encodedBytes)
        }
        let first = try check()
        unused = repaint(unused, with: base)
        XCTAssertTrue(try check(reused: 1) == first)
        base = repaint(base, with: try image(0, 0, 255))
        let second = try check()
        XCTAssertFalse(first == second)
        other = repaint(other, with: try image(255, 255, 0))
        XCTAssertFalse(try check() == second)
    }

    func testPaintPreviewUpdatesOnlyChangedUDIMAndLeavesCacheUntouched() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let cache = try GPUResourceCache(device: device)
        let base = try image(0,0,255, size: 32)
        let other = try image(0,0,255, size: 32)
        let binding = TextureBinding(imageID: base.id, udimTiles: [1002: other.id])
        let scene = try packet(quad(), MaterialResource(baseColorTexture: binding), [base,other])
        let stroke = try TilePaintStroke(binding: binding, images: scene.images)
        let original = try XCTUnwrap(cache.maps(scene))
        XCTAssertEqual(original.texture(.base).arrayLength, 1)
        let initialUpload = cache.stats().textureUploadBytes
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let preview = try SurfaceMaps(packet: scene, cache: cache, painting: stroke.imageIDs, commandBuffer: command)
        let texture = preview.texture(.base)
        XCTAssertEqual(texture.arrayLength, 2)
        try stroke.paint(to: SIMD2(1 + 9.5/32, 15.5/32),
                         brush: .init(color: SIMD4(1,0,0,1), radiusPixels: 0.5, strength: 1))
        try preview.updatePaint(stroke.takePreviewRegions(), cache: cache, commandBuffer: command)
        XCTAssertEqual(cache.stats().textureUploadBytes - initialUpload, 4)
        let pixels = try XCTUnwrap(device.makeBuffer(length: 768, options: .storageModeShared))
        let blit = try XCTUnwrap(command.makeBlitCommandEncoder())
        for (i, pair) in [(texture, 0), (texture, 1), (original.texture(.base), 0)].enumerated() {
            blit.copy(from: pair.0, sourceSlice: pair.1, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 9, y: 15, z: 0),
                      sourceSize: MTLSize(width: 1, height: 1, depth: 1), to: pixels, destinationOffset: 256*i,
                      destinationBytesPerRow: 256, destinationBytesPerImage: 256)
        }
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        let data = pixels.contents().assumingMemoryBound(to: UInt8.self)
        func pixel(_ i: Int) -> [UInt8] { Array(UnsafeBufferPointer(start: data + 256*i, count: 4)) }
        XCTAssertEqual(pixel(0), [0,0,255,255])
        XCTAssertEqual(pixel(1), [255,0,0,255])
        XCTAssertEqual(pixel(2), [0,0,255,255])
        XCTAssertTrue(cache.maps(scene) === original)
    }


    func testMixedResolutionPaintExpandsOnMetalWithExactSRGBBytes() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cache = try GPUResourceCache(device: device)
        let width = 127, height = 93
        let pixels = Array(repeating: SIMD4<UInt8>(0, 0, 255, 255), count: width * height).withUnsafeBytes { Array($0) }
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: width, height: height, transparentBackground: true)
        let large = PolyCore.ImageResource(name: "Large", format: .png, width: width, height: height, encodedBytes: png)
        let small = try image(0, 0, 255, size: 31)
        let binding = TextureBinding(imageID: large.id, udimTiles: [1002: small.id])
        let scene = try packet(quad(), MaterialResource(baseColorTexture: binding), [large, small])
        let stroke = try TilePaintStroke(binding: TextureBinding(imageID: small.id), images: scene.images)
        let command = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        let preview = try SurfaceMaps(packet: scene, cache: cache, painting: stroke.imageIDs, commandBuffer: command)
        let texture = preview.texture(.base)
        var expected = pixels, sourceBytes = 0
        let before = cache.stats().textureUploadBytes
        for uv in [SIMD2<Float>(0.4, 0.6), SIMD2<Float>(0.96, 0.82)] {
            try stroke.paint(to: uv, brush: .init(color: SIMD4(0.91, 0.38, 0.13, 1), radiusPixels: 6, strength: 0.75))
            let regions = try stroke.takePreviewRegions()
            for region in regions {
                sourceBytes += region.bytes.count
                let r = region.scaled(to: texture)
                for j in 0..<r.height {
                    let start = ((r.y + j) * width + r.x) * 4
                    expected.replaceSubrange(start..<(start + r.width * 4), with: r.bytes[(j * r.width * 4)..<((j + 1) * r.width * 4)])
                }
            }
            try preview.updatePaint(regions, cache: cache, commandBuffer: command)
        }
        XCTAssertGreaterThan(sourceBytes, 0)
        XCTAssertFalse(expected == pixels)
        if device.supportsFamily(.apple4) {
            XCTAssertEqual(cache.stats().textureUploadBytes - before, UInt64(sourceBytes))
        }
        let read = try XCTUnwrap(device.makeBuffer(length: pixels.count, options: .storageModeShared))
        let blit = try XCTUnwrap(command.makeBlitCommandEncoder())
        blit.copy(from: texture, sourceSlice: 1, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: width, height: height, depth: 1), to: read, destinationOffset: 0,
                  destinationBytesPerRow: width * 4, destinationBytesPerImage: pixels.count)
        blit.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertEqual(command.status, .completed)
        let shown = UnsafeBufferPointer(start: read.contents().assumingMemoryBound(to: UInt8.self), count: pixels.count)
        XCTAssertTrue(shown.elementsEqual(expected))
    }

    private func quad(offset: Float = 0) throws -> MeshHandle {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [SIMD3(-1, -1, 0), SIMD3(1, -1, 0), SIMD3(1, 1, 0), SIMD3(-1, 1, 0)],
            faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
            cornerUVs: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]).get().mesh
        return try mesh.addingUVLayer(name: "Tiles", coordinates: [
            SIMD2(offset, 2), SIMD2(offset+2, 2), SIMD2(offset+2, 0), SIMD2(offset, 0)])
    }

    private func image(_ r: UInt8, _ g: UInt8, _ b: UInt8, size: Int = 8) throws -> PolyCore.ImageResource {
        let pixels = Array(repeating: SIMD4(r,g,b,255), count: size * size).withUnsafeBytes { Array($0) }
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: size, height: size, transparentBackground: true)
        return PolyCore.ImageResource(name: "Patch", format: .png, width: size, height: size, encodedBytes: png)
    }

    private func packet(_ mesh: MeshHandle, _ material: MaterialResource, _ images: [PolyCore.ImageResource], reflected: Bool = false, lit: Bool = false, lamp power: Double = 2, sky: Double = 0.6) -> RenderPacket {
        let root = CollectionID()
        let host = SceneObject(name: "Quad", collectionID: root, transform: Transform(scale: SIMD3(reflected ? -1 : 1, 1, 1)), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3(0, 0, 3), target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 2))))
        var scene = DocumentSnapshot(rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [host.id, camera.id])],
            objects: [host.id: host, camera.id: camera], objectOrder: [host.id, camera.id],
            meshes: [mesh.meshID: mesh], materials: [material.id: material],
            images: Dictionary(uniqueKeysWithValues: images.map { ($0.id, $0) }))
        if lit {
            let lamp = SceneObject(name: "Lamp", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [1, 1.5, 3], target: .zero),
                                   kind: .light(LightData(kind: .directional, intensity: power)))
            scene.objects[lamp.id] = lamp
            scene.objectOrder.append(lamp.id)
            scene.collections[root]?.objectIDs.append(lamp.id)
            scene.environment.ambientIntensity = sky
        }
        return SceneEvaluator().evaluate(snapshot: scene, aspectRatio: 1)
    }

    /// Painted shade, such as the dark between scales, holds back light from the surroundings by that much. Sun, lamps and glow shine on it in full.
    func testPaintedShadeDimsOnlyTheSurroundings() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let tracer = try MetalPathTracer(device: device), mesh = try quad(), shade = try image(51, 255, 255)
        let plan = PathTraceTilePlan(width: 24, height: 24, tileSize: 24)
        func mean(_ painted: Bool, strength: Double = 1, lamp: Double, sky: Double, glow: Double = 0, metal: Double = 0, processor: Bool) throws -> SIMD3<Double> {
            let material = MaterialResource(baseColorFactor: [0.7, 0.5, 0.3, 1], metallicFactor: metal, roughnessFactor: 0.6, occlusionStrength: strength,
                                            emissiveFactor: [glow, glow, glow], occlusionTexture: painted ? TextureBinding(imageID: shade.id) : nil)
            let shot = packet(mesh, material, [shade], lit: true, lamp: lamp, sky: sky)
            var sum = SIMD3<Double>.zero, count = 0.0
            let add: (PathTraceTile) throws -> Void = { tile in for p in tile.beauty { sum += SIMD3(Double(p.x), Double(p.y), Double(p.z)); count += 1 } }
            let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 3, enableDenoiser: false)
            if processor { _ = try CPUPathTracer().renderTiles(packet: shot, settings: settings, plan: plan, consume: add) }
            else { _ = try tracer.renderTiles(packet: shot, settings: settings, plan: plan, consume: add) }
            return sum / count
        }
        for processor in [false, true] {
            let name = processor ? "processor" : "graphics chip"
            // `own` leaves out the surroundings, which keep a little light on the graphics chip even at zero.
            func compare(_ what: String, _ share: Double, strength: Double = 1, lamp: Double, sky: Double, glow: Double = 0, metal: Double = 0, own: Bool = false) throws {
                var plain = try mean(false, lamp: lamp, sky: sky, glow: glow, metal: metal, processor: processor)
                var shaded = try mean(true, strength: strength, lamp: lamp, sky: sky, glow: glow, metal: metal, processor: processor)
                if own {
                    plain -= try mean(false, lamp: 0, sky: sky, metal: metal, processor: processor)
                    shaded -= try mean(true, strength: strength, lamp: 0, sky: sky, metal: metal, processor: processor)
                }
                print("SHADE \(name), \(what): \(plain) \(shaded)")
                for c in 0..<3 {
                    XCTAssertGreaterThan(plain[c], 0.001, "\(name), \(what)")
                    XCTAssertEqual(shaded[c] / plain[c], share, accuracy: 0.01, "\(name), \(what)")
                }
            }
            try compare("sun", 1, lamp: 2, sky: 0, own: true)
            try compare("glow", 1, lamp: 0, sky: 0, glow: 0.4, own: true)
            try compare("sky", 0.2, lamp: 0, sky: 0.6)
            try compare("sky at half strength", 0.6, strength: 0.5, lamp: 0, sky: 0.6)
            try compare("sky on metal", 0.2, lamp: 0, sky: 0.6, metal: 1)
        }
    }

    private func tiled(offset: Float = 0, missing: Bool = false, emission: Bool = false, size: Int = 8) throws -> RenderPacket {
        let mesh = try quad(offset: offset)
        let tiles = try [image(255,0,0, size: size), image(0,255,0, size: size), image(0,0,255, size: size), image(255,255,0, size: size)]
        let layer = try XCTUnwrap(mesh.uvLayers.first(where: { $0.name == "Tiles" })).id
        var table = [1002: tiles[1].id, 1011: tiles[2].id, 1012: tiles[3].id]
        if missing { table.removeValue(forKey: 1012) }
        let map = TextureBinding(imageID: tiles[0].id, uvLayerID: layer, udimTiles: table)
        let primary = TextureBinding(imageID: tiles[0].id, udimTiles: table)
        let material = MaterialResource(
            baseColorFactor: emission ? SIMD4(0, 0, 0, 1) : .one, metallicFactor: 1, roughnessFactor: 1,
            emissiveFactor: emission ? .one : .zero, baseColorTexture: map, metallicRoughnessTexture: map,
            occlusionTexture: primary, emissiveTexture: emission ? map : nil)
        return packet(mesh, material, tiles)
    }

    func testStudioPipelineMatchesOpaqueCutoutAndKeepsMaterialEffects() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cache = try GPUResourceCache(device: device)
        let renderer = try OffscreenRenderer()
        let mesh = try quad()
        let map = try image(128, 128, 255)
        var mat = MaterialResource(baseColorTexture: .init(imageID: map.id))
        mat.doubleSided = true
        func supportsStudio() throws -> Bool {
            try SurfaceMaps(packet: packet(mesh, mat, [map]), cache: cache).supportsStudioLighting
        }
        func draw(_ reflected: Bool) throws -> [UInt8] {
            try renderer.renderRGBA8SRGB(packet: packet(mesh, mat, [map], reflected: reflected),
                                         width: 64, height: 64, shadingMode: .solid)
        }
        for reflected in [false, true] {
            mat.alphaMode = .opaque
            XCTAssertTrue(try supportsStudio())
            let optimized = try draw(reflected)
            mat.alphaMode = .mask(cutoff: 0.5)
            XCTAssertFalse(try supportsStudio())
            XCTAssertEqual(optimized, try draw(reflected))
        }
        mat.alphaMode = .blend
        XCTAssertFalse(try supportsStudio())
        mat.alphaMode = .opaque
        mat.normalTexture = .init(imageID: map.id)
        XCTAssertFalse(try supportsStudio())
        mat.normalTexture = nil
        mat.surfacePattern = .woodGrain
        XCTAssertFalse(try supportsStudio())
    }

    /// The shader for plain materials leaves parts out. A material that uses one of them must not get it.
    /// The red of a gloss picture shades only when the same picture is set as the shade picture. Final pictures and other programs read it like that too.
    func testGlossPictureDoesNotShadeByItself() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device), mesh = try quad()
        let dark = try image(51, 153, 0), light = try image(255, 153, 0)
        func mean(_ gloss: PolyCore.ImageResource, shade: Bool) throws -> SIMD3<Double> {
            let binding = TextureBinding(imageID: gloss.id)
            let material = MaterialResource(baseColorFactor: [0.7, 0.5, 0.3, 1], metallicFactor: 1, roughnessFactor: 1,
                                            metallicRoughnessTexture: binding, occlusionTexture: shade ? binding : nil)
            let pixels = try live.renderDiagnosticLinear(packet: packet(mesh, material, [gloss], lit: true, lamp: 0), width: 24, height: 24, mode: .none)
            return pixels.reduce(SIMD3<Double>.zero) { $0 + SIMD3(Double($1.x), Double($1.y), Double($1.z)) } / Double(pixels.count)
        }
        let bright = try mean(light, shade: false), red = try mean(dark, shade: false), shaded = try mean(dark, shade: true)
        for c in 0..<3 {
            XCTAssertGreaterThan(bright[c], 0.001)
            XCTAssertEqual(red[c] / bright[c], 1, accuracy: 0.001)
            XCTAssertEqual(shaded[c] / bright[c], 0.2, accuracy: 0.01)
        }
    }

    func testEveryOptionalPartNeedsTheFullShader() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let cache = try GPUResourceCache(device: device)
        func isPlain(_ layout: SIMD4<Float> = .zero, _ edit: (inout MaterialResource) -> Void = { _ in }) -> Bool {
            var material = MaterialResource(name: "One"), maps = SurfaceMapUniforms()
            edit(&material)
            maps.closure = layout
            return SurfaceBinding(material: material, layout: maps, cache: cache).isPlain
        }
        XCTAssertTrue(isPlain())
        XCTAssertTrue(isPlain { $0.metallicFactor = 1; $0.transmissionFactor = 1; $0.iridescenceFactor = 1; $0.emissiveFactor = .one })
        XCTAssertFalse(isPlain { $0.clearcoatFactor = 0.1 })
        XCTAssertFalse(isPlain { $0.sheenColor = [0, 0, 0.1] })
        XCTAssertFalse(isPlain { $0.subsurfaceFactor = 0.1 })
        XCTAssertFalse(isPlain { $0.surfacePattern = .marble })
        XCTAssertFalse(isPlain { $0.bakedLight = BakedLight(texture: TextureBinding(imageID: ImageID()), strength: 1) })
        XCTAssertFalse(isPlain([0.1, 0, 0, 0]), "Stretched highlights")
        XCTAssertFalse(isPlain([0, 0, 0, 1]), "A real size")
    }

    func testPlainAndFullShadersDrawTheSame() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer()
        for (metal, glass, film) in [(0.0, 0.0, 0.0), (1, 0, 0), (0, 0.7, 0), (0.5, 0, 0.8)] {
            // A clear coat below the shader's own limit shows nothing, but takes the full shader.
            let pictures = try [0, 5e-6].map { coat in
                var scene = DocumentSnapshot.makeDefault()
                var material = MaterialResource(name: "One", baseColorFactor: [0.7, 0.4, 0.2, 1], metallicFactor: metal, roughnessFactor: 0.35)
                (material.transmissionFactor, material.iridescenceFactor, material.clearcoatFactor) = (glass, film, coat)
                scene.materials[material.id] = material
                for (id, object) in scene.objects {
                    guard case .mesh(var mesh) = object.kind else { continue }
                    mesh.materialSlots = [material.id]
                    scene.objects[id]?.kind = .mesh(mesh)
                }
                scene.calibratedLighting = true
                let panel = SceneObject(name: "Panel", collectionID: scene.rootCollectionID,
                    transform: CameraMath.cameraWorldTransform(eye: [2, 3, 3], target: .zero),
                    kind: .light(LightData(kind: .area(width: 2, height: 1), intensity: 200)))
                scene.objects[panel.id] = panel
                scene.objectOrder.append(panel.id)
                scene.collections[scene.rootCollectionID]?.objectIDs.append(panel.id)
                return try renderer.renderFrame(packet: SceneEvaluator().evaluate(snapshot: scene, aspectRatio: 1),
                                                settings: RenderSettings(width: 128, height: 128)).rgba8SRGBBytes
            }
            XCTAssertGreaterThan(Set(pictures[0]).count, 40, "There is a picture.")
            XCTAssertLessThanOrEqual(zip(pictures[0], pictures[1]).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1, "metal \(metal), glass \(glass), film \(film)")
        }
    }

    func testSurfaceCoverageAndColorService() throws {
        XCTAssertEqual(MemoryLayout<SurfaceMapUniforms>.stride, 160)
        XCTAssertEqual(MemoryLayout<PTMaterial>.stride, 304)
        for byte in 0...255 {
            XCTAssertEqual(ColorService.linearToSRGB8(ColorService.sRGBToLinear(Float(byte) / 255)), UInt8(byte))
        }
        XCTAssertEqual(ColorService.sRGBToLinear(0.5), 0.214041, accuracy: 0.000001)
        XCTAssertEqual(SurfacePreflight.tileNumber(SIMD2(9.999, 99.999)), 2000)
        XCTAssertNil(SurfacePreflight.tileNumber(SIMD2(10, 0)))
        XCTAssertNil(SurfacePreflight.tileNumber(SIMD2(-1, 1)))
        XCTAssertNil(SurfacePreflight.tileNumber(SIMD2(.nan, 1)))
        XCTAssertFalse(try tiled().diagnostics.contains { $0.code.hasPrefix("MATERIAL_") })
        XCTAssertTrue(try tiled(missing: true).diagnostics.contains {
            $0.code == "MATERIAL_UDIM_MISSING" && $0.message.contains("1012")
        })
        XCTAssertTrue(try tiled(offset: 10).diagnostics.contains { $0.code == "MATERIAL_UDIM_OUTSIDE" })
        let patch = try image(255,255,255)
        let mat = MaterialResource(baseColorTexture: .init(imageID: patch.id, uvLayerID: 77))
        XCTAssertTrue(try packet(quad(), mat, [patch]).diagnostics.contains { $0.code == "MATERIAL_UV_MISSING" })
    }

    func testRasterTilesAndIndependentUVLayers() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let scene = try tiled(size: 2048)
        let values = try renderer.renderDiagnosticLinear(packet: scene, width: 64, height: 64, mode: .unlitBaseColor)
        XCTAssertEqual(values[16*64+16], SIMD4(1,0,0,1))
        XCTAssertEqual(values[16*64+48], SIMD4(0,1,0,1))
        XCTAssertEqual(values[48*64+16], SIMD4(0,0,1,1))
        XCTAssertEqual(values[48*64+48], SIMD4(1,1,0,1))
        let data = try renderer.renderDiagnosticLinear(packet: scene, width: 64, height: 64, mode: .unlitLinearData)
        // AO uses the primary layer (red throughout). Roughness and metal
        // use the second set and must vary independently across all tiles.
        XCTAssertEqual(data[16*64+48], SIMD4(1,1,0,1))
        XCTAssertEqual(data[48*64+16], SIMD4(1,0,1,1))
        let missing = try renderer.renderDiagnosticLinear(packet: tiled(missing: true), width: 64, height: 64, mode: .unlitBaseColor)
        XCTAssertEqual(missing[48*64+48], SIMD4(1,0,1,1))
        XCTAssertTrue(renderer.cache.surfaceDiagnostics.contains { $0.contains("1012") })
        let outside = try renderer.renderDiagnosticLinear(packet: tiled(offset: 10), width: 64, height: 64, mode: .unlitBaseColor)
        XCTAssertEqual(outside[16*64+16], SIMD4(1,0,1,1), "U = 10 must never wrap to tile 1011")
    }

    func testSecondaryNormalsWithOffsetCollinearAndNarrowUVs() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let normal = try image(215, 128, 215)
        let size = 97
        let square: [SIMD2<Float>] = [[0,0], [1,0], [1,1], [0,1]]
        func render(_ uv: [SIMD2<Float>], shift: SIMD2<Double>) throws -> [SIMD4<Float>] {
            let positions = square.map { corner -> SIMD3<Double> in
                let p = (SIMD2<Double>(corner) + shift / Double(size)) * 2 - 1
                return [p.x, p.y, 0]
            }
            let mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: [4],
                faceVertexIndices: [0,1,2,3], cornerUVs: square).get().mesh.addingUVLayer(name: "Detail", coordinates: uv)
            let secondary = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Detail" }).id
            XCTAssertNotEqual(secondary, mesh.renderUVLayerID)
            let material = MaterialResource(normalTexture: .init(imageID: normal.id, uvLayerID: secondary))
            return try renderer.renderDiagnosticLinear(packet: packet(mesh, material, [normal]), width: size,
                                                       height: size, mode: .worldNormals)
        }

        // A mirrored island over two million times wider than tall. Its
        // small V coordinates still resolve the sign across adjacent pixels.
        let narrow = square.map { SIMD2(-$0.x / 32, $0.y / 67_108_864) }
        let thin = try render(narrow, shift: .zero)
        XCTAssertEqual(thin[size * (size / 2) + size / 2].x * 2 - 1, -0.707, accuracy: 0.015)

        // U and V are dyadic at the vertices. Their determinant in unit-square
        // coordinates is width / 32, exactly zero for the offset line.
        for width: Float in [0, 1.0 / 4096, -1.0 / 4096] {
            let uv = square.map { point -> SIMD2<Float> in
                let u = (point.x + 0.5 * point.y) / 32
                return [u, 0.5 * u + 0.25 + width * point.y]
            }
            // A collapsed layer must keep the primary +X tangent. Otherwise
            // solve for dP/dU from the vertex UVs, including reversed winding.
            let tangent: SIMD2<Float> = width == 0 ? [1,0]
                : simd_normalize(SIMD2(1.0 / 128 + width, -1.0 / 64) / width)
            let expected = tangent / Float(2).squareRoot()
            let a = try render(uv, shift: .zero)
            let b = try render(uv, shift: [0.25, 0.125])
            var worst: Float = 0, change: Float = 0
            for y in 8..<(size - 8) {
                for x in 8..<(size - 8) {
                    let i = y * size + x
                    let p = SIMD2(a[i].x, a[i].y) * 2 - 1
                    let q = SIMD2(b[i].x, b[i].y) * 2 - 1
                    worst = max(worst, simd_distance(p, expected), simd_distance(q, expected))
                    change = max(change, simd_distance(p, q))
                }
            }
            print("Secondary UV width", width, "maximum XY error", worst, "maximum shift delta", change)
            XCTAssertLessThan(worst, 0.015, "Secondary UV width \(width)")
            XCTAssertLessThan(change, 0.005, "Subpixel motion at UV width \(width)")
        }
    }

    func testSecondaryNormalMapHandednessOnReflectedObject() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let mesh = try quad()
        let secondary = try XCTUnwrap(mesh.uvLayers.first(where: { $0.name == "Tiles" })).id
        let flipped = try mesh.replacingUVLayer(secondary, coordinates: [SIMD2(1,1), SIMD2(0,1), SIMD2(0,0), SIMD2(1,0)])
        let normal = try image(215,128,215)
        let material = MaterialResource(normalTexture: .init(imageID: normal.id, uvLayerID: secondary))
        for reflected in [false, true] {
            let scene = packet(flipped, material, [normal], reflected: reflected)
            let normals = try renderer.renderDiagnosticLinear(packet: scene, width: 64, height: 64, mode: .worldNormals)
            let encoded = normals[32 * 64 + 32]
            XCTAssertEqual(encoded.x * 2 - 1, reflected ? 0.707 : -0.707, accuracy: 0.015)
            XCTAssertEqual(encoded.z * 2 - 1, 0.707, accuracy: 0.015)
        }
    }

    func testPathTracerUsesPerBindingEmissiveTiles() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let tracer = try MetalPathTracer(device: device)
        let frame = try tracer.renderFrame(packet: tiled(emission: true), width: 64, height: 64,
            settings: .init(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false), transparentBackground: true)
        let colors = [[true,false,false], [false,true,false], [false,false,true], [true,true,false]]
        for (i, color) in colors.enumerated() {
            let p = ((16 + 32 * (i / 2)) * 64 + 16 + 32 * (i % 2)) * 4
            for channel in 0..<3 {
                XCTAssertEqual(frame.rgba8SRGBBytes[p + channel] > 128, color[channel], "Tile \(i) channel \(channel)")
            }
        }
    }

    /// Both views draw an image that runs past its edges like a larger image that is already laid out that way.
    func testBothViewsFollowHowAnImageGoesOnPastItsEdges() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device)
        let plain = try quad()
        let layer = try XCTUnwrap(plain.uvLayers.first(where: { $0.name == "Tiles" })).id
        let mesh = try plain.replacingUVLayer(layer, coordinates: [SIMD2(-1, 2), SIMD2(2, 2), SIMD2(2, -1), SIMD2(-1, -1)])
        let small = 8, large = 24
        func texel(_ role: MapRole, _ x: Int, _ y: Int) -> SIMD4<UInt8> {
            let a = UInt8(20 + 30 * x), b = UInt8(20 + 30 * y)
            if role == .occlusion { return SIMD4(repeating: UInt8(15 + 14 * x + 14 * y)) }
            return role == .normal ? SIMD4(UInt8(86 + 12 * x), UInt8(86 + 12 * y), 230, 255) : SIMD4(a, b, UInt8(230 - 25 * x), x + 2 * y > 9 ? 255 : 0)
        }
        func at(_ i: Int, _ wrap: SamplerWrap) -> Int {
            let i = i - small, inside = (i + small) % small
            switch wrap {
            case .repeat: return inside
            case .clampToEdge: return min(max(i, 0), small - 1)
            case .mirroredRepeat: return (0..<small).contains(i) ? i : small - 1 - inside
            }
        }
        func picture(_ size: Int, _ value: (Int, Int) -> SIMD4<UInt8>) throws -> PolyCore.ImageResource {
            let pixels = (0..<size * size).map { value($0 % size, $0 / size) }.withUnsafeBytes { Array($0) }
            let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: size, height: size, transparentBackground: true)
            return PolyCore.ImageResource(name: "Edges", format: .png, width: size, height: size, encodedBytes: png)
        }
        func draw(_ role: MapRole, cutout: Bool, _ image: PolyCore.ImageResource, _ binding: TextureBinding) throws -> [[UInt8]] {
            var material = MaterialResource(metallicFactor: role == .combined ? 1 : 0, roughnessFactor: role == .combined ? 1 : 0.5)
            switch role {
            case .base: material.baseColorTexture = binding
            case .normal: material.normalTexture = binding
            case .combined: material.metallicRoughnessTexture = binding
            case .occlusion: material.occlusionTexture = binding
            default:
                (material.emissiveTexture, material.emissiveFactor, material.baseColorFactor) = (binding, .one, [0, 0, 0, 1])
            }
            if cutout { material.alphaMode = .mask(cutoff: 0.5) } else if role == .base { material.alphaMode = .opaque }
            let scene = packet(mesh, material, [image], lit: true)
            return try [live.renderFrame(packet: scene, settings: .init(width: 72, height: 72, samplesPerPixel: 1, transparentBackground: true)).rgba8SRGBBytes,
                        tracer.renderFrame(packet: scene, width: 72, height: 72, settings: .init(samplesPerPixel: 16, maxBounces: 2, enableDenoiser: false),
                                           transparentBackground: true).rgba8SRGBBytes]
        }
        /// The mean difference away from the rim, where the large image itself repeats.
        func apart(_ a: [UInt8], _ b: [UInt8]) -> Double {
            var sum = 0
            for y in 4..<68 { for x in 4..<68 { for c in 0..<4 { sum += abs(Int(a[(y * 72 + x) * 4 + c]) - Int(b[(y * 72 + x) * 4 + c])) } } }
            return Double(sum) / Double(64 * 64 * 4)
        }
        let ways: [(SamplerWrap, SamplerWrap)] = [(.repeat, .repeat), (.clampToEdge, .clampToEdge), (.mirroredRepeat, .mirroredRepeat), (.clampToEdge, .mirroredRepeat), (.repeat, .clampToEdge)]
        for (role, cutout) in [(MapRole.emission, false), (.base, false), (.base, true), (.normal, false), (.combined, false), (.occlusion, false)] {
            let one = try picture(small) { texel(role, $0, $1) }
            let repeated = try draw(role, cutout: cutout, one, TextureBinding(imageID: one.id, uvLayerID: layer))
            for (s, t) in ways {
                for filter in role == .emission ? [SamplerFilter.linear, .nearest] : [.linear] {
                    let laidOut = try picture(large) { texel(role, at($0, s), at($1, t)) }
                    let expected = try draw(role, cutout: cutout, laidOut, TextureBinding(imageID: laidOut.id, minFilter: filter, magFilter: filter))
                    let drawn = try draw(role, cutout: cutout, one, TextureBinding(imageID: one.id, wrapS: s, wrapT: t, minFilter: filter, magFilter: filter, uvLayerID: layer))
                    for (view, name) in ["live", "final"].enumerated() {
                        let off = apart(drawn[view], expected[view]), before = apart(repeated[view], expected[view])
                        print("EDGES \(role) \(cutout ? "cutout " : "")\(s) \(t) \(filter) \(name): \(off), repeated \(before)")
                        XCTAssertLessThan(off, 0.6, "\(role) \(s) \(t) \(filter) in the \(name) view")
                        if (s, t) != (.repeat, .repeat) { XCTAssertGreaterThan(before, 2 * off, "\(role) \(s) \(t): the setting must show in the \(name) view") }
                    }
                }
            }
        }
    }

    private func pattern(_ count: Double, axis: MaterialOp = .x, mapped: Bool = false, twoAxes: Bool = false) -> MaterialResource {
        let graph = MaterialProgram(nodes: [
            .init("uv", .uv), .init("u", axis, inputs: ["vector":"uv"]),
            .init("v", .y, inputs: ["vector":"uv"]),
            .init("stretch", .constant, value: .vec3([-1.5, 0.75, 1])),
            .init("offset", .constant, value: .vec3([-0.22, -0.14, 0.025])),
            .init("map", .mapping, inputs: ["vector":"uv","scale":"stretch","offset":"offset"]),
            .init("scale", .constant, value: .float(count)),
            .init("tile", .checker, inputs: ["vector":mapped ? "map" : "uv","scale":"scale"]),
            .init("ink", .constant, value: .color([0.1,0.3,0.9,1])),
            .init("gold", .constant, value: .color([1,0.32,0.04,1])),
            .init("color", .ramp, inputs: ["a":"ink","b":"gold","factor":"tile"]),
            .init("one", .constant, value: .float(1)),
            .init("out", .principled, inputs: ["color":"color","metallic":"u","roughness":twoAxes ? "v" : "tile","opacity":"one"])
        ], output: "out")
        return MaterialResource(shaderGraph: .init(program: graph))
    }

    func testAdaptiveLiveChecksMatchIndependentBakes() throws {
        var gradient = pattern(8)
        let nodes = try XCTUnwrap(gradient.shaderGraph?.program?.nodes)
        let color = try XCTUnwrap(nodes.firstIndex { $0.id == "color" })
        let output = try XCTUnwrap(nodes.firstIndex { $0.id == "out" })
        gradient.shaderGraph?.program?.nodes[color].inputs["factor"] = "u"
        gradient.shaderGraph?.program?.nodes[output].inputs["roughness"] = "u"
        for (material, size) in [(gradient, 128), (pattern(8), 128), (pattern(96), 480), (pattern(-18, axis: .y, mapped: true), 256),
                                 (pattern(96, twoAxes: true), 128)] {
            let preview = try ShaderGraphCompiler.previewMaterial(material, images: [:])
            XCTAssertEqual(preview.side, size)
            let full = try ShaderGraphCompiler.bakeMaterial(material, images: [:], width: size, height: size)
            XCTAssertEqual(preview.textures.baseColorPNG, full.baseColorPNG)
            XCTAssertEqual(preview.textures.metallicRoughnessPNG, full.metallicRoughnessPNG)
        }
    }

    func testFinePreviewsEvictByPixelBudget() throws {
        let cache = LiveMaterialMaps()
        func resolve(_ cells: Double) throws -> ImageID {
            let input = pattern(cells)
            let maps = try XCTUnwrap(cache.resolve(input, ir: MaterialIR.compile(material: input), images: [:]))
            XCTAssertEqual(maps.base.width, 512)
            return maps.base.id
        }
        let first = try resolve(64)
        _ = try resolve(128)
        XCTAssertEqual(try resolve(64), first)
        _ = try resolve(256)
        XCTAssertNotEqual(try resolve(64), first)
    }

    func testLiveMaterialCacheTracksImagesGraphAndBake() throws {
        let cache = LiveMaterialMaps()
        var input = try image(255, 0, 0, size: 4)
        var graph = MaterialPreset.metal.graph()
        graph.program?.nodes[0] = .init("base", .imageColor, inputs: ["vector": "uv"],
                                       texture: .init(imageID: input.id))
        var material = MaterialResource(shaderGraph: graph)
        func resolve() throws -> LiveMaterialMaps.Pair? {
            try cache.resolve(material, ir: MaterialIR.compile(material: material), images: [input.id: input])
        }
        let red = try XCTUnwrap(resolve())
        XCTAssertEqual(try resolve()?.base.id, red.base.id)
        let blue = try image(0, 0, 255, size: 4)
        input = .init(id: input.id, name: input.name, format: .png, width: 4, height: 4,
                      encodedBytes: blue.encodedBytes)
        let changed = try XCTUnwrap(resolve())
        XCTAssertNotEqual(changed.base.sha256, red.base.sha256)
        material.shaderGraph?.program?.groups[0].nodes[1].value = .float(0.5)
        XCTAssertNotEqual(try resolve()?.combined.sha256, changed.combined.sha256)
        material.shaderGraph?.program?.baked = true
        XCTAssertNil(try resolve())
        material.shaderGraph = MaterialPreset.metal.graph()
        XCTAssertNil(try resolve(), "Unused UV nodes must not create maps")
    }

    func testUVGraphReachesPortableAndMetalAlbedo() throws {
        var graph = MaterialPreset.metal.graph()
        graph.program?.nodes += [
            .init("blue", .constant, value: .color([0.02, 0.1, 1, 1])),
            .init("print", .ramp, inputs: ["a":"base", "b":"blue", "factor":"gradient"])
        ]
        let surface = try XCTUnwrap(graph.program?.nodes.firstIndex { $0.id == "surface" })
        graph.program?.nodes[surface].inputs["color"] = "print"
        let scene = try packet(quad(), MaterialResource(shaderGraph: graph), [])
        let plan = PathTraceTilePlan(width: 32, height: 32, tileSize: 32)
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        func check(_ tile: PathTraceTile) {
            XCTAssertGreaterThan(tile.albedo[16 * 32 + 4].x, 0.65)
            XCTAssertGreaterThan(tile.albedo[16 * 32 + 28].z, 0.75)
        }
        _ = try CPUPathTracer().renderTiles(packet: scene, settings: settings, plan: plan, consume: check)
        if let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing {
            let tracer = try MetalPathTracer(device: device)
            _ = try tracer.renderTiles(packet: scene, settings: settings, plan: plan, consume: check)
        }
    }

    func testTypedClosuresAndContinuousAlpha() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device)
        let mesh = try quad()
        var alpha = MaterialResource(alphaMode: .blend, shaderGraph: MaterialPreset.continuous.graph())
        let output = try renderer.renderFrame(packet: packet(mesh, alpha, []),
            settings: .init(width: 64, height: 64, samplesPerPixel: 1, transparentBackground: true))
        // The unbaked graph must already vary across the surface.
        for x in 1..<63 {
            let actual = Int(output.rgba8SRGBBytes[(32 * 64 + x) * 4 + 3])
            XCTAssertEqual(actual, 4 * x + 2, accuracy: 2)
        }
        XCTAssertNil(alpha.baseColorTexture)
        XCTAssertEqual(alpha.shaderGraph?.program?.baked, false)
        let baked = try ShaderGraphCompiler.bakeMaterial(alpha, images: [:], width: 64, height: 8)
        let base = PolyCore.ImageResource(name: "Alpha", format: .png, width: 64, height: 8, encodedBytes: baked.baseColorPNG)
        let data = PolyCore.ImageResource(name: "Roughness", format: .png, width: 64, height: 8, encodedBytes: baked.metallicRoughnessPNG)
        alpha.baseColorTexture = .init(imageID: base.id)
        alpha.metallicRoughnessTexture = .init(imageID: data.id)
        alpha.shaderGraph?.program?.baked = true
        let ramp = try renderer.renderFrame(packet: packet(mesh, alpha, [base, data]),
            settings: .init(width: 64, height: 64, samplesPerPixel: 1, transparentBackground: true))
        for x in 0..<64 {
            let actual = Int(ramp.rgba8SRGBBytes[(32 * 64 + x) * 4 + 3])
            XCTAssertEqual(actual, 4 * x + 2, accuracy: 1)
        }
        for (index, preset) in [MaterialPreset.anisotropy, .volume, .hair].enumerated() {
            let mat = MaterialResource(shaderGraph: preset.graph())
            let maps = try XCTUnwrap(renderer.cache.maps(packet(mesh, mat, [])))
            let layout = try XCTUnwrap(maps.layouts.values.first)
            XCTAssertEqual(layout.closure[index], 0.64, accuracy: 0.0001)
        }
    }
}
