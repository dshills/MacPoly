import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class RigFixToolTests: XCTestCase {
    private func v(_ x: Double, _ y: Double, _ z: Double) -> JSONValue { .array([.double(x), .double(y), .double(z)]) }

    private func setup() throws -> (MCPToolRegistry, InMemoryMCPDocumentHost) {
        var doc = DocumentSnapshot.makeEmpty()
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        func add(_ name: String, _ mesh: MeshHandle, _ place: SIMD3<Double>, _ binding: MeshSkinBinding? = nil) {
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil], skinBinding: binding)))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        let arm = MeshHandle.cube(size: [0.4, 2, 0.4])
        add("Arm", arm, [0, 1, 0], .computeAutomaticWeights(mesh: arm, meshWorldMatrix: Transform(translation: [0, 1, 0]).matrix, skeleton: rig))
        add("Body", .cube(size: [1.6, 1.8, 0.3]), [0, 0.9, 0])
        let clip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 24)
        doc.clips[clip.id] = clip
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host)
    }

    func testWrongTypesAreRefusedBeforeAnythingChanges() async throws {
        let (registry, host) = try setup(), before = await host.readSnapshot()
        let rig = JSONValue.string(try XCTUnwrap(before.skeletons.values.first).name), text = JSONValue.string("true"), one = JSONValue.int(1)
        let arm = JSONValue.string("Arm"), body = JSONValue.string("Body")
        let relation: [String: JSONValue] = ["skeleton": rig, "action": .string("set"), "bone": .string("Lower"), "targetPosition": v(3, 1, 0), "kind": .string("dampedTrack")]
        let stroke: [String: JSONValue] = ["object": arm, "bone": .string("End"), "points": .array([v(0.2, 2, 0.2)]), "radius": .double(0.1), "strength": .double(1)]
        let gradient: [String: JSONValue] = ["object": arm, "tool": .string("gradient"), "bone": .string("Lower"), "start": v(0, 2, 0), "end": v(0, 0, 0)]
        let turn: [String: JSONValue] = ["skeleton": rig, "action": .string("rotate"), "bones": .array([.string("Upper")]), "axis": v(0, 0, 1), "degrees": .double(30)]
        let calls: [(String, [String: JSONValue], [String: JSONValue])] = [
            ("rig_add_human", ["object": body], ["preview": text]), ("rig_add_human", ["object": body], ["preview": one]),
            ("rig_add_human", ["object": body], ["preview": .null]), ("rig_add_human", ["object": body], ["name": one]),
            ("rig_add_human", ["object": body], ["markers": .array([])]), ("rig_add_human", ["object": body], ["markers": .object(["knee": text])]),
            ("rig_shape_weights", ["object": body, "skeleton": rig], ["useDualQuaternion": text]),
            ("rig_weight_tool", gradient, ["radial": text]), ("rig_weight_tool", gradient, ["vertexIDs": .array([.double(1.5)])]),
            ("rig_weight_tool", gradient, ["strength": text]),
            ("rig_weight_tool", ["object": arm, "tool": .string("mirror")], ["from": one]),
            ("rig_weight_stroke", stroke, ["mirrored": text]), ("rig_weight_stroke", stroke, ["mode": one]),
            ("rig_weight_stroke", stroke, ["points": .array([v(0.2, 2, 0.2), .string("x")])]),
            ("rig_pose_edit", turn, ["pose": one]), ("rig_pose_edit", turn, ["bones": .array([.string("Upper"), one])]), ("rig_pose_edit", turn, ["clip": one, "frame": one]),
            ("rig_bone_relation", relation, ["enabled": text]), ("rig_bone_relation", relation, ["name": one]), ("rig_bone_relation", relation, ["constraint": one]),
            ("rig_bone_relation", relation, ["targetObject": one]), ("rig_bone_relation", relation, ["aimAxis": one]), ("rig_bone_relation", relation, ["influence": text]),
            ("rig_bone_relation", relation, ["keepVolume": text]), ("rig_bone_relation", relation, ["bone": one]),
            ("motion_trails", ["objects": .array([arm])], ["objects": .array([arm, one])]), ("motion_trails", ["objects": .array([arm])], ["objects": arm]),
            ("motion_trails", ["objects": .array([arm])], ["clip": one]), ("motion_trails", ["objects": .array([arm])], ["skeleton": one])]
        for (tool, good, bad) in calls {
            let response = await registry.callTool(name: tool, arguments: good.merging(bad) { $1 })
            XCTAssertTrue(response.isError, "\(tool) \(bad)")
            let after = await host.readSnapshot()
            XCTAssertEqual(after.revision, before.revision, "\(tool) \(bad)")
            XCTAssertTrue("\(response.content)".contains(bad.keys.sorted()[0]), "The refusal of \(bad) names the value: \(response.content)")
        }
        // The same calls work with the right types, also with a point given by its axes.
        for (tool, good) in [("motion_trails", ["objects": .array([arm])]), ("rig_weight_tool", gradient), ("rig_weight_stroke", stroke), ("rig_pose_edit", turn),
                             ("rig_bone_relation", relation.merging(["targetPosition": .object(["x": .int(3), "y": .int(1), "z": .int(0)])]) { $1 }),
                             ("rig_add_human", ["object": body, "preview": .bool(true)])] {
            let response = await registry.callTool(name: tool, arguments: good)
            XCTAssertFalse(response.isError, "\(tool): \(response.content)")
        }
    }

    /// A long solve ends soon after its task is cancelled, not at the end of the phase it is in.
    func testCancelledSolveStopsInsideAPhase() async throws {
        let n = 60, height = 2.0
        var positions = [SIMD3<Double>](), counts = [UInt32](), faces = [UInt32]()
        for row in 0...n { for column in 0...n { positions.append([(Double(column) / Double(n) - 0.5) * 2, Double(row) / Double(n) * height, 0.1]) } }
        for row in 0..<n { for column in 0..<n {
            let a = UInt32(row * (n + 1) + column), w = UInt32(n + 1)
            counts.append(4)
            faces += [a, a + 1, a + w + 1, a + w]
        } }
        let mesh = try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: faces, allowReadOnlyFallback: true).get().mesh
        var joints = [JointNode]()
        for i in 0..<16 {
            joints.append(JointNode(name: "Bone\(i)", parentJointID: joints.last?.id, restLocalTransform: Transform(translation: i == 0 ? .zero : [0, height / 16, 0]), boneLength: height / 16))
        }
        var rig = SkeletonResource(name: "Chain", joints: joints)
        rig.recomputeInverseBindMatrices()
        var doc = DocumentSnapshot.makeEmpty()
        doc.meshes[mesh.meshID] = mesh
        doc.skeletons[rig.id] = rig
        let object = SceneObject(name: "Sheet", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc), registry = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
        // Find the phase that takes longest, and stop in its first third.
        final class Marks: @unchecked Sendable { let lock = NSLock(); var solving: Date? }
        let marks = Marks(), start = Date()
        _ = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: .init(1), skeleton: rig, progress: { _ in marks.lock.withLock { if marks.solving == nil { marks.solving = Date() } } })
        let whole = Date().timeIntervalSince(start), lead = try XCTUnwrap(marks.solving).timeIntervalSince(start)
        print("SOLVE seconds \(whole), before the solve phase \(lead)")
        // The first call of a session also builds the list of tools, which takes as long as a part of the solve.
        _ = await registry.callTool(name: "rig_get_weights", arguments: ["object": .string("Sheet")])
        let task = Task { await registry.callTool(name: "rig_shape_weights", arguments: ["object": .string("Sheet"), "skeleton": .string("Chain")]) }
        try await Task.sleep(for: .seconds(lead + (whole - lead) * 0.3))
        let stop = Date()
        task.cancel()
        let response = await task.value, late = Date().timeIntervalSince(stop)
        print("STOPPED after \(late)")
        XCTAssertTrue(response.isError, "\(response.content)")
        XCTAssertLessThan(late, (whole - lead) * 0.3)
        let after = await host.readSnapshot()
        XCTAssertEqual(after.revision, doc.revision)
    }
}
