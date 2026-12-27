import XCTest
import PolyCore
import PolyEvaluation
import PolyStorage
import simd
@testable import PolyMCP

final class RiggingToolTests: XCTestCase {
    private func setup(rig: SkeletonResource = .makeTwoBoneRig()) throws -> (MCPToolRegistry, InMemoryMCPDocumentHost, SkeletonResource) {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [0.4, 2, 0.4])
        doc.skeletons[rig.id] = rig
        doc.meshes[mesh.meshID] = mesh
        let object = SceneObject(name: "Arm", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1, 0]), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let clip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 24)
        doc.clips[clip.id] = clip
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host, rig)
    }

    private func call(_ registry: MCPToolRegistry, _ name: String, _ args: [String: JSONValue], line: UInt = #line) async throws -> JSONValue {
        let response = await registry.callTool(name: name, arguments: args)
        XCTAssertFalse(response.isError, "\(response.content)", line: line)
        guard case .text(let text) = response.content.first else { throw PolyCoreError.invalidOperation("No payload") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func refused(_ registry: MCPToolRegistry, _ name: String, _ args: [String: JSONValue], line: UInt = #line) async {
        let response = await registry.callTool(name: name, arguments: args)
        XCTAssertTrue(response.isError, "\(response.content)", line: line)
    }

    private func v(_ x: Double, _ y: Double, _ z: Double) -> JSONValue { .array([.double(x), .double(y), .double(z)]) }

    func testMeshPointsWarnsWhenModifiersReplaceIDsAtTheSameCount() async throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.plane(width: 3, depth: 1, segX: 3)
        doc.meshes[mesh.meshID] = mesh
        // Hide two quads, then duplicate the remaining quad to restore the original point count.
        let group = VertexGroup(name: "Left", weights: VertexWeights([1: 1, 2: 1, 5: 1, 6: 1]))
        let hide = ModifierSpec(kind: .shape(.hide), reach: .init(.group(group.id)))
        let copies = ModifierSpec(kind: .array(count: 2, offset: [2, 0, 0], rotationDegrees: .zero, scale: .one))
        let stacks: [(String, [ModifierSpec])] = [("Plain", []), ("Hidden", [hide]), ("Copies", [hide, copies])]
        for (name, stack) in stacks {
            let data = MeshObjectData(meshID: mesh.meshID, modifiers: stack, vertexGroups: [group])
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(data))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
        }
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func ids(_ reply: JSONValue) -> [Int] {
            reply["points"]?.arrayValue?.compactMap { $0["vertexID"]?.intValue } ?? []
        }
        let authored = try await call(registry, "mesh_points", ["object": .string("Copies")])
        XCTAssertEqual(ids(authored), Array(1...8))
        XCTAssertNil(authored["note"])
        let plain = try await call(registry, "mesh_points", ["object": .string("Plain"), "frame": .int(0)])
        XCTAssertEqual(plain["points"], authored["points"])
        XCTAssertNil(plain["note"])
        let hidden = try await call(registry, "mesh_points", ["object": .string("Hidden"), "frame": .int(0)])
        XCTAssertEqual(ids(hidden), [3, 4, 7, 8])
        XCTAssertNotNil(hidden["note"])

        var query: [String: JSONValue] = ["object": .string("Copies"), "frame": .int(0)]
        let shown = try await call(registry, "mesh_points", query)
        XCTAssertEqual(ids(shown).count, 8)
        XCTAssertEqual(Set(ids(shown)).intersection(ids(authored)), Set(ids(hidden)))
        XCTAssertNotNil(shown["note"])
        // The first page contains only surviving IDs. The warning still applies to the whole mesh.
        query["limit"] = .int(2)
        let page = try await call(registry, "mesh_points", query)
        XCTAssertEqual(ids(page), [3, 4])
        XCTAssertEqual(page["continueAfter"]?.intValue, 4)
        XCTAssertEqual(page["note"], shown["note"])
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, doc.revision)
    }

    func testExactWeights() async throws {
        let (registry, host, rig) = try setup(), first = rig.joints[0].name, second = rig.joints[1].name
        func group(_ ids: [Int64]?, _ bones: [String: Double]) -> JSONValue {
            var fields: [String: JSONValue] = ["bones": .object(bones.mapValues { .double($0) })]
            if let ids { fields["vertexIDs"] = .array(ids.map { .int($0) }) }
            return .object(fields)
        }
        await refused(registry, "rig_set_weights", ["object": .string("Arm"), "weights": .array([group(nil, [first: 1])])])
        await refused(registry, "rig_set_weights", ["object": .string("Arm"), "skeleton": .string(rig.name), "weights": .array([group([1], [first: 1])])])
        await refused(registry, "rig_get_weights", ["object": .string("Arm")])
        let made = try await call(registry, "rig_set_weights", ["object": .string("Arm"), "skeleton": .string(rig.name), "weights": .array([group(nil, [first: 1]), group([1, 2], [first: 1, second: 3])])])
        XCTAssertEqual(made["changedVertexCount"]?.intValue, 8)
        let read = try await call(registry, "rig_get_weights", ["object": .string("Arm"), "bone": .string(second)])
        XCTAssertEqual(read["matching"]?.intValue, 2)
        XCTAssertEqual(read["points"]?.arrayValue?.first?["vertexID"]?.intValue, 1)
        XCTAssertEqual(read["points"]?.arrayValue?.first?["bones"]?[second]?.doubleValue, 0.75)
        let part = try await call(registry, "rig_get_weights", ["object": .string("Arm"), "limit": .int(3)])
        XCTAssertEqual(part["continueAfter"]?.intValue, 3)
        XCTAssertEqual(part["points"]?.arrayValue?.count, 3)
        let revision = await host.readSnapshot().revision
        for wrong in [group([0], [first: 1]), group([9], [first: 1]), group([1], [:]), group([1], [first: -1]), group([1], ["Nobody": 1]), group([1], [first: 0])] {
            await refused(registry, "rig_set_weights", ["object": .string("Arm"), "weights": .array([wrong])])
        }
        await refused(registry, "rig_get_weights", ["object": .string("Arm"), "limit": .int(0)])
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, revision)
    }

    func testExactWeightKeysRoundTripAfterPackageReopen() async throws {
        let root = try XCTUnwrap(JointID(uuidString: "aaaaaaaa-0000-4000-8000-000000000001"))
        let mid = try XCTUnwrap(JointID(uuidString: "aaaaaaaa-0000-4000-8000-000000000002"))
        let tip = try XCTUnwrap(JointID(uuidString: "aaaaaaaa-0000-4000-8000-000000000003"))
        let unused = "BBBBBBBB-0000-4000-8000-000000000004"
        let cases = [
            (["Root", "Mid", root.uuidString], ["Root", "Mid", tip.uuidString]),
            (["Twin", "Twin", root.uuidString], [root.uuidString, mid.uuidString, tip.uuidString]),
            (["Root", "Mid", "AaAaAaAa-0000-4000-8000-000000000001"], ["Root", "Mid", tip.uuidString]),
            (["Root", "Mid", tip.uuidString.uppercased()], ["Root", "Mid", tip.uuidString]),
            (["Root", "Mid", unused], ["Root", "Mid", unused]),
            (["Root", "Mid", "Tip"], ["Root", "Mid", "Tip"])
        ]
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        for (index, (names, keys)) in cases.enumerated() {
            var rig = SkeletonResource(joints: [
                JointNode(id: root, name: names[0]),
                JointNode(id: mid, name: names[1], parentJointID: root, restLocalTransform: Transform(translation: [0, 0.5, 0])),
                JointNode(id: tip, name: names[2], parentJointID: mid, restLocalTransform: Transform(translation: [0, 0.5, 0]))
            ])
            rig.recomputeInverseBindMatrices()
            let (tools, original, _) = try setup(rig: rig)
            let groups: [JSONValue] = [
                .object(["bones": .object([root.uuidString: .int(1)])]),
                .object(["vertexIDs": .array([.int(3)]), "bones": .object([tip.uuidString: .int(1)])]),
                .object(["vertexIDs": .array([.int(1)]), "bones": .object([
                    root.uuidString: .double(0.125), mid.uuidString: .double(0.25), tip.uuidString: .double(0.625)
                ])])
            ]
            _ = try await call(tools, "rig_set_weights", ["object": .string("Arm"), "skeleton": .string(rig.name), "weights": .array(groups)])
            let file = folder.appendingPathComponent("Rig-\(index).macpoly")
            let saved = await original.readSnapshot()
            _ = try PackageWriter().write(snapshot: saved, to: file)
            let opened = try PackageReader().read(at: file).snapshot
            let id = try XCTUnwrap(opened.objectOrder.first)
            let before = try XCTUnwrap(opened.objects[id]?.kind.meshData?.skinBinding)
            let host = InMemoryMCPDocumentHost(initialSnapshot: opened)
            let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
            let read = try await call(registry, "rig_get_weights", ["object": .string("Arm"), "vertexIDs": .array([.int(1)])])
            let bones = try XCTUnwrap(read["points"]?.arrayValue?.first?["bones"])
            XCTAssertEqual(bones, .object([keys[0]: .double(0.125), keys[1]: .double(0.25), keys[2]: .double(0.625)]), "\(names)")

            // The same key must work on a page where the joint owning the conflicting ID has no share.
            let page = try await call(registry, "rig_get_weights", ["object": .string("Arm"), "after": .int(2), "limit": .int(1)])
            XCTAssertEqual(page["points"]?.arrayValue?.first?["vertexID"]?.intValue, 3)
            XCTAssertEqual(page["points"]?.arrayValue?.first?["bones"], .object([keys[2]: .int(1)]), "\(names)")

            // Send the decoded reply unchanged. A second name-based read could hide a misdirected share.
            let group: JSONValue = .object(["vertexIDs": .array([.int(2)]), "bones": bones])
            let write = try await call(registry, "rig_set_weights", ["object": .string("Arm"), "weights": .array([group])])
            XCTAssertEqual(write["changedVertexCount"]?.intValue, 1)
            let updated = await host.readSnapshot()
            let after = try XCTUnwrap(updated.objects[id]?.kind.meshData?.skinBinding)
            for vertex: UInt64 in [1, 2] {
                let weights = rig.joints.indices.map { after.weight(forVertexID: vertex, jointIndex: $0) }
                XCTAssertEqual(weights, [0.125, 0.25, 0.625], "\(names), vertex \(vertex)")
            }
            let undone = try await host.undo().snapshot
            XCTAssertEqual(undone.objects[id]?.kind.meshData?.skinBinding, before)
        }
    }

    func testExactWeightWriteCombinesNameAndIDForSameJoint() async throws {
        let (registry, host, rig) = try setup()
        let aliases: JSONValue = .object(["Upper": .double(0.125), rig.joints[0].id.uuidString: .double(0.625), "Lower": .double(0.25)])
        _ = try await call(registry, "rig_set_weights", [
            "object": .string("Arm"), "skeleton": .string(rig.name), "weights": .array([.object(["bones": aliases])])
        ])
        let scene = await host.readSnapshot()
        let id = try XCTUnwrap(scene.objectOrder.first)
        let stored = try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding)
        XCTAssertEqual(stored.weight(forVertexID: 1, jointIndex: 0), 0.75)
        XCTAssertEqual(stored.weight(forVertexID: 1, jointIndex: 1), 0.25)
        let read = try await call(registry, "rig_get_weights", ["object": .string("Arm"), "vertexIDs": .array([.int(1)])])
        XCTAssertEqual(read["points"]?.arrayValue?.first?["bones"], .object(["Upper": .double(0.75), "Lower": .double(0.25)]))
    }

    func testExactWeightReadPreservesTinyPositiveShare() async throws {
        let (registry, host, rig) = try setup()
        let ids: JSONValue = .array([.int(7)])
        let groups: [JSONValue] = [
            .object(["bones": .object(["Upper": .int(1)])]),
            .object(["vertexIDs": ids, "bones": .object(["Upper": .double(0.999996), "Lower": .double(0.000004)])])
        ]
        _ = try await call(registry, "rig_set_weights", ["object": .string("Arm"), "skeleton": .string(rig.name), "weights": .array(groups)])
        let revision = await host.readSnapshot().revision
        let query: [String: JSONValue] = ["object": .string("Arm"), "bone": .string("Lower")]
        let read = try await call(registry, "rig_get_weights", query)
        XCTAssertEqual(read["matching"]?.intValue, 1)
        let row = try XCTUnwrap(read["points"]?.arrayValue?.first)
        XCTAssertEqual(row["vertexID"]?.intValue, 7)
        let bones = try XCTUnwrap(row["bones"])
        XCTAssertEqual(bones["Lower"]?.doubleValue, Double(Float(0.000004)))
        XCTAssertEqual(bones["Upper"]?.doubleValue, Double(Float(0.999996)))

        let write = try await call(registry, "rig_set_weights", ["object": .string("Arm"), "weights": .array([.object(["vertexIDs": ids, "bones": bones])])])
        XCTAssertEqual(write["changedVertexCount"]?.intValue, 0)
        let invalid: JSONValue = .object(["vertexIDs": ids, "bones": .object(["Lower": .double(-0.000004)])])
        await refused(registry, "rig_set_weights", ["object": .string("Arm"), "weights": .array([groups[0], invalid])])
        let reread = try await call(registry, "rig_get_weights", query)
        XCTAssertEqual(reread, read)
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, revision)
    }

    func testExactWeightReadCombinesRepeatedJointSlots() async throws {
        let (registry, host, rig) = try setup()
        let scene = await host.readSnapshot()
        let id = try XCTUnwrap(scene.objectOrder.first)
        let meshID = try XCTUnwrap(scene.objects[id]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(scene.meshes[meshID])
        // Seed file-style slots directly. The exact weight writer already merges repeated joints.
        var weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, VertexSkinInfluence()) })
        weights[1] = VertexSkinInfluence(jointIndices: [0, 1, 1, 0], weights: [0.5, 0.375, 0.125, 0])
        weights[2] = VertexSkinInfluence(exactly: [0, 1, 1, 1, 1, 0, 0, 0], weights: [0.5, 0.125, 0.125, 0.125, 0.125, 0, 0, 0])
        let binding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights)
        XCTAssertTrue(binding.weightReport(mesh: mesh, skeleton: rig).isValid)
        _ = try await host.applyCommand(.bindMeshToSkeleton(objectID: id, binding: binding))

        let query: [String: JSONValue] = ["object": .string("Arm"), "bone": .string(rig.joints[1].id.uuidString)]
        let read = try await call(registry, "rig_get_weights", query)
        let rows = try XCTUnwrap(read["points"]?.arrayValue)
        XCTAssertEqual(rows.compactMap { $0["vertexID"]?.intValue }, [1, 2])
        let groups = try rows.map { row -> JSONValue in
            let bones = try XCTUnwrap(row["bones"])
            XCTAssertEqual(bones, .object(["Upper": .double(0.5), "Lower": .double(0.5)]))
            return .object(["vertexIDs": .array([try XCTUnwrap(row["vertexID"])]), "bones": bones])
        }
        _ = try await call(registry, "rig_set_weights", ["object": .string("Arm"), "weights": .array(groups)])
        let updated = await host.readSnapshot()
        let stored = try XCTUnwrap(updated.objects[id]?.kind.meshData?.skinBinding)
        for vertexID: UInt64 in [1, 2] {
            XCTAssertEqual(stored.weight(forVertexID: vertexID, jointIndex: 1), 0.5)
            XCTAssertEqual(stored.weight(forVertexID: vertexID, jointIndex: 0), 0.5)
        }
        let reread = try await call(registry, "rig_get_weights", query)
        XCTAssertEqual(reread, read)
    }

    func testExactWeightPagesCountDistinctVertexIDs() async throws {
        let (registry, host, rig) = try setup()
        func ids(_ values: [Int64]) -> JSONValue { .array(values.map(JSONValue.int)) }
        let groups: [JSONValue] = [
            .object(["bones": .object(["Upper": .int(1)])]),
            .object(["vertexIDs": ids([1, 2, 3, 4, 5, 6]), "bones": .object(["Lower": .int(1)])])
        ]
        _ = try await call(registry, "rig_set_weights", ["object": .string("Arm"), "skeleton": .string(rig.name), "weights": .array(groups)])
        let revision = await host.readSnapshot().revision
        let repeated = ids([6, 2, 4, 1, 2, 5, 3, 7, 5, 5, 8])
        var args: [String: JSONValue] = ["object": .string("Arm"), "bone": .string("Lower"), "limit": .int(2), "vertexIDs": repeated]
        for (matching, page) in [(6, [1, 2]), (4, [3, 4]), (2, [5, 6])] {
            let read = try await call(registry, "rig_get_weights", args)
            XCTAssertEqual(read["matching"]?.intValue, matching)
            XCTAssertEqual(read["points"]?.arrayValue?.compactMap { $0["vertexID"]?.intValue }, page)
            if matching > 2 {
                XCTAssertEqual(read["continueAfter"]?.intValue, page.last)
                args["after"] = try XCTUnwrap(read["continueAfter"])
            } else {
                XCTAssertNil(read["continueAfter"])
            }
        }

        // Validate the entire request, including IDs below the cursor or beyond the page.
        let invalid: [(Int64, Int64)] = [(0, 4), (-1, 4), (9, 4), (9, 10)]
        for (badID, cursor) in invalid {
            args["after"] = .int(cursor)
            args["vertexIDs"] = ids([5, 6, badID])
            let response = await registry.callTool(name: "rig_get_weights", arguments: args)
            XCTAssertTrue(response.isError)
            guard case .text(let text) = response.content.first else { return XCTFail("Missing weight error") }
            let error = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
            XCTAssertEqual(error["code"]?.stringValue, "INVALID_WEIGHTS")
        }

        let controls: [(JSONValue?, [Int])] = [
            (repeated, Array(1...8)), (ids([7, 3]), [3, 7]), (ids([5, 5, 5]), [5]), (ids([]), []), (nil, Array(1...8))
        ]
        for (filter, expected) in controls {
            var query: [String: JSONValue] = ["object": .string("Arm")]
            query["vertexIDs"] = filter
            let read = try await call(registry, "rig_get_weights", query)
            XCTAssertEqual(read["matching"]?.intValue, expected.count)
            XCTAssertEqual(read["points"]?.arrayValue?.compactMap { $0["vertexID"]?.intValue }, expected)
            XCTAssertNil(read["continueAfter"])
        }
        let after = await host.readSnapshot().revision
        XCTAssertEqual(after, revision)
    }

    func testExactWeightsTakeUpToEightBones() async throws {
        var (registry, host, rig) = try setup()
        var doc = await host.readSnapshot()
        for i in 0..<7 { rig.joints.append(JointNode(name: "Face \(i)", parentJointID: rig.joints[0].id, restLocalTransform: Transform(translation: [0, 0.1 * Double(i + 1), 0]), boneLength: 0.1)) }
        rig.recomputeInverseBindMatrices()
        doc.skeletons[rig.id] = rig
        host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func weights(_ count: Int) -> [String: JSONValue] {
            let bones = Dictionary(uniqueKeysWithValues: rig.joints.prefix(count).enumerated().map { ($1.name, JSONValue.double(Double($0 + 1))) })
            return ["object": .string("Arm"), "skeleton": .string(rig.name), "weights": .array([.object(["bones": .object(bones)])])]
        }
        await refused(registry, "rig_set_weights", weights(9))
        _ = try await call(registry, "rig_set_weights", weights(8))
        // The weakest bone is in the second half. It is found, and every share is told.
        let weakest = rig.joints[0].name, read = try await call(registry, "rig_get_weights", ["object": .string("Arm"), "bone": .string(weakest)])
        XCTAssertEqual(read["matching"]?.intValue, 8)
        let first = try XCTUnwrap(read["points"]?.arrayValue?.first?["bones"])
        for (i, bone) in rig.joints.prefix(8).enumerated() { XCTAssertEqual(first[bone.name]?.doubleValue ?? 0, Double(i + 1) / 36, accuracy: 1e-5, bone.name) }
    }

    func testFewerBones() async throws {
        let (registry, host, rig) = try setup(), last = rig.joints.last!.name, start = await host.readSnapshot()
        _ = try await call(registry, "rig_shape_weights", ["object": .string("Arm"), "skeleton": .string(rig.name)])
        let groups = try await call(registry, "rig_reduce_bones", ["skeleton": .string(rig.name)])
        XCTAssertEqual(groups["bones"]?.intValue, rig.joints.count)
        let tried = try await call(registry, "rig_reduce_bones", ["skeleton": .string(rig.name), "remove": .array([.string(last)]), "preview": .bool(true)])
        XCTAssertEqual(tried["changed"]?.boolValue, false)
        var now = await host.readSnapshot()
        XCTAssertEqual(now.skeletons, start.skeletons)
        for wrong: [String: JSONValue] in [["remove": .array([.string("Nobody*")])], ["remove": .array([.string("*")])], ["limits": .array([.object(["bones": .array([.string("*")]), "atMost": .int(-1)])])], ["remove": .string(last)]] {
            await refused(registry, "rig_reduce_bones", wrong.merging(["skeleton": .string(rig.name)]) { a, _ in a })
        }
        let made = try await call(registry, "rig_reduce_bones", ["skeleton": .string(rig.name), "limits": .array([.object(["bones": .array([.string("*")]), "atMost": .int(Int64(rig.joints.count - 1))])])])
        XCTAssertEqual(made["after"]?.intValue, rig.joints.count - 1)
        XCTAssertEqual(made["removed"]?.arrayValue?.count, 1)
        now = await host.readSnapshot()
        XCTAssertEqual(now.skeletons[rig.id]?.joints.count, rig.joints.count - 1)
        // The same from a script, with the numbers that a program needs.
        let bone = now.skeletons[rig.id]!.joints.last!, steps: JSONValue = .array([.object(["op": .string("rig.reduceBones"), "skeletonID": .string(rig.id.uuidString), "bones": .array([.string(bone.id.uuidString)])])])
        _ = try await call(registry, "build_steps", ["label": .string("Fewer"), "steps": steps])
        now = await host.readSnapshot()
        XCTAssertEqual(now.skeletons[rig.id]?.joints.count, rig.joints.count - 2)
    }

    func testWeightsByShapeToolsAndStroke() async throws {
        let (registry, host, rig) = try setup()
        for name in ["rig_shape_weights", "rig_weight_tool", "rig_weight_stroke", "rig_pose_edit", "rig_bone_relation", "rig_add_human", "motion_trails"] {
            XCTAssertTrue(MCPToolRegistry.allSchemas.contains { $0.name == name }, name)
        }
        await refused(registry, "rig_weight_tool", ["object": .string("Arm"), "tool": .string("smooth")])
        let bound = try await call(registry, "rig_shape_weights", ["object": .string("Arm"), "skeleton": .string(rig.name)])
        XCTAssertEqual(bound["unsolvedVertexCount"]?.intValue, 0)
        let changed = try await call(registry, "rig_weight_tool", ["object": .string("Arm"), "tool": .string("gradient"), "bone": .string("Lower"), "start": v(0, 2, 0), "end": v(0, 0, 0)])
        XCTAssertEqual(changed["changedVertexCount"]?.intValue, 8)
        let painted = try await call(registry, "rig_weight_stroke", ["object": .string("Arm"), "bone": .string("End"), "points": .array([v(0.2, 2, 0.2)]), "radius": .double(0.1), "strength": .double(1)])
        XCTAssertEqual(painted["changedPlaces"]?.intValue, 1)
        await refused(registry, "rig_weight_stroke", ["object": .string("Arm"), "bone": .string("End"), "points": .array([])])
        await refused(registry, "rig_weight_tool", ["object": .string("Arm"), "tool": .string("limit"), "bones": .int(9)])
        let before = await host.readSnapshot()
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertNotEqual(before.semanticHash(), after.semanticHash(), "A stroke is one undo step.")
    }

    func testPosingKeysRelationsAndTrails() async throws {
        let (registry, host, rig) = try setup()
        let turned = try await call(registry, "rig_pose_edit", ["skeleton": .string(rig.name), "action": .string("rotate"), "bones": .array([.string("Upper")]),
                                                                "axis": v(0, 0, 1), "degrees": .double(90)])
        let tail = try XCTUnwrap(turned["bones"]?.arrayValue?.first?["tail"]?.vec3Value)
        XCTAssertEqual(tail.x, -1, accuracy: 1e-6)
        await refused(registry, "rig_pose_edit", ["skeleton": .string(rig.name), "action": .string("rotate"), "axis": v(0, 0, 1)])
        _ = try await call(registry, "rig_pose_edit", ["skeleton": .string(rig.name), "action": .string("reset")])
        let still = await host.readSnapshot()
        XCTAssertEqual(still.skeletons[rig.id]?.poseOverrides, [:])
        for (frame, angle) in [(0, 10.0), (24, 80.0)] {
            _ = try await call(registry, "rig_pose_edit", ["skeleton": .string(rig.name), "action": .string("rotate"), "bones": .array([.string("Upper")]),
                                                           "axis": v(0, 0, 1), "degrees": .double(angle), "clip": .string("Main"), "frame": .int(Int64(frame))])
        }
        _ = try await call(registry, "rig_pose_edit", ["skeleton": .string(rig.name), "action": .string("inBetween"), "amount": .double(0.25), "clip": .string("Main"), "frame": .int(6)])
        await refused(registry, "rig_pose_edit", ["skeleton": .string(rig.name), "action": .string("inBetween"), "clip": .string("Main"), "frame": .int(24)])
        let trails = try await call(registry, "motion_trails", ["skeleton": .string(rig.name), "bones": .array([.string("Upper")]), "clip": .string("Main")])
        let path = try XCTUnwrap(trails["paths"]?.arrayValue?.first)
        XCTAssertEqual(path["points"]?.arrayValue?.count, 25)
        XCTAssertEqual(path["keys"]?.arrayValue?.count, 3)
        await refused(registry, "motion_trails", ["clip": .string("Main")])

        let added = try await call(registry, "rig_bone_relation", ["skeleton": .string(rig.name), "action": .string("set"), "kind": .string("dampedTrack"),
                                                                   "bone": .string("Lower"), "targetPosition": v(3, 1, 0), "name": .string("Look")])
        XCTAssertEqual(added["constraints"]?.arrayValue?.count, 1)
        let quieter = try await call(registry, "rig_bone_relation", ["skeleton": .string(rig.name), "action": .string("set"), "constraint": .string("Look"), "influence": .double(0.5)])
        XCTAssertEqual(quieter["constraints"]?.arrayValue?.first?["influence"]?.doubleValue, 0.5)
        await refused(registry, "rig_bone_relation", ["skeleton": .string(rig.name), "action": .string("set"), "kind": .string("splineIK"), "bone": .string("End"), "curve": .string("Arm")])
        await refused(registry, "rig_bone_relation", ["skeleton": .string(rig.name), "action": .string("set"), "kind": .string("copyRotation"), "bone": .string("Upper"), "targetBone": .string("Lower")])
        let removed = try await call(registry, "rig_bone_relation", ["skeleton": .string(rig.name), "action": .string("remove"), "constraint": .string("Look")])
        XCTAssertEqual(removed["constraints"]?.arrayValue?.count, 0)
    }

    func testMirrorSaveBlendAndResetCarryIKGoals() async throws {
        var doc = DocumentSnapshot.makeEmpty()
        let markers = HumanRigMarkers(points: [.hips: [0, 0.95, 0], .spine: [0, 1.15, -0.01], .neck: [0, 1.5, -0.02], .shoulder: [0.18, 1.42, -0.02],
                                               .elbow: [0.42, 1.38, -0.04], .wrist: [0.66, 1.36, 0], .knee: [0.1, 0.5, 0.03], .ankle: [0.11, 0.09, -0.02]],
                                      bounds: BoundingBox3d(min: [-0.85, 0, -0.15], max: [0.85, 1.8, 0.2]))
        let rig = try markers.skeleton(name: "Human")
        doc.skeletons[rig.id] = rig
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        func edit(_ action: String, _ bones: [String]?, _ more: [String: JSONValue] = [:], line: UInt = #line) async throws {
            var args: [String: JSONValue] = ["skeleton": .string("Human"), "action": .string(action)]
            if let bones { args["bones"] = .array(bones.map(JSONValue.string)) }
            _ = try await call(registry, "rig_pose_edit", args.merging(more) { $1 }, line: line)
        }
        func head(_ name: String) async throws -> SIMD3<Double> {
            let now = await host.readSnapshot(), posed = try XCTUnwrap(now.skeletons[rig.id])
            let solved = SkinningEvaluator.evaluateSkeleton(posed, pose: .init(), objectWorldMatrices: [:])
            return try XCTUnwrap(solved.bones.first { $0.name == name }).headWorld
        }
        let left = try await head("Hand.L"), right = try await head("Hand.R")
        try await edit("move", ["Hand.L"], ["offset": v(-0.2, 0.15, 0.1)])
        let moved = try await head("Hand.L")
        XCTAssertGreaterThan(simd_distance(moved, left), 0.2)
        try await edit("save", nil, ["pose": .string("Wave")])
        await refused(registry, "rig_pose_edit", ["skeleton": .string("Human"), "action": .string("save"), "pose": .string("Wave")])
        try await edit("mirror", ["Hand.L"])
        let mirrored = try await head("Hand.R")
        XCTAssertLessThan(simd_distance(mirrored, [-moved.x, moved.y, moved.z]), 0.005)
        try await edit("reset", nil)
        let a = try await head("Hand.L"), b = try await head("Hand.R")
        XCTAssertLessThan(simd_distance(a, left), 0.005)
        XCTAssertLessThan(simd_distance(b, right), 0.005)
        try await edit("blend", nil, ["pose": .string("Wave"), "amount": .double(1)])
        let again = try await head("Hand.L")
        XCTAssertLessThan(simd_distance(again, moved), 0.005)
    }

    func testHumanPreviewThenRig() async throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [1.6, 1.8, 0.3])
        doc.meshes[mesh.meshID] = mesh
        let object = SceneObject(name: "Body", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 0.9, 0]), kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        let registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        let preview = try await call(registry, "rig_add_human", ["object": .string("Body"), "preview": .bool(true)])
        XCTAssertNotNil(preview["markers"]?["knee"]?.vec3Value)
        let unchanged = await host.readSnapshot()
        XCTAssertTrue(unchanged.skeletons.isEmpty)
        await refused(registry, "rig_add_human", ["object": .string("Body"), "markers": .object(["tail": v(0, 0, 0)])])
        let made = try await call(registry, "rig_add_human", ["object": .string("Body"), "markers": .object(["knee": v(-0.12, 0.5, 0)])])
        XCTAssertEqual(made["bones"]?.arrayValue?.count, 21)
        XCTAssertEqual(made["ik"]?.arrayValue?.count, 4)
        let restored = try await host.undo().snapshot
        XCTAssertEqual(restored.semanticHash(), doc.semanticHash())
    }
}
