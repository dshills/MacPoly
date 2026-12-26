import CoreGraphics
import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyJobs
@testable import PolyMetal
import PolyStorage
import simd
import XCTest

private typealias Fixture = CompositeFixture

final class CompositeSourceTests: XCTestCase {
    private func plane(_ film: LinearFilm, _ name: String) throws -> [Float] {
        guard case .float(let values)? = film.channels[name] else { throw CompositeError("No \(name)") }
        return values
    }

    private func message(_ work: () throws -> some Any) -> String {
        do { _ = try work(); return "" } catch { return error.localizedDescription }
    }

    func testBothEnginesMeasureTheSameDistances() throws {
        let scene = DocumentSnapshot.makeDefault()
        var request = FrameFilmRequest(snapshot: scene, camera: scene.renderSettings.activeCameraID, width: 80, height: 60, needs: ["Depth"])
        let films = SceneFilmSource()
        for samples in [1, 4] {
            request.samplesPerPixel = samples
            let quick = try plane(films.film(request) { false }, "ViewLayer.Depth.Z")
            // The camera is sqrt(61) from the middle of a cube whose near corner is about 1.7 closer.
            let middle = quick[30 * 80 + 40]
            XCTAssertGreaterThan(middle, 5.9)
            XCTAssertLessThan(middle, 7)
            XCTAssertEqual(quick[0], 0)
            guard MetalPathTracer.isSupported() else { continue }
            var traced = request
            traced.engine = .pathTracer
            traced.tracing = .init(samplesPerPixel: 16, maxBounces: 1, enableDenoiser: false)
            let distance = try plane(films.film(traced) { false }, "ViewLayer.Depth.Z")
            XCTAssertEqual(distance[30 * 80 + 40], middle, accuracy: 0.03)
            // Edges must not be pulled to the camera by samples that hit nothing.
            for value in distance + quick where value > 0 { XCTAssertGreaterThan(value, 5.5) }
        }
    }

    func testMasksCoverWhatTheObjectCovers() throws {
        try Fixture.needsTracing()
        let made = try Fixture.panel()
        for (engine, kind, id) in [(RenderEngineKind.raster, CompositeEffectKind.objectMask, made.panel.rawValue), (.pathTracer, .materialMask, made.material.rawValue)] {
            var effect = CompositeEffect(kind)
            effect.targets = [id]
            let node = CompositeNode(.effect(effect))
            let graph = CompositeGraph(canvas: .init(width: 50, height: 50), nodes: [node], links: [], outputs: [.init("Output", node: node.id)])
            let resolution = try graph.resolution(for: graph.canvas)
            let masks = resolution.requirements.reduce(into: Set<CompositeMaskRequest>()) { $0.formUnion($1.masks) }
            var request = FrameFilmRequest(snapshot: made.scene, camera: made.camera, width: 50, height: 50, engine: engine, masks: masks)
            request.tracing = .init(samplesPerPixel: 1, maxBounces: 1)
            let film = try SceneFilmSource().film(request) { false }
            let mask = try plane(film, "ViewLayer.\(try XCTUnwrap(masks.first).pass).X")
            // 12.5 pixels for each meter, so 12.5 by 25 pixels, and some pixels are covered in part.
            XCTAssertEqual(mask.reduce(0, +), 312.5, accuracy: 8)
            XCTAssertEqual(mask[25 * 50 + 25], 1, accuracy: 1e-5)
            XCTAssertEqual(mask[0], 0)
            XCTAssertTrue(mask.contains { $0 > 0.1 && $0 < 0.9 })
            XCTAssertGreaterThanOrEqual(MetalPathTracer.coverageSamples, 8)
        }
    }

    func testFrameOffsetReadsAnotherFrame() throws {
        let engine = try Fixture.quick.get()
        var made = try Fixture.panel(moves: true)
        let clip = try XCTUnwrap(made.scene.renderSettings.activeClipID.flatMap { made.scene.clips[$0] })
        let earlier = try Fixture.render(made.scene, engine, tick: clip.tick(atFrame: 1))
        let now = try Fixture.render(made.scene, engine, tick: clip.tick(atFrame: 2))
        XCTAssertNotEqual(earlier, now)
        for (offset, frame) in [(-1, 2), (1, 0)] {
            made.scene.compositeGraph = Fixture.graph(reference: .init("Render", frameOffset: offset))
            XCTAssertEqual(try Fixture.render(made.scene, CompositedFrameBackend(wrapping: engine), tick: clip.tick(atFrame: frame)), earlier)
        }
        // A delivery may have another rate than the clip.
        var request = FrameFilmRequest(snapshot: made.scene, tick: try RationalRate(24000, 1001).ticks(at: 7), width: 64, height: 48)
        request.rate = try RationalRate(24000, 1001)
        XCTAssertEqual(request.frame, 7)
        XCTAssertEqual(request.tick(offset: -3), request.rate?.ticks(at: 4))
        XCTAssertEqual(request.tick(offset: .max), request.tick)
    }

    func testOtherCamerasAndMissingThings() throws {
        let engine = try Fixture.quick.get(), composited = CompositedFrameBackend(wrapping: engine)
        var made = try Fixture.panel()
        let far = SceneObject(name: "Far", collectionID: made.scene.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [0.7, 0, 5], target: [0.7, 0, 0]),
                              kind: .camera(.init(projection: .orthographic(width: 8))))
        made.scene.objects[far.id] = far
        made.scene.objectOrder.append(far.id)
        made.scene.collections[made.scene.rootCollectionID]?.objectIDs.append(far.id)
        var other = made.scene
        other.renderSettings.activeCameraID = far.id
        let expected = try Fixture.render(other, engine)
        XCTAssertNotEqual(expected, try Fixture.render(made.scene, engine))
        made.scene.compositeGraph = Fixture.graph(source: .render(scene: nil, layer: nil, camera: far.id))
        XCTAssertEqual(try Fixture.render(made.scene, composited), expected)

        for (source, word) in [(CompositeSource.render(scene: nil, layer: nil, camera: ObjectID()), "camera"), (.render(scene: nil, layer: nil, camera: made.panel), "camera"),
                               (.render(scene: SceneID(), layer: nil, camera: nil), "scene"), (.render(scene: nil, layer: ViewLayerID(), camera: nil), "layer"),
                               (.picture(ImageID()), "picture")] {
            made.scene.compositeGraph = Fixture.graph(source: source)
            let text = message { try Fixture.render(made.scene, composited) }
            XCTAssertTrue(text.contains(word) && text.contains("Choose another"), text)
        }
        made.scene.compositeGraph = Fixture.graph(reference: .init("Unknown"))
        XCTAssertTrue(message { try Fixture.render(made.scene, composited) }.contains("Unknown"))
        made.scene.compositeGraph = Fixture.graph(reference: .init("Render", pass: "Normal"))
        XCTAssertTrue(message { try Fixture.render(made.scene, composited) }.contains("Needs Realistic"))
        made.scene.compositeGraph = Fixture.graph()
        made.scene.compositeGraph?.outputs = []
        XCTAssertFalse(message { try Fixture.render(made.scene, composited) }.isEmpty)
    }

    func testNoMoreThanEightRenders() throws {
        let engine = try Fixture.quick.get(), composited = CompositedFrameBackend(wrapping: engine)
        var scene = try Fixture.panel(moves: true).scene
        for count in [8, 9] {
            let inputs = (0..<count).map { CompositeNode(.input(.init("Render", frameOffset: -$0))) }
            let overs = (1..<count).map { _ in CompositeNode(.over) }
            var links = [NodeLink]()
            var last = inputs[0]
            for (i, over) in overs.enumerated() {
                links += [last.link(to: over, port: "Front"), inputs[i + 1].link(to: over, port: "Back")]
                last = over
            }
            scene.compositeGraph = CompositeGraph(canvas: .init(width: 64, height: 48), nodes: inputs + overs, links: links, outputs: [.init("Output", node: last.id)])
            scene.compositeGraph?.isActive = true
            let text = message { try Fixture.render(scene, composited, tick: TimeClock.frameToTicks(frame: 9, fps: 24)) }
            XCTAssertEqual(text.contains("needs 9 renders"), count == 9, text)
            if count == 8 { XCTAssertEqual(text, "") }
        }
    }

    func testCustomPassesReachTheGraph() throws {
        try Fixture.needsTracing()
        var made = try Fixture.panel(emission: .zero)
        made.scene.materials[made.material]?.baseColorFactor = [0.25, 0.5, 0.75, 1]
        made.scene.shaderAOVs = [ShaderAOV(name: "Paint", kind: .color, source: .baseColor, materialID: made.material)]
        var request = FrameFilmRequest(snapshot: made.scene, camera: made.camera, width: 64, height: 48, engine: .pathTracer,
                                       tracing: .init(samplesPerPixel: 2, maxBounces: 1, enableDenoiser: false), needs: ["Paint"])
        let film = try SceneFilmSource().film(request) { false }
        XCTAssertEqual(try plane(film, "ViewLayer.Paint.G")[24 * 64 + 32], 0.5, accuracy: 1e-3)
        request.needs = ["Nothing"]
        XCTAssertTrue(message { try SceneFilmSource().film(request) { false } }.contains("no pass called ‘Nothing’"))

        let backend = CompositedFrameBackend(wrapping: try PathTracedFrameRenderBackend(settings: request.tracing))
        made.scene.compositeGraph = Fixture.graph(reference: .init("Render", pass: "Paint"))
        let pixel = try Fixture.pixels(Fixture.render(made.scene, backend))[24 * 64 + 32]
        XCTAssertGreaterThan(pixel.z, pixel.y)
        XCTAssertGreaterThan(pixel.y, pixel.x)
        XCTAssertGreaterThan(pixel.x, 20)
    }

    func testPicturesFitIntoTheCanvas() throws {
        var bytes = [UInt8]()
        for y in 0..<4 { for x in 0..<8 { bytes += [UInt8(x * 30), UInt8(y * 60), 200, 255] } }
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: 8, height: 4, transparentBackground: false)
        var image = ImageResource(name: "Plate", format: .png, width: 8, height: 4, encodedBytes: png)
        var scene = DocumentSnapshot.makeDefault()
        scene.images[image.id] = image
        let exact = try CompositeIO.film(picture: image.id, of: scene, width: 8, height: 4)
        XCTAssertEqual(exact, try CompositeIO.image(png))
        let square = try CompositeIO.film(picture: image.id, of: scene, width: 32, height: 32)
        let alpha = try plane(square, "ViewLayer.Combined.A"), blue = try plane(square, "ViewLayer.Combined.B")
        XCTAssertEqual(alpha[7 * 32 + 5], 0)
        XCTAssertEqual(alpha[24 * 32 + 5], 0)
        for y in 8..<24 { for x in 0..<32 {
            XCTAssertEqual(alpha[y * 32 + x], 1, accuracy: 1e-5)
            XCTAssertEqual(blue[y * 32 + x], ColorService.sRGBToLinear(Float(200) / 255), accuracy: 1e-4)
        } }
        let small = try CompositeIO.film(picture: image.id, of: scene, width: 2, height: 1)
        for value in try plane(small, "ViewLayer.Combined.A") { XCTAssertEqual(value, 1, accuracy: 1e-5) }

        image.isMissingOrCorrupt = true
        scene.images[image.id] = image
        XCTAssertTrue(message { try CompositeIO.film(picture: image.id, of: scene, width: 8, height: 4) }.contains("Plate"))
        image.isMissingOrCorrupt = false
        image.encodedBytes = Data([1, 2, 3])
        scene.images[image.id] = image
        XCTAssertTrue(message { try CompositeIO.film(picture: image.id, of: scene, width: 8, height: 4) }.contains("damaged"))
    }

    func testRegionShowsTheSamePixelsAsTheWholePicture() throws {
        let region = FilmRegion(x: 60, y: 30, width: 50, height: 41)
        func check(_ engine: any FrameRenderBackend, _ scene: DocumentSnapshot, _ name: String) throws {
            let composited = CompositedFrameBackend(wrapping: engine)
            let whole = try Fixture.pixels(Fixture.render(scene, composited, width: 180, height: 110))
            let part = try Fixture.pixels(Fixture.render(scene, composited, width: 180, height: 110, region: region))
            var wrong = 0
            for y in 0..<110 { for x in 0..<180 {
                let isInside = x >= 60 && x < 110 && y >= 30 && y < 71
                if part[y * 180 + x] != (isInside ? whole[y * 180 + x] : .zero) { wrong += 1 }
            } }
            XCTAssertEqual(wrong, 0, name)
        }
        var scene = DocumentSnapshot.makeDefault()
        scene.environment.postProcess = PostProcessSettings(bloomEnabled: true, bloomThreshold: 0.3, vignetteIntensity: 0.3, anamorphicGlare: 0.5, chromaticAberration: 0.5)
        var graphs: [(String, CompositeGraph?)] = [("no graph", nil), ("small blur", Fixture.graph(180, 110, .blur(radius: 6, edge: .clamp)))]
        graphs.append(("large blur", Fixture.graph(180, 110, .blur(radius: 40, edge: .clamp))))
        let engines: [any FrameRenderBackend] = MetalPathTracer.isSupported()
            ? [try Fixture.quick.get(), try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: 3, maxBounces: 3))] : [try Fixture.quick.get()]
        for engine in engines {
            for (name, graph) in graphs {
                scene.compositeGraph = graph
                try check(engine, scene, "\(engine.engineKind), \(name)")
            }
        }
        XCTAssertThrowsError(try Fixture.render(scene, engines[0], width: 180, height: 110, region: .init(x: 170, y: 0, width: 20, height: 20)))
    }

    func testDenoisedCropUsesTheSameExposureAndDepthAsTheFullFilm() throws {
        try Fixture.needsTracing()
        let scene = DocumentSnapshot.makeDefault()
        // Wider than the 256-pixel scale probe, with a crop crossing the cube.
        let width = 400, height = 256, crop = FilmRegion(x: 133, y: 67, width: 50, height: 41)
        for count in [3, 4] {
            let engine = try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: count, maxBounces: 3))
            let whole = try Fixture.pixels(Fixture.render(scene, engine, width: width, height: height))
            let part = try Fixture.pixels(Fixture.render(scene, engine, width: width, height: height, region: crop))
            for y in crop.y..<(crop.y + crop.height) {
                let start = y * width + crop.x
                let row = start..<(start + crop.width)
                XCTAssertEqual(part[row], whole[row], "Row \(y) at \(count) samples")
            }
            XCTAssertEqual(part[crop.y * width + crop.x - 1], .zero)
        }
    }

    func testMotionBlurOfAnObjectAndOfACamera() throws {
        try Fixture.needsTracing()
        func engine(_ shutter: Double, _ samples: Int = 64) throws -> PathTracedFrameRenderBackend {
            try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: samples, maxBounces: 1, enableDenoiser: false, motionBlurShutter: shutter))
        }
        /// Columns of the middle row that show the panel at least a little, and how much of the row it covers.
        func row(_ data: Data) throws -> (span: Range<Int>, sum: Double, peak: Double) {
            let alpha = try Fixture.pixels(data)[(24 * 64)..<(25 * 64)].map { Double($0.w) / 255 }
            let shown = alpha.indices.filter { alpha[$0] > 0.02 }
            return (shown[0]..<shown[shown.count - 1] + 1, alpha.reduce(0, +), alpha.max()!)
        }
        // Sixteen pixels for each meter. The panel is one meter wide and moves one meter to the right in a frame.
        for (moves, cameraMoves) in [(true, false), (false, true)] {
            let scene = try Fixture.panel(moves: moves, cameraMoves: cameraMoves).scene
            let sharp = try row(Fixture.render(scene, engine(0)))
            XCTAssertEqual(sharp.sum, 16, accuracy: 0.5)
            XCTAssertLessThanOrEqual(sharp.span.count, 17)
            let half = try row(Fixture.render(scene, engine(0.5)))
            XCTAssertEqual(half.span.lowerBound, sharp.span.lowerBound, accuracy: 1)
            XCTAssertEqual(half.span.count, 24, accuracy: 2)
            XCTAssertEqual(half.sum, 16, accuracy: 0.7)
            let full = try row(Fixture.render(scene, engine(1)))
            XCTAssertEqual(full.span.count, 32, accuracy: 2)
            XCTAssertEqual(full.sum, 16, accuracy: 0.7)

            // The graph works on the blurred picture, and a mask blurs with it.
            var graphed = scene
            graphed.compositeGraph = Fixture.graph()
            XCTAssertEqual(try Fixture.render(graphed, CompositedFrameBackend(wrapping: engine(1))), try Fixture.render(scene, engine(1)))
        }
        // Without a shutter the direct route is taken.
        let still = try Fixture.panel(moves: true).scene, plain = try engine(0, 4)
        let packet = SceneEvaluator().evaluate(snapshot: still, clipID: still.renderSettings.activeClipID, tick: 0, quality: .full, cameraObjectID: still.renderSettings.activeCameraID, aspectRatio: 64.0 / 48)
        XCTAssertEqual(try Fixture.render(still, plain), try plain.renderFrame(packet: packet, width: 64, height: 48, samplesPerPixel: 1, transparentBackground: false))
        XCTAssertNotNil(RenderEngineKind.raster.motionBlurRefusal)
        XCTAssertNil(RenderEngineKind.pathTracer.motionBlurRefusal)
    }

    func testMaskFollowsTheShutter() throws {
        try Fixture.needsTracing()
        let made = try Fixture.panel(moves: true)
        var effect = CompositeEffect(.objectMask)
        effect.targets = [made.panel.rawValue]
        let node = CompositeNode(.effect(effect))
        let graph = CompositeGraph(canvas: .init(width: 64, height: 48), nodes: [node], links: [], outputs: [.init("Output", node: node.id)])
        var request = FrameFilmRequest(snapshot: made.scene, camera: made.camera, width: 64, height: 48, engine: .pathTracer,
                                       tracing: .init(samplesPerPixel: 1, maxBounces: 1, motionBlurShutter: 1), isTransparent: true)
        request.masks = try graph.resolution(for: graph.canvas).requirements[0].masks
        let mask = try plane(SceneFilmSource().film(request) { false }, "ViewLayer.\(request.masks.first!.pass).X")
        let row = mask[(24 * 64)..<(25 * 64)]
        XCTAssertEqual(row.reduce(0, +), 16, accuracy: 1)
        XCTAssertEqual(row.filter { $0 > 0.01 }.count, 32, accuracy: 2)
    }

    /// Camera markers can switch cameras while the shutter is open. The picture stays with the first one.
    func testTheShutterKeepsItsCamera() throws {
        try Fixture.needsTracing()
        let made = try Fixture.panel(moves: true)
        let tracer = try MetalPathTracer(), evaluator = SceneEvaluator()
        var asked = [ObjectID?]()
        try TemporalTransport.render(start: 0, next: 1000, settings: .init(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false, motionBlurShutter: 1),
                                     plan: PathTraceTilePlan(width: 32, height: 32), backend: "test", evaluator: evaluator, documentID: nil, strata: 4,
                                     isCancelled: { false }, consume: { _ in }, trace: { packet, settings, plan, deliver in
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan, consume: deliver)
        }, evaluate: { tick, camera in
            asked.append(camera)
            return evaluator.evaluate(snapshot: made.scene, clipID: made.scene.renderSettings.activeClipID, tick: tick, cameraObjectID: camera ?? made.camera)
        })
        XCTAssertEqual(asked, [nil] + Array(repeating: made.camera, count: 4))
    }

    /// Particles come and go, so a copy is found by its identity and not by its place in the list.
    func testMotionOfManyCopies() throws {
        let made = try Fixture.panel()
        let base = SceneEvaluator().evaluate(snapshot: made.scene, tick: 0, cameraObjectID: made.camera, aspectRatio: 1)
        let count = 100_000
        func scene(from first: Int, shift: Float) throws -> RenderPacket {
            let copies = (first..<count).map { i in
                var matrix = matrix_identity_float4x4
                matrix.columns.3.x = Float(i % 100) * 0.01 + shift * Float(i % 7)
                return RenderPlacement(localMatrix: matrix, stableID: UInt64(i) &* 0x9e37_79b9_7f4a_7c15, pickID: UInt32(i - first + 1))
            }
            return RenderPacket(documentID: base.documentID, documentRevision: 1, packetSerial: 1, evaluatedTick: 0, clipID: nil, quality: .full,
                                cameraPositionWorld: base.cameraPositionWorld, activeCamera: base.activeCamera, lights: [], environment: base.environment, meshes: base.meshes,
                                instances: [], pickIDToObjectID: [:], materials: base.materials, images: [:], sceneBounds: base.sceneBounds, hasBlockingErrors: false, diagnostics: [],
                                stats: base.stats, evaluatedPose: base.evaluatedPose,
                                instanceBatches: [RenderInstanceBatch(prototype: try XCTUnwrap(base.instances.first), placements: copies, generation: 1)])
        }
        let motion = try TemporalVectors(packet: scene(from: 0, shift: 0), open: scene(from: 0, shift: -0.01), close: scene(from: 10, shift: 0.02),
                                         broker: .shared, plan: PathTraceTilePlan(width: 400, height: 400))
        let ids = (0..<count).map { SIMD4<Float>(Float(bitPattern: UInt32($0 + 1)), 0, 0, 0) }
        let start = Date()
        let vectors = try motion.vectors(ids: ids, positions: (0..<count).map { [Float($0 % 100) * 0.01, 0, 0, 1] }) { false }
        print("Motion of \(count) copies: \(Date().timeIntervalSince(start)) s")
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
        // A hundred pixels for each meter.
        for i in stride(from: 10, to: count, by: 97) {
            XCTAssertEqual(vectors[i].x, Float(i % 7) * 2, accuracy: 1e-3)
            XCTAssertEqual(vectors[i].z, Float(i % 7) * -1, accuracy: 1e-3)
        }
        XCTAssertEqual(vectors[6], .zero, "A copy that is gone has no motion.")
    }

    func testCancellingStopsEveryRoute() throws {
        let engine = try Fixture.quick.get()
        var scene = try Fixture.panel(moves: true).scene
        scene.compositeGraph = Fixture.graph()
        let token = RenderCancellationToken()
        token.cancel()
        func isCancelled(_ error: any Error) -> Bool { if case RenderJobError.cancelled = error { true } else { false } }
        XCTAssertThrowsError(try Fixture.render(scene, CompositedFrameBackend(wrapping: engine), token: token)) { XCTAssertTrue(isCancelled($0), "\($0)") }

        // Stops between the source and the graph.
        struct Stopping: FrameFilmSource {
            let token: RenderCancellationToken
            func film(_ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm {
                token.cancel()
                return CompositeIO.film(width: request.width, height: request.height, pixels: .init(repeating: .one, count: request.width * request.height))
            }
        }
        let later = RenderCancellationToken()
        XCTAssertThrowsError(try Fixture.render(scene, CompositedFrameBackend(wrapping: engine, films: Stopping(token: later), resolve: SceneFilmSource()), token: later)) {
            XCTAssertTrue(isCancelled($0), "\($0)")
        }
        guard MetalPathTracer.isSupported() else { return }
        // Stops while the shutter is open.
        let traced = try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: 2048, maxBounces: 4, motionBlurShutter: 1))
        let running = RenderCancellationToken(), start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { running.cancel() }
        XCTAssertThrowsError(try Fixture.render(scene, CompositedFrameBackend(wrapping: traced), width: 1024, height: 1024, token: running)) { XCTAssertTrue(isCancelled($0), "\($0)") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
    }
}

final class CompositedJobTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func run(_ request: RenderJobRequest, _ backend: any FrameRenderBackend) throws -> RenderJobProgress {
        let evaluator = SceneEvaluator()
        return RenderJobRunner.execute(jobID: RenderJobID(), request: request, preflight: try RenderJobRunner.preflight(request: request), backend: backend, evaluator: evaluator)
    }

    func testJobsUseTheGraphOnlyWhenItIsOn() throws {
        let root = try folder(), engine = try Fixture.quick.get()
        var scene = try Fixture.panel(moves: true).scene
        scene.compositeGraph = Fixture.graph(64, 48, .exposure(stops: -2))
        func frames(_ name: String) throws -> [Data] {
            let request = RenderJobRequest(snapshot: scene, settings: .init(width: 64, height: 48, samplesPerPixel: 1),
                                           target: .sequence(startFrame: 0, endFrame: 1, outputDirectory: root.appendingPathComponent(name), filenamePrefix: "F"))
            let progress = try run(request, engine)
            XCTAssertEqual(progress.state, .completed, progress.errorMessage ?? "")
            return try (0...1).map { try Data(contentsOf: request.target.frameURL(for: $0)) }
        }
        let on = try frames("on")
        scene.compositeGraph?.isActive = false
        let off = try frames("off")
        scene.compositeGraph = nil
        XCTAssertEqual(off, try frames("none"))
        XCTAssertNotEqual(on[0], off[0])
        XCTAssertNotEqual(on[0], on[1])
    }

    /// Every look works in a still of both engines. One of them goes through an image, a movie and a delivery.
    func testLooksInImagesMoviesAndDelivery() throws {
        let root = try folder(), quick = try Fixture.quick.get(), canvas = CompositeCanvas(width: 64, height: 48)
        let made = try Fixture.panel(emission: [2, 0.4, 0.1], moves: true)
        var scene = made.scene
        let engines: [any FrameRenderBackend] = MetalPathTracer.isSupported() ? [quick, try PathTracedFrameRenderBackend(settings: .init(samplesPerPixel: 4, maxBounces: 2))] : [quick]
        for engine in engines {
            let composited = CompositedFrameBackend(wrapping: engine)
            scene.compositeGraph = nil
            let plain = try Fixture.render(scene, engine)
            for look in CompositeLook.allCases {
                scene.compositeGraph = try look.graph(canvas: canvas, options: .init(distance: 4, objects: [made.panel]))
                scene.compositeGraph?.isActive = true
                if look == .objectInColor, !MetalPathTracer.isSupported() { continue }
                do {
                    let picture = try Fixture.render(scene, composited)
                    if look != .objectInColor { XCTAssertNotEqual(picture, plain, "\(engine.engineKind) \(look)") }
                    XCTAssertEqual(picture, try Fixture.render(scene, composited), "\(look) repeats")
                } catch { XCTFail("\(engine.engineKind) \(look): \(error.localizedDescription)") }
            }
        }
        scene.compositeGraph = try CompositeLook.cinema.graph(canvas: canvas, options: .init())
        scene.compositeGraph?.isActive = true
        let still = RenderJobRequest(snapshot: scene, settings: .init(width: 64, height: 48, samplesPerPixel: 1), target: .singleFrame(frame: 1, outputURL: root.appendingPathComponent("still.png")))
        let done = try run(still, quick)
        XCTAssertEqual(done.state, .completed, done.errorMessage ?? "")
        let picture = try Data(contentsOf: root.appendingPathComponent("still.png"))
        XCTAssertEqual(picture, try Fixture.render(scene, CompositedFrameBackend(wrapping: quick), tick: TimeClock.frameToTicks(frame: 1, fps: 24), samples: 1))

        _ = try PackageWriter().write(snapshot: scene, to: root.appendingPathComponent("S.macpoly"))
        let plan = DeliveryPlan(package: "S.macpoly", generation: "G", width: 64, height: 48, shots: [.init(name: "A", start: 0, end: 3, movie: .proRes422)], rate: try .init(24))
        _ = try DeliveryRunner.run(plan, root: root, backend: DeliveryRunner.backend(for: plan))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("G/A-0001.png")), picture)
        let movie = root.appendingPathComponent("G/A.\(MovieOutputFormat.proRes422.fileExtension)")
        XCTAssertGreaterThan(try Data(contentsOf: movie).count, 500)
    }

    func testRegionsAreForStills() throws {
        let root = try folder(), engine = try Fixture.quick.get()
        let scene = DocumentSnapshot.makeDefault()
        var still = RenderJobRequest(snapshot: scene, settings: .init(width: 64, height: 48), target: .singleFrame(frame: 0, outputURL: root.appendingPathComponent("a.png")))
        still.region = FilmRegion(x: 20, y: 10, width: 20, height: 20)
        XCTAssertEqual(try run(still, engine).state, .completed)
        let pixels = try Fixture.pixels(Data(contentsOf: root.appendingPathComponent("a.png")))
        XCTAssertEqual(pixels[0], .zero)
        XCTAssertEqual(pixels[20 * 64 + 30].w, 255)
        still.region = FilmRegion(x: 60, y: 10, width: 20, height: 20)
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: still))
        var movie = RenderJobRequest(snapshot: scene, settings: .init(width: 64, height: 48),
                                     target: .sequence(startFrame: 0, endFrame: 1, outputDirectory: root.appendingPathComponent("s"), filenamePrefix: "F"))
        movie.region = FilmRegion(x: 0, y: 0, width: 20, height: 20)
        XCTAssertThrowsError(try RenderJobRunner.preflight(request: movie)) { XCTAssertTrue($0.localizedDescription.contains("single pictures")) }
    }

    func testOldDeliveryPlansKeepTheirVersionAndMeaning() throws {
        let shot = DeliveryShot(name: "A", start: 0, end: 0)
        let old = DeliveryPlan(package: "S.macpoly", generation: "G", width: 64, height: 48, shots: [shot], rate: try .init(24))
        XCTAssertEqual(old.version, 1)
        let text = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        for key in ["engine", "tracing", "compositing"] { XCTAssertFalse(text.contains(key)) }
        var plan = DeliveryPlan(package: "S.macpoly", generation: "G", width: 64, height: 48, shots: [shot], rate: try .init(24), engine: .pathTracer,
                                tracing: .init(samplesPerPixel: 7, motionBlurShutter: 0.5))
        XCTAssertEqual(plan.version, 3)
        plan.samples = 7
        XCTAssertNoThrow(try plan.validate())
        XCTAssertEqual(try JSONDecoder().decode(DeliveryPlan.self, from: JSONEncoder().encode(plan)), plan)
        plan.version = 2
        XCTAssertThrowsError(try plan.validate())
        plan.version = 3
        plan.samples = 1
        plan.engine = .raster
        XCTAssertThrowsError(try plan.validate()) { XCTAssertEqual($0.localizedDescription, RenderEngineKind.raster.motionBlurRefusal) }
        plan.engine = .pathTracer
        plan.compositing = true
        plan.shots = [DeliveryShot(name: "A", start: 0, end: 0, image: .exr, passes: true)]
        XCTAssertThrowsError(try plan.validate()) { XCTAssertTrue($0.localizedDescription.contains("have no passes")) }
        // A shot that another one reads stays raw, so it keeps its passes.
        plan.shots.append(DeliveryShot(name: "B", start: 0, end: 0, graph: "G.json", output: "Output", inputs: ["Beauty": "A"]))
        XCTAssertNoThrow(try plan.validate())
        XCTAssertFalse(plan.usesProjectGraph(plan.shots[0]))
    }

    func testDeliveryCompositesAndBlurs() throws {
        let root = try folder()
        var scene = try Fixture.panel(moves: true).scene
        scene.compositeGraph = Fixture.graph(64, 48, .exposure(stops: -2))
        _ = try PackageWriter().write(snapshot: scene, to: root.appendingPathComponent("S.macpoly"))
        func deliver(_ name: String, _ image: DeliveryImage = .png, _ change: (inout DeliveryPlan) -> Void = { _ in }) throws -> URL {
            var plan = DeliveryPlan(package: "S.macpoly", generation: name, width: 64, height: 48, shots: [.init(name: "A", start: 1, end: 1, image: image)], rate: try .init(24))
            change(&plan)
            _ = try DeliveryRunner.run(plan, root: root, backend: DeliveryRunner.backend(for: plan))
            return root.appendingPathComponent("\(name)/A-0001.\(image.rawValue)")
        }
        let tick = TimeClock.frameToTicks(frame: 1, fps: 24)
        var plain = scene
        plain.compositeGraph = nil
        let engine = try Fixture.quick.get()
        let raw = try Fixture.render(plain, engine, tick: tick, samples: 1), graded = try Fixture.render(scene, CompositedFrameBackend(wrapping: engine), tick: tick, samples: 1)
        XCTAssertNotEqual(raw, graded)
        XCTAssertEqual(try Data(contentsOf: deliver("Graded")), graded)
        XCTAssertEqual(try Data(contentsOf: deliver("Raw") { $0.version = 3; $0.compositing = false }), raw)

        try Fixture.needsTracing()
        let settings = PathTracerSettings(samplesPerPixel: 32, maxBounces: 1, enableDenoiser: false, motionBlurShutter: 1)
        let blurred = try Data(contentsOf: deliver("Blurred") { $0.version = 3; $0.engine = .pathTracer; $0.tracing = settings })
        XCTAssertEqual(blurred, try Fixture.render(scene, CompositedFrameBackend(wrapping: PathTracedFrameRenderBackend(settings: settings)), tick: tick))
        // EXR files stay raw unless compositing is asked for.
        func red(_ url: URL) throws -> [Float] {
            guard case .float(let values)? = try CompositeIO.read(from: url).channels["ViewLayer.Combined.R"] else { throw CompositeError("No red.") }
            return values
        }
        let film = try red(deliver("Film", .exr) { $0.version = 3; $0.tracing = settings })
        let finished = try red(deliver("Finished", .exr) { $0.version = 3; $0.tracing = settings; $0.compositing = true })
        XCTAssertEqual(film.filter { $0 > 0.01 }.count, finished.filter { $0 > 0.0025 }.count)
        XCTAssertEqual(film.reduce(0, +) / 4, finished.reduce(0, +), accuracy: 0.5)
        let row = film[(24 * 64)..<(25 * 64)]
        XCTAssertEqual(row.filter { $0 > 0.02 }.count, 32, accuracy: 2)
    }
}
