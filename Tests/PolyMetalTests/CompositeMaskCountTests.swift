@testable import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// Masks are counted on the graphics chip. They are held against whole tiles of identities, as masks were made at first.
final class CompositeMaskCountTests: XCTestCase {
    private struct Stage {
        var scene = DocumentSnapshot.makeEmpty()
        var balls: [ObjectID] = [], paints: [MaterialID] = []
    }

    /// Balls that hide each other, on a floor. Every third one is see-through, which samples decide by chance.
    private func stage(balls count: Int, segments: UInt32 = 24) throws -> Stage {
        var stage = Stage(), objects: [SceneObject] = []
        let root = stage.scene.rootCollectionID, mesh = try MeshHandle.uvSphere(radius: 0.5, segments: segments, rings: segments / 2), slab = MeshHandle.cube()
        stage.scene.meshes = [mesh.meshID: mesh, slab.meshID: slab]
        for i in 0..<4 {
            var paint = MaterialResource(name: "Paint \(i)", baseColorFactor: [0.2 * Double(i + 1), 0.4, 0.7, i == 0 ? 0.5 : 1])
            if i == 0 { paint.alphaMode = .blend }
            stage.scene.materials[paint.id] = paint
            stage.paints.append(paint.id)
        }
        for i in 0..<count {
            let column = i % 9, row = i / 9
            let place = Transform(translation: [Double(column) * 0.7 - 2.8, 0.3 * Double(i % 4), -Double(row) * 0.9], scale: .init(repeating: 1 + 0.1 * Double(i % 5)))
            let ball = SceneObject(name: "Ball \(i)", collectionID: root, transform: place, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [stage.paints[i % 3]])))
            stage.balls.append(ball.id)
            objects.append(ball)
        }
        objects.append(SceneObject(name: "Floor", collectionID: root, transform: Transform(translation: [0, -0.9, -4], scale: [20, 0.2, 20]),
                                   kind: .mesh(.init(meshID: slab.meshID, materialSlots: [stage.paints[3]]))))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: Transform(translation: [0, 0.6, 5]), kind: .camera(.init()))
        objects.append(camera)
        for object in objects { stage.scene.objects[object.id] = object }
        stage.scene.objectOrder = objects.map(\.id)
        stage.scene.collections[root]?.objectIDs = objects.map(\.id)
        stage.scene.renderSettings.activeCameraID = camera.id
        return stage
    }

    /// The first way: every sample as a picture of its own, with all its passes.
    private func reference(_ mask: CompositeMaskRequest, _ packet: RenderPacket, _ tracer: MetalPathTracer, width: Int, height: Int, area: FilmRegion, lens: PathTracerSettings) throws -> [Float] {
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, apertureFStop: lens.apertureFStop, focusDistance: lens.focusDistance, enableAOVExport: true)
        let slots = packet.materials.keys.sorted(), shown = packet.materials(showing: mask.materials)
        var result = [Float](repeating: 0, count: width * height)
        for sample in 0..<MetalPathTracer.coverageSamples {
            let plan = PathTraceTilePlan(width: width, height: height, tileSize: 512, cropX: area.x, cropY: area.y, cropWidth: area.width, cropHeight: area.height,
                                         sampleStart: sample, transparentBackground: true, memoryLimitBytes: 1 << 30)
            _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { tile in
                let ids = try XCTUnwrap(tile.passes[mask.objects.isEmpty ? "MaterialID" : "ObjectID"])
                for (i, value) in ids.enumerated() {
                    let id = value.x.bitPattern
                    guard id != 0, mask.objects.isEmpty ? shown.contains(slots[Int(id) - 1]) : packet.objectID(forPickID: id).map(mask.objects.contains) == true else { continue }
                    result[(area.y + tile.y + i / tile.width) * width + area.x + tile.x + i % tile.width] += 1 / Float(MetalPathTracer.coverageSamples)
                }
            }
        }
        return result
    }

    private func check(_ packet: RenderPacket, _ masks: [CompositeMaskRequest], width: Int = 160, height: Int = 90, area: FilmRegion? = nil, fStop: Double = 0, _ what: String) throws {
        let tracer = try MetalPathTracer(), lens = PathTracerSettings(samplesPerPixel: 1, apertureFStop: fStop, focusDistance: 5)
        let made = try tracer.coverage(Set(masks), width: width, height: height, region: area, lens: lens, isStill: true, cancelled: { false }) { _ in packet }
        XCTAssertEqual(made.count, masks.count, what)
        for (i, mask) in masks.enumerated() {
            let new = try XCTUnwrap(made[mask.pass]), old = try reference(mask, packet, tracer, width: width, height: height, area: area ?? .init(x: 0, y: 0, width: width, height: height), lens: lens)
            let worst = zip(new, old).map { abs($0 - $1) }.max() ?? 1, size = old.reduce(0, +)
            XCTAssertLessThanOrEqual(worst, 1 / Float(MetalPathTracer.coverageSamples) + 1e-6, "\(what), mask \(i): an edge moved by more than one step")
            XCTAssertEqual(new.reduce(0, +), size, accuracy: max(0.1, size * 0.001), "\(what), mask \(i): another area")
            XCTAssertTrue(new.contains { $0 > 0.05 && $0 < 0.95 }, "\(what), mask \(i): soft edges")
        }
    }

    private func packet(_ scene: DocumentSnapshot, _ width: Int = 160, _ height: Int = 90) -> RenderPacket {
        FrameFilmRequest(snapshot: scene, width: width, height: height, engine: .raster).scene(at: 0, evaluator: SceneEvaluator())
    }

    func testCountedMasksAreThoseOfWholePictures() throws {
        try XCTSkipUnless(MetalPathTracer.isSupported())
        let stage = try stage(balls: 27), packet = packet(stage.scene)
        // More masks than are counted at once, of objects and of materials.
        let objects = stage.balls.prefix(8).map { CompositeMaskRequest(objects: [$0]) } + [CompositeMaskRequest(objects: Set(stage.balls))]
        try check(packet, objects + stage.paints.map { CompositeMaskRequest(materials: [$0]) }, "Whole picture")
        let two = [CompositeMaskRequest(objects: Set(stage.balls.prefix(5))), CompositeMaskRequest(materials: [stage.paints[0]])]
        try check(packet, two, fStop: 0.4, "With a lens")
        try check(packet, two, area: .init(x: 31, y: 17, width: 90, height: 51), "A part of the picture")
        // Another size of the picture gives other rows to a command buffer.
        try check(self.packet(stage.scene, 480, 270), two, width: 480, height: 270, "A larger picture")
    }

    func testCountedMasksFindScatteredParticles() throws {
        try XCTSkipUnless(MetalPathTracer.isSupported())
        let shot = try particleShot(), packet = shot.request.scene(at: shot.request.tick, evaluator: SceneEvaluator())
        try check(packet, [.init(objects: [shot.emitter]), .init(materials: [shot.own])], width: 48, height: 27, "Fading particle")
    }

    func testNothingChosenCoversNothing() throws {
        try XCTSkipUnless(MetalPathTracer.isSupported())
        let stage = try stage(balls: 3), packet = packet(stage.scene), gone = CompositeMaskRequest(objects: [ObjectID()])
        let made = try MetalPathTracer().coverage([gone], width: 64, height: 36, region: nil, lens: .init(), isStill: true, cancelled: { false }) { _ in packet }
        XCTAssertEqual(made[gone.pass]?.max(), 0)
        XCTAssertThrowsError(try MetalPathTracer().coverage([gone], width: 64, height: 36, region: nil, lens: .init(), isStill: true, cancelled: { true }) { _ in packet }) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testRowsThatDifferAreCountedAgain() throws {
        try XCTSkipUnless(MetalPathTracer.isSupported())
        let stage = try stage(balls: 9), packet = packet(stage.scene), mask = CompositeMaskRequest(objects: Set(stage.balls)), tracer = try MetalPathTracer()
        func cover(_ hooks: MaskHooks) throws -> [Float] {
            // Not inside XCTUnwrap, which would count the refusal below as a failure.
            let made = try tracer.coverage([mask], width: 160, height: 90, region: nil, lens: .init(), isStill: true, hooks: hooks, cancelled: { false }) { _ in packet }
            return try XCTUnwrap(made[mask.pass])
        }
        let right = try cover(.init())
        var tries = 0
        let repaired = try cover(.init(disturb: { attempt, counts in
            tries += 1
            if attempt < 2 { counts[160 * 40 + 80] += 1 }
        }))
        XCTAssertEqual(tries, 3)
        XCTAssertEqual(repaired, right)
        XCTAssertThrowsError(try cover(.init(disturb: { attempt, counts in counts[7] += UInt32(attempt) + 1 }))) {
            XCTAssertTrue($0.localizedDescription.contains("so none is shown"), $0.localizedDescription)
        }
    }

    func testCommandsStayShort() {
        var pace = MaskPace(most: 1 << 20)
        XCTAssertLessThanOrEqual(pace.rays, 1 << 16, "The first command is small, because nothing is known about the scene.")
        for _ in 0..<10 { pace.took(0.001) }
        XCTAssertEqual(pace.rays, 1 << 20)
        pace.took(0.2)
        XCTAssertLessThan(pace.rays, (1 << 20) / 8)
        for _ in 0..<20 { pace.took(1) }
        XCTAssertEqual(pace.rays, 1)
        XCTAssertEqual(pace.longest, 1)
    }

    /// Fails only when masks are made in a slow way again. The first way runs beside it, so a busy Mac slows both.
    func testMasksStayFastInShortCommands() throws {
        try XCTSkipUnless(MetalPathTracer.isSupported())
        // About 1.2 million triangles that hide each other.
        let stage = try stage(balls: 135, segments: 96), packet = packet(stage.scene, 480, 270), tracer = try MetalPathTracer(), mask = CompositeMaskRequest(objects: [stage.balls[4]])
        var commands: [Double] = []
        func seconds(_ work: () throws -> Void) rethrows -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            try work()
            return ProcessInfo.processInfo.systemUptime - start
        }
        func count() throws {
            _ = try tracer.coverage([mask], width: 480, height: 270, region: nil, lens: .init(), isStill: true, hooks: .init(took: { commands.append($0) }), cancelled: { false }) { _ in packet }
        }
        try count() // Structures are built and kernels compiled.
        let new = try seconds(count)
        let old = try seconds { _ = try reference(mask, packet, tracer, width: 480, height: 270, area: .init(x: 0, y: 0, width: 480, height: 270), lens: .init()) }
        let longest = try XCTUnwrap(commands.max())
        print("MASK TIME 480x270: \(new) s, in the first way \(old) s, \(commands.count) commands, longest \(longest * 1000) ms")
        XCTAssertLessThan(new, 5)
        XCTAssertLessThan(new, old / 2)
        XCTAssertLessThan(longest, 0.1)
    }
}
