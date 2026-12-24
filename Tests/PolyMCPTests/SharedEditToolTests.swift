import PolyCore
import XCTest
@testable import PolyMCP

final class SharedEditToolTests: XCTestCase {
    private var host = InMemoryMCPDocumentHost()
    private var ids: [String: ObjectID] = [:]

    override func setUp() async throws {
        var scene = DocumentSnapshot.makeEmpty()
        let bevel = ModifierSpec(kind: .bevel(width: 0.05, segments: 2, filter: .angle, angleDegrees: 30)), red = MaterialResource(name: "Red"), blue = MaterialResource(name: "Blue")
        scene.materials = [red.id: red, blue.id: blue]
        func add(_ name: String, _ kind: ObjectKind) {
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: kind)
            ids[name] = object.id
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        for (name, material) in [("Box", red), ("Crate", blue)] {
            let mesh = MeshHandle.cube()
            scene.meshes[mesh.meshID] = mesh
            var data = MeshObjectData(meshID: mesh.meshID)
            data.modifiers = [ModifierSpec(kind: bevel.kind)]
            data.materialSlots = [material.id]
            add(name, .mesh(data))
        }
        add("Lamp", .light(.init(kind: .point, intensity: 2)))
        add("Spot", .light(.init(kind: .spot(innerConeDegrees: 10, outerConeDegrees: 30), intensity: 4)))
        add("Shot", .camera(CameraData()))
        let props = CollectionNode(name: "Props", parentID: scene.rootCollectionID)
        scene.collections[props.id] = props
        scene.collections[scene.rootCollectionID]?.childCollectionIDs.append(props.id)
        host = InMemoryMCPDocumentHost(initialSnapshot: scene)
    }

    private func call(_ name: String, _ arguments: [String: JSONValue], fails: Bool = false) async throws -> [String: JSONValue] {
        let result = await MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()).callTool(name: name, arguments: arguments)
        XCTAssertEqual(result.isError ?? false, fails, "\(result.content)")
        let text = result.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
    }

    private func names(_ list: String...) -> JSONValue { .array(list.map(JSONValue.string)) }

    func testNewerModifiersChangeTogetherAndKeepTheirAreas() async throws {
        var scene = await host.readSnapshot()
        let box = ids["Box"]!, crate = ids["Crate"]!, lamp = ids["Lamp"]!, spot = ids["Spot"]!, group = VertexGroup(name: "Top", weights: .empty)
        scene.objects[crate]?.transform.translation = [0, 3, 0]
        scene.objects[spot]?.transform.translation = [5, 0, 0]
        for (id, height) in [(box, 0.1), (crate, 0.4)] {
            guard case .mesh(var data)? = scene.objects[id]?.kind else { return XCTFail() }
            var waves = ModifierSpec(kind: .shape(.waves(.init(height: height, length: 1))))
            if id == box { data.vertexGroups = [group]; waves.reach = ModifierReach(.group(group.id)) }
            data.modifiers = [ModifierSpec(kind: .shape(.follow(.fitted(to: lamp, host: id, in: scene)))), waves]
            scene.objects[id]?.kind = .mesh(data)
        }
        host = InMemoryMCPDocumentHost(initialSnapshot: scene)
        let both = names("Box", "Crate")
        _ = try await call("objects_edit", ["objects": both, "modifier": .object(["kind": .string("waves"), "settings": .object(["length": .double(3)])])])
        _ = try await call("objects_edit", ["objects": both, "modifier": .object(["kind": .string("follow"), "settings": .object(["targetObject": .string(spot.uuidString)])])])
        let after = await host.readSnapshot()
        for (id, height) in [(box, 0.1), (crate, 0.4)] {
            let list = try XCTUnwrap(after.objects[id]?.kind.meshData?.modifiers)
            XCTAssertEqual(list[1][number: "length"], 3)
            XCTAssertEqual(list[1][number: "height"], height)
            XCTAssertEqual(list[1].reach, id == box ? ModifierReach(.group(group.id)) : nil)
            guard case .follow(let settings)? = list[0].kind.shaping else { return XCTFail() }
            XCTAssertEqual(settings.target, spot)
            XCTAssertEqual(settings.fit, FollowSettings.fitted(to: spot, host: id, in: after).fit, "each is fitted where it stands")
        }
    }

    func testOneCallChangesEverythingInOneStep() async throws {
        let reply = try await call("objects_edit", ["objects": names("Lamp", "Spot", "Box", "Crate"), "renderVisible": .bool(false),
            "place": .object(["positionY": .double(2)]), "light": .object(["intensity": .double(7), "outerCone": .double(50)]),
            "material": .object(["settings": .object(["roughness": .double(0.3)])]),
            "modifier": .object(["kind": .string("bevel"), "settings": .object(["segments": .int(5)])]), "locked": .bool(true)])
        XCTAssertEqual(reply["changed"], names("Lamp", "Spot", "Box", "Crate"))
        let scene = await host.readSnapshot(), summary = await host.readHistorySummary()
        XCTAssertEqual(summary.undoCount, 1)
        for name in ["Lamp", "Spot", "Box", "Crate"] {
            let object = try XCTUnwrap(scene.objects[ids[name]!])
            XCTAssertEqual(object.transform.translation, [0, 2, 0])
            XCTAssertTrue(object.locked && !object.renderVisible && object.viewportVisible)
            if case .light(let light) = object.kind { XCTAssertEqual(light.intensity, 7) }
            if let mesh = object.kind.meshData {
                XCTAssertEqual(mesh.materialSlots.first?.flatMap { scene.materials[$0]?.roughnessFactor }, 0.3)
                guard case .bevel(let width, let segments, _, _, _)? = mesh.modifiers.first?.kind else { return XCTFail() }
                XCTAssertEqual(width, 0.05)
                XCTAssertEqual(segments, 5)
            }
        }
        guard case .light(let spot)? = scene.objects[ids["Spot"]!]?.kind else { return XCTFail() }
        XCTAssertEqual(spot.kind, .spot(innerConeDegrees: 10, outerConeDegrees: 50))
        // What is locked stays as it is, unless the same call unlocks it.
        _ = try await call("objects_edit", ["objects": names("Lamp"), "light": .object(["intensity": .double(1)])], fails: true)
        _ = try await call("objects_edit", ["objects": names("Lamp"), "locked": .bool(false), "light": .object(["intensity": .double(1)])])
    }

    func testSelectionNamesAndRefusals() async throws {
        await host.setSelection(SelectionState(selectedObjectIDs: [ids["Shot"]!, ids["Box"]!], activeObjectID: ids["Box"]!))
        let reply = try await call("objects_edit", ["camera": .object(["focalLength": .double(85), "fStop": .double(2)])])
        XCTAssertEqual(reply["changed"], names("Shot"))
        XCTAssertEqual(reply["skipped"], names("Box"))
        _ = try await call("objects_edit", ["objects": names("Box", "Crate"), "material": .object(["use": .string("Red")])])
        let scene = await host.readSnapshot(), before = await host.readHistorySummary().undoCount
        XCTAssertEqual(Set(["Box", "Crate"].map { scene.objects[ids[$0]!]?.kind.meshData?.materialSlots.first }).count, 1)
        XCTAssertEqual(scene.objects[ids["Shot"]!]?.kind.cameraData?.projection, .perspective(focalLengthMM: 85))
        for wrong: [String: JSONValue] in [[:], ["color": .string("red")], ["objects": names("Nobody"), "visible": .bool(true)], ["visible": .string("yes")],
                                           ["light": .object(["intensity": .double(3)])], ["camera": .object(["zoom": .double(3)])], ["camera": .object(["fStop": .double(-1)])],
                                           ["modifier": .object(["kind": .string("array"), "enabled": .bool(false)])], ["visible": .bool(false), "camera": .object(["zoom": .int(1)])]] {
            _ = try await call("objects_edit", wrong, fails: true)
        }
        let after = await host.readHistorySummary().undoCount
        XCTAssertEqual(after, before)
    }

    func testTheSceneListIsArranged() async throws {
        let moved = try await call("scene_arrange", ["items": names("Spot", "Crate"), "place": .string("inside"), "target": .string("Props")])
        XCTAssertEqual(moved["changed"], .bool(true))
        _ = try await call("scene_arrange", ["items": names("Crate"), "place": .string("before"), "target": .string("Spot")])
        _ = try await call("scene_arrange", ["items": names("Lamp"), "place": .string("inside"), "target": .string("Box")])
        let scene = await host.readSnapshot(), props = try XCTUnwrap(scene.collections.values.first { $0.name == "Props" })
        XCTAssertEqual(props.objectIDs, [ids["Crate"]!, ids["Spot"]!])
        XCTAssertEqual(scene.objects[ids["Lamp"]!]?.parentID, ids["Box"])
        let same = try await call("scene_arrange", ["items": names("Crate"), "place": .string("before"), "target": .string("Spot")])
        XCTAssertEqual(same["changed"], .bool(false))
        let count = await host.readHistorySummary().undoCount
        XCTAssertEqual(count, 3)
        _ = try await call("scene_arrange", ["items": names("Box"), "place": .string("inside"), "target": .string("Lamp")], fails: true)
        _ = try await call("scene_arrange", ["items": names("Props"), "place": .string("inside"), "target": .string("Box")], fails: true)
        _ = try await call("scene_arrange", ["items": names("Box"), "place": .string("under"), "target": .string("Props")], fails: true)
    }

    /// Scripts reach the same through the commands behind build_steps.
    func testScriptCommands() async throws {
        let steps: JSONValue = .array([
            .object(["op": .string("objects.set"), "ids": names("Lamp", "Spot"), "part": .string("light"), "settings": .object(["range": .double(3), "color": .array([.double(1), .double(0.5), .double(0)])])]),
            .object(["op": .string("objects.modifier"), "ids": names("Box", "Crate"), "kind": .string("bevel"), "enabled": .bool(false)]),
            .object(["op": .string("scene.arrange"), "ids": names("Box"), "place": .string("inside"), "toCollectionID": .string("Props")])])
        _ = try await call("build_steps", ["steps": steps, "label": .string("Tidy")])
        let scene = await host.readSnapshot()
        guard case .light(let lamp)? = scene.objects[ids["Lamp"]!]?.kind else { return XCTFail() }
        XCTAssertEqual(lamp.range, 3)
        XCTAssertEqual(lamp.color, [1, 0.5, 0])
        XCTAssertEqual(scene.objects[ids["Crate"]!]?.kind.meshData?.modifiers.first?.enabled, false)
        XCTAssertEqual(scene.collections[scene.objects[ids["Box"]!]!.collectionID]?.name, "Props")
        let help = try await call("build_commands", ["names": .array([.string("objects.set")])])
        XCTAssertNotNil(help["lightSettings"])
    }
}
