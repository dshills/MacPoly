import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// Particles on the graphics card: drawn as placements, with blur and vectors from their motion.
final class ParticleMetalTests: XCTestCase {
    private var scenes = [DocumentID]()

    override func tearDown() {
        for id in scenes { ParticleStore.shared.forget(id) }
        super.tearDown()
    }

    /// One ball that leaves a tiny plate straight up at 2.4 metres a second, a tenth of a metre a frame, in a view two metres wide.
    private func scene(size: Double = 1, eye: Double, fade: Bool = false) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        let plate = MeshHandle.plane(), glow = MaterialResource(emissiveFactor: [2, 0, 0])
        doc.materials[glow.id] = glow
        let emitter = SceneObject(name: "Plate", collectionID: doc.rootCollectionID, transform: Transform(scale: [0.001, 0.001, 0.001]),
                                  kind: .mesh(.init(meshID: plate.meshID, materialSlots: [glow.id])))
        let camera = SceneObject(name: "Camera", collectionID: doc.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [0, eye, 3], target: [0, eye, 0]),
                                 kind: .camera(.init(projection: .orthographic(width: 2))))
        for (object, mesh) in [(emitter, plate), (camera, nil)] as [(SceneObject, MeshHandle?)] {
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
        }
        doc = try DocumentReducer.apply(command: .setParticles(settings: [emitter.id: ParticleEmitter(showsEmitter: false, rate: 0, burst: 1, speed: .init(2.4), life: .init(10),
            size: .init(size), spread: 0, gravity: 0, drag: 0, colorOverLife: fade ? [.init(position: 0, color: .one), .init(position: 0.05, color: [1, 1, 1, 0.5])] : [],
            hit: .ignore)]), to: doc, selection: SelectionState()).get().snapshot
        doc.renderSettings.activeCameraID = camera.id
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let clip = AnimationClip(name: "Fly", fps: 24, startFrame: 0, endFrame: 24)
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        scenes.append(doc.documentID)
        return doc
    }

    func testVectorsAndBlurFollowTheParticle() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Hardware ray tracing is unavailable.") }
        // Halfway through the shutter of frame 2 the ball is a quarter of a metre up.
        let doc = try scene(eye: 0.25)
        let plan = PathTraceTilePlan(width: 33, height: 33, tileSize: 40, transparentBackground: true, calibrated: true)
        let settings = PathTracerSettings(samplesPerPixel: 3, maxBounces: 2, enableDenoiser: false, enableAOVExport: true, motionBlurShutter: 1)
        var output: PathTraceTile?
        _ = try MetalPathTracer(device: device).renderTemporalTiles(snapshot: doc, clipID: doc.renderSettings.activeClipID, frame: 2, settings: settings, plan: plan, strata: 3) { output = $0 }
        let tile = try XCTUnwrap(output), center = 33 * 16 + 16, vector = try XCTUnwrap(tile.passes["Vector"]?[center])
        // A tenth of a metre over the whole shutter, so half of it to each side: 0.05 * 33 / 2 pixels.
        XCTAssertEqual(abs(vector.y), 0.825, accuracy: 0.002)
        XCTAssertEqual(vector.w, -vector.y, accuracy: 0.002)
        XCTAssertEqual(vector.x, 0, accuracy: 0.002)
        XCTAssertEqual(vector.z, 0, accuracy: 0.002)
        XCTAssertEqual(tile.beauty[center].x, 2, accuracy: 0.01)
        XCTAssertEqual(tile.beauty[center].w, 1, accuracy: 0.01)
        // The ball is 16.5 pixels wide. Its top and bottom are blurred.
        let column = (0..<33).map { tile.beauty[33 * $0 + 16].w }
        XCTAssertGreaterThanOrEqual(column.count { $0 > 0.02 && $0 < 0.98 }, 2, "\(column)")
        XCTAssertEqual(column.reduce(0, +), 16.5, accuracy: 0.8)
    }

    func testTheViewportDrawsEachFrameAndFading() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let renderer = try OffscreenRenderer(device: device), evaluator = SceneEvaluator()
        /// Rows of a 64 pixel picture that show the ball in the middle column, from top to bottom.
        func rows(_ doc: DocumentSnapshot, _ frame: Int) throws -> [Int] {
            let packet = evaluator.evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, frame: frame, quality: .full, aspectRatio: 1)
            XCTAssertFalse(packet.hasBlockingErrors)
            XCTAssertEqual(packet.stats.placementCount, 1)
            let bytes = try renderer.renderRGBA8SRGB(packet: packet, width: 64, height: 64, shadingMode: .materialPreview)
            let blank = Int(bytes[0])
            let column: [Int] = (0..<64).map { row in Int(bytes[4 * (64 * row + 32)]) }
            return column.indices.filter { abs(column[$0] - blank) > 40 }
        }
        let doc = try scene(size: 0.4, eye: 0.5)
        // The same evaluator and renderer show the ball where it is now, 3.2 pixels a frame higher.
        let early = try rows(doc, 2), late = try rows(doc, 8)
        XCTAssertEqual(Double(early.count), 12.8, accuracy: 2)
        XCTAssertEqual(Double(late.count), 12.8, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(early.first) - XCTUnwrap(late.first), 19, accuracy: 2)
        XCTAssertEqual(renderer.cache.stats().uploadFailures, 0)

        /// Red, green, blue and alpha in the middle of the ball at frame 12, when it is 1.2 metres up.
        func pixel(_ fade: Bool) throws -> [Int] {
            let doc = try scene(size: 0.4, eye: 0.77, fade: fade)
            let packet = evaluator.evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, frame: 12, quality: .full, aspectRatio: 1)
            XCTAssertEqual(packet.stats.placementCount, 1)
            let bytes = try renderer.renderRGBA8SRGB(packet: packet, width: 64, height: 64, shadingMode: .materialPreview), start = 4 * (64 * 18 + 32)
            return [bytes[start], bytes[start + 1], bytes[start + 2], bytes[start + 3], bytes[0], bytes[1], bytes[2], bytes[3]].map { Int($0) }
        }
        let solid = try pixel(false), faded = try pixel(true)
        // Nothing is behind it, so the picture keeps the color and only the opacity halves.
        XCTAssertEqual(solid[3], 255)
        XCTAssertEqual(faded[3], 128, accuracy: 8)
        XCTAssertEqual(Array(solid[4...]), [0, 0, 0, 0])
        for i in 0..<3 { XCTAssertEqual(faded[i], solid[i], accuracy: 2) }
    }
}
