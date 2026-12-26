@testable import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

/// Hidden helper bones cannot be selected, but an imported motion may have keys on them. Selecting all and copying must not lose those.
final class HiddenHelperPoseTests: XCTestCase {
    private struct Stage {
        var scene = DocumentSnapshot.makeEmpty()
        var rig: SkeletonResource
        var clip = AnimationClip(name: "Imported", endFrame: 48)
        let bent = Quatd(axis: [0, 1, 0], angleDegrees: 40)

        init() throws {
            var made = [String: JointID](), joints = [JointNode]()
            func bone(_ name: String, _ parent: String?, _ place: SIMD3<Double>) {
                let joint = JointNode(name: name, parentJointID: parent.flatMap { made[$0] }, restLocalTransform: Transform(translation: place), boneLength: 0.1)
                made[name] = joint.id
                joints.append(joint)
            }
            bone("Hips", nil, [0, 1, 0])
            for (side, x) in [("L", 1.0), ("R", -1)] {
                bone("Forearm.\(side)", "Hips", [x * 0.3, 0.3, 0])
                bone("Forearm_Twist.\(side)", "Forearm.\(side)", [x * 0.1, 0, 0])
                bone("Hand.\(side)", "Forearm.\(side)", [x * 0.2, 0, 0])
            }
            rig = SkeletonResource(name: "Imported", joints: joints)
            rig.recomputeInverseBindMatrices()
            try rig.addReadyGroups()
            let own = clip
            clip.tracks = [AnimationTrack(target: .jointRotation(rig.id, made["Forearm_Twist.L"]!), keyframes: [
                Keyframe(tick: own.tick(atFrame: 0), value: .quat(.identity), interpolation: .linear), Keyframe(tick: own.tick(atFrame: 12), value: .quat(bent), interpolation: .linear)])]
            scene.skeletons[rig.id] = rig
            scene.clips[clip.id] = clip
            scene.renderSettings.activeClipID = clip.id
        }

        func id(_ name: String) -> JointID { rig.joints.first { $0.name == name }!.id }
        /// What Select All selects.
        var visible: Set<JointID> { Set(rig.joints.map(\.id)).subtracting(rig.hiddenBones) }
        func locals(_ frame: Int, in scene: DocumentSnapshot) -> [JointID: Transform] {
            PoseDrag.locals(of: scene.skeletons[rig.id]!, pose: AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose)
        }
    }

    private func assertTurn(_ a: Quatd?, _ b: Quatd, _ text: String, line: UInt = #line) {
        guard let a else { return XCTFail("\(text): no value", line: line) }
        XCTAssertEqual(abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w), 1, accuracy: 1e-9, text, line: line)
    }

    func testSelectingAllAndCopyingKeepsAnImportedTwist() throws {
        let stage = try Stage(), rig = stage.rig, left = stage.id("Forearm_Twist.L"), right = stage.id("Forearm_Twist.R")
        XCTAssertEqual(rig.hiddenBones, [left, right], "The twist bones start hidden.")
        XCTAssertFalse(stage.visible.contains(left))
        let chosen = rig.withHiddenHelpers(stage.visible), now = stage.locals(12, in: stage.scene)
        XCTAssertEqual(chosen, Set(rig.joints.map(\.id)))

        // Copy, which saving a pose does too.
        let copied = try rig.copiedPose(chosen, current: now)
        assertTurn(try rig.pasting(copied, bones: chosen).bones[left]?.rotation, stage.bent, "Pasted")
        // Mirrored and stored as keys, and then played.
        let change = try rig.pasting(copied, mirrored: true, bones: chosen), tick = stage.clip.tick(atFrame: 24)
        let command = try stage.scene.poseCommand(change, skeletonID: rig.id, current: stage.locals(24, in: stage.scene), objects: [:], keys: .init(clipID: stage.clip.id, tick: tick),
                                                  activeClip: stage.clip.id, label: "Paste Mirrored Pose")
        let after = try DocumentReducer.apply(command: command, to: stage.scene, selection: .init()).get().snapshot, played = stage.locals(24, in: after)
        assertTurn(played[right]?.rotation, Quatd(axis: [0, 1, 0], angleDegrees: -40), "The other side turns the other way.")
        assertTurn(played[left]?.rotation, .identity, "This side takes the still pose of the other.")
        assertTurn(stage.locals(12, in: after)[left]?.rotation, stage.bent, "The imported key stays.")
    }

    func testAHelperComesOnlyWithItsOwnBone() throws {
        var stage = try Stage()
        let left = stage.id("Forearm_Twist.L"), hand = stage.id("Hand.L"), forearm = stage.id("Forearm.L")
        XCTAssertEqual(stage.rig.withHiddenHelpers([forearm]), [forearm, left])
        XCTAssertEqual(stage.rig.withHiddenHelpers([hand]), [hand])
        XCTAssertEqual(stage.rig.withHiddenHelpers([]), [])

        // A rule moves it already, so a copied turn would count twice.
        try stage.rig.setRelation(BoneRelation(name: "Share", jointID: left, kind: .copyRotation(source: hand, fromRest: false), influence: 0.5))
        XCTAssertEqual(stage.rig.withHiddenHelpers([forearm]), [forearm])

        // What a person hid on purpose stays out of reach.
        var other = try Stage().rig
        let body = other.joints[0].id, arm = Set(other.joints.filter { ["Forearm.R", "Hand.R"].contains($0.name) }.map(\.id))
        let group = try other.addBoneGroup(name: "Mine", joints: arm)
        try other.editBoneGroup(group) { $0.isHidden = true }
        XCTAssertTrue(other.withHiddenHelpers([body]).isDisjoint(with: arm))
        XCTAssertTrue(other.withHiddenHelpers(Set(other.joints.map(\.id)).subtracting(other.hiddenBones)).isDisjoint(with: arm))
    }

    /// The face sliders step aside for a bone below the neck, and need to know which bones are above it.
    func testWhatBelongsToTheHead() throws {
        let empty = DocumentSnapshot.makeEmpty(), made = try empty.characterCommand(CharacterBody(.hero, detail: .medium), name: "Figure", moves: .init(moves: []))
        var rig = try XCTUnwrap(DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot.skeletons[made.skeletonID])
        let head = try XCTUnwrap(rig.joints.first { $0.name == "Head" })
        rig.joints.append(JointNode(name: "Braid 1", parentJointID: head.id))
        let found = try XCTUnwrap(rig.headBones)
        XCTAssertEqual(Set(rig.joints.filter { found.contains($0.id) }.map(\.name)), ["Neck", "Head", "Braid 1"])
        XCTAssertNil(SkeletonResource(name: "Crane", joints: [JointNode(name: "Boom")]).headBones)
    }
}
