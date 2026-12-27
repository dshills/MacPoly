@testable import PolyCore
import PolyAutomation
@testable import PolyEvaluation
import XCTest
import os
import simd

/// Particles, forces and shattering through the commands that scripts and agents share, with the real cutter.
final class EffectCommandTests: XCTestCase {
    private var scene = DocumentSnapshot.makeEmpty()
    private var box = ObjectID(), drop = ObjectID()

    override func setUpWithError() throws {
        scene = .makeEmpty()
        for (id, name, x) in [(box, "Box", 0.0), (drop, "Drop", 5)] {
            let mesh = MeshHandle.cube()
            let object = SceneObject(id: id, name: name, collectionID: scene.rootCollectionID, transform: Transform(translation: [x, 1, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
            scene = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: scene, selection: SelectionState()).get().snapshot
        }
    }

    private func run(_ commands: [[String: Any]], on start: DocumentSnapshot? = nil) throws -> (history: TransactionHistory, replies: [[String: Any]]) {
        let start = start ?? scene
        let request = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": commands] as [String: Any])
        let plan = try AutomationRegistry.prepare(request, snapshot: start, services: .evaluated())
        let history = TransactionHistory(initialSnapshot: start)
        XCTAssertTrue(history.commit(command: try XCTUnwrap(plan.command)).isCommitted)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
        return (history, try XCTUnwrap(reply["results"] as? [[String: Any]]))
    }

    private func assertRefused(_ command: [String: Any], _ text: String, on start: DocumentSnapshot? = nil, line: UInt = #line) {
        XCTAssertThrowsError(try run([command], on: start), line: line) {
            XCTAssertTrue($0.localizedDescription.contains(text), $0.localizedDescription, line: line)
        }
    }

    func testParticlesStartChangeAndStop() throws {
        let id = box.uuidString
        let (history, _) = try run([
            ["op": "particles.set", "id": id, "starter": "sparks"],
            ["op": "particles.set", "id": id, "settings": ["rate": 12, "spreadDegrees": 180, "turn": 90, "lookObjects": [drop.uuidString], "hit": "stick", "seed": 7,
                                                             "sizeOverLife": [0, 1, 1, 0], "colorOverLife": [0, 1, 0, 0, 1, 1, 0, 0, 1, 0]] as [String: Any]]
        ])
        let p = try XCTUnwrap(history.currentSnapshot.objects[box]?.particles)
        XCTAssertEqual([p.rate, p.spread, p.turn.value], [12, .pi, .pi / 2])
        XCTAssertEqual(p.look, .objects([drop]))
        XCTAssertEqual(p.hit, .stick)
        XCTAssertEqual(p.seed, 7)
        XCTAssertEqual(p.sizeOverLife, [[0, 1], [1, 0]])
        XCTAssertEqual(p.colorOverLife, [.init(position: 0, color: [1, 0, 0, 1]), .init(position: 1, color: [0, 0, 1, 0])])
        XCTAssertEqual(p.gravity, scene.particles(of: box, starter: .sparks).gravity, "what was not named stays")
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "one undo step")

        var given = scene
        given.objects[box]?.particles = p
        let plain = try run([["op": "particles.set", "id": id, "settings": ["sizeOverLife": [], "colorOverLife": [], "look": "ball"] as [String: Any]]], on: given).history.currentSnapshot
        XCTAssertEqual(plain.objects[box]?.particles?.sizeOverLife, [])
        XCTAssertEqual(plain.objects[box]?.particles?.colorOverLife, [])
        XCTAssertEqual(plain.objects[box]?.particles?.look, .ball)
        XCTAssertNil(try run([["op": "particles.remove", "id": id]], on: given).history.currentSnapshot.objects[box]?.particles)

        for (settings, text) in [(["rat": 1], "rat"), (["rate": "many"], "rate"), (["look": "cube"], "ball"), (["lookObjects": [UUID().uuidString]], "lookObjects"),
                                 (["sizeOverLife": [0, 1, 1]], "sizeOverLife"), (["colorOverLife": [0, 1, 0, 0]], "colorOverLife"), (["seed": -1], "seed"),
                                 (["look": "ball", "lookObjects": [drop.uuidString]], "Use one of"), (["rate": -5], "‘Box’")] as [([String: Any], String)] {
            assertRefused(["op": "particles.set", "id": id, "settings": settings], text)
        }
        assertRefused(["op": "particles.set", "id": id, "starter": "lava"], "starter")
        assertRefused(["op": "particles.remove", "id": id], "no particles")
    }

    func testForcesAreAddedChangedAndRemoved() throws {
        let id = ObjectID(), own = ["id": id.uuidString]
        let (history, _) = try run([["op": "force.add", "id": id.uuidString, "name": "Fan", "kind": "wind", "nearID": box.uuidString, "settings": ["strength": 9, "radius": 4] as [String: Any]]])
        let fan = try XCTUnwrap(history.currentSnapshot.objects[id])
        XCTAssertEqual([fan.forceField?.strength, fan.forceField?.radius], [9, 4])
        XCTAssertEqual(fan.transform, EffectPlacement.force(.wind, name: "Fan", near: box, in: scene).transform, "it stands where the Add panel puts it")
        let start = history.currentSnapshot
        let swirl = try run([["op": "force.set", "id": id.uuidString, "kind": "turbulence", "settings": ["swirlSize": 0.5, "radius": 0, "affects": ["particles"]] as [String: Any]]],
                            on: start).history.currentSnapshot.objects[id]?.forceField
        XCTAssertEqual(swirl?.kind, .turbulence)
        XCTAssertEqual(swirl?.scale, 0.5)
        XCTAssertNil(swirl?.radius)
        XCTAssertEqual(swirl?.affects, [.particles])
        let gone = try run([own.merging(["op": "force.remove"]) { $1 }], on: start).history.currentSnapshot
        XCTAssertNotNil(gone.objects[id])
        XCTAssertNil(gone.objects[id]?.forceField)
        assertRefused(own.merging(["op": "force.set"]) { $1 }, "not a force yet", on: gone)
        assertRefused(["op": "force.set", "id": id.uuidString, "settings": ["swirlSize": 1]], "turbulence", on: start)
        assertRefused(["op": "force.set", "id": id.uuidString, "settings": ["affects": ["ghosts"]]], "affects", on: start)
        assertRefused(["op": "force.set", "id": box.uuidString, "kind": "wind"], "empty object", on: start)
        assertRefused(["op": "force.remove", "id": id.uuidString], "not a force", on: gone)
    }

    func testAScriptHearsThatPiecesAreTooWeakToStand() throws {
        let id = box.uuidString
        let (history, replies) = try run([["op": "shatter.break", "id": id, "settings": ["pieces": 8, "strength": 1] as [String: Any]]])
        let needed = try XCTUnwrap(replies[0]["neededStrength"] as? Double)
        XCTAssertEqual(replies[0]["strength"] as? Double, 1)
        XCTAssertGreaterThan(needed, 1)
        XCTAssertTrue(try XCTUnwrap(replies[0]["warning"] as? String).contains("own weight"))
        let firm = try run([["op": "shatter.set", "id": id, "settings": ["strength": needed * 2]]], on: history.currentSnapshot).replies[0]
        XCTAssertNil(firm["warning"])
        XCTAssertNil(firm["neededStrength"], "it has enough")
        let weak = try run([["op": "shatter.set", "id": id, "settings": ["strength": 2, "mass": 9]]], on: history.currentSnapshot).replies[0]
        XCTAssertNotNil(weak["warning"])
        XCTAssertNil(try run([["op": "shatter.break", "id": id]]).replies[0]["warning"], "by default it stands")
    }

    /// Work that ends well only when its own task is told to stop. A stop that never arrives fails the test after ten seconds.
    private final class Endless: Sendable {
        struct NeverStopped: Error {}
        private let started = OSAllocatedUnfairLock(initialState: false)
        let ended = XCTestExpectation(description: "the work itself ends")
        var isRunning: Bool { started.withLock { $0 } }
        func work() throws {
            started.withLock { $0 = true }
            defer { ended.fulfill() }
            for _ in 0..<10_000 {
                try Task.checkCancellation()
                usleep(1000)
            }
            throw NeverStopped()
        }
    }

    /// Scripts wait on a thread without a task. Stop still has to reach the solver in the middle of a trial.
    func testStoppingAScriptEndsTheTrialToo() throws {
        let broken = try run([["op": "shatter.break", "id": box.uuidString, "settings": ["pieces": 4, "strength": 5000] as [String: Any]]]).history.currentSnapshot
        let request = { (command: [String: Any]) in try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [command]] as [String: Any]) }
        for (command, start) in [(["op": "shatter.set", "id": box.uuidString, "settings": ["strength": 2]] as [String: Any], broken),
                                 (["op": "shatter.break", "id": drop.uuidString], scene)] {
            let endless = Endless()
            var services = AutomationServices.evaluated()
            services.footing = { _, _ in try endless.work(); return nil }
            services.shatter = { _, _, _ in try endless.work(); throw CancellationError() }
            let data = try request(command), used = services, ended = expectation(description: "the script ends")
            Thread {
                do {
                    _ = try AutomationRegistry.prepare(data, snapshot: start, services: used, cancelled: { endless.isRunning })
                    XCTFail("It was stopped.")
                } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
                ended.fulfill()
            }.start()
            wait(for: [ended, endless.ended], timeout: 20)
        }
    }

    /// Agents run the same commands inside a task, which is told to stop directly.
    func testStoppingAnAgentsTaskEndsTheTrialToo() async throws {
        let endless = Endless(), box = box, scene = scene
        var services = AutomationServices.evaluated()
        services.shatter = { _, _, _ in try endless.work(); throw CancellationError() }
        let used = services, data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [["op": "shatter.break", "id": box.uuidString]]] as [String: Any])
        let task = Task.detached { _ = try AutomationRegistry.prepare(data, snapshot: scene, services: used, cancelled: { Task.isCancelled }) }
        for _ in 0..<1_000 {
            if endless.isRunning { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        task.cancel()
        guard endless.isRunning else { return XCTFail("The trial did not start.") }
        await fulfillment(of: [endless.ended], timeout: 20)
        guard case .failure(let error) = await task.result else { return XCTFail("It was stopped.") }
        XCTAssertTrue(error is CancellationError, "\(error)")
    }

    /// An extension runs in a task, and its time can be up while nobody has stopped that task.
    func testATimeLimitEndsTheTrialInsideATask() async throws {
        let endless = Endless(), box = box, scene = scene
        var services = AutomationServices.evaluated()
        services.shatter = { _, _, _ in try endless.work(); throw CancellationError() }
        let used = services, data = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [["op": "shatter.break", "id": box.uuidString]]] as [String: Any])
        let result = await Task.detached { try AutomationRegistry.prepare(data, snapshot: scene, services: used, cancelled: { endless.isRunning }) }.result
        guard case .failure(let error) = result else { return XCTFail("Its time was up.") }
        XCTAssertTrue(error is CancellationError, "\(error)")
        await fulfillment(of: [endless.ended], timeout: 20)
    }

    func testAnObjectBreaksHoldsAndGoesBackTogether() throws {
        let id = box.uuidString
        let (history, replies) = try run([["op": "shatter.break", "id": id, "settings": ["pieces": 8, "seed": 3, "strength": 5000] as [String: Any]]])
        let broken = history.currentSnapshot, names = try XCTUnwrap(replies[0]["pieces"] as? [String]), mass = try XCTUnwrap(replies[0]["mass"] as? Double)
        XCTAssertGreaterThanOrEqual(names.count, 8)
        // The button in the inspector does the same with the same settings.
        let button = try Shatter.result(scene, object: box, settings: ShatterSettings(pieces: 8, seed: 3, strength: 5000))
        XCTAssertEqual(button.pieces.count, names.count)
        XCTAssertEqual(button.pieces.reduce(0) { $0 + ($1.physics?.mass ?? 0) }, mass, accuracy: mass * 1e-9)
        XCTAssertEqual(broken.shatterGroups.first?.strength, 5000)
        XCTAssertEqual(broken.objects[box]?.viewportVisible, false)

        let set = try run([["op": "shatter.set", "id": names[0], "settings": ["strength": 9000, "mass": 40]]], on: broken).history.currentSnapshot
        XCTAssertEqual(set.shatterGroups[0].strength, 9000)
        XCTAssertEqual(set.shatterGroups[0].mass(in: set), 40, accuracy: 1e-6)
        let back = try run([["op": "shatter.restore", "id": id]], on: set).history.currentSnapshot
        XCTAssertEqual(back.objects, scene.objects)
        XCTAssertTrue(back.shatterGroups.isEmpty)

        assertRefused(["op": "shatter.break", "id": id, "settings": ["pieces": 1]], "2 to 500")
        assertRefused(["op": "shatter.break", "id": id, "settings": ["insideMaterial": "Clay"]], "insideMaterial")
        assertRefused(["op": "shatter.set", "id": names[0], "settings": [:] as [String: Any]], "strength", on: broken)
        assertRefused(["op": "shatter.set", "id": drop.uuidString, "settings": ["mass": 1]], "held together", on: broken)
        let orphans = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [box], keepChildren: true), to: broken, selection: SelectionState()).get().snapshot
        assertRefused(["op": "shatter.restore", "id": names[0]], "original was deleted", on: orphans)
    }
}

/// Particles beside what arrived in main at the same time.
final class ParticleNeighborTests: XCTestCase {
    private func emitter() -> ParticleEmitter {
        ParticleEmitter(rate: 0, burst: 200, speed: .init(0), life: .init(10), size: .init(0.05), spread: 0, inherit: 0, gravity: 0, drag: 0, hit: .ignore)
    }

    /// The points of a sheet, one metre higher in every frame.
    private func rising(_ mesh: MeshHandle) throws -> MeshMotion {
        let rest = withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
        return try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: (0...10).map { step in rest.map { $0 + [0, Double(step), 0] } })
    }

    func testParticlesLeaveASurfaceWithRecordedMotion() throws {
        var scene = ParticleScene()
        let mesh = MeshHandle.plane(), sheet = try scene.add("Sheet", mesh, particles: emitter())
        scene.doc.objects[sheet]?.particles?.startFrame = 4
        let clip = AnimationClip(name: "Shot", fps: 24, startFrame: 0, endFrame: 20)
        scene.doc.clips[clip.id] = clip
        scene.doc.renderSettings.activeClipID = clip.id
        let still = scene.doc
        func heights(_ doc: DocumentSnapshot) throws -> [Double] {
            ParticleScene.places(try scene.store.frame(doc, clipID: clip.id, emitter: sheet, tick: scene.tick(5), waits: true)).values.map(\.y)
        }
        XCTAssertEqual(try heights(still).max() ?? -1, 0, accuracy: 1e-4)
        var doc = still
        doc.meshCaches[sheet] = MeshCache(motion: try rising(mesh), name: "Sheet")
        // The same store: a new recording, another speed and a stop all solve again.
        for (change, height) in [({ _ in }, 4.0), ({ $0.speed = 2 }, 8), ({ $0.delay = 1.0 / 24 }, 3), ({ $0.isPlaying = false }, 0)] as [((inout MeshCache) -> Void, Double)] {
            var changed = doc
            change(&changed.meshCaches[sheet]!)
            let found = try heights(changed)
            XCTAssertEqual(found.count, 200)
            XCTAssertEqual(found.min() ?? -1, height, accuracy: 1e-3)
            XCTAssertEqual(found.max() ?? -1, height, accuracy: 1e-3)
        }
        var renamed = doc
        renamed.meshCaches[sheet]?.name = "Other"
        func digest(_ doc: DocumentSnapshot) throws -> String { try ParticleInputs(doc, clipID: clip.id, emitter: sheet).digest() }
        XCTAssertEqual(try digest(renamed), try digest(doc))
    }

    /// A modifier can read several objects and a picture. All of them shape the surface that particles leave.
    func testParticlesNoticeWhatTheModifiersOfTheirEmitterRead() throws {
        var scene = ParticleScene()
        let start = try scene.add("Start", at: [-3, 0, 0]), end = try scene.add("End", at: [3, 0, 0]), near = try scene.add("Near", at: [0, 0, 3])
        let hose = try scene.add("Hose", MeshHandle.plane(), particles: emitter())
        let picture = ImageResource(name: "Bumps", format: .png, width: 1, height: 1, encodedBytes: Data([1]))
        scene.doc.images[picture.id] = picture
        guard case .mesh(var data) = scene.doc.objects[hose]?.kind else { return XCTFail("No mesh") }
        data.modifiers = [ModifierSpec(kind: .shape(.span(.init(from: start, to: end)))),
                          ModifierSpec(kind: .shape(.relief(.init(image: picture.id))), reach: .init(.near(.init(object: near))))]
        scene.doc.objects[hose]?.kind = .mesh(data)
        let doc = scene.doc
        func digest(_ doc: DocumentSnapshot) throws -> String { try ParticleInputs(doc, clipID: nil, emitter: hose).digest() }
        let before = try digest(doc)
        XCTAssertEqual(try digest(doc), before)
        XCTAssertTrue(ParticleInputs.isSame(doc, doc))
        for id in [start, end, near] {
            var moved = doc
            moved.objects[id]?.transform.translation.y += 1
            XCTAssertNotEqual(try digest(moved), before, doc.objects[id]?.name ?? "")
        }
        var painted = doc
        painted.images[picture.id] = ImageResource(id: picture.id, name: "Bumps", format: .png, width: 1, height: 1, encodedBytes: Data([2]))
        XCTAssertNotEqual(try digest(painted), before)
        XCTAssertFalse(ParticleInputs.isSame(painted, doc))
    }

    /// The node graph of an emitter can read another object. Particles leave what it makes, wherever that object goes.
    func testParticlesLeaveWhatANodeGraphReads() throws {
        var scene = ParticleScene()
        let sheet = try scene.add("Sheet", MeshHandle.plane(), at: [0, 5, 0]), host = try scene.add("Host", particles: emitter())
        let graph = GraphSketch(nodes: [("Read", .objectInfo, ["object": .string(sheet.uuidString), "asInstance": .bool(false)], nil), ("Out", .groupOutput, [:], nil)],
                                links: ["Read.Geometry > Out.Geometry"]).graph()
        try scene.run(.setGeometryGraph(objectID: host, graph: graph))
        for height in [5.0, 8.0] {
            scene.doc.objects[sheet]?.transform.translation.y = height
            let found = try scene.places(host, 1).values.map(\.y)
            XCTAssertEqual(found.count, 200)
            XCTAssertEqual(found.min() ?? 0, height, accuracy: 1e-3)
            XCTAssertEqual(found.max() ?? 0, height, accuracy: 1e-3)
        }
    }

    /// What a graph reads is part of the shape that bodies collide with, also through a second graph, and a recorded result notices it.
    func testBodiesCollideWithWhatANodeGraphReads() throws {
        func reads(_ id: ObjectID, _ space: String = "relative") -> GeometryNodeGraph {
            GraphSketch(nodes: [("Read", .objectInfo, ["object": .string(id.uuidString), "asInstance": .bool(false), "space": .string(space)], nil), ("Out", .groupOutput, [:], nil)],
                        links: ["Read.Geometry > Out.Geometry"]).graph()
        }
        for chained in [false, true] {
            var scene = ParticleScene()
            let table = try scene.add("Table", .cube(size: [4, 1, 4]), at: [0, 3, 0]), middle = try scene.add("Middle")
            let floor = try scene.add("Floor", physics: .init(kind: .obstacle, shape: .mesh)), other = try scene.add("Other", at: [9, 0, 0])
            try scene.add("Ball", at: [0, 8, 0], physics: .init())
            try scene.run(.setGeometryGraph(objectID: middle, graph: reads(table)))
            try scene.run(.setGeometryGraph(objectID: floor, graph: reads(chained ? middle : table)))
            func digest(_ change: (inout DocumentSnapshot) -> Void = { _ in }) throws -> String {
                var doc = scene.doc
                change(&doc)
                return try PhysicsSetup(doc, sourceClipID: nil).digest()
            }
            func top() throws -> Double {
                let reader = try PhysicsShapeReader(PhysicsSetup(scene.doc, sourceClipID: nil))
                return try reader.shape(of: floor, scaledBy: matrix_identity_double3x3, name: "Floor").points.map(\.y).max() ?? 0
            }
            XCTAssertEqual(try top(), 3.5, accuracy: 1e-9)
            let first = try digest(), wide = MeshHandle.cube(size: [4, 2, 4])
            XCTAssertEqual(first, try digest())
            XCTAssertEqual(first, try digest { $0.objects[table]?.name = "Desk"; $0.objects[other]?.transform.translation.y = 1 }, "Neither a name nor another object counts")
            XCTAssertNotEqual(first, try digest { $0.objects[table]?.transform.translation.y = 2 })
            XCTAssertNotEqual(first, try digest { $0.meshes[wide.meshID] = wide; $0.objects[table]?.kind = .mesh(.init(meshID: wide.meshID)) })
            scene.doc.objects[table]?.transform.translation.y = 2
            XCTAssertEqual(try top(), 2.5, accuracy: 1e-9)
            guard !chained else { continue }
            try scene.run(.setGeometryGraph(objectID: floor, graph: reads(table, "original")))
            XCTAssertEqual(try digest(), try digest { $0.objects[table]?.transform.translation.y = 6 }, "In its own space, the table may stand anywhere")
            XCTAssertNotEqual(try digest(), try digest { $0.meshes[wide.meshID] = wide; $0.objects[table]?.kind = .mesh(.init(meshID: wide.meshID)) })
        }
    }

    /// The Follow modifier sees its target with its shape keys. A target without any leaves recorded results alone.
    func testBodiesNoticeThePoseOfAModifierTarget() throws {
        var scene = ParticleScene()
        let guide = try scene.add("Guide")
        let floor = try scene.add("Floor", physics: .init(kind: .obstacle, shape: .mesh))
        let ground = try XCTUnwrap(scene.doc.objects[floor]?.kind.meshData?.meshID), shape = try XCTUnwrap(scene.doc.objects[guide]?.kind.meshData?.meshID)
        scene.doc.objects[floor]?.kind = .mesh(.init(meshID: ground,
            modifiers: [ModifierSpec(kind: .boolean(operation: .union, targetObjectID: guide))]))
        func digest(_ weight: Double?) throws -> String {
            var doc = scene.doc
            if let weight {
                doc.objects[guide]?.kind = .mesh(.init(meshID: shape,
                    shapeKeys: [ShapeKey(id: ShapeKeyID(rawValue: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!), name: "Up", weight: weight, vertexDeltas: [0: [0, 1, 0]])]))
            }
            return try PhysicsSetup(doc, sourceClipID: nil).digest()
        }
        XCTAssertEqual(Set([try digest(nil), try digest(0.25), try digest(1), try digest(1)]).count, 3)
    }

    /// A figure goes on with a clip of its own while the scene shows another. What bodies and particles meet follows that clip.
    func testBodiesAndParticlesNoticeTheOwnClipOfAFigure() throws {
        var scene = ParticleScene()
        let tap = try scene.add("Tap", at: [0, 20, 0], particles: emitter()), figure = try scene.add("Figure", physics: .init(kind: .obstacle, shape: .mesh))
        let rig = SkeletonResource.makeTwoBoneRig(), stranger = SkeletonResource.makeTwoBoneRig(name: "Stranger")
        func wave(_ rig: SkeletonResource, _ x: Double) -> AnimationClip {
            AnimationClip(name: "Wave", fps: 24, startFrame: 0, endFrame: 10, tracks: [AnimationTrack(target: .jointTranslation(rig.id, rig.joints[0].id), keyframes: [
                Keyframe(tick: 0, value: .vec3([x, 0, 0]), interpolation: .linear)])])
        }
        let own = wave(rig, 1), theirs = wave(stranger, 1), shot = AnimationClip(name: "Shot", fps: 24, startFrame: 0, endFrame: 20)
        for clip in [own, theirs, shot] { scene.doc.clips[clip.id] = clip }
        for (var bones, clip) in [(rig, own), (stranger, theirs)] {
            bones.carrier = RigCarrier(objectID: figure, clipID: clip.id)
            scene.doc.skeletons[bones.id] = bones
        }
        let mesh = try XCTUnwrap(scene.doc.objects[figure]?.kind.meshData?.meshID)
        scene.doc.objects[figure]?.kind = .mesh(.init(meshID: mesh, skinBinding: .init(skeletonID: rig.id, vertexWeights: [:])))
        func digests(_ change: (inout DocumentSnapshot) -> Void) throws -> [String] {
            var doc = scene.doc
            change(&doc)
            return [try PhysicsSetup(doc, sourceClipID: shot.id).digest(), try ParticleInputs(doc, clipID: shot.id, emitter: tap).digest()]
        }
        // Particles that pass through everything have nothing to notice.
        let through = try digests { _ in }
        XCTAssertEqual(through[1], try digests { $0.clips[own.id]?.tracks = wave(rig, 2).tracks }[1])
        scene.doc.objects[tap]?.particles?.hit = .bounce
        let first = try digests { _ in }
        XCTAssertNotEqual(first[0], try digests { $0.clips[own.id]?.tracks = wave(rig, 2).tracks }[0])
        XCTAssertNotEqual(first[1], try digests { $0.clips[own.id]?.tracks = wave(rig, 2).tracks }[1])
        XCTAssertEqual(first, try digests { $0.clips[theirs.id]?.tracks = wave(stranger, 2).tracks }, "Bones that shape nothing here")
        // Every pass of the shot shows the same particles, while the figures just go on.
        let later = scene.doc.goingOn(for: 1000)
        XCTAssertNotEqual(later.skeletons, scene.doc.skeletons)
        XCTAssertEqual(try ParticleInputs(later, clipID: shot.id, emitter: tap).snapshot.skeletons, scene.doc.skeletons)
    }

    /// Physics only takes the keys of objects along. It still has to know that the clip on show moves the bones of a figure,
    /// or the figure's own clip starts and moves the goals of its limbs.
    func testAFiguresOwnClipStaysOffWhileTheClipOnShowMovesItsBones() throws {
        var scene = ParticleScene()
        let figure = try scene.add("Figure"), goal = try scene.add("Goal", physics: .init(kind: .obstacle))
        scene.doc.objects[goal]?.parentID = figure
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.ikConstraints = [IKConstraint(name: "Reach", endEffectorJointID: rig.joints[2].id, targetObjectID: goal)]
        func clip(_ name: String, _ target: TrackTarget, _ place: SIMD3<Double>) -> AnimationClip {
            AnimationClip(name: name, fps: 24, startFrame: 0, endFrame: 10, tracks: [AnimationTrack(target: target, keyframes: [
                Keyframe(tick: 0, value: .vec3(place), interpolation: .linear)])])
        }
        let own = clip("Own", .objectTranslation(goal), [5, 0, 0]), turn = clip("Turn", .jointTranslation(rig.id, rig.joints[0].id), [0, 1, 0])
        let empty = AnimationClip(name: "Empty", fps: 24, startFrame: 0, endFrame: 10)
        for clip in [own, turn, empty] { scene.doc.clips[clip.id] = clip }
        rig.carrier = RigCarrier(objectID: figure, clipID: own.id)
        scene.doc.skeletons[rig.id] = rig
        for (shown, x) in [(turn, 0.0), (empty, 5)] {
            let setup = PhysicsSetup(scene.doc, sourceClipID: shown.id)
            var small = PhysicsSampler(setup.trimmed(to: setup.placing), clipID: shown.id), whole = PhysicsSampler(scene.doc, clipID: shown.id)
            XCTAssertEqual(try small.sample(0).worlds[goal]?.columns.3.x, x, shown.name)
            XCTAssertEqual(try whole.sample(0).worlds[goal]?.columns.3.x, x, "\(shown.name), as the canvas shows it")
        }
    }

    func testAnObstacleWithAnotherRecordingIsAnotherObstacle() throws {
        var scene = ParticleScene()
        let mesh = MeshHandle.plane()
        let tap = try scene.add("Tap", at: [0, 20, 0], particles: ParticleEmitter()), floor = try scene.add("Floor", mesh, physics: .init(kind: .obstacle, shape: .mesh))
        let still = try ParticleInputs(scene.doc, clipID: nil, emitter: tap).digest()
        scene.doc.meshCaches[floor] = MeshCache(motion: try rising(mesh), name: "Floor")
        let moving = try ParticleInputs(scene.doc, clipID: nil, emitter: tap).digest()
        scene.doc.meshCaches[floor]?.speed = 2
        XCTAssertEqual(Set([still, moving, try ParticleInputs(scene.doc, clipID: nil, emitter: tap).digest()]).count, 3)
    }

    func testParticlesLeaveAnObjectThatStripsMove() throws {
        var scene = ParticleScene()
        let box = try scene.add("Box", particles: emitter())
        scene.doc.objects[box]?.particles?.startFrame = 12
        var walk = AnimationClip(name: "Walk", fps: 24, startFrame: 0, endFrame: 24)
        walk.tracks = [AnimationTrack(target: .objectTranslation(box), keyframes: [
            Keyframe(tick: 0, value: .vec3(.zero), interpolation: .linear), Keyframe(tick: walk.tick(atFrame: 24), value: .vec3([24, 0, 0]), interpolation: .linear)])]
        var shot = AnimationClip(name: "Shot", fps: 24, startFrame: 0, endFrame: 48)
        shot.action = ActionSettings(layers: [ActionLayer(name: "Moves", strips: [ActionStrip(clip: walk)])])
        scene.doc.clips[walk.id] = walk
        scene.doc.clips[shot.id] = shot
        scene.doc.renderSettings.activeClipID = shot.id
        let places = try scene.places(box, 13).values.map(\.x)
        XCTAssertEqual(places.count, 200)
        XCTAssertGreaterThanOrEqual(places.min() ?? 0, 11.4)
        XCTAssertLessThanOrEqual(places.max() ?? 0, 12.6, "Born in frame 12, where the strip has the box at 12 metres.")
        let before = try ParticleInputs(scene.doc, clipID: shot.id, emitter: box).digest()
        scene.doc.clips[shot.id]?.action?.layers[0].strips[0].start = walk.tick(atFrame: 6)
        XCTAssertNotEqual(try ParticleInputs(scene.doc, clipID: shot.id, emitter: box).digest(), before)
    }

    func testACameraSwitchLeavesParticlesAlone() throws {
        var scene = ParticleScene()
        let tap = try scene.add("Tap", particles: ParticleEmitter(rate: 240, speed: .init(2)))
        let cameras = ["Left", "Right"].map { SceneObject(name: $0, collectionID: scene.doc.rootCollectionID, transform: Transform(translation: [$0 == "Left" ? -5 : 5, 1, 0]), kind: .camera(.init())) }
        for camera in cameras { try scene.run(.addObject(object: camera)) }
        try scene.animate(tap, [(0, .zero), (24, [1, 0, 0])])
        let clip = try XCTUnwrap(scene.doc.renderSettings.activeClipID), plain = scene.doc
        scene.doc.clips[clip]?.action = ActionSettings()
        let switchTick = scene.tick(10)
        scene.doc.clips[clip]?.action?.markers = [ActionMarker(name: "A", tick: 0, camera: cameras[0].id), ActionMarker(name: "B", tick: switchTick, camera: cameras[1].id)]
        let evaluator = SceneEvaluator()
        var seen = [Double]()
        for frame in [9, 10, 11] {
            let packet = evaluator.evaluate(snapshot: scene.doc, clipID: clip, frame: frame)
            seen.append(packet.activeCamera.position.x)
            XCTAssertFalse(packet.instanceBatches.isEmpty)
            XCTAssertEqual(ParticleScene.bits(try scene.frame(tap, Double(frame))),
                           ParticleScene.bits(try ParticleStore().frame(plain, clipID: clip, emitter: tap, tick: scene.tick(Double(frame)), waits: true)))
        }
        XCTAssertEqual(seen, [-5, 5, 5])
    }
}
