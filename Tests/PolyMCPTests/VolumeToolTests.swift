import PolyCore
import PolyEvaluation
@testable import PolyMCP
import Synchronization
import XCTest

private extension MCPToolCallResult {
    var answer: JSONValue? {
        guard let text = content.first?.jsonValue.objectValue?["text"]?.stringValue else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
}

final class VolumeToolTests: XCTestCase {
    private struct Stage {
        let host: InMemoryMCPDocumentHost
        let registry: MCPToolRegistry

        func call(_ tool: String, _ action: String, _ more: [String: JSONValue] = [:]) async -> MCPToolCallResult {
            await registry.callTool(name: tool, arguments: more.merging(["action": .string(action)]) { a, _ in a })
        }
        func scene() async -> DocumentSnapshot { await host.readSnapshot() }
    }

    private static func inputs(_ id: ObjectID, _ snapshot: DocumentSnapshot) -> String {
        String(repeating: snapshot.objects[id]?.volume?.simulation?.cells == 64 ? "a" : "b", count: 64)
    }

    private static let fake = VolumeService(
        status: { id, snapshot in
            guard let bake = snapshot.volumeBakes[id] else { return .neverBaked }
            return bake.inputs == inputs(id, snapshot) ? .current : .outOfDate
        },
        problems: { VolumeRun.problems(of: $0, in: $1) },
        bake: { id, snapshot, progress in
            progress(1)
            return try .synthetic(dimensions: [8, 8, 8], frameCount: 3, inputs: inputs(id, snapshot)) { _, _ in (1, 0, 0) }
        })

    private func stage(_ service: VolumeService = VolumeToolTests.fake, undoBudget: Int = TransactionHistory.defaultBudgetBytes, readOnly: Bool = false) -> Stage {
        var scene = DocumentSnapshot.makeEmpty()
        for name in ["Pot", "Lid"] {
            let mesh = MeshHandle.cube(), object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            scene.meshes[mesh.meshID] = mesh
        }
        if readOnly {
            let smoke = SceneObject(name: "Smoke", collectionID: scene.rootCollectionID, kind: .empty, volume: SceneVolume(kind: .smoke))
            scene.objects[smoke.id] = smoke
            scene.objectOrder.append(smoke.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(smoke.id)
            scene.isReadOnly = true
        }
        let host = InMemoryMCPDocumentHost(initialSnapshot: scene, undoBudgetBytes: undoBudget)
        var registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        registry.volumes = service
        return Stage(host: host, registry: registry)
    }

    private func vec(_ value: SIMD3<Double>) -> JSONValue { .from(value) }

    private func entry(_ reply: MCPToolCallResult, file: StaticString = #filePath, line: UInt = #line) throws -> [String: JSONValue] {
        XCTAssertFalse(reply.isError, reply.answer?.toPrettyJSONString() ?? "", file: file, line: line)
        return try XCTUnwrap(reply.answer?.objectValue?["volumes"]?.arrayValue?.first?.objectValue, file: file, line: line)
    }

    private func assertRefused(_ stage: Stage, _ tool: String, _ action: String, _ more: [String: JSONValue], _ text: String,
                               file: StaticString = #filePath, line: UInt = #line) async {
        let before = await stage.scene().semanticHash(), reply = await stage.call(tool, action, more)
        let said = reply.answer?.toPrettyJSONString() ?? ""
        XCTAssertTrue(reply.isError && said.contains(text), "\(action) \(more): \(said)", file: file, line: line)
        let after = await stage.scene().semanticHash()
        XCTAssertEqual(before, after, "A refusal changes nothing.", file: file, line: line)
    }

    /// Agents make the same smoke and fire as the app.
    func testNewVolumesHaveTheDefaultsOfTheApp() async throws {
        for (kind, usual) in [("smoke", GasSettings(for: .smoke)), ("fire", GasSettings(for: .fire))] {
            let stage = stage()
            _ = try entry(await stage.call("scene_volume", "add", ["kind": .string(kind), "name": .string("New"), "emitters": .array([.object(["object": .string("Pot")])])]))
            let made = await stage.scene().objects.values.first { $0.name == "New" }?.volume, gas = made?.simulation
            XCTAssertEqual([gas?.swirl, gas?.turbulence], [usual.swirl, usual.turbulence], kind)
            XCTAssertEqual(made?.size, [2.5, 3, 2.5], kind)
        }
    }

    func testAddingFireTellsWhatTheTimelinePlays() async throws {
        for more in [[:], ["fit": .bool(true)]] as [[String: JSONValue]] {
            let stage = stage(), reply = await stage.call("scene_volume", "add", ["kind": .string("fire")].merging(more) { $1 }), answer = reply.answer?.objectValue
            XCTAssertFalse(reply.isError, "\(more)")
            let shown = await stage.scene().shownFrames
            XCTAssertEqual(answer?["timeline"], .object(["startFrame": .int(Int64(shown.lowerBound)), "endFrame": .int(Int64(shown.upperBound))]))
            XCTAssertEqual(shown, 0...119)
            XCTAssertTrue(answer?["note"]?.stringValue?.contains("frame 119") == true, "\(more)")
        }
    }

    func testAddEditBakeInspectClearRemove() async throws {
        let stage = stage(), name = JSONValue.string("Plume")
        let added = try entry(await stage.call("scene_volume", "add", ["kind": .string("fire"), "name": name, "size": vec([2, 4, 2]),
            "emitters": .array([.object(["object": .string("Pot"), "fuel": .double(3), "endFrame": .int(20)])]), "obstacles": .array([.string("Lid")]),
            "openSides": .array([.string("top")]), "seed": .int(7)]))
        XCTAssertEqual(added["position"]?.vec3Value, [0, 2, 0], "It stands on the ground.")
        XCTAssertEqual(added["status"], .string("neverBaked"))
        XCTAssertEqual(added["estimate"]?.objectValue?["dimensions"], .array([.int(32), .int(64), .int(32)]))
        var scene = await stage.scene()
        let id = try XCTUnwrap(scene.objects.values.first { $0.name == "Plume" }?.id)
        XCTAssertEqual(scene.objects[id]?.volume?.simulation?.emitters.first?.fuel, 3)
        XCTAssertEqual(scene.objects[id]?.volume?.simulation?.emitters.first?.heat, GasEmitter(objectID: id, for: .fire).heat, "The rest keeps its default.")

        let baked = try entry(await stage.call("volume_bake", "run", ["object": name]))
        XCTAssertEqual(baked["status"], .string("current"))
        XCTAssertEqual(baked["bake"]?.objectValue?["frames"], .int(3))
        let look = try entry(await stage.call("scene_volume", "update", ["object": name, "density": .double(9), "glow": .double(2), "flameDetail": .double(0.2), "firelight": .double(0.5)]))
        XCTAssertEqual(look["status"], .string("current"), "A look change needs no new bake.")
        XCTAssertEqual(look["flameDetail"]?.doubleValue, 0.2)
        XCTAssertEqual(look["firelight"]?.doubleValue, 0.5)
        await assertRefused(stage, "scene_volume", "update", ["object": name, "flameDetail": .double(1.5)], "flame detail from 0 to 1")
        await assertRefused(stage, "scene_volume", "add", ["kind": .string("smoke"), "flameDetail": .double(0.5)], "Only fire")
        await assertRefused(stage, "scene_volume", "update", ["object": name, "firelight": .double(-1)], "firelight from 0 to 3")
        XCTAssertEqual(look["emitters"]?.arrayValue?.first?.objectValue?["fuel"]?.doubleValue, 3, "What is not passed stays.")
        let finer = try entry(await stage.call("scene_volume", "update", ["object": name, "cells": .int(32), "position": vec([1, 2, 3]),
            "emitters": .array([.object(["object": .string("Pot"), "endFrame": .null])])]))
        XCTAssertEqual(finer["status"], .string("outOfDate"))
        XCTAssertEqual(finer["position"]?.vec3Value, [1, 2, 3])
        XCTAssertEqual(finer["emitters"]?.arrayValue?.first?.objectValue?["endFrame"], .null)
        XCTAssertEqual(finer["emitters"]?.arrayValue?.first?.objectValue?["fuel"]?.doubleValue, 3)

        let undone = try await stage.host.undo().snapshot
        XCTAssertEqual(undone.objects[id]?.volume?.simulation?.cells, 64)
        XCTAssertEqual(undone.objects[id]?.transform.translation, [0, 2, 0], "One call is one undo step.")
        let cleared = try entry(await stage.call("volume_bake", "clear", ["object": name]))
        XCTAssertEqual(cleared["bake"], .null)
        await assertRefused(stage, "volume_bake", "clear", ["object": name], "no bake to clear")
        let removed = await stage.call("scene_volume", "remove", ["object": name])
        XCTAssertFalse(removed.isError)
        scene = await stage.scene()
        XCTAssertFalse(scene.usesVolumes)
        XCTAssertEqual(scene.objects.count, 2)
    }

    func testFogNeedsNoBake() async throws {
        let stage = stage()
        let fog = try entry(await stage.call("scene_volume", "add", ["kind": .string("fog"), "falloff": .string("height"), "height": .double(0.5), "drift": vec([1, 0, 0])]))
        XCTAssertEqual(fog["name"], .string("Fog"))
        XCTAssertNil(fog["status"])
        let second = try entry(await stage.call("scene_volume", "add", ["kind": .string("fog")]))
        XCTAssertEqual(second["name"], .string("Fog 2"))
        await assertRefused(stage, "volume_bake", "run", ["object": .string("Fog")], "needs no bake")
        await assertRefused(stage, "scene_volume", "update", ["object": .string("Fog"), "cells": .int(32)], "Fog has no 'cells'")
        let all = await stage.call("scene_volume", "inspect")
        XCTAssertEqual(all.answer?.objectValue?["volumes"]?.arrayValue?.count, 2)
    }

    func testHostileInputIsRefused() async throws {
        let stage = stage(), plume = JSONValue.string("Plume")
        _ = try entry(await stage.call("scene_volume", "add", ["kind": .string("smoke"), "name": plume]))
        await assertRefused(stage, "volume_bake", "run", ["object": plume], "VOLUME_PROBLEM")
        await assertRefused(stage, "volume_bake", "run", ["object": .string("Pot")], "is not smoke, fire or fog")
        for (more, text) in [
            (["cells": .int(9_000)], "256"), (["size": vec([0, 1, 1])], "0.1"), (["size": .array([.int(1)])], "size"), (["density": .string("thick")], "density"),
            (["startFrame": .int(Int64.min), "endFrame": .int(Int64.max)], "2,000"), (["endFrame": .int(5_000)], "2,000"), (["seed": .int(-1)], "seed"),
            (["emitters": .array([.string("Nobody")])], "Nobody"), (["emitters": .array([.object(["object": .string("Pot"), "power": .int(1)])])], "power"),
            (["emitters": .string("Pot")], "emitters"), (["emitters": .array([.string("Pot")]), "obstacles": .array([.string("Pot")])], "an emitter and an obstacle at the same time"),
            (["emitters": .array([.string("Plume")])], "Plume"), (["openSides": .array([.string("up")])], "up"), (["noise": .double(1)], "Only fog"),
            (["detail": .string("ultra")], "finest"), (["detail": .string("fine"), "cells": .int(64)], "not both"), (["keep": .array([.string("bottom")])], "needs a new 'size'"),
            (["size": vec([2, 5, 2]), "keep": .array([.string("bottom"), .string("top")])], "across from each other"),
            (["size": vec([5, 5, 5]), "cells": .int(256)], "too many"), (["fit": .bool(true)], "'fit' is for add"),
            (["obstacles": .array([.object(["object": .string("Lid"), "power": .int(1)])])], "power"), (["obstacles": .array([.int(1)])], "Each obstacle"),
            (["colour": .int(1)], "colour"), (["name": .string("Other")], "object_rename")
        ] as [([String: JSONValue], String)] {
            await assertRefused(stage, "scene_volume", "update", more.merging(["object": plume]) { a, _ in a }, text)
        }
        await assertRefused(stage, "scene_volume", "add", [:], "kind")
        await assertRefused(stage, "scene_volume", "explode", [:], "add, update, remove or inspect")
    }

    /// The switch beside each obstacle, and the chips for the detail.
    func testObstaclesSwitchOffAndDetailChoosesTheCells() async throws {
        let stage = stage(), plume = JSONValue.string("Plume")
        let lid = JSONValue.string("Lid")
        _ = try entry(await stage.call("scene_volume", "add", ["kind": .string("smoke"), "name": plume, "emitters": .array([.string("Pot")]),
            "obstacles": .array([.object(["object": lid, "enabled": .bool(false)])]), "detail": .string("draft")]))
        func smoke() async throws -> SceneVolume {
            let scene = await stage.scene()
            return try XCTUnwrap(scene.objects.values.first { $0.name == "Plume" }?.volume)
        }
        var volume = try await smoke()
        XCTAssertEqual(volume.simulation?.obstacles.map(\.isEnabled), [false])
        XCTAssertEqual(volume.simulation?.cells, 32)
        let same = try entry(await stage.call("scene_volume", "update", ["object": plume, "obstacles": .array([lid])]))
        XCTAssertEqual(same["obstacles"]?.arrayValue?.first?.objectValue?["enabled"], .bool(false), "A name alone keeps the switch.")
        _ = try entry(await stage.call("scene_volume", "update", ["object": plume, "obstacles": .array([.object(["object": lid, "enabled": .bool(true)])])]))
        volume = try await smoke()
        XCTAssertEqual(volume.simulation?.obstacles.map(\.isEnabled), [true])

        let slim = try entry(await stage.call("scene_volume", "update", ["object": plume, "size": vec([0.5, 5, 0.5]), "detail": .string("finest")]))
        XCTAssertEqual(slim["cells"], .int(256))
        XCTAssertEqual(slim["detail"], .string("finest"))
        XCTAssertEqual(slim["largestCells"], .int(256))
        let wide = try entry(await stage.call("scene_volume", "update", ["object": plume, "size": vec([5, 5, 5])]))
        XCTAssertEqual(wide["cells"], .int(128), "A wider box gets fewer cells, as in the panel.")
        let typed = try entry(await stage.call("scene_volume", "update", ["object": plume, "cells": .int(50)]))
        XCTAssertEqual(typed["detail"], .null)
    }

    /// The same as dragging a dot: the side across from it and what hangs on the box stay where they are.
    func testABoxGrowsFromTheSideThatStays() async throws {
        let stage = stage(), plume = JSONValue.string("Plume")
        _ = try entry(await stage.call("scene_volume", "add", ["kind": .string("smoke"), "name": plume, "size": vec([2, 2, 2]), "position": vec([1, 1, 0])]))
        var scene = await stage.scene()
        let id = try XCTUnwrap(scene.objects.values.first { $0.name == "Plume" }?.id), pot = try XCTUnwrap(scene.objects.values.first { $0.name == "Pot" }?.id)
        _ = try await stage.host.applyCommand(.reparentObject(objectID: pot, newParentID: id), label: nil)
        scene = await stage.scene()
        let before = scene.worldMatrix(objectID: pot), dragged = try XCTUnwrap(VolumeResize.command(id, axis: 1, to: 5, moving: .top, in: scene))
        let expected = try DocumentReducer.apply(command: dragged, to: scene, selection: .init()).get().snapshot
        let grown = try entry(await stage.call("scene_volume", "update", ["object": plume, "size": vec([2, 5, 2]), "keep": .array([.string("bottom")])]))
        XCTAssertEqual(grown["position"]?.vec3Value, [1, 2.5, 0], "Its floor stays at 0.")
        scene = await stage.scene()
        XCTAssertEqual(scene.objects, expected.objects, "The panel and the tool do the same.")
        XCTAssertEqual(scene.worldMatrix(objectID: pot), before)
        let corner = try entry(await stage.call("scene_volume", "update", ["object": plume, "size": vec([4, 4, 2]), "keep": .array([.string("left"), .string("top")])]))
        XCTAssertEqual(corner["position"]?.vec3Value, [2, 3, 0])
        let middle = try entry(await stage.call("scene_volume", "update", ["object": plume, "size": vec([1, 1, 1])]))
        XCTAssertEqual(middle["position"]?.vec3Value, [2, 3, 0])
    }

    /// Add in the app chooses the place and size. The tool can do the same.
    func testFitChoosesTheBoxAsAddDoes() async throws {
        let stage = stage(), fit = JSONValue.bool(true)
        let smoke = try entry(await stage.call("scene_volume", "add", ["kind": .string("smoke"), "fit": fit, "fade": .double(0.7),
            "emitters": .array([.object(["object": .string("Pot"), "smoke": .double(4)])])]))
        var scene = await stage.scene()
        let pot = try XCTUnwrap(scene.objects.values.first { $0.name == "Pot" }?.id)
        let corners = try XCTUnwrap(scene.objects[pot]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }).vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        let around = corners.reduce(BoundingBox3d.empty) { $0.expanded(by: $1) }
        let panel = VolumeAddition(.smoke, selected: [pot], bounds: [pot: around], in: scene) { $0 }
        XCTAssertEqual(smoke["size"]?.vec3Value, panel.object.volume?.size)
        XCTAssertEqual(smoke["position"]?.vec3Value, panel.object.transform.translation)
        XCTAssertEqual(smoke["fade"]?.doubleValue, 0.7)
        XCTAssertEqual(smoke["emitters"]?.arrayValue?.first?.objectValue?["smoke"]?.doubleValue, 4)
        XCTAssertEqual(smoke["problems"], .array([]))

        let fire = try entry(await stage.call("scene_volume", "add", ["kind": .string("fire"), "fit": fit, "name": .string("Hearth")]))
        XCTAssertEqual(fire["name"], .string("Hearth"))
        XCTAssertEqual(fire["emitters"]?.arrayValue?.first?.objectValue?["object"], .string("Fire Source"))
        scene = await stage.scene()
        let source = try XCTUnwrap(scene.objects.values.first { $0.name == "Fire Source" })
        XCTAssertFalse(source.renderVisible)
        let undone = try await stage.host.undo().snapshot
        XCTAssertNil(undone.objects[source.id], "The box and its source are one undo step.")
        let fog = try entry(await stage.call("scene_volume", "add", ["kind": .string("fog"), "fit": fit]))
        XCTAssertEqual(fog["size"]?.vec3Value, [10, 3, 10])

        await assertRefused(stage, "scene_volume", "add", ["kind": .string("smoke"), "fit": fit, "size": vec([1, 1, 1])], "Leave out 'position' and 'size'")
        _ = try await stage.host.applyCommand(.transformObjects(transforms: [pot: Transform(scale: [30, 30, 30])], label: ""), label: nil)
        await assertRefused(stage, "scene_volume", "add", ["kind": .string("smoke"), "fit": fit, "emitters": .array([.string("Pot")])], "larger than 20 meters")
    }

    func testTheRealSolverRunsThroughTheTool() async throws {
        let stage = stage(.live), plume = JSONValue.string("Plume")
        _ = try entry(await stage.call("scene_volume", "add", ["kind": .string("smoke"), "name": plume, "size": vec([2, 4, 2]), "position": vec([0, 1, 0]),
            "cells": .int(16), "endFrame": .int(5), "emitters": .array([.string("Pot")])]))
        let baked = try entry(await stage.call("volume_bake", "run", ["object": plume]))
        XCTAssertEqual(baked["status"], .string("current"))
        XCTAssertEqual(baked["bake"]?.objectValue?["frames"], .int(6))
        XCTAssertGreaterThan(baked["bake"]?.objectValue?["bytes"]?.intValue ?? 0, 2048, "There is smoke in it.")
        let look = try entry(await stage.call("scene_volume", "update", ["object": plume, "density": .double(9)]))
        XCTAssertEqual(look["status"], .string("current"))
        let moved = try entry(await stage.call("scene_volume", "update", ["object": plume, "position": vec([0.3, 1, 0])]))
        XCTAssertEqual(moved["status"], .string("outOfDate"))
    }

    func testABakeForAnOlderDocumentIsNotApplied() async throws {
        let stage = stage(VolumeService(status: { _, _ in .neverBaked }, problems: { _, _ in [] }, bake: { _, _, _ in
            Thread.sleep(forTimeInterval: 0.4)
            return try .synthetic(dimensions: [8, 8, 8]) { _, _ in (1, 0, 0) }
        }))
        _ = try entry(await stage.call("scene_volume", "add", ["kind": .string("smoke"), "emitters": .array([.string("Pot")])]))
        async let bake = stage.call("volume_bake", "run", ["object": .string("Smoke")])
        try await Task.sleep(for: .milliseconds(100))
        _ = try entry(await stage.call("scene_volume", "update", ["object": .string("Smoke"), "density": .double(3)]))
        let reply = await bake
        XCTAssertTrue(reply.isError)
        XCTAssertTrue(reply.answer?.toPrettyJSONString().contains("DOCUMENT_CHANGED") == true)
        let scene = await stage.scene()
        XCTAssertTrue(scene.volumeBakes.isEmpty)
    }

    /// A bake that nearly fills the undo history can still be stored, replaced, cleared and undone.
    func testALargeBakeFitsIntoTheUndoHistory() async throws {
        let round = Counter()
        let service = VolumeService(status: { _, _ in .current }, problems: { _, _ in [] }, bake: { _, _, _ in
            let density = Double(round.next())
            return try .synthetic(dimensions: [64, 64, 64], frameCount: 2) { _, _ in (density, 0, 0) }
        })
        let size = try service.bake(ObjectID(), .makeEmpty(), { _ in }).byteCount, stage = stage(service, undoBudget: size + size / 14)
        let added = try entry(await stage.call("scene_volume", "add", ["kind": .string("smoke"), "emitters": .array([.string("Pot")])]))
        XCTAssertEqual(added["estimate"]?.objectValue?["limitedBy"]?.stringValue, "bake")
        XCTAssertEqual(added["estimate"]?.objectValue?["availableBytes"]?.intValue, 480 << 20)
        for action in ["run", "run", "clear"] {
            let before = await stage.scene().volumeBakes
            _ = try entry(await stage.call("volume_bake", action, ["object": .string("Smoke")]))
            let after = await stage.scene().volumeBakes
            XCTAssertNotEqual(after, before, action)
            XCTAssertEqual(after.isEmpty, action == "clear")
            _ = try await stage.host.undo()
            let undone = await stage.scene().volumeBakes
            XCTAssertEqual(undone, before, action)
            _ = try await stage.host.redo()
        }
    }

    private final class Counter: Sendable {
        private let value = Mutex(0)
        func next() -> Int { value.withLock { $0 += 1; return $0 } }
    }

    func testAReadOnlyProjectIsRefusedBeforeTheBake() async throws {
        let stage = stage(VolumeService(status: { _, _ in .neverBaked }, problems: { _, _ in [] }, bake: { _, _, _ in
            XCTFail("It must not run.")
            throw CancellationError()
        }), readOnly: true)
        let reply = await stage.call("volume_bake", "run", ["object": .string("Smoke")])
        XCTAssertTrue(reply.isError)
        XCTAssertTrue(reply.answer?.toPrettyJSONString().contains("READ_ONLY") == true)
        _ = try entry(await stage.call("volume_bake", "status", ["object": .string("Smoke")]))
    }

    /// Scripts have commands for the same settings, so a new one must arrive in both.
    func testScriptsKnowTheSameSettings() throws {
        func names(_ value: JSONValue?) -> Set<String> { Set((value?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }) }
        let schema = try XCTUnwrap(MCPToolRegistry.volumeSchemas.first { $0.name == "scene_volume" }?.inputSchema["properties"]?.objectValue)
        let elsewhere: Set = ["action", "object", "name", "kind", "position", "keep", "fit", "emitters", "obstacles"]
        XCTAssertEqual(names(BuildSteps.description["volumeSettings"]), Set(schema.keys).subtracting(elsewhere))
        let emitter = try XCTUnwrap(schema["emitters"]?["items"]?["anyOf"]?.arrayValue?.last?["properties"]?.objectValue)
        XCTAssertEqual(names(BuildSteps.description["emitterSettings"]), Set(emitter.keys).subtracting(["object", "enabled"]))
    }
}
