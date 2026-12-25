import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class BoneAttachmentToolTests: XCTestCase {
    private func setup(clip: Bool = true) throws -> (MCPToolRegistry, InMemoryMCPDocumentHost, SkeletonResource) {
        var doc = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig(), body = MeshHandle.cube(size: [0.4, 2, 0.4]), blade = MeshHandle.cube(size: [0.1, 1, 0.1])
        doc.skeletons[rig.id] = rig
        doc.meshes = [body.meshID: body, blade.meshID: blade]
        let hero = SceneObject(name: "Hero", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: body.meshID, materialSlots: [nil],
            skinBinding: .computeAutomaticWeights(mesh: body, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig))))
        let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: Transform(translation: [1, 1, 0]), kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
        doc.objects = [hero.id: hero, sword.id: sword]
        doc.objectOrder = [hero.id, sword.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        if clip { let main = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 48); doc.clips[main.id] = main }
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host, rig)
    }

    private func call(_ registry: MCPToolRegistry, _ args: [String: JSONValue], line: UInt = #line) async throws -> JSONValue {
        let response = await registry.callTool(name: "object_attach_to_bone", arguments: args)
        XCTAssertFalse(response.isError, "\(response.content)", line: line)
        guard case .text(let text) = response.content.first else { throw PolyCoreError.invalidOperation("No payload") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func refusal(_ registry: MCPToolRegistry, _ args: [String: JSONValue], line: UInt = #line) async -> String {
        let response = await registry.callTool(name: "object_attach_to_bone", arguments: args)
        XCTAssertTrue(response.isError, "\(response.content)", line: line)
        return "\(response.content)"
    }

    func testAttachPickUpLetGoAndDetach() async throws {
        let (registry, host, rig) = try setup()
        let bone = try XCTUnwrap(rig.joints.last?.name)
        let list = try await call(registry, ["action": .string("list")])
        XCTAssertEqual(list["characters"]?.arrayValue?.first?["character"]?.stringValue, "Hero")
        XCTAssertEqual(list["characters"]?.arrayValue?.first?["bones"]?.arrayValue?.compactMap(\.stringValue), rig.joints.map(\.name))

        let start = await host.readSnapshot()
        let attached = try await call(registry, ["action": .string("attach"), "object": .string("Sword"), "bone": .string(bone.lowercased())])
        XCTAssertEqual(attached["bone"]?.stringValue, bone)
        XCTAssertEqual(attached["character"]?.stringValue, "Hero")
        let place = try XCTUnwrap(attached["position"]?.vec3Value)
        XCTAssertLessThan(simd_distance(place, [1, 1, 0]), 1e-6)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), start.semanticHash(), "One undo step.")

        let picked = try await call(registry, ["action": .string("pick_up"), "object": .string("Sword"), "bone": .string(bone), "character": .string("Hero"), "frame": .int(12)])
        XCTAssertEqual(picked["bone"]?.stringValue, bone)
        let dropped = try await call(registry, ["action": .string("let_go"), "object": .string("Sword"), "frame": .int(30)])
        XCTAssertTrue(dropped["bone"]?.isNull == true)
        for (frame, holds) in [(5, false), (20, true), (40, false)] {
            let now = try await call(registry, ["action": .string("list"), "frame": .int(Int64(frame))])
            XCTAssertEqual(now["attached"]?.arrayValue?.first?["bone"]?.stringValue, holds ? bone : nil, "frame \(frame)")
        }
        _ = try await call(registry, ["action": .string("detach"), "object": .string("Sword")])
        let free = await host.readSnapshot()
        XCTAssertFalse(free.usesBoneAttachments)

        // A second object, because the sword keeps the keys from letting go, and an animated object cannot change its parent.
        let cart = SceneObject(name: "Cart", collectionID: free.rootCollectionID, kind: .empty)
        let lantern = SceneObject(name: "Lantern", collectionID: free.rootCollectionID, parentID: cart.id, kind: .empty)
        _ = try await host.applyCommand(.batch(commands: [.addObject(object: cart, mesh: nil), .addObject(object: lantern, mesh: nil)], label: "Cart"), label: nil)
        let held = try await call(registry, ["action": .string("attach"), "object": .string("Lantern"), "bone": .string(bone), "place": .string("bone")])
        XCTAssertTrue(held["parentRests"]?.stringValue?.contains("“Cart” does not move it") == true, "\(held)")
        let gone = await registry.callTool(name: "object_delete", arguments: ["object": .string("Hero")])
        XCTAssertFalse(gone.isError, "\(gone.content)")
        let after = await host.readSnapshot()
        XCTAssertFalse(after.usesBoneAttachments, "Deleting the character lets the lantern go.")
        XCTAssertTrue(after.objects.values.contains { $0.name == "Lantern" })
    }

    func testRefusalsSayWhatToDo() async throws {
        let (registry, host, rig) = try setup(clip: false)
        let before = await host.readSnapshot(), bone = JSONValue.string(rig.joints[0].name), sword = JSONValue.string("Sword")
        let texts = [
            await refusal(registry, ["action": .string("attach"), "object": sword]),
            await refusal(registry, ["action": .string("attach"), "object": sword, "bone": .string("Tail")]),
            await refusal(registry, ["action": .string("attach"), "object": .string("Hero"), "bone": bone]),
            await refusal(registry, ["action": .string("attach"), "object": sword, "bone": bone, "place": .string("near")]),
            await refusal(registry, ["action": .string("pick_up"), "object": sword, "bone": bone]),
            await refusal(registry, ["action": .string("let_go"), "object": sword, "frame": .int(3)]),
            await refusal(registry, ["action": .string("detach"), "object": sword]),
            await refusal(registry, ["action": .string("throw"), "object": sword])
        ]
        XCTAssertTrue(texts[1].contains(rig.joints[0].name), "It names the bones there are. \(texts[1])")
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
        // Without an animation, picking up makes one in the same step.
        _ = try await call(registry, ["action": .string("pick_up"), "object": sword, "bone": bone, "frame": .int(6)])
        let made = await host.readSnapshot()
        XCTAssertEqual(made.clips.count, 1)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash())
        for schema in MCPToolRegistry.boneAttachmentSchemas { XCTAssertLessThanOrEqual(schema.description.count, 200) }
        XCTAssertTrue(MCPToolRegistry.allSchemas.contains { $0.name == "object_attach_to_bone" })
    }

    func testConstraintAddFollowsABone() async throws {
        let (registry, host, rig) = try setup()
        let bone = JSONValue.string(try XCTUnwrap(rig.joints.last?.name)), sword = JSONValue.string("Sword"), hero = JSONValue.string("Hero")
        let before = await host.readSnapshot()
        for args: [String: JSONValue] in [["kind": .string("limitLocation"), "targetObject": hero, "targetBone": bone],
                                          ["kind": .string("trackTo"), "targetBone": bone],
                                          ["kind": .string("trackTo"), "targetObject": hero, "targetBone": .string("Tail")]] {
            let refused = await registry.callTool(name: "constraint_add", arguments: args.merging(["object": sword]) { $1 })
            XCTAssertTrue(refused.isError, "\(args)")
        }
        let same = await host.readSnapshot()
        XCTAssertEqual(same.semanticHash(), before.semanticHash())
        let made = await registry.callTool(name: "constraint_add", arguments: ["object": sword, "kind": .string("trackTo"), "targetObject": hero, "targetBone": bone])
        XCTAssertFalse(made.isError, "\(made.content)")
        let after = await host.readSnapshot(), rule = try XCTUnwrap(after.objects.values.first { $0.name == "Sword" }?.constraints.first)
        XCTAssertEqual(rule.targetBone, BoneLink(skeletonID: rig.id, jointID: try XCTUnwrap(rig.joints.last?.id), characterID: after.objects.values.first { $0.name == "Hero" }?.id))
        let list = await registry.callTool(name: "constraint_list", arguments: ["object": sword])
        guard case .text(let text) = list.content.first else { return XCTFail("No payload") }
        let row = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))["constraints"]?.arrayValue?.first
        XCTAssertEqual(row?["bone"]?.stringValue, rig.joints.last?.name)
        XCTAssertEqual(row?["characterID"]?.stringValue?.uppercased(), rule.targetBone?.characterID?.uuidString.uppercased())
    }

    /// An agent copies a character, and what it holds comes along, whether the agent names it or not.
    func testDuplicatingAHeroWithTheSword() async throws {
        var doc = DocumentSnapshot.makeEmpty()
        let hero = ObjectID(), made = try doc.characterCommand(.init(), name: "Hero", objectID: hero, moves: .init(moves: [.walk]))
        doc = try DocumentReducer.apply(command: made.command, to: doc, selection: SelectionState(), nextRevision: 1).get().snapshot
        let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, kind: .empty)
        doc = try DocumentReducer.apply(command: .addObject(object: sword, mesh: nil), to: doc, selection: SelectionState(), nextRevision: 2).get().snapshot
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let grip = try XCTUnwrap(doc.weaponGrip(skeletonID: made.skeletonID)).bone
        _ = try await call(registry, ["action": .string("attach"), "object": .string("Sword"), "bone": .string(grip), "place": .string("bone")])
        let before = await host.readSnapshot()
        let refused = await registry.callTool(name: "object_duplicate", arguments: ["object": .string("Hero"), "alongside": .string("Sword")])
        XCTAssertTrue(refused.isError)
        for together in [true, false] {
            var args: [String: JSONValue] = ["object": .string("Hero"), "newName": .string("Guard"), "offset": .array([.double(2), .double(0), .double(0)])]
            if together { args["alongside"] = .array([.string("Sword")]) }
            let response = await registry.callTool(name: "object_duplicate", arguments: args)
            XCTAssertFalse(response.isError, "\(response.content)")
            guard case .text(let text) = response.content.first else { return XCTFail("No payload") }
            let result = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)), after = await host.readSnapshot()
            XCTAssertEqual(result["name"]?.stringValue, "Guard")
            XCTAssertEqual(result["alongside"]?.arrayValue?.compactMap(\.stringValue), together ? ["Sword.001"] : nil)
            XCTAssertEqual(result["parts"]?.arrayValue?.compactMap(\.stringValue), together ? nil : ["Sword.001"])
            let copy = try XCTUnwrap(after.objects.values.first { $0.name == "Guard" }), rig = try XCTUnwrap(copy.kind.meshData?.skinBinding?.skeletonID)
            XCTAssertNotEqual(rig, made.skeletonID)
            let held = after.objects.values.filter { $0.constraints.contains { $0.bone?.skeletonID == rig } }
            XCTAssertEqual(held.map(\.name), ["Sword.001"])
            XCTAssertEqual(held.first?.constraints.first?.bone?.characterID, copy.id)
            XCTAssertEqual(after.objects[sword.id], before.objects[sword.id])
            for _ in 0..<2 { _ = try await host.undo() }
            let back = await host.readSnapshot()
            XCTAssertEqual(back.semanticHash(), before.semanticHash())
        }
    }
}
