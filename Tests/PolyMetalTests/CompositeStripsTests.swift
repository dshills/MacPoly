@testable import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// Pictures are traced in strips and tiles, cleaned by the noise filter and lined with ink. A graph that changes nothing must show
/// exactly the normal picture, wherever the strips and tiles end.
final class CompositeStripsTests: XCTestCase {
    private let width = 97, height = 83

    /// A drawn ball and a plain one on a floor, with two light groups.
    private func scene() throws -> (scene: DocumentSnapshot, ball: ObjectID) {
        var scene = DocumentSnapshot.makeEmpty(), objects: [SceneObject] = []
        let root = scene.rootCollectionID, sphere = MeshHandle.uvSphere(radius: 0.8, segments: 48, rings: 24), slab = MeshHandle.cube()
        scene.meshes = [sphere.meshID: sphere, slab.meshID: slab]
        var drawn = MaterialResource(name: "Drawn", baseColorFactor: [0.8, 0.3, 0.3, 1])
        drawn.anime = AnimeLook(.cloth)
        let plain = MaterialResource(name: "Plain", baseColorFactor: [0.3, 0.6, 0.8, 1], roughnessFactor: 0.4)
        for material in [drawn, plain] { scene.materials[material.id] = material }
        for (name, mesh, material, place) in [("Drawn", sphere, drawn, Transform(translation: [-0.9, 0, 0])), ("Plain", sphere, plain, Transform(translation: [0.9, 0, 0])),
                                              ("Floor", slab, plain, Transform(translation: [0, -0.9, 0], scale: [8, 0.1, 8]))] {
            objects.append(SceneObject(name: name, collectionID: root, transform: place, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))))
        }
        let ball = objects[0].id
        for (name, group, place) in [("Key", "Warm", SIMD3<Double>(-2, 3, 3)), ("Fill", "Cool", [3, 2, 2])] {
            var light = LightData(kind: .point, color: group == "Warm" ? [1, 0.8, 0.6] : [0.5, 0.7, 1], intensity: 30)
            light.shaping.group = group
            objects.append(SceneObject(name: name, collectionID: root, transform: Transform(translation: place), kind: .light(light)))
        }
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 1, 5], target: .zero), kind: .camera(.init()))
        objects.append(camera)
        for object in objects { scene.objects[object.id] = object }
        scene.objectOrder = objects.map(\.id)
        scene.collections[root]?.objectIDs = objects.map(\.id)
        scene.renderSettings.activeCameraID = camera.id
        return (scene, ball)
    }

    private func packet(_ scene: DocumentSnapshot) -> RenderPacket {
        SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
    }

    func testDenoisedSilhouettesAgreeAcrossKernelsWithEvenAndOddSamples() throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.postProcess = PostProcessSettings(vignetteIntensity: 0.3, anamorphicGlare: 0.5,
                                                           chromaticAberration: 0.5, filmGrain: 0.2)
        let width = 1100, height = 70
        let packet = SceneEvaluator().evaluate(snapshot: scene, tick: 0, quality: .full, aspectRatio: Double(width) / Double(height))
        let tracer = try MetalPathTracer()
        for samples in [2, 3, 4, 5] {
            let settings = PathTracerSettings(samplesPerPixel: samples, maxBounces: 3)
            func image(quick: Bool) throws -> [UInt8] {
                tracer.usesQuickKernels = quick
                return try tracer.renderFrame(packet: packet, width: width, height: height, settings: settings).rgba8SRGBBytes
            }
            let quick = try image(quick: true), full = try image(quick: false)
            XCTAssertEqual(quick.count, width * height * 4)
            XCTAssertEqual(full.count, quick.count)
            let worst = zip(quick, full).lazy.map { abs(Int($0) - Int($1)) }.max()
            XCTAssertLessThanOrEqual(try XCTUnwrap(worst), 1, "Denoised image at \(samples) samples")
        }
    }

    func testAPictureInStripsIsTheNormalOne() throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        var (scene, ball) = try scene()
        // Lens effects read across the borders too.
        scene.environment.postProcess = PostProcessSettings(vignetteIntensity: 0.3, anamorphicGlare: 0.5, chromaticAberration: 0.5)
        let packet = packet(scene), tracing = PathTracerSettings(samplesPerPixel: 5, maxBounces: 3)
        let normal = try MetalPathTracer().renderFrame(packet: packet, width: width, height: height, settings: tracing).pngData
        let whole = try MetalPathTracer()
        whole.usesQuickKernels = false
        let full = try whole.renderFrame(packet: packet, width: width, height: height, settings: tracing).pngData
        func pixels(_ png: Data) throws -> [UInt8] { try XCTUnwrap(ColorService.decodeRGBA8(data: png, isSRGB: true)).bytes }
        let input = CompositeNode(.input(.init("Render")))
        let graph = CompositeGraph(canvas: .init(width: width, height: height), nodes: [input], links: [], outputs: [.init("Output", node: input.id)])
        let mask = CompositeMaskRequest(objects: [ball]), groups: Set = ["Combined_Warm", "Combined_Cool", "Combined_Other Light"]
        var known: LinearFilm?
        for (rows, tile) in [(nil, nil), (17, 32), (40, 29)] as [(Int?, Int?)] {
            let films = SceneFilmSource(), name = "strips of \(rows ?? 0), tiles of \(tile ?? 0)"
            (films.stripRows, films.tileSize) = (rows, tile)
            var request = FrameFilmRequest(snapshot: scene, width: width, height: height, engine: .pathTracer, tracing: tracing)
            request.packet = packet
            XCTAssertEqual(try CompositeRenderer(films: films, resolve: films).png(graph, of: request), normal, name)
            // Light groups come from tiles, and a mask is counted on its own. The picture beside them stays the same.
            (request.needs, request.masks) = (groups, [mask])
            let film = try films.film(request) { false }
            // Extra layers need another version of the kernel, which rounds a little differently. Nobody can see one step.
            let beside = try films.png(film, packet: packet, transparent: false, region: nil)
            for (what, other) in [("the quick kernels", normal), ("the full kernel", full)] {
                let steps = try zip(pixels(beside), pixels(other)).map { abs(Int($0) - Int($1)) }
                XCTAssertLessThanOrEqual(steps.max() ?? 0, 1, "\(name), extra layers against \(what)")
                print("QUICK \(name), extra layers against \(what): most \(steps.max() ?? 0) of 255, \(steps.filter { $0 > 0 }.count) of \(steps.count) values")
            }
            for pass in groups { XCTAssertNotNil(film.channels["ViewLayer.\(pass).R"], pass) }
            guard case .float(let covered)? = film.channels["ViewLayer.\(mask.pass).X"] else { return XCTFail("The mask is missing.") }
            XCTAssertGreaterThan(covered.reduce(0, +), 100, name)
            if let known {
                for (channel, plane) in known.channels { XCTAssertEqual(film.channels[channel], plane, "\(name): \(channel) shows a border") }
            } else { known = film }
        }
    }

    /// The second batch starts at sample 17. Every pass must keep averaging, while IDs keep the first hit.
    func testStridedPassesMatchIndividualSamplesAcrossBatches() throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        var scene = try scene().scene
        scene.shaderAOVs = [.init(name: "Tint", kind: .color, source: .baseColor)]
        let packet = packet(scene), tracer = try MetalPathTracer()
        func tile(start: Int, count: Int, stride: Int) throws -> PathTraceTile {
            let settings = PathTracerSettings(samplesPerPixel: count, maxBounces: 3, enableDenoiser: false, enableAOVExport: true)
            let plan = PathTraceTilePlan(width: width, height: height, cropX: 66, cropY: 31, cropWidth: 22, cropHeight: 22, sampleStart: start)
            var result: PathTraceTile?
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan, linesInColor: false, sampleStride: stride) { result = $0 }
            return try XCTUnwrap(result)
        }
        let batch = try tile(start: 1, count: 10, stride: 2)
        let singles = try (0..<10).map { try tile(start: 1 + 2 * $0, count: 1, stride: 1) }
        for name in ["Direct", "Combined_Warm", "Combined_Cool", "Combined_Other Light", "Tint"] {
            let actual = try XCTUnwrap(batch.passes[name])
            let samples = try singles.map { try XCTUnwrap($0.passes[name]) }
            let errors = actual.indices.map { pixel in
                let mean = samples.reduce(SIMD4<Float>.zero) { $0 + $1[pixel] } / Float(samples.count)
                return simd_reduce_max(abs(actual[pixel] - mean))
            }
            XCTAssertLessThanOrEqual(try XCTUnwrap(errors.max()), 0.00001, name)
        }
        for name in ["ObjectID", "MaterialID"] {
            let ids = try XCTUnwrap(batch.passes[name]), first = try XCTUnwrap(singles[0].passes[name])
            XCTAssertTrue(zip(ids, first).allSatisfy { $0.x.bitPattern == $1.x.bitPattern }, name)
        }
    }

    /// A region laid over the whole picture. Without the noise filter it is the same to the last bit. The filter measures its brightness on a
    /// small version for a region, because the rest of the picture is never traced, so there the difference is measured.
    func testARegionLaidOverTheWholePictureShowsNoStep() throws {
        guard MetalPathTracer.isSupported() else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        let made = try scene(), packet = packet(made.scene), region = FilmRegion(x: 21, y: 18, width: 52, height: 43), films = SceneFilmSource()
        for (samples, denoise) in [(4, false), (4, true), (16, true), (64, true)] {
            var request = FrameFilmRequest(snapshot: made.scene, width: width, height: height, engine: .pathTracer,
                                           tracing: PathTracerSettings(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: denoise))
            request.packet = packet
            func pixels(_ region: FilmRegion?) throws -> [UInt8] {
                request.region = region
                let png = try films.png(films.film(request) { false }, packet: packet, transparent: false, region: region)
                return try XCTUnwrap(ColorService.decodeRGBA8(data: png, isSRGB: true)).bytes
            }
            let whole = try pixels(nil), part = try pixels(region)
            var steps = [Int](), signed = 0
            for y in region.y..<(region.y + region.height) {
                for x in region.x..<(region.x + region.width) {
                    for c in 0..<3 {
                        let i = (y * width + x) * 4 + c, step = Int(part[i]) - Int(whole[i])
                        steps.append(abs(step))
                        signed += step
                    }
                }
            }
            let most = steps.max() ?? 0, changed = steps.filter { $0 > 0 }.count, mean = Double(signed) / Double(steps.count)
            print("REGION DIFFERENCE \(samples) samples, filter \(denoise): most \(most) of 255, \(changed) of \(steps.count) values, mean \(mean)")
            // Two of 255 steps in soft places, without a lighter or darker side, cannot be seen. Without the filter nothing differs.
            XCTAssertLessThanOrEqual(most, denoise ? 2 : 0, "\(samples) samples, filter \(denoise)")
            XCTAssertLessThan(abs(mean), 0.1, "\(samples) samples: the region is lighter or darker")
        }
    }

    func testLinesOfDrawnMaterialsAreInBothKindsOfPicture() throws {
        let made = try scene(), packet = packet(made.scene), films = SceneFilmSource()
        var bare = made.scene
        for id in bare.materials.keys { bare.materials[id]?.anime?.line = 0 }
        for samples in [1, 4] {
            var request = FrameFilmRequest(snapshot: made.scene, width: width, height: height)
            (request.packet, request.samplesPerPixel) = (packet, samples)
            let settings = RenderSettings(width: width, height: height, samplesPerPixel: samples), normal = try OffscreenRenderer().renderFrame(packet: packet, settings: settings)
            let film = try films.film(request) { false }
            XCTAssertEqual(try films.png(film, packet: packet, transparent: false, region: nil), normal.pngData, "Quick, \(samples) samples")
            XCTAssertNotEqual(normal.pngData, try OffscreenRenderer().renderFrame(packet: self.packet(bare), settings: settings).pngData, "The scene must show lines")
        }
        guard MetalPathTracer.isSupported() else { return }
        // Without the filter, and with a single sample, other steps make the picture.
        for tracing in [PathTracerSettings(samplesPerPixel: 4, maxBounces: 2, enableDenoiser: false), PathTracerSettings(samplesPerPixel: 1, maxBounces: 2)] {
            var request = FrameFilmRequest(snapshot: made.scene, width: width, height: height, engine: .pathTracer, tracing: tracing)
            request.packet = packet
            let film = try films.film(request) { false }
            XCTAssertEqual(try films.png(film, packet: packet, transparent: false, region: nil),
                           try MetalPathTracer().renderFrame(packet: packet, width: width, height: height, settings: tracing).pngData, "\(tracing.samplesPerPixel) samples")
        }
    }
}
