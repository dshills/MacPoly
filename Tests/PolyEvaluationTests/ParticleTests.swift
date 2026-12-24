import Foundation
@testable import PolyCore
@testable import PolyEvaluation
import XCTest
import os
import simd

/// A scene to give off particles in, and quick answers about them.
struct ParticleScene {
    var doc = DocumentSnapshot.makeEmpty()
    let store: ParticleStore

    init(budget: Int = 512 << 20) { store = ParticleStore(budget: budget) }

    mutating func run(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot }

    @discardableResult
    mutating func add(_ name: String, _ mesh: MeshHandle = .cube(size: .one), at place: SIMD3<Double> = .zero, scale: SIMD3<Double> = .one, rotation: Quatd = .identity,
                      physics: ObjectPhysics? = nil, particles: ParticleEmitter? = nil) throws -> ObjectID {
        let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place, rotation: rotation, scale: scale),
                                 kind: .mesh(.init(meshID: mesh.meshID)), physics: physics)
        try run(.addObject(object: object, mesh: mesh))
        if let particles { try run(.setParticles(settings: [object.id: particles])) }
        return object.id
    }

    /// Moves an object from place to place in a clip that plays.
    mutating func animate(_ id: ObjectID, _ keys: [(Int, SIMD3<Double>)], end: Int = 119) throws {
        var clip = doc.renderSettings.activeClipID.flatMap { doc.clips[$0] } ?? AnimationClip(name: "Move", fps: 24, startFrame: 0, endFrame: end)
        clip.tracks.append(AnimationTrack(target: .objectTranslation(id), keyframes: keys.map { Keyframe(tick: clip.tick(atFrame: $0.0), value: .vec3($0.1), interpolation: .linear) }))
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
    }

    func tick(_ frame: Double) -> Int64 { Int64((frame * Double(TimeClock.ticksPerSecond) / 24).rounded()) }

    func frame(_ id: ObjectID, _ frame: Double, in other: ParticleStore? = nil) throws -> ParticleFrame {
        try (other ?? store).frame(doc, clipID: doc.renderSettings.activeClipID, emitter: id, tick: tick(frame), waits: true)
    }

    /// World places by particle number.
    func places(_ id: ObjectID, _ frame: Double) throws -> [UInt64: SIMD3<Double>] { Self.places(try self.frame(id, frame)) }

    static func places(_ frame: ParticleFrame) -> [UInt64: SIMD3<Double>] {
        Dictionary(uniqueKeysWithValues: frame.groups.flatMap(\.placements).map {
            let p = $0.localMatrix.columns.3
            return ($0.stableID, frame.anchor + SIMD3(Double(p.x), Double(p.y), Double(p.z)))
        })
    }

    static func sizes(_ frame: ParticleFrame) -> [UInt64: Float] {
        Dictionary(uniqueKeysWithValues: frame.groups.flatMap(\.placements).map { ($0.stableID, simd_length($0.localMatrix.columns.0)) })
    }

    /// Every bit that is shown.
    static func bits(_ frame: ParticleFrame) -> [[UInt32]] {
        frame.groups.flatMap(\.placements).map { p in
            [UInt32(p.stableID)] + (0..<4).flatMap { c in (0..<4).map { p.localMatrix[c][$0].bitPattern } } + (0..<4).map { p.color[$0].bitPattern }
        }
    }
}

final class ParticleTests: XCTestCase {
    /// Weightless and still, so that a particle stays where it was born.
    private func still(_ change: (inout ParticleEmitter) -> Void = { _ in }) -> ParticleEmitter {
        var emitter = ParticleEmitter(rate: 0, burst: 1000, speed: .init(0), life: .init(10), size: .init(0.05), spread: 0, gravity: 0, drag: 0, hit: .ignore)
        change(&emitter)
        return emitter
    }

    /// Waits until the background is done. The limit is work, not time: something endless reaches it, a busy computer does not.
    private func rest(_ store: ParticleStore, _ document: DocumentID) async throws {
        try await wait { store.progress(of: document).first?.isSolving != true }
    }

    /// Waits as long as it takes, but for no more than 60 seconds of work, so that a busy Mac changes nothing.
    private func wait(file: StaticString = #filePath, line: UInt = #line, until isDone: () -> Bool) async throws {
        func work() -> Int {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return usage.ru_utime.tv_sec + usage.ru_stime.tv_sec
        }
        let limit = work() + 60
        while !isDone(), work() < limit { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isDone(), "Still waiting after 60 seconds of work.", file: file, line: line)
    }

    // MARK: PART-01

    func testBirthsSpreadByAreaOverTheScaledSurface() throws {
        var scene = ParticleScene()
        // One pair of sides has 100 times the area of the others.
        let id = try scene.add("Slab", scale: [10, 0.1, 10], particles: still { $0.burst = 20_000 })
        let places = try scene.places(id, 0).values
        XCTAssertEqual(places.count, 20_000)
        let flat = places.count { abs(abs($0.y) - 0.05) < 1e-6 }
        XCTAssertEqual(Double(flat) / 20_000, 200 / 204, accuracy: 0.005)
        XCTAssertEqual(places.reduce(.zero) { $0 + $1 }.x / 20_000, 0, accuracy: 0.1)
        for p in places { XCTAssertLessThan(max(abs(p.x), abs(p.z)), 5.00001) }
        let left = places.count { $0.x < -2.5 }
        XCTAssertEqual(Double(left) / 20_000, 0.25, accuracy: 0.02)
    }

    func testBirthsAtPointsAndInside() throws {
        var scene = ParticleScene()
        let points = try scene.add("Points", particles: still { $0.origin = .points })
        let places = try scene.places(points, 0).values
        for p in places { XCTAssertEqual(simd_reduce_min(simd_abs(p)), 0.5, accuracy: 1e-6) }
        XCTAssertEqual(Set(places.map { SIMD3<Int>(Int($0.x * 2), Int($0.y * 2), Int($0.z * 2)) }).count, 8)
        let ball = try scene.add("Ball", .uvSphere(radius: 1, segments: 48, rings: 24), at: [5, 0, 0], particles: still { ($0.origin, $0.burst) = (.volume, 20_000) })
        let inside = try scene.places(ball, 0).values.map { simd_distance($0, [5, 0, 0]) }
        XCTAssertEqual(inside.count, 20_000)
        XCTAssertLessThan(inside.max()!, 1.0001)
        // Half the radius holds an eighth of the volume.
        XCTAssertEqual(Double(inside.count { $0 < 0.5 }) / 20_000, 0.125, accuracy: 0.01)
        let open = try scene.add("Sheet", .plane(), particles: still { $0.origin = .volume })
        XCTAssertThrowsError(try scene.frame(open, 0)) {
            XCTAssertTrue($0.localizedDescription.contains("‘Sheet’") && $0.localizedDescription.contains("closed"), $0.localizedDescription)
        }
    }

    func testTheStreamFollowsRateBurstAndFrames() throws {
        var scene = ParticleScene()
        let id = try scene.add("Tap", particles: still { ($0.rate, $0.burst, $0.startFrame, $0.endFrame) = (120, 7, 10, 33) })
        XCTAssertEqual(try scene.frame(id, 9.9).count, 0)
        // Five a frame, and one at the very start.
        XCTAssertEqual(try scene.frame(id, 10).count, 8)
        XCTAssertEqual(try scene.frame(id, 11).count, 13)
        XCTAssertEqual(try scene.frame(id, 11.5).count, 15)
        XCTAssertEqual(try scene.frame(id, 33).count, 123)
        XCTAssertEqual(try scene.frame(id, 34).count, 127)
        XCTAssertEqual(try scene.frame(id, 60).count, 127)
        XCTAssertEqual(try scene.frame(id, 400).count, 0)
        XCTAssertEqual(try scene.frame(id, 5000).count, 0)
    }

    func testBirthsFollowAMovingAndADeformingSurface() throws {
        var scene = ParticleScene()
        let mover = try scene.add("Mover", particles: still { ($0.burst, $0.rate, $0.inherit, $0.origin) = (0, 2400, 0, .points) })
        try scene.animate(mover, [(0, .zero), (24, [24, 0, 0])])
        // Born between frames, each at the place the surface had at that moment.
        for (birth, p) in try scene.places(mover, 10) {
            let x = Double(birth) / 100, corner = p - SIMD3(x, 0, 0)
            XCTAssertEqual(simd_reduce_min(simd_abs(corner)), 0.5, accuracy: 1e-4)
            XCTAssertEqual(simd_reduce_max(simd_abs(corner)), 0.5, accuracy: 1e-4)
        }
        try scene.run(.setParticles(settings: [mover: still { ($0.burst, $0.rate, $0.inherit) = (0, 240, 0.5) }]))
        let early = try scene.places(mover, 5), late = try scene.places(mover, 6)
        XCTAssertGreaterThan(early.count, 40)
        // 24 metres a second, half of it kept, for a 24th of a second.
        for (birth, p) in early { XCTAssertEqual(late[birth]!.x - p.x, 0.5, accuracy: 1e-4) }

        let mesh = MeshHandle.plane(), object = SceneObject(name: "Sheet", collectionID: scene.doc.rootCollectionID, kind: .mesh(.init(
            meshID: mesh.meshID, shapeKeys: [ShapeKey(name: "Up", weight: 0.5, vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(0, 2, 0)) }))])))
        try scene.run(.addObject(object: object, mesh: mesh))
        try scene.run(.setParticles(settings: [object.id: still()]))
        for p in try scene.places(object.id, 0).values { XCTAssertEqual(p.y, 1, accuracy: 1e-6) }
    }

    func testTooManyAtOnceAreLeftOutAndNamed() throws {
        var scene = ParticleScene()
        let id = try scene.add("Storm", particles: still { ($0.burst, $0.rate) = (99_990, 2400) })
        XCTAssertEqual(try scene.frame(id, 0).count, 99_991)
        XCTAssertEqual(try scene.frame(id, 3).count, 100_000)
        XCTAssertGreaterThan(scene.store.dropped(scene.doc, clipID: nil, emitter: id, tick: scene.tick(3)), 0)
        let packet = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 3, quality: .full)
        XCTAssertEqual(packet.stats.placementCount, 100_000)
        XCTAssertFalse(packet.hasBlockingErrors)
        XCTAssertTrue(packet.diagnostics.contains { $0.code == "PARTICLES_DROPPED" && $0.message.contains("Storm") })
        try scene.add("Storm 2", particles: still { $0.burst = 100_000 })
        try scene.add("Storm 3", particles: still { $0.burst = 100_000 })
        let full = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 3, quality: .full)
        XCTAssertTrue(full.hasBlockingErrors)
        XCTAssertTrue(full.diagnostics.contains { $0.code == "PARTICLES_LIMIT" })
        XCTAssertLessThanOrEqual(full.stats.placementCount, 250_000)
    }

    // MARK: PART-02

    func testOneSettingDoesNotReshuffleTheOthers() throws {
        var scene = ParticleScene()
        let base = still { ($0.speed, $0.life, $0.size, $0.turn, $0.spread) = (.init(1, variation: 0.5), .init(5, variation: 0.5), .init(1, variation: 0.5), .init(1, variation: 0.5), 1) }
        let id = try scene.add("Tap", particles: base)
        let places = try scene.places(id, 0), sizes = ParticleScene.sizes(try scene.frame(id, 0)), later = try scene.places(id, 12)
        XCTAssertGreaterThan(Set(sizes.values).count, 900)
        XCTAssertLessThan(sizes.values.max()!, 1.5001)
        XCTAssertGreaterThan(sizes.values.min()!, 0.4999)
        func with(_ change: (inout ParticleEmitter) -> Void) throws {
            var emitter = base
            change(&emitter)
            try scene.run(.setParticles(settings: [id: emitter]))
        }
        try with { $0.size = .init(2, variation: 0.5) }
        for (birth, size) in ParticleScene.sizes(try scene.frame(id, 0)) { XCTAssertEqual(size, sizes[birth]! * 2, accuracy: 1e-5) }
        XCTAssertEqual(try scene.places(id, 12), later)
        try with { ($0.life, $0.turn) = (.init(8), .init(0)) }
        XCTAssertEqual(try scene.places(id, 12), later)
        try with { $0.speed = .init(3, variation: 0.5) }
        XCTAssertEqual(try scene.places(id, 0), places)
        for (birth, p) in try scene.places(id, 12) { XCTAssertEqual(simd_distance(p, places[birth]!), simd_distance(later[birth]!, places[birth]!) * 3, accuracy: 1e-5) }
        try with { $0.burst = 1500 }
        let more = try scene.places(id, 12)
        XCTAssertEqual(more.count, 1500)
        for (birth, p) in later { XCTAssertEqual(more[birth], p) }
        try with { $0.seed = 2 }
        XCTAssertNotEqual(try scene.places(id, 0), places)
    }

    func testCurvesOverLifeShapeSizeColorAndOpacity() throws {
        var scene = ParticleScene()
        let id = try scene.add("Tap", particles: still {
            ($0.life, $0.size) = (.init(2), .init(1))
            $0.sizeOverLife = [[0, 1], [0.5, 3], [1, 0]]
            $0.colorOverLife = [.init(position: 0, color: [1, 0, 0, 1]), .init(position: 1, color: [0, 0, 1, 0])]
        })
        func look(_ frame: Double) throws -> (Float, SIMD4<Float>) {
            let p = try XCTUnwrap(try scene.frame(id, frame).groups.first?.placements.first)
            return (simd_length(p.localMatrix.columns.0), p.color)
        }
        XCTAssertEqual(try look(0).0, 1, accuracy: 1e-5)
        XCTAssertEqual(try look(0).1, [1, 0, 0, 1])
        XCTAssertEqual(try look(24).0, 3, accuracy: 1e-4)
        XCTAssertEqual(try look(36).0, 1.5, accuracy: 1e-4)
        let half = try look(24).1
        XCTAssertEqual(half.x, 0.5, accuracy: 0.01)
        XCTAssertEqual(half.w, 0.5, accuracy: 0.01)
        XCTAssertEqual(half.x + half.z, 1, accuracy: 1e-5)
        // Colors come in few enough steps for a file.
        XCTAssertLessThanOrEqual(Set((0..<48).compactMap { try? look(Double($0)).1 }).count, 64)

        // What fades needs a material that blends. The document keeps its own.
        var material = MaterialResource(name: "Paint")
        material.baseColorFactor = [0.2, 0.4, 0.6, 1]
        scene.doc.materials[material.id] = material
        if var data = scene.doc.objects[id]?.kind.meshData { data.materialSlots = [material.id]; scene.doc.objects[id]?.kind = .mesh(data) }
        let packet = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 24, quality: .full), batch = try XCTUnwrap(packet.instanceBatches.first)
        XCTAssertEqual(batch.placements.count, 1000)
        let slot = try XCTUnwrap(batch.prototype.materialSlots.first ?? nil)
        XCTAssertNotEqual(slot, material.id)
        XCTAssertEqual(packet.materials[slot]?.alphaMode, .blend)
        XCTAssertEqual(packet.materials[slot]?.baseColorFactor, material.baseColorFactor)
        XCTAssertEqual(packet.materials[material.id]?.alphaMode, .opaque)
        let first = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 0, quality: .full)
        XCTAssertEqual(first.instanceBatches.first?.prototype.materialSlots, [material.id])
    }

    func testParticlesLookLikeObjectsAndCollections() throws {
        var scene = ParticleScene()
        let paint = MaterialResource(name: "Leaf")
        scene.doc.materials[paint.id] = paint
        let leaf = try scene.add("Leaf", at: [50, 0, 0], scale: [4, 1, 2]), drop = try scene.add("Drop", .uvSphere(radius: 3), at: [60, 0, 0])
        if var data = scene.doc.objects[leaf]?.kind.meshData { data.materialSlots = [paint.id]; scene.doc.objects[leaf]?.kind = .mesh(data) }
        // Sources need not be drawn themselves.
        scene.doc.objects[leaf]?.renderVisible = false
        let id = try scene.add("Tree", particles: still { ($0.look, $0.size, $0.showsEmitter) = (.objects([leaf, drop]), .init(0.5), false) })
        let packet = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 0, quality: .full)
        XCTAssertTrue(packet.diagnostics.isEmpty, "\(packet.diagnostics.map(\.message))")
        XCTAssertEqual(packet.instanceBatches.count, 2)
        XCTAssertEqual(packet.stats.placementCount, 1000)
        XCTAssertFalse(packet.instances.contains { $0.objectID == id })
        for batch in packet.instanceBatches {
            XCTAssertEqual(batch.prototype.objectID, id)
            XCTAssertGreaterThan(batch.placements.count, 400)
            let mesh = try XCTUnwrap(packet.meshes[batch.prototype.contentKey]), box = mesh.localBounds.transformed(by: batch.placements[0].localMatrix.placementMatrix)
            XCTAssertEqual(simd_reduce_max(box.extents), 0.5, accuracy: 1e-4)
            if batch.prototype.materialSlots == [paint.id] { XCTAssertEqual(box.extents.x / box.extents.y, 4, accuracy: 1e-3) }
        }
        XCTAssertEqual(Set(packet.instanceBatches.flatMap(\.placements).map(\.stableID)).count, 1000)
        // The emitter is in the collection too, but never shows itself.
        try scene.run(.setParticles(settings: [id: still { $0.look = .collection(scene.doc.rootCollectionID) }]))
        XCTAssertEqual(Set(try scene.frame(id, 0).groups.map(\.source)), [.object(leaf), .object(drop)])
        for i in 0..<63 { try scene.add("Extra \(i)") }
        XCTAssertThrowsError(try scene.frame(id, 0)) { XCTAssertTrue($0.localizedDescription.contains("64"), $0.localizedDescription) }
    }

    func testTurningAndSpread() throws {
        var scene = ParticleScene()
        let id = try scene.add("Tap", .plane(), particles: still { ($0.turn, $0.speed, $0.spread) = (.init(2), .init(1), .pi / 6) })
        let start = try scene.places(id, 0), end = try scene.places(id, 24)
        var widest = 0.0
        for (birth, p) in end { widest = max(widest, acos(simd_normalize(p - start[birth]!).y)) }
        XCTAssertLessThan(widest, .pi / 6 + 1e-3)
        XCTAssertGreaterThan(widest, .pi / 6 * 0.95)
        func turns(_ frame: Double) throws -> [simd_quatf] {
            try scene.frame(id, frame).groups[0].placements.map { let m = $0.localMatrix; return simd_quatf(simd_float3x3(SIMD3(m[0].x, m[0].y, m[0].z) / 0.05, SIMD3(m[1].x, m[1].y, m[1].z) / 0.05, SIMD3(m[2].x, m[2].y, m[2].z) / 0.05)) }
        }
        for (a, b) in zip(try turns(0), try turns(12)) { XCTAssertEqual(2 * acos(min(1, abs(simd_dot(a, b)))), 1, accuracy: 2e-3) }
    }

    // MARK: PART-03

    /// Everything that could make two solves differ: bouncing on moving things, forces, turning, sticking to nothing.
    private func busy(budget: Int = 512 << 20) throws -> (ParticleScene, ObjectID) {
        var scene = ParticleScene(budget: budget)
        let id = try scene.add("Fountain", at: [0, 2, 0], particles: ParticleEmitter(endFrame: 60, rate: 3000, burst: 200, turn: .init(3), spread: 1, inherit: 0.5,
            sizeOverLife: [[0, 0.5], [1, 1]], seed: 7))
        let paddle = try scene.add("Paddle", at: [0, 1, 0], scale: [2, 0.1, 2], physics: .init(kind: .obstacle))
        try scene.animate(id, [(0, [0, 2, 0]), (30, [2, 3, 0]), (60, [0, 2, 1])])
        try scene.animate(paddle, [(0, [-1, 1, 0]), (20, [1, 1.5, 0]), (60, [-1, 0.5, 0])])
        try scene.run(.addObject(object: SceneObject(name: "Swirl", collectionID: scene.doc.rootCollectionID, kind: .empty,
                                                     forceField: ForceField(kind: .turbulence, strength: 3)), mesh: nil))
        return (scene, id)
    }

    func testAFrameIsTheSameHoweverItWasReached() throws {
        let (scene, id) = try busy(), frames = [0, 1, 7.5, 24, 25, 40.25, 59.999, 60, 90]
        let played = try frames.map { ParticleScene.bits(try scene.frame(id, $0)) }
        XCTAssertGreaterThan(played[5].count, 3000)
        // Backwards in a new store, then alone in one store each.
        let other = ParticleStore()
        for (index, frame) in frames.enumerated().reversed() { XCTAssertEqual(ParticleScene.bits(try scene.frame(id, frame, in: other)), played[index], "\(frame)") }
        for (index, frame) in frames.enumerated().dropFirst(3) { XCTAssertEqual(ParticleScene.bits(try scene.frame(id, frame, in: ParticleStore())), played[index], "\(frame)") }
        // Many threads at once on one store.
        let shared = ParticleStore(), failures = OSAllocatedUnfairLock(initialState: 0)
        DispatchQueue.concurrentPerform(iterations: 36) { i in
            let index = i * 7 % frames.count
            if (try? ParticleScene.bits(scene.frame(id, frames[index], in: shared))) != played[index] { failures.withLock { $0 += 1 } }
        }
        XCTAssertEqual(failures.withLock { $0 }, 0)
    }

    func testASmallBudgetOnlyCostsTime() throws {
        let (plenty, id) = try busy()
        var small = plenty
        small = ParticleScene(budget: 3 << 20)
        small.doc = plenty.doc
        for frame in [60, 20, 90, 3, 45.5, 60] {
            XCTAssertEqual(ParticleScene.bits(try small.frame(id, Double(frame))), ParticleScene.bits(try plenty.frame(id, Double(frame))), "\(frame)")
            XCTAssertLessThan(small.store.bytes, 3 << 20)
        }
        XCTAssertGreaterThan(plenty.store.bytes, 5 << 20)
    }

    func testOnlyWhatMattersSolvesAgain() throws {
        var (scene, id) = try busy()
        let inputs = { (doc: DocumentSnapshot) in try ParticleInputs(doc, clipID: doc.renderSettings.activeClipID, emitter: id).digest() }
        let before = try inputs(scene.doc), start = scene.doc
        scene.doc.objects[id]?.name = "Renamed"
        scene.doc.objects[id]?.particles?.colorOverLife = [.init(position: 0, color: .one)]
        try scene.add("Bystander", at: [9, 0, 0])
        XCTAssertEqual(try inputs(scene.doc), before)
        let paddle = try XCTUnwrap(start.objects.values.first { $0.name == "Paddle" }?.id), swirl = try XCTUnwrap(start.objects.values.first { $0.forceField != nil }?.id)
        for change in [{ $0.objects[id]?.particles?.drag = 1 }, { $0.objects[paddle]?.physics?.bounce = 0.9 }, { $0.objects[paddle]?.transform.scale.x = 3 },
                       { $0.objects[swirl]?.forceField?.strength = 4 }, { $0.objects[swirl]?.transform.translation.x = 4 }, { $0.physics = ScenePhysics(world: .init(gravity: [0, -1, 0])) },
                       { $0.clips = $0.clips.mapValues { var clip = $0; clip.tracks[0].keyframes[1].value = .vec3([0, 9, 0]); return clip } }] as [(inout DocumentSnapshot) -> Void] {
            var doc = start
            change(&doc)
            XCTAssertNotEqual(try inputs(doc), before)
            XCTAssertFalse(ParticleInputs.isSame(doc, start))
        }
    }

    // MARK: PART-05

    func testFreeFlightIsExact() throws {
        var scene = ParticleScene()
        let id = try scene.add("Tap", .plane(), at: [0, 3, 0], particles: still { ($0.speed, $0.gravity, $0.drag) = (.init(5), 1, 0.7) })
        let start = try scene.places(id, 0), t = 1.0, k = 0.7
        for (birth, p) in try scene.places(id, 24) {
            // The closed form of falling through still air.
            let y = (5 + 9.81 / k) * (1 - exp(-k * t)) / k - 9.81 * t / k
            XCTAssertEqual(p.y - start[birth]!.y, y, accuracy: 1e-5)
        }
        // Gravity as a share, and nothing in the way.
        try scene.run(.setParticles(settings: [id: still { $0.gravity = -0.5 }]))
        XCTAssertEqual(try scene.places(id, 24)[3]!.y, 3 + 9.81 / 4, accuracy: 1e-5)
    }

    func testNothingPassesAThinWallAt50MetresASecond() throws {
        for size in [0.002, 0.05, 0.4] {
            var scene = ParticleScene()
            let id = try scene.add("Gun", at: [-3, 5, 0], scale: [0.2, 0.2, 0.2], particles: still {
                ($0.burst, $0.rate, $0.speed, $0.life, $0.size, $0.spread, $0.gravity, $0.hit, $0.bounce) = (0, 5000, .init(50), .init(1), .init(size), .pi, 1, .bounce, 0.9)
            })
            try scene.add("Wall", at: [0, 0, 0], scale: [0.02, 400, 400], physics: .init(kind: .obstacle))
            for frame in stride(from: 1.0, to: 48, by: 3.7) {
                let places = try scene.places(id, frame).values
                XCTAssertGreaterThan(places.count, 100)
                XCTAssertEqual(places.count { $0.x > -0.01 }, 0, "size \(size) frame \(frame)")
                XCTAssertEqual(places.count { $0.y < -1e-6 }, 0, "size \(size) frame \(frame)")
            }
        }
    }

    func testBounceRestAndFriction() throws {
        var scene = ParticleScene()
        // Down from 2 metres: the plane is turned over.
        let turned = Quatd(axis: [1, 0, 0], angleRadians: .pi)
        let id = try scene.add("Drop", .plane(), at: [0, 2.05, 0], rotation: turned, particles: still {
            ($0.gravity, $0.size, $0.hit, $0.bounce, $0.friction) = (1, .init(0.1), .bounce, 0.5, 0)
        })
        let height = { (frame: Double) in try scene.places(id, frame)[0]!.y }
        // It falls 2 metres in 0.6386 seconds and comes back to a quarter of that 0.3193 seconds later.
        XCTAssertEqual(try height(15), 2.05 - 9.81 / 2 * 0.625 * 0.625, accuracy: 1e-5)
        XCTAssertEqual(try height(23), 0.55, accuracy: 0.002)
        XCTAssertEqual(try height(150), 0.05, accuracy: 1e-4)
        XCTAssertEqual(try height(151), 0.05, accuracy: 1e-4)

        // Sliding on a slope: gravity along it, less friction.
        let slope = Double.pi / 6, tilt = Quatd(axis: [0, 0, 1], angleRadians: -slope)
        for (friction, expected) in [(0.0, 9.81 * sin(slope)), (0.08, 9.81 * (sin(slope) - 0.2 * cos(slope))), (8, 0)] {
            var scene = ParticleScene()
            try scene.add("Slope", at: [0, 5, 0], scale: [30, 0.1, 30], rotation: tilt, physics: .init(kind: .obstacle, friction: 0.5))
            let normal = SIMD3(sin(slope), cos(slope), 0)
            let id = try scene.add("Drop", .plane(), at: SIMD3(0, 5, 0) + normal * 0.11, rotation: tilt, particles: still {
                ($0.gravity, $0.size, $0.hit, $0.bounce, $0.friction) = (1, .init(0.1), .bounce, 0, friction)
            })
            let start = try scene.places(id, 0)[0]!, end = try scene.places(id, 24)[0]!
            XCTAssertEqual(simd_dot(end - start, SIMD3(cos(slope), -sin(slope), 0)), expected / 2, accuracy: 0.1, "friction \(friction)")
            XCTAssertEqual(simd_dot(end - SIMD3(0, 5, 0), normal), 0.1, accuracy: 1e-4)
        }
    }

    func testAMovingBodyCarriesAndPushes() throws {
        var scene = ParticleScene()
        let id = try scene.add("Dust", at: [1, 1, 0], scale: [0.1, 0.1, 0.1], particles: still { ($0.hit, $0.bounce, $0.size) = (.bounce, 0, .init(0.02)) })
        let wall = try scene.add("Ram", at: [-1, 1, 0], scale: [0.02, 4, 4], physics: .init(kind: .obstacle, bounce: 0))
        try scene.animate(wall, [(0, [-1, 1, 0]), (24, [23, 1, 0])], end: 24)
        // None is left behind, and all lie against the wall or were pushed off by nothing.
        for frame in [3.0, 6.5, 12, 23] {
            let places = try scene.places(id, frame).values
            XCTAssertEqual(places.count, 1000)
            XCTAssertGreaterThan(places.map(\.x).min()!, -1 + frame + 0.0199, "frame \(frame)")
        }

        // A paddle that turns sweeps them along as well, and none ends up behind it.
        var mill = ParticleScene()
        let dust = try mill.add("Dust", at: [0.6, 1, 0.5], scale: [0.4, 0.4, 0.1], particles: still { ($0.hit, $0.bounce, $0.size, $0.friction) = (.bounce, 0, .init(0.02), 5) })
        let paddle = try mill.add("Paddle", at: [0, 1, 0], scale: [6, 3, 0.02], physics: .init(kind: .obstacle, friction: 5, bounce: 0))
        var clip = AnimationClip(name: "Turn", fps: 24, startFrame: 0, endFrame: 24)
        clip.tracks = [AnimationTrack(target: .objectRotation(paddle), keyframes: (0...4).map {
            Keyframe(tick: clip.tick(atFrame: $0 * 6), value: .quat(Quatd(axis: [0, 1, 0], angleRadians: -Double($0) * .pi / 4)), interpolation: .linear)
        })]
        mill.doc.clips[clip.id] = clip
        mill.doc.renderSettings.activeClipID = clip.id
        for frame in [6.0, 12, 18] {
            let angle = -frame / 24 * .pi, front = SIMD3(sin(angle), 0, cos(angle))
            let ahead = try mill.places(dust, frame).values.map { simd_dot($0 - SIMD3(0, 1, 0), front) }
            XCTAssertGreaterThan(ahead.min()!, 0.0195, "frame \(frame)")
        }

        try scene.run(.setParticles(settings: [id: still { $0.hit = .stick }]))
        let early = try scene.places(id, 6), late = try scene.places(id, 18)
        // Stuck ones ride along, and keep their place on the wall.
        for (birth, p) in early {
            XCTAssertEqual(late[birth]!.x - p.x, 12, accuracy: 1e-3)
            XCTAssertEqual(late[birth]!.y, p.y, accuracy: 1e-6)
        }
        try scene.run(.setParticles(settings: [id: still { $0.hit = .die }]))
        XCTAssertEqual(try scene.frame(id, 1).count, 1000)
        XCTAssertEqual(try scene.frame(id, 6).count, 0)
    }

    func testSolvedBodiesAreInTheWay() throws {
        var scene = ParticleScene()
        let box = try scene.add("Box", at: [0, 3, 0], physics: .init(bounce: 0))
        let id = try scene.add("Rain", .plane(), at: [0, 6, 0], scale: [0.2, 1, 0.2], particles: still { ($0.hit, $0.gravity, $0.size) = (.stick, 1, .init(0.02)) })
        try scene.run(.setPhysicsResult(try PhysicsRun.bake(scene.doc)))
        // The box lies on the floor by then, so the rain stops on its top.
        let clip = try XCTUnwrap(scene.doc.physics?.result?.clipID)
        scene.doc.renderSettings.activeClipID = clip
        XCTAssertNotNil(scene.doc.objects[box])
        for p in try scene.places(id, 60).values { XCTAssertEqual(p.y, 1.01, accuracy: 0.02) }
    }

    // MARK: Playback

    func testTheCanvasNeverWaitsAndHearsWhenAFrameIsReady() async throws {
        let (scene, id) = try busy(), doc = scene.doc, store = ParticleStore(), clip = doc.renderSettings.activeClipID, tick = scene.tick(50)
        let heard = OSAllocatedUnfairLock(initialState: false)
        let observer = NotificationCenter.default.addObserver(forName: ParticleStore.didChange, object: store, queue: nil) { _ in
            if (try? store.frame(doc, clipID: clip, emitter: id, tick: tick, waits: false))?.isExact == true { heard.withLock { $0 = true } }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let start = ContinuousClock.now, first = try store.frame(doc, clipID: clip, emitter: id, tick: tick, waits: false)
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(100))
        XCTAssertFalse(first.isExact)
        try await wait { heard.withLock { $0 } }
        XCTAssertTrue(heard.withLock { $0 }, "No notification came with the frame.")
        let shown = try store.frame(doc, clipID: clip, emitter: id, tick: tick, waits: false)
        XCTAssertEqual(ParticleScene.bits(shown), ParticleScene.bits(try scene.frame(id, 50)))
        // It goes on to the end of the clip.
        try await rest(store, doc.documentID)
        XCTAssertEqual(store.progress(of: doc.documentID), [.init(emitter: id, fraction: 1, isSolving: false)])
        store.forget(doc.documentID)
        XCTAssertTrue(store.progress(of: doc.documentID).isEmpty)
        XCTAssertEqual(store.bytes, 0)
    }

    /// Before the first frame, and with frames that hold nothing, there is no size to judge the room by.
    func testAnEmitterWithoutParticlesAndABudgetWithoutEnd() async throws {
        for budget in [Int.max, 1 << 40, 1, 0] {
            var scene = ParticleScene()
            let id = try scene.add("Quiet", particles: still { ($0.rate, $0.burst) = (0, 0) }), doc = scene.doc, store = ParticleStore(budget: budget)
            for frame in [0, 5, 9_000, 2_000_000] as [Double] {
                XCTAssertEqual(try store.frame(doc, clipID: nil, emitter: id, tick: scene.tick(frame), waits: false).count, 0)
                try await rest(store, doc.documentID)
                XCTAssertEqual(store.progress(of: doc.documentID).first?.isSolving, false, "budget \(budget) frame \(frame)")
                XCTAssertNil(store.progress(of: doc.documentID).first?.problem)
                XCTAssertEqual(try store.frame(doc, clipID: nil, emitter: id, tick: scene.tick(frame), waits: true).count, 0)
            }
        }
        let run = ParticleRun(try { var scene = ParticleScene(); let id = try scene.add("Quiet", particles: still()); return try ParticleInputs(scene.doc, clipID: nil, emitter: id) }(), digest: "")
        XCTAssertLessThanOrEqual(run.capacity(.max), ParticleEmitter.maximumFrames * 2)
    }

    /// Frames that do not fit are let go, and the background still comes to rest.
    func testTheBackgroundRestsWhenTheClipDoesNotFit() async throws {
        let (scene, id) = try busy(), doc = scene.doc, clip = doc.renderSettings.activeClipID
        for budget in [1, 200_000, 3 << 20] {
            let store = ParticleStore(budget: budget)
            for frame in [70.0, 20, 110] {
                _ = try store.frame(doc, clipID: clip, emitter: id, tick: scene.tick(frame), waits: false)
                try await rest(store, doc.documentID)
                XCTAssertEqual(store.progress(of: doc.documentID).first?.isSolving, false, "budget \(budget) frame \(frame)")
                let shown = try store.frame(doc, clipID: clip, emitter: id, tick: scene.tick(frame), waits: false)
                XCTAssertTrue(shown.isExact)
                XCTAssertEqual(ParticleScene.bits(shown), ParticleScene.bits(try scene.frame(id, frame)))
            }
        }
    }

    func testCancelStopsWithinHalfASecond() async throws {
        var scene = ParticleScene()
        try scene.add("Rock", .uvSphere(radius: 2, segments: 250, rings: 101), physics: .init(kind: .obstacle))
        let id = try scene.add("Rain", at: [0, 4, 0], scale: [3, 1, 3], particles: ParticleEmitter(rate: 0, burst: 100_000, life: .init(100), substeps: 16))
        let doc = scene.doc, store = ParticleStore(), tick = scene.tick(100)
        let work = Task.detached { () -> Duration? in
            do { _ = try store.frame(doc, clipID: nil, emitter: id, tick: tick, waits: true); return nil } catch is CancellationError { return .zero } catch { return .seconds(99) }
        }
        try await Task.sleep(for: .milliseconds(700))
        var start = ContinuousClock.now
        work.cancel()
        let end = await work.value
        XCTAssertEqual(end, .zero)
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(500))
        // The same in the background.
        _ = try store.frame(doc, clipID: nil, emitter: id, tick: tick, waits: false)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(store.progress(of: doc.documentID).first?.isSolving, true)
        start = .now
        store.cancel(doc.documentID)
        XCTAssertEqual(store.progress(of: doc.documentID).first?.isSolving, false)
        _ = try store.frame(doc, clipID: nil, emitter: id, tick: tick, waits: false)
        XCTAssertEqual(store.progress(of: doc.documentID).first?.isSolving, false)
        store.resume(doc.documentID)
        _ = try store.frame(doc, clipID: nil, emitter: id, tick: tick, waits: false)
        XCTAssertEqual(store.progress(of: doc.documentID).first?.isSolving, true)
        store.forget(doc.documentID)
    }

    /// How the work is cut follows the clock, so the cut may not change one bit: neither for particles in flight, nor on an obstacle, nor stuck to it.
    func testTheSizeOfABatchChangesNothing() throws {
        for hit in [ParticleEmitter.Hit.bounce, .stick] {
            var scene = ParticleScene()
            let id = try scene.add("Rain", at: [0, 1.5, 0], scale: [3, 1, 3], particles: ParticleEmitter(endFrame: 20, rate: 3000, burst: 18_000, life: .init(100), hit: hit, seed: 5))
            let rock = try scene.add("Rock", .uvSphere(radius: 1, segments: 24, rings: 12), physics: .init(kind: .obstacle))
            try scene.animate(rock, [(0, [0, 0, 0]), (24, [0.5, 0.5, 0])])
            try scene.run(.addObject(object: SceneObject(name: "Swirl", collectionID: scene.doc.rootCollectionID, kind: .empty,
                                                         forceField: ForceField(kind: .turbulence, strength: 3)), mesh: nil))
            let doc = scene.doc, tick = scene.tick(24)
            func solve(_ batch: Int?) throws -> ParticleFrame {
                try ParticleThreads.$fixedBatch.withValue(batch) { try ParticleStore().frame(doc, clipID: doc.renderSettings.activeClipID, emitter: id, tick: tick, waits: true) }
            }
            let usual = try solve(nil), bits = ParticleScene.bits(usual)
            XCTAssertGreaterThan(usual.count, 18_000)
            for batch in [1, 37, 512, 16_384, 1 << 30] { XCTAssertTrue(ParticleScene.bits(try solve(batch)) == bits, "\(hit), batches of \(batch)") }
            // The rock was in the way of some.
            var free = scene
            try free.run(.deleteObjects(objectIDs: [rock], keepChildren: false))
            let open = try ParticleStore().frame(free.doc, clipID: doc.renderSettings.activeClipID, emitter: id, tick: tick, waits: true)
            XCTAssertFalse(ParticleScene.bits(open) == bits)
        }
    }

    /// Ten quick edits of a large obstacle: old setups stop, and nothing keeps a closed document.
    func testSetupsDoNotPileUp() async throws {
        func alive() -> Int { ParticleSetup.count.withLock { $0.alive } }
        try await wait { alive() == 0 }
        ParticleSetup.count.withLock { $0.most = 0 }
        var scene = ParticleScene()
        let rock = try scene.add("Boulder", .uvSphere(radius: 2, segments: 250, rings: 101), physics: .init(kind: .obstacle))
        let id = try scene.add("Rain", at: [0, 4, 0], scale: [3, 1, 3], particles: ParticleEmitter(rate: 0, burst: 200, life: .init(100)))
        let store = ParticleStore()
        var most = 0
        for edit in 1...10 {
            try scene.run(.setTransform(objectID: rock, transform: Transform(scale: SIMD3(repeating: 1 + Double(edit) / 10))))
            _ = try store.frame(scene.doc, clipID: nil, emitter: id, tick: scene.tick(5), waits: false)
            try await Task.sleep(for: .milliseconds(60))
            most = max(most, alive())
        }
        XCTAssertGreaterThan(most, 0)
        XCTAssertLessThanOrEqual(ParticleSetup.count.withLock { $0.most }, 2)
        // The last one is used, and stays for the next frame.
        try await rest(store, scene.doc.documentID)
        let shown = try store.frame(scene.doc, clipID: nil, emitter: id, tick: scene.tick(5), waits: false)
        XCTAssertTrue(shown.isExact)
        XCTAssertEqual(ParticleScene.bits(shown), ParticleScene.bits(try ParticleStore().frame(scene.doc, clipID: nil, emitter: id, tick: scene.tick(5), waits: true)))
        try await wait { alive() == 0 }
        XCTAssertEqual(alive(), 0)
        // Closed while a setup is at work.
        try scene.run(.setTransform(objectID: rock, transform: Transform(scale: SIMD3(repeating: 3))))
        _ = try store.frame(scene.doc, clipID: nil, emitter: id, tick: scene.tick(5), waits: false)
        try await wait { alive() > 0 }
        store.forget(scene.doc.documentID)
        try await wait { alive() == 0 && store.runCount == 0 }
        XCTAssertEqual(alive(), 0)
        XCTAssertEqual(store.runCount, 0, "A closed document is still held.")
    }

    /// The shape of a large obstacle takes seconds. A stop does not wait for it, and leaves nothing half done behind.
    func testAStopDuringTheSetupIsQuickAndLeavesNoTrace() throws {
        var scene = ParticleScene()
        try scene.add("Boulder", .uvSphere(radius: 2, segments: 300, rings: 201), physics: .init(kind: .obstacle))
        let id = try scene.add("Rain", at: [0, 4, 0], scale: [3, 1, 3], particles: ParticleEmitter(rate: 0, burst: 200, life: .init(100)))
        let doc = scene.doc, store = ParticleStore(), tick = scene.tick(20)
        // Measured from a point in time, not from the last question: a long silence before that question is the fault to find.
        for _ in 0..<3 {
            let stop = ContinuousClock.now + .milliseconds(50)
            XCTAssertThrowsError(try store.frame(doc, clipID: nil, emitter: id, tick: tick, waits: true) { .now < stop }) {
                XCTAssertTrue($0 is CancellationError, "\($0)")
            }
            XCTAssertLessThan(ContinuousClock.now - stop, .milliseconds(500))
        }
        let after = try store.frame(doc, clipID: nil, emitter: id, tick: tick, waits: true)
        XCTAssertEqual(ParticleScene.bits(after), ParticleScene.bits(try ParticleStore().frame(doc, clipID: nil, emitter: id, tick: tick, waits: true)))
        XCTAssertEqual(after.count, 200)
    }

    func testAProblemIsReportedWithoutBlockingTheCanvas() async throws {
        var scene = ParticleScene()
        let id = try scene.add("Sheet", .plane(), particles: still { $0.origin = .volume }), doc = scene.doc, store = ParticleStore()
        let told = expectation(forNotification: ParticleStore.didChange, object: store) { _ in store.progress(of: doc.documentID).first?.problem != nil }
        told.assertForOverFulfill = false
        XCTAssertEqual(try store.frame(doc, clipID: nil, emitter: id, tick: 0, waits: false).count, 0)
        await fulfillment(of: [told], timeout: 20)
        XCTAssertTrue(try XCTUnwrap(store.progress(of: doc.documentID).first?.problem).contains("‘Sheet’"))
        XCTAssertFalse(try XCTUnwrap(store.progress(of: doc.documentID).first).isSolving)
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full)
        XCTAssertTrue(packet.hasBlockingErrors)
        XCTAssertTrue(packet.diagnostics.contains { $0.code == "PARTICLES_FAILED" && $0.targetEntity == id.uuidString })
    }

    func testMeshOnlyWorkAndDisabledEmittersShowNone() throws {
        var scene = ParticleScene()
        let id = try scene.add("Tap", particles: still())
        XCTAssertTrue(SceneEvaluator(particles: .hidden).evaluate(snapshot: scene.doc, frame: 0).instanceBatches.isEmpty)
        try scene.run(.setParticles(settings: [id: still { ($0.isEnabled, $0.showsEmitter) = (false, false) }]))
        let packet = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 0)
        XCTAssertTrue(packet.instanceBatches.isEmpty)
        XCTAssertEqual(packet.instances.count, 1)
    }

    /// Far from the origin a particle still moves smoothly.
    func testPlacesKeepTheirPrecisionFarAway() throws {
        var scene = ParticleScene()
        let id = try scene.add("Tap", .plane(), at: [1e6, 10, 0], particles: still { $0.speed = .init(1) })
        let a = try scene.places(id, 10)[5]!, b = try scene.places(id, 11)[5]!
        XCTAssertEqual(b.y - a.y, 1 / 24, accuracy: 1e-6)
    }
}
