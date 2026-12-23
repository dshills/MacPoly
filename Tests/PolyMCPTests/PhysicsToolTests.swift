import PolyCore
import PolyEvaluation
@testable import PolyMCP
import simd
import XCTest

/// All but `testRealEngineRunsThroughTheTool` use a small stand-in for the engine.
final class PhysicsToolTests: XCTestCase {
    private struct Stage {
        let host: InMemoryMCPDocumentHost
        let registry: MCPToolRegistry
        var ids = [String: ObjectID]()

        func call(_ tool: String, _ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: tool, arguments: more.merging(["action": .string(action)]) { a, _ in a })
        }
        func scene() async -> DocumentSnapshot { await host.readSnapshot() }
    }

    private static func inputs(_ snapshot: DocumentSnapshot) -> String {
        var scene = snapshot.physics ?? ScenePhysics()
        scene.result = nil
        let settings = snapshot.objects.values.sorted { $0.id < $1.id }.map { "\($0.name)\(String(describing: $0.physics))" }.joined()
        return String(settings.utf8.reduce(UInt64(scene.world.endFrame)) { $0 &* 31 &+ UInt64($1) })
    }

    /// Drops every rigid body by one meter and holds every cloth still.
    private static let fake = PhysicsService(
        status: { snapshot in
            guard snapshot.objects.values.contains(where: { $0.physics.map { $0.isEnabled && $0.kind != .obstacle } ?? false }) else { return .empty }
            guard let result = snapshot.physics?.result else { return .neverRun }
            return result.inputs == inputs(snapshot) ? .current : .outOfDate
        },
        problems: { snapshot in
            snapshot.objectOrder.compactMap { id in
                guard let physics = snapshot.objects[id]?.physics else { return nil }
                if physics.mass > 1000 { return PhysicsProblem(objectID: id, message: "It is too heavy. Lower its mass.") }
                return physics.mass > 500 ? PhysicsProblem(objectID: id, message: "It is very heavy.", isWarning: true) : nil
            }
        },
        bake: { snapshot, source, progress in
            let world = snapshot.physics?.world ?? PhysicsWorld()
            var clip = AnimationClip(id: snapshot.physics?.result?.clipID ?? ClipID(), name: "Physics", startFrame: world.startFrame, endFrame: world.endFrame)
            var motions = [ObjectID: MeshMotion]()
            for id in snapshot.objectOrder {
                guard let object = snapshot.objects[id], let physics = object.physics, physics.isEnabled else { continue }
                if physics.kind == .rigid {
                    let start = object.transform.translation
                    clip.tracks.append(AnimationTrack(target: .objectTranslation(id), keyframes: [
                        Keyframe(tick: clip.tick(atFrame: world.startFrame), value: .vec3(start)),
                        Keyframe(tick: clip.tick(atFrame: world.endFrame), value: .vec3(start - [0, 1, 0]))]))
                } else if physics.isDeformable, let mesh = object.kind.meshData.flatMap({ snapshot.meshes[$0.meshID] }) {
                    motions[id] = try MeshMotion(mesh: mesh, fps: 24, startFrame: world.startFrame, frames: [mesh.vertices.map { SIMD3(pgVec3d: $0.position) }])
                }
            }
            progress(1)
            return PhysicsBake(clip: clip, sourceClipID: source, inputs: inputs(snapshot), motions: motions)
        })

    private func stage(_ service: PhysicsService = PhysicsToolTests.fake, _ objects: [(String, Transform, MeshHandle)]? = nil) -> Stage {
        var scene = DocumentSnapshot.makeEmpty(), ids = [String: ObjectID]()
        for (name, transform, mesh) in objects ?? [
            ("Lower", Transform(translation: [0, 1, 0]), MeshHandle.cube()),
            ("Upper", Transform(translation: [0, 5, 0]), MeshHandle.cube()),
            ("Flag", Transform(translation: [5, 3, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 90)), MeshHandle.plane(segX: 4, segZ: 4))
        ] {
            let id = ObjectID()
            ids[name] = id
            scene.objects[id] = SceneObject(id: id, name: name, collectionID: scene.rootCollectionID, transform: transform, kind: .mesh(.init(meshID: mesh.meshID)))
            scene.objectOrder.append(id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(id)
            scene.meshes[mesh.meshID] = mesh
        }
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        var registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        registry.physics = service
        return Stage(host: host, registry: registry, ids: ids)
    }

    private func names(_ values: String...) -> JSONValue { .array(values.map { .string($0) }) }

    private func vec(_ value: SIMD3<Double>) -> JSONValue { .from(value) }

    private func assertRefused(_ stage: Stage, _ tool: String, _ action: String, _ more: [String: JSONValue], containing text: String,
                               file: StaticString = #filePath, line: UInt = #line) async {
        let before = await stage.scene().semanticHash()
        let reply = await stage.call(tool, action, more)
        XCTAssertTrue(reply.isError, "\(tool) \(action) \(more)", file: file, line: line)
        let said = reply.parsedText?.toPrettyJSONString() ?? ""
        XCTAssertTrue(said.contains(text), said, file: file, line: line)
        let after = await stage.scene().semanticHash()
        XCTAssertEqual(before, after, "A refusal changes nothing.", file: file, line: line)
    }

    func testObjectsKeepWhatIsNotPassed() async throws {
        let stage = stage(), untouched = await stage.scene().semanticHash()
        let made = await stage.call("object_physics", "apply", ["objects": names("Lower", "Upper", "Lower"), "mass": .double(12), "angularVelocity": vec([0, 180, 0]),
                                                                "groups": .array([.int(1), .int(32)]), "releaseFrame": .int(10)])
        XCTAssertFalse(made.isError)
        let lower = try XCTUnwrap(stage.ids["Lower"]), upper = try XCTUnwrap(stage.ids["Upper"])
        var scene = await stage.scene()
        for id in [lower, upper] {
            let physics = try XCTUnwrap(scene.objects[id]?.physics)
            XCTAssertEqual(physics.kind, .rigid)
            XCTAssertEqual(physics.angularVelocity.y, .pi, "Degrees come in, radians are stored.")
            XCTAssertEqual(physics.collisionGroups, 1 | 1 << 31)
        }
        let undone = try await stage.host.undo().snapshot
        XCTAssertEqual(undone.semanticHash(), untouched, "Two objects are one step.")
        _ = try await stage.host.redo()

        let changed = await stage.call("object_physics", "apply", ["objects": names("Upper"), "kind": .string("obstacle"), "shape": .string("mesh"), "releaseFrame": .null])
        XCTAssertFalse(changed.isError)
        scene = await stage.scene()
        XCTAssertEqual(scene.objects[upper]?.physics?.mass, 12)
        XCTAssertEqual(scene.objects[upper]?.physics?.shape, .mesh)
        XCTAssertNil(scene.objects[upper]?.physics?.releaseFrame)
        XCTAssertEqual(scene.objects[lower]?.physics?.releaseFrame, 10)
        let falling = await stage.call("object_physics", "apply", ["objects": names("Upper"), "kind": .string("rigid")])
        XCTAssertFalse(falling.isError, "The exact surface gives way when an obstacle starts to fall.")

        let report = await stage.call("object_physics", "inspect")
        let listed = try XCTUnwrap(report.parsedText?.objectValue?["objects"]?.arrayValue)
        XCTAssertEqual(listed.count, 2)
        XCTAssertEqual(listed[0].objectValue?["angularVelocity"]?.vec3Value, [0, 180, 0])
        XCTAssertEqual(listed[0].objectValue?["groups"], .array([.int(1), .int(32)]))

        for (more, text) in [
            (["objects": names("Upper"), "mass": .double(0)], "‘Upper’"), (["objects": names("Upper"), "shape": .string("mesh")], "Only obstacles"),
            (["objects": names("Upper"), "weight": .double(2)], "weight"), (["objects": names("Upper"), "mass": .string("heavy")], "mass"),
            (["objects": names("Upper"), "releaseFrame": .double(1.5)], "whole number"), (["objects": names("Upper"), "groups": .array([.int(0)])], "groups"),
            (["objects": names("Nobody")], "Nobody"), ([:], "objects")
        ] as [([String: JSONValue], String)] { await assertRefused(stage, "object_physics", "apply", more, containing: text) }

        let removed = await stage.call("object_physics", "remove", ["objects": names("Lower", "Upper")])
        XCTAssertFalse(removed.isError)
        let last = await stage.scene().semanticHash()
        XCTAssertEqual(last, untouched)
        await assertRefused(stage, "object_physics", "remove", ["objects": names("Lower")], containing: "no physics")
    }

    func testClothPresetsAndPins() async throws {
        let stage = stage(), flag = try XCTUnwrap(stage.ids["Flag"])
        func fabric() async -> PhysicsFabric? { await stage.scene().objects[flag]?.physics?.fabric }
        func pinned() async throws -> [SIMD3<Double>] {
            let scene = await stage.scene(), mesh = try XCTUnwrap(scene.objects[flag]?.kind.meshData.flatMap { scene.meshes[$0.meshID] })
            let ids = Set(scene.objects[flag]?.physics?.fabric.pinnedVertexIDs ?? []), world = scene.worldMatrix(objectID: flag)
            return mesh.vertices.filter { ids.contains($0.id) }.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
        }
        func pin(_ rule: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await stage.call("object_physics", "apply", more.merging(["objects": names("Flag"), "pinRule": .string(rule)]) { a, _ in a })
        }
        let made = await pin("top", ["kind": .string("cloth"), "fabric": .string("silk"), "bend": .double(0.3), "thickness": .double(0.02), "pinTarget": .string("Upper")])
        XCTAssertFalse(made.isError)
        let silk = await fabric()
        XCTAssertEqual(silk?.airDrag, PhysicsFabric().applying(.silk).airDrag)
        XCTAssertEqual(silk?.bend, 0.3, "A field wins over the preset.")
        XCTAssertEqual(silk?.pinTarget, stage.ids["Upper"])
        var places = try await pinned()
        XCTAssertEqual(places.count, 5, "The plane stands upright, so its top edge has five points.")
        XCTAssertTrue(places.allSatisfy { abs($0.y - 4) < 1e-9 })
        for (rule, count) in [("left", 5), ("topCorners", 2), ("corners", 4), ("openEdges", 16), ("bottom", 5)] {
            let reply = await pin(rule)
            XCTAssertFalse(reply.isError, rule)
            places = try await pinned()
            XCTAssertEqual(places.count, count, rule)
            if rule == "topCorners" { XCTAssertEqual(Set(places.map { $0.x.rounded() }), [4, 6]) }
        }
        let kept = await fabric()
        XCTAssertEqual(kept?.thickness, 0.02)
        await assertRefused(stage, "object_physics", "apply", ["objects": names("Flag"), "pinRule": .string("front")], containing: "flat")
        await assertRefused(stage, "object_physics", "apply", ["objects": names("Flag"), "pins": .array([.int(1 << 40)])], containing: "no vertex")
        await assertRefused(stage, "object_physics", "apply", ["objects": names("Flag", "Upper"), "pins": .array([])], containing: "one mesh")
        await assertRefused(stage, "object_physics", "apply", ["objects": names("Upper"), "pinRule": .string("openEdges")], containing: "closed")
        let now = await stage.scene(), mesh = try XCTUnwrap(now.objects[flag]?.kind.meshData.flatMap { now.meshes[$0.meshID] })
        let two = mesh.vertices.prefix(2).map(\.id)
        let explicit = await stage.call("object_physics", "apply", ["objects": names("Flag"), "pinTarget": .null, "pins": .array((two.reversed() + two).map { .int(Int64($0)) })])
        XCTAssertFalse(explicit.isError)
        let sorted = await fabric()
        XCTAssertEqual(sorted?.pinnedVertexIDs, two.sorted())
        XCTAssertNil(sorted?.pinTarget)
        let cleared = await pin("none")
        XCTAssertFalse(cleared.isError)
        let bare = await fabric()
        XCTAssertEqual(bare?.pinnedVertexIDs, [])
    }

    func testJointsArePlacedInTheWorldAndStoredLocally() async throws {
        let turned = Transform(translation: [2, 0, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90), scale: [2, 1, 1])
        let stage = stage(Self.fake, [("Post", turned, .cube()), ("Door", Transform(translation: [2, 6, 0]), .cube())])
        func joint(_ name: String) async -> PhysicsJoint? { await stage.scene().physics?.joints.first { $0.name == name } }
        // The post reaches from y = -2 to 2 and the door from 5 to 7.
        let added = await stage.call("physics_joint", "add", ["kind": .string("hinge"), "first": .string("Post"), "second": .string("Door"),
                                                              "lowerLimit": .double(-180), "upperLimit": .double(90), "motorSpeed": .double(360)])
        XCTAssertFalse(added.isError)
        let found = await joint("Hinge"), hinge = try XCTUnwrap(found)
        XCTAssertEqual(hinge.lowerLimit, -.pi)
        XCTAssertEqual(hinge.upperLimit, .pi / 2)
        XCTAssertEqual(hinge.motorSpeed, 2 * .pi)
        let post = turned.matrix
        XCTAssertLessThan(simd_distance(post.transformPoint(hinge.position), [2, 3.5, 0]), 1e-9, "The middle of the gap.")
        XCTAssertLessThan(simd_distance((turned.rotation * hinge.rotation).rotate([1, 0, 0]), [1, 0, 0]), 1e-9, "Lies across objects above each other.")

        let moved = await stage.call("physics_joint", "update", ["joint": .string("Hinge"), "position": vec([1, 1, 1]), "axis": vec([0, 0, -2]), "breakForce": .double(50)])
        XCTAssertFalse(moved.isError)
        let entry = try XCTUnwrap(moved.parsedText?.objectValue?["joints"]?.arrayValue?.first?.objectValue)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(entry["position"]?.vec3Value), [1, 1, 1]), 1e-9)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(entry["axis"]?.vec3Value), [0, 0, -1]), 1e-9)
        XCTAssertEqual(entry["lowerLimit"]?.doubleValue, -180)
        XCTAssertEqual(entry["motorSpeed"]?.doubleValue, 360)
        let after = await joint("Hinge")
        XCTAssertEqual(after?.upperLimit, hinge.upperLimit, "Only what was passed changes.")

        // Swapping the bodies keeps the joint where it stands in the world.
        let swapped = await stage.call("physics_joint", "update", ["joint": .string("Hinge"), "first": .string("Door"), "second": .string("Post"), "name": .string("Gate")])
        XCTAssertFalse(swapped.isError)
        let found2 = await joint("Gate"), gate = try XCTUnwrap(found2)
        XCTAssertLessThan(simd_distance(gate.position, [-1, -5, 1]), 1e-9)
        XCTAssertLessThan(simd_distance(gate.rotation.rotate([1, 0, 0]), [0, 0, -1]), 1e-9)

        let slides = await stage.call("physics_joint", "update", ["joint": .string("Gate"), "kind": .string("slider"), "upperLimit": .double(2), "second": .null])
        XCTAssertFalse(slides.isError)
        let slider = await joint("Gate")
        XCTAssertNil(slider?.lowerLimit, "Angles do not turn into meters.")
        XCTAssertEqual(slider?.upperLimit, 2)
        XCTAssertNil(slider?.motorSpeed)
        XCTAssertNil(slider?.second)

        for (action, more, text) in [
            ("add", ["kind": .string("ball"), "first": .string("Post"), "second": .string("Post")], "different"),
            ("add", ["kind": .string("ball"), "first": .string("Post"), "motorSpeed": .double(1)], "motorSpeed"),
            ("add", ["kind": .string("hinge"), "first": .string("Post"), "axis": vec(.zero)], "direction"),
            ("add", ["kind": .string("hinge"), "first": .string("Post"), "upperLimit": .double(270)], "half a turn"),
            ("add", ["kind": .string("rope"), "first": .string("Post")], "kind"),
            ("remove", ["joint": .string("Nothing")], "Nothing"), ("update", ["joint": .string("Gate"), "breakForce": .double(-1)], "breaking")
        ] as [(String, [String: JSONValue], String)] { await assertRefused(stage, "physics_joint", action, more, containing: text) }
        for _ in 0..<2 { _ = await stage.call("physics_joint", "add", ["kind": .string("ball"), "first": .string("Post")]) }
        let all = await stage.scene().physics?.joints.map(\.name)
        XCTAssertEqual(all, ["Gate", "Ball", "Ball 2"])
        let removed = await stage.call("physics_joint", "remove", ["joint": .string("Ball")])
        XCTAssertFalse(removed.isError)
        let left = await stage.call("physics_joint", "list")
        XCTAssertEqual(left.parsedText?.objectValue?["joints"]?.arrayValue?.count, 2)
    }

    func testSpringsAndRopesHaveTwoPoints() async throws {
        let lifted = Transform(translation: [2, 6, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90), scale: [2, 1, 1])
        let stage = stage(Self.fake, [("Weight", Transform(translation: [0, 1, 0]), .cube()), ("Beam", lifted, .cube())])
        func joint() async -> PhysicsJoint? { await stage.scene().physics?.joints.first }
        func seen(_ reply: MCPToolCallResult, _ key: String) -> JSONValue? { reply.parsedText?.objectValue?["joints"]?.arrayValue?.first?.objectValue?[key] }
        let added = await stage.call("physics_joint", "add", ["kind": .string("distance"), "first": .string("Weight"), "second": .string("Beam")])
        XCTAssertFalse(added.isError)
        XCTAssertEqual(seen(added, "position")?.vec3Value, [0, 1, 0], "The center of the first object, not the gap.")
        XCTAssertEqual(seen(added, "secondPosition"), .null)

        let tied = await stage.call("physics_joint", "update", ["joint": .string("Distance"), "secondPosition": vec([2, 4, 0])])
        XCTAssertFalse(tied.isError)
        let stored = await joint()?.secondPosition
        XCTAssertLessThan(simd_distance(try XCTUnwrap(stored), [-1, 0, 0]), 1e-9, "Local, before the beam's scale.")
        let listed = await stage.call("physics_joint", "list")
        XCTAssertLessThan(simd_distance(try XCTUnwrap(seen(listed, "secondPosition")?.vec3Value), [2, 4, 0]), 1e-9)
        let renamed = await stage.call("physics_joint", "update", ["joint": .string("Distance"), "name": .string("Rope")])
        XCTAssertFalse(renamed.isError)
        let kept = await joint()?.secondPosition
        XCTAssertEqual(kept, stored)

        // Another object at an end starts from its default again, and the world takes a point as it is.
        let hung = await stage.call("physics_joint", "update", ["joint": .string("Rope"), "second": .null])
        XCTAssertEqual(seen(hung, "secondPosition"), .null)
        let hook = await stage.call("physics_joint", "update", ["joint": .string("Rope"), "secondPosition": vec([0, 9, 0])])
        XCTAssertEqual(seen(hook, "secondPosition")?.vec3Value, [0, 9, 0])
        let world = await joint()?.secondPosition
        XCTAssertEqual(world, [0, 9, 0])
        let moved = await stage.call("physics_joint", "update", ["joint": .string("Rope"), "first": .string("Beam")])
        XCTAssertLessThan(simd_distance(try XCTUnwrap(seen(moved, "position")?.vec3Value), [2, 6, 0]), 1e-9)
        XCTAssertEqual(seen(moved, "secondPosition")?.vec3Value, [0, 9, 0])

        await assertRefused(stage, "physics_joint", "add", ["kind": .string("hinge"), "first": .string("Weight"), "secondPosition": vec(.zero)], containing: "secondPosition")
        await assertRefused(stage, "physics_joint", "update", ["joint": .string("Rope"), "secondPosition": .string("up")], containing: "secondPosition")
        let cleared = await stage.call("physics_joint", "update", ["joint": .string("Rope"), "secondPosition": .null])
        XCTAssertEqual(seen(cleared, "secondPosition"), .null)
        _ = await stage.call("physics_joint", "update", ["joint": .string("Rope"), "secondPosition": vec([0, 9, 0])])
        let hinge = await stage.call("physics_joint", "update", ["joint": .string("Rope"), "kind": .string("hinge")])
        XCTAssertFalse(hinge.isError, "Another kind drops the second point.")
        let last = await joint()
        XCTAssertNil(last?.secondPosition)
    }

    func testSceneSettings() async throws {
        let stage = stage()
        let set = await stage.call("physics_scene", "set", ["gravity": vec([0, -1.62, 0]), "floorHeight": .null, "endFrame": .int(48), "quality": .string("high"), "iterations": .int(20)])
        XCTAssertFalse(set.isError)
        let read = await stage.scene().physics?.world, world = try XCTUnwrap(read)
        XCTAssertEqual(world.gravity.y, -1.62)
        XCTAssertNil(world.groundHeight)
        XCTAssertEqual([world.startFrame, world.endFrame, world.substeps, world.iterations], [0, 48, 16, 20])
        await assertRefused(stage, "physics_scene", "set", ["endFrame": .int(0)], containing: "frames")
        await assertRefused(stage, "physics_scene", "set", ["substeps": .int(100)], containing: "steps")
        await assertRefused(stage, "physics_scene", "set", ["floorHeight": .string("low")], containing: "floorHeight")
        let inspected = await stage.call("physics_scene", "inspect")
        XCTAssertEqual(inspected.parsedText?.objectValue?["floorHeight"], .null)
        XCTAssertEqual(inspected.parsedText?.objectValue?["status"], .string("empty"))
    }

    func testRunStatusAndRemove() async throws {
        let stage = stage(), upper = try XCTUnwrap(stage.ids["Upper"]), flag = try XCTUnwrap(stage.ids["Flag"])
        func status(_ reply: MCPToolCallResult) -> String? { reply.parsedText?.objectValue?["status"]?.stringValue }
        await assertRefused(stage, "physics_simulate", "run", [:], containing: "can move")
        await assertRefused(stage, "physics_simulate", "remove", [:], containing: "no physics result")
        _ = await stage.call("object_physics", "apply", ["objects": names("Upper"), "mass": .double(5000)])
        await assertRefused(stage, "physics_simulate", "run", [:], containing: "‘Upper’: It is too heavy")
        _ = await stage.call("object_physics", "apply", ["objects": names("Upper"), "mass": .double(600)])
        _ = await stage.call("object_physics", "apply", ["objects": names("Flag"), "kind": .string("cloth")])
        let before = await stage.scene()
        let ran = await stage.call("physics_simulate", "run")
        XCTAssertFalse(ran.isError, "A warning lets the run go ahead.")
        XCTAssertEqual(status(ran), "current")
        XCTAssertEqual(ran.parsedText?.objectValue?["problems"]?.arrayValue?.first?.objectValue?["object"], .string("Upper"))
        XCTAssertEqual(ran.parsedText?.objectValue?["result"]?.objectValue?["deformedObjects"], names("Flag"))
        let solved = await stage.scene(), clipID = try XCTUnwrap(solved.physics?.result?.clipID)
        XCTAssertEqual(solved.renderSettings.activeClipID, clipID)
        XCTAssertNotNil(solved.meshMotions[flag])
        await assertRefused(stage, "physics_simulate", "run", ["sourceClip": .string("Physics")], containing: "result itself")
        await assertRefused(stage, "physics_simulate", "run", ["sourceClip": .string("Walk")], containing: "Walk")

        // Joints are placed where the run starts, not where the result has carried the object.
        _ = await stage.call("physics_joint", "add", ["kind": .string("ball"), "first": .string("Upper")])
        let placed = await stage.call("physics_joint", "list")
        XCTAssertEqual(placed.parsedText?.objectValue?["joints"]?.arrayValue?.first?.objectValue?["position"]?.vec3Value, [0, 5, 0])
        _ = await stage.call("object_physics", "apply", ["objects": names("Upper"), "mass": .double(2)])
        let stale = await stage.call("physics_simulate", "status")
        XCTAssertEqual(status(stale), "outOfDate")
        let again = await stage.call("physics_simulate", "run")
        XCTAssertEqual(status(again), "current")
        let clips = await stage.scene().clips.count
        XCTAssertEqual(clips, before.clips.count + 1, "A new run replaces the old one.")
        let removed = await stage.call("physics_simulate", "remove")
        XCTAssertFalse(removed.isError)
        let last = await stage.scene()
        XCTAssertNil(last.clips[clipID])
        XCTAssertTrue(last.meshMotions.isEmpty)
        XCTAssertEqual(last.renderSettings.activeClipID, before.renderSettings.activeClipID)
        XCTAssertEqual(last.objects[upper]?.physics?.mass, 2, "Settings stay.")
    }

    func testChangesDuringARunAndCancelling() async throws {
        var slow = Self.fake
        let plain = Self.fake.bake, started = expectation(description: "started")
        started.assertForOverFulfill = false
        slow.bake = { snapshot, source, progress in
            started.fulfill()
            for _ in 0..<40 {
                try Task.checkCancellation()
                Thread.sleep(forTimeInterval: 0.02)
            }
            return try plain(snapshot, source, progress)
        }
        let stage = stage(slow)
        _ = await stage.call("object_physics", "apply", ["objects": names("Upper")])
        let run = Task { await stage.call("physics_simulate", "run") }
        await fulfillment(of: [started], timeout: 10)
        _ = await stage.call("object_physics", "apply", ["objects": names("Lower")])
        let late = await run.value
        XCTAssertTrue(late.isError)
        XCTAssertTrue(late.parsedText?.toPrettyJSONString().contains("DOCUMENT_CHANGED") ?? false)

        let stopped = Task { await stage.call("physics_simulate", "run") }
        try await Task.sleep(for: .milliseconds(100))
        let began = ContinuousClock.now
        stopped.cancel()
        let reply = await stopped.value
        XCTAssertTrue(reply.isError)
        XCTAssertLessThan(began.duration(to: .now), .milliseconds(500))
        let scene = await stage.scene()
        XCTAssertNil(scene.physics?.result)
    }

    func testRealEngineRunsThroughTheTool() async throws {
        let stage = stage(.live), upper = try XCTUnwrap(stage.ids["Upper"])
        _ = await stage.call("object_physics", "apply", ["objects": names("Upper")])
        _ = await stage.call("physics_scene", "set", ["endFrame": .int(48)])
        let ready = await stage.scene()
        // The stand-in for the engine finds nothing to move in any scene.
        try XCTSkipIf(PhysicsRun.status(of: ready) == .empty, "The physics engine is not part of this build yet.")
        let ran = await stage.call("physics_simulate", "run")
        XCTAssertFalse(ran.isError, ran.parsedText?.toPrettyJSONString() ?? "")
        XCTAssertEqual(ran.parsedText?.objectValue?["status"], .string("current"))
        let solved = await stage.scene(), clip = solved.physics?.result?.clipID
        let landed = AnimationEvaluator.evaluate(snapshot: solved, clipID: clip, frame: 48)
        let height = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: solved, pose: landed)[upper]?.columns.3.y
        XCTAssertEqual(try XCTUnwrap(height), 1, accuracy: 0.3, "The cube falls from five meters onto the floor.")
    }
}

private extension MCPToolCallResult {
    var parsedText: JSONValue? {
        guard let text = content.first?.jsonValue.objectValue?["text"]?.stringValue else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
}
