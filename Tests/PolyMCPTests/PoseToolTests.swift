import PolyCore
import PolyEvaluation
@testable import PolyMCP
import simd
import XCTest

final class PoseToolTests: XCTestCase {
    private func setup() -> (MCPToolRegistry, InMemoryMCPDocumentHost) {
        var doc = DocumentSnapshot.makeEmpty()
        let crate = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, transform: Transform(translation: [1, 2, 3]), kind: .empty)
        doc.objects = [crate.id: crate]
        doc.objectOrder = [crate.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        let upper = JointNode(name: "Upper"), lower = JointNode(name: "Lower", parentJointID: upper.id, restLocalTransform: Transform(translation: [0, 1, 0]))
        let rig = SkeletonResource(name: "Arm", joints: [upper, lower])
        doc.skeletons[rig.id] = rig
        var clip = AnimationClip(name: "Wave", endFrame: 36)
        let own = clip
        clip.tracks = [upper, lower].map { bone in
            AnimationTrack(target: .jointRotation(rig.id, bone.id), keyframes: [(0, 0.0), (12, 40), (24, 20), (36, 60)].map {
                Keyframe(tick: own.tick(atFrame: $0.0), value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: $0.1)))
            })
        }
        doc.clips = [clip.id: clip]
        doc.renderSettings.activeClipID = clip.id
        let host = InMemoryMCPDocumentHost(initialSnapshot: doc)
        return (MCPToolRegistry(host: host, renderEngine: MCPRenderEngine()), host)
    }

    private func call(_ registry: MCPToolRegistry, _ tool: String, _ args: [String: JSONValue], fails: Bool = false, line: UInt = #line) async throws -> (JSONValue, String) {
        let response = await registry.callTool(name: tool, arguments: args)
        XCTAssertEqual(response.isError, fails, "\(response.content)", line: line)
        guard case .text(let text) = response.content.first else { throw PolyCoreError.invalidOperation("No payload") }
        return ((try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .null, text)
    }

    func testPushPreviewCarryAndOneUndoEach() async throws {
        let (registry, host) = setup(), start = await host.readSnapshot(), at: [String: JSONValue] = ["skeleton": .string("Arm"), "frame": .int(12)]
        let pushed = try await call(registry, "rig_pose_shape", at.merging(["action": .string("push"), "amount": .double(1)]) { $1 }).0
        XCTAssertEqual(pushed["keys"]?.intValue, 2)
        let after = await host.readSnapshot(), clip = try XCTUnwrap(after.clips.values.first)
        for turn in AnimationEvaluator.evaluateWithDiagnostics(snapshot: after, clipID: clip.id, tick: clip.tick(atFrame: 12)).pose.jointRotations.values {
            XCTAssertLessThan(turn.angularDistanceRadians(to: Quatd(axis: [0, 0, 1], angleDegrees: 70)), 1e-6)
        }
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), start.semanticHash(), "One undo step.")

        let carry = at.merging(["action": .string("carry"), "to": .string("all_later")]) { $1 }
        let preview = try await call(registry, "rig_pose_shape", carry.merging(["preview": .bool(true)]) { $1 }).0, untouched = await host.readSnapshot()
        XCTAssertEqual([preview["keys"]?.intValue, preview["poses"]?.intValue], [4, 2])
        XCTAssertEqual(untouched.semanticHash(), start.semanticHash(), "A preview changes nothing.")
        let done = try await call(registry, "rig_pose_shape", carry).0
        XCTAssertEqual(done["keys"], preview["keys"])
        XCTAssertEqual(done["changed"]?.boolValue, true)
        _ = try await host.undo()
        let back = await host.readSnapshot()
        XCTAssertEqual(back.semanticHash(), start.semanticHash(), "One undo step.")
    }

    func testKeySetsAreListedKeyedSavedAndRemoved() async throws {
        let (registry, host) = setup(), start = await host.readSnapshot(), crate = JSONValue.array([.string("Crate")])
        let list = try await call(registry, "key_set", ["action": .string("list")]).0
        XCTAssertEqual(list["sets"]?.arrayValue?.count, KeyChoice.readyMade.count)
        let keyed = try await call(registry, "key_set", ["action": .string("key"), "set": .string("position"), "objects": crate, "frame": .int(6)]).0, after = await host.readSnapshot()
        XCTAssertEqual(keyed["keys"]?.intValue, 1)
        XCTAssertEqual(after.clips.values.first?.tracks.last?.keyframes.map(\.value), [.vec3([1, 2, 3])])
        _ = try await host.undo()

        let saved = try await call(registry, "key_set", ["action": .string("save"), "name": .string("Elbow"), "set": .string("rotation"), "skeleton": .string("Arm"), "bones": .array([.string("Lower")])]).0
        XCTAssertEqual(saved["ownSets"]?.arrayValue?.compactMap { $0["set"]?.stringValue }, ["Elbow"])
        let own = try await call(registry, "key_set", ["action": .string("key"), "set": .string("elbow"), "frame": .int(18)]).0
        XCTAssertEqual(own["keys"]?.intValue, 1)
        _ = try await host.undo()
        _ = try await call(registry, "key_set", ["action": .string("remove"), "set": .string("Elbow")])
        let end = await host.readSnapshot()
        XCTAssertEqual(end.semanticHash(), start.semanticHash())
    }

    func testRefusalsSayWhatToDo() async throws {
        let (registry, host) = setup(), start = await host.readSnapshot(), crate = JSONValue.array([.string("Crate")]), arm = JSONValue.string("Arm")
        for (tool, args, word) in [
            ("rig_pose_shape", ["action": .string("squash"), "skeleton": arm, "frame": .int(12)], "relax"),
            ("rig_pose_shape", ["action": .string("push"), "skeleton": arm, "frame": .int(12), "amount": .double(3)], "0 to 1"),
            ("rig_pose_shape", ["action": .string("carry"), "skeleton": arm, "frame": .int(36)], "no later key"),
            ("rig_pose_shape", ["action": .string("carry"), "skeleton": arm, "frame": .int(12), "lastFrame": .int(24)], "'to' as frame"),
            ("key_set", ["action": .string("key"), "set": .string("face"), "objects": crate, "frame": .int(0)], "shape keys"),
            ("key_set", ["action": .string("key"), "set": .string("Nose"), "frame": .int(0)], "no key set"),
            ("key_set", ["action": .string("key"), "bones": .array([.string("Lower")]), "frame": .int(0)], "'skeleton'"),
            ("key_set", ["action": .string("save"), "name": .string("Position"), "objects": crate], "another name"),
            ("key_set", ["action": .string("key"), "objects": crate], "frame")
        ] as [(String, [String: JSONValue], String)] {
            let text = try await call(registry, tool, args, fails: true).1
            XCTAssertTrue(text.contains(word), "\(args): \(text)")
        }
        let end = await host.readSnapshot()
        XCTAssertEqual(end.semanticHash(), start.semanticHash())
    }
}
