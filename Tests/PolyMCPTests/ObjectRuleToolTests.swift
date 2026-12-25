import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class ObjectRuleToolTests: XCTestCase {
    private func setup() -> (MCPToolRegistry, InMemoryMCPDocumentHost) {
        var doc = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig(), body = MeshHandle.cube(size: [0.4, 2, 0.4]), box = MeshHandle.cube(size: [1, 1, 1])
        doc.skeletons[rig.id] = rig
        doc.meshes = [body.meshID: body, box.meshID: box]
        let hero = SceneObject(name: "Hero", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: body.meshID, materialSlots: [nil],
            skinBinding: .computeAutomaticWeights(mesh: body, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig))))
        let others = [("Wheel", SIMD3<Double>(0, 0, 0)), ("Piston", [0, 3, 0]), ("Ground", [0, -2, 0])].map { name, place in
            SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place), kind: .mesh(.init(meshID: box.meshID, materialSlots: [nil])))
        }
        for object in [hero] + others { doc.objects[object.id] = object; doc.objectOrder.append(object.id) }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host)
    }

    private func call(_ registry: MCPToolRegistry, _ args: [String: JSONValue], line: UInt = #line) async throws -> JSONValue {
        try await call(registry, "object_rule_set", args, line: line)
    }

    private func call(_ registry: MCPToolRegistry, _ tool: String, _ args: [String: JSONValue], line: UInt = #line) async throws -> JSONValue {
        let response = await registry.callTool(name: tool, arguments: args)
        XCTAssertFalse(response.isError, "\(response.content)", line: line)
        guard case .text(let text) = response.content.first else { throw PolyCoreError.invalidOperation("No payload") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func refusal(_ registry: MCPToolRegistry, _ args: [String: JSONValue], line: UInt = #line) async -> String {
        let response = await registry.callTool(name: "object_rule_set", arguments: args)
        XCTAssertTrue(response.isError, "\(response.content)", line: line)
        return response.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    func testAddEditListAndUndo() async throws {
        let (registry, host) = setup()
        let start = await host.readSnapshot()
        let rod = try await call(registry, ["object": .string("Piston"), "rule": .string("keepDistance"), "target": .string("Wheel"), "slide": .string("y")])
        XCTAssertEqual(try XCTUnwrap(rod["length"]?.doubleValue), 3, accuracy: 1e-9, "Starts with the present distance.")
        XCTAssertEqual(try XCTUnwrap(rod["position"]?.vec3Value).y, 3, accuracy: 1e-6)
        let id = try XCTUnwrap(rod["constraintID"])
        let shorter = try await call(registry, ["object": .string("Piston"), "constraintID": id, "length": .double(2), "influence": .double(1)])
        XCTAssertEqual(try XCTUnwrap(shorter["position"]?.vec3Value).y, 2, accuracy: 1e-6)
        XCTAssertEqual(shorter["slide"]?.stringValue, "y", "What is left out stays.")
        let list = try await call(registry, "constraint_list", ["object": .string("Piston")])
        let row = try XCTUnwrap(list["constraints"]?.arrayValue?.first)
        XCTAssertEqual(row["target"]?.stringValue, "Wheel")
        XCTAssertEqual(row["length"]?.doubleValue, 2)
        _ = try await host.undo()
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), start.semanticHash(), "One undo step each.")
    }

    func testEveryRuleAndBones() async throws {
        let (registry, host) = setup()
        let rigs = await host.readSnapshot().skeletons
        let bone = try XCTUnwrap(rigs.values.first?.joints.last?.name)
        let onto = try await call(registry, ["object": .string("Piston"), "rule": .string("stayOnSurface"), "target": .string("Ground"), "gap": .double(0.5)])
        XCTAssertEqual(try XCTUnwrap(onto["position"]?.vec3Value).y, -0.5, accuracy: 1e-6, "The gap is under it, and its middle is half a meter higher.")
        _ = try await call(registry, "constraint_remove", ["object": .string("Piston"), "constraintID": try XCTUnwrap(onto["constraintID"])])
        let mix = try await call(registry, ["object": .string("Piston"), "rule": .string("followMix"),
                                            "members": .array([.object(["target": .string("Wheel")]), .object(["target": .string("Hero"), "bone": .string(bone), "share": .double(2)])])])
        XCTAssertLessThan(simd_distance(try XCTUnwrap(mix["position"]?.vec3Value), [0, 3, 0]), 1e-6, "Nothing jumps.")
        XCTAssertEqual(mix["members"]?.arrayValue?.last?["bone"]?.stringValue, bone)
        _ = try await call(registry, "constraint_remove", ["object": .string("Piston"), "constraintID": try XCTUnwrap(mix["constraintID"])])
        _ = try await call(registry, ["object": .string("Piston"), "rule": .string("limitScale"), "largest": .array([.double(0.5), .double(1), .double(1)])])
        _ = try await call(registry, ["object": .string("Wheel"), "rule": .string("matchObject"), "target": .string("Hero"), "bone": .string(bone)])
        let channel: (String, String, Double, Double) -> JSONValue = { .object(["kind": .string($0), "axis": .string($1), "start": .double($2), "end": .double($3)]) }
        let latch = try await call(registry, ["object": .string("Piston"), "rule": .string("moveInStepWith"), "target": .string("Ground"),
                                              "source": channel("move", "y", 0, -4), "result": channel("move", "x", 0, 2)])
        XCTAssertEqual(try XCTUnwrap(latch["position"]?.vec3Value).x, 1, accuracy: 1e-6)
        let far = try await call(registry, ["object": .string("Piston"), "constraintID": try XCTUnwrap(latch["constraintID"]), "source": channel("turn", "x", 0, 400)])
        XCTAssertTrue(far["notes"]?.arrayValue?.contains { $0.stringValue?.contains("full circle") == true } == true, "\(far)")
    }

    func testRefusalsSayWhatToDo() async throws {
        let (registry, host) = setup()
        let start = await host.readSnapshot()
        for (args, words) in [
            (["rule": .string("keepDistance")], "Give 'target'"), (["rule": .string("keepDistance"), "target": .string("Piston")], "cannot follow itself"),
            (["rule": .string("keepDistance"), "target": .string("Wheel"), "leans": .bool(true)], "does not use 'leans'"),
            (["rule": .string("keepDistance"), "target": .string("Wheel"), "way": .string("ride")], "rod, rope, bumper"),
            (["rule": .string("matchObject"), "target": .string("Wheel"), "bone": .string("Hand")], "has no bones"), (["rule": .string("limitScale")], "smallest"),
            (["rule": .string("followMix")], "members"), (["rule": .string("spring")], "no rule 'spring'"), (["colour": .string("red")], "no setting named 'colour'"),
            (["rule": .string("moveInStepWith"), "target": .string("Wheel"), "source": .object(["kind": .string("move"), "speed": .int(1)])], "source.speed")
        ] as [([String: JSONValue], String)] {
            let text = await refusal(registry, args.merging(["object": .string("Piston")]) { $1 })
            XCTAssertTrue(text.contains(words), "\(words): \(text)")
        }
        _ = try await call(registry, ["object": .string("Piston"), "rule": .string("matchObject"), "target": .string("Wheel")])
        _ = await refusal(registry, ["object": .string("Wheel"), "rule": .string("matchObject"), "target": .string("Piston")])
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), start.semanticHash(), "A refusal changes nothing.")
    }

    func testBothNamesFindTheTools() {
        for words in ["aim at", "track to", "match position", "copy location"] {
            XCTAssertTrue(MCPToolGuide.search(words).prefix(5).contains { $0.name == "constraint_add" }, words)
        }
        for words in ["copy object", "copy an object"] {
            XCTAssertNotEqual(MCPToolGuide.search(words).first?.name, "constraint_add", "Somebody who wants a copy does not want a rule.")
        }
        for words in ["foot on uneven ground", "piston rod", "lid opens a latch"] {
            XCTAssertTrue(MCPToolGuide.search(words).prefix(5).contains { $0.name == "object_rule_set" }, words)
        }
    }

    /// The goal of a foot starts with its sole on the ground and tilts. Other goals and an explicit wish stay as they are.
    func testAFootStartsToTilt() async throws {
        var doc = DocumentSnapshot.makeEmpty()
        let hip = JointID(), knee = JointID(), ankle = JointID()
        var rig = SkeletonResource(name: "Leg Rig", joints: [
            JointNode(id: hip, name: "Thigh", restLocalTransform: Transform(translation: [0, 1, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 175)), boneLength: 0.45),
            JointNode(id: knee, name: "Shin", parentJointID: hip, restLocalTransform: Transform(translation: [0, 0.45, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 10)), boneLength: 0.45),
            JointNode(id: ankle, name: "Foot", parentJointID: knee, restLocalTransform: Transform(translation: [0, 0.45, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -85)), boneLength: 0.2)])
        rig.recomputeInverseBindMatrices()
        let slab = MeshHandle.cube(size: [6, 0.2, 6])
        let goal = SceneObject(name: "Foot Goal", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 0.15, 0]), kind: .empty)
        let ground = SceneObject(name: "Slope", collectionID: doc.rootCollectionID, transform: Transform(rotation: Quatd(axis: [0, 0, 1], angleDegrees: 12)), kind: .mesh(.init(meshID: slab.meshID)))
        doc.meshes = [slab.meshID: slab]
        doc.skeletons = [rig.id: rig]
        for object in [goal, ground] { doc.objects[object.id] = object; doc.objectOrder.append(object.id) }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let leg: [String: JSONValue] = ["skeleton": .string("Leg Rig"), "endEffectorJoint": .string("Foot"), "targetObject": .string("Foot Goal")]
        func tilts() async -> Bool { await host.readSnapshot().skeletons[rig.id]?.ikConstraints.first?.flatTurn != nil }

        let made = try await call(registry, "rig_add_ik", leg)
        XCTAssertEqual(made["tiltsWithTarget"]?.boolValue, false)
        let before = await host.readSnapshot()
        let rule: [String: JSONValue] = ["object": .string("Foot Goal"), "rule": .string("stayOnSurface"), "target": .string("Slope")]
        let stands = try await call(registry, rule)
        XCTAssertEqual(stands["leans"]?.boolValue, true)
        XCTAssertGreaterThan(try XCTUnwrap(stands["gap"]?.doubleValue), 0)
        XCTAssertTrue("\(stands["notes"] ?? .null)".contains("tilts"), "\(stands)")
        var on = await tilts()
        XCTAssertTrue(on)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash(), "The rule and the tilt are one step.")

        // Riding from the start or switched to it later is the same.
        for target in ["Slope", nil] {
            var place = rule
            if target == nil { place["target"] = nil }
            let rides = try await call(registry, place.merging(["way": .string("ride")]) { $1 })
            _ = try await host.undo()
            let rests = try await call(registry, place)
            let switched = try await call(registry, ["object": .string("Foot Goal"), "rule": .string("stayOnSurface"), "constraintID": try XCTUnwrap(rests["constraintID"]), "way": .string("ride")])
            for key in ["gap", "level"] { XCTAssertEqual(try XCTUnwrap(switched[key]?.doubleValue), try XCTUnwrap(rides[key]?.doubleValue), accuracy: 1e-9, key) }
            XCTAssertNotEqual(switched["gap"]?.doubleValue == rests["gap"]?.doubleValue, switched["level"]?.doubleValue == rests["level"]?.doubleValue, "One of them had to follow.")
            _ = try await host.undo()
            _ = try await host.undo()
        }

        let level = try await call(registry, rule.merging(["leans": .bool(false)]) { $1 })
        XCTAssertEqual(level["leans"]?.boolValue, false)
        XCTAssertEqual(level["gap"]?.doubleValue, 0)
        on = await tilts()
        XCTAssertFalse(on)

        _ = try await call(registry, "rig_add_ik", leg.merging(["tiltsWithTarget": .bool(true)]) { $1 })
        on = await tilts()
        XCTAssertTrue(on)
        let kept = try await call(registry, "rig_add_ik", leg.merging(["weight": .double(0.5)]) { $1 })
        XCTAssertEqual(kept["tiltsWithTarget"]?.boolValue, true, "Left out, it stays.")
        let off = try await call(registry, "rig_add_ik", leg.merging(["tiltsWithTarget": .bool(false)]) { $1 })
        XCTAssertEqual(off["tiltsWithTarget"]?.boolValue, false)
        let refused = await registry.callTool(name: "rig_add_ik", arguments: ["skeleton": .string("Leg Rig"), "endEffectorJoint": .string("Foot"), "tiltsWithTarget": .bool(true)])
        XCTAssertTrue(refused.isError)
    }
}
