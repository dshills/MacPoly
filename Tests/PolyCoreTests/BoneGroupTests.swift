import Foundation
@testable import PolyCore
import XCTest

final class BoneGroupTests: XCTestCase {
    private func chain(_ bones: [(String, String?, SIMD3<Double>)]) -> SkeletonResource {
        var made = [String: JointID](), joints = [JointNode]()
        for (name, parent, place) in bones {
            let joint = JointNode(name: name, parentJointID: parent.flatMap { made[$0] }, restLocalTransform: Transform(translation: place), boneLength: 0.1)
            made[name] = joint.id
            joints.append(joint)
        }
        var rig = SkeletonResource(name: "Rig", joints: joints)
        rig.recomputeInverseBindMatrices()
        return rig
    }

    private func names(_ rig: SkeletonResource) -> [String: Set<String>] {
        let bones = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.name) })
        return Dictionary(uniqueKeysWithValues: (rig.rigAuthoring?.collections ?? []).map { ($0.name, Set($0.joints.compactMap { bones[$0] })) })
    }

    func testNewCharactersComeWithColoredGroups() throws {
        for build in CharacterBody.Build.allCases { for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let empty = DocumentSnapshot.makeEmpty()
            let made = try empty.characterCommand(CharacterBody(build, detail: detail), name: "Figure", moves: .init(moves: []))
            let doc = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
            let rig = try XCTUnwrap(doc.skeletons[made.skeletonID]), groups = names(rig), list = rig.rigAuthoring?.collections ?? []
            // Detailed figures have full hands, and a bone that turns the forearm with the hand. Nobody poses that one, so it starts hidden.
            let isFull = detail != .lowPoly
            XCTAssertEqual(list.map(\.name), ["Body", "Left Arm", "Right Arm", "Left Leg", "Right Leg", "Fingers"] + (isFull ? ["Helpers"] : []))
            XCTAssertEqual(list.map(\.color), [.blue, .teal, .teal, .violet, .violet, .yellow] + (isFull ? [.gray] : []))
            XCTAssertEqual(groups["Body"], ["Hips", "Spine", "Chest", "Neck", "Head"])
            XCTAssertEqual(groups["Left Arm"], ["Shoulder.L", "Upper Arm.L", "Forearm.L", "Hand.L"])
            XCTAssertEqual(groups["Right Leg"], ["Thigh.R", "Shin.R", "Foot.R", "Toes.R"])
            let whole = ["Fingers", "Fingertips"], single = ["Thumb", "Thumb Tip", "Thumb 3"] + ["Index", "Middle", "Ring", "Little"].flatMap { finger in (1...3).map { "\(finger) \($0)" } }
            XCTAssertEqual(groups["Fingers"], Set((isFull ? whole + single : whole).flatMap { [$0 + ".L", $0 + ".R"] }))
            let twists: Set<String> = isFull ? ["Forearm Twist.L", "Forearm Twist.R"] : []
            XCTAssertEqual(groups["Helpers"], isFull ? twists : nil)
            XCTAssertEqual(list.flatMap(\.joints).count, rig.joints.count, "Every bone is in exactly one group.")
            XCTAssertEqual(Set(list.flatMap(\.joints)), Set(rig.joints.map(\.id)))
            let hidden = rig.joints.filter { rig.hiddenBones.contains($0.id) }
            XCTAssertEqual(Set(hidden.map(\.name)), twists)
            for bone in hidden {
                let hand = rig.joints.first { $0.name == bone.name.replacingOccurrences(of: "Forearm Twist", with: "Hand") }?.id
                XCTAssertTrue(rig.relations.contains { rule in
                    if case .copyRotation(let source, _) = rule.kind { return rule.jointID == bone.id && source == hand }
                    return false
                }, "\(bone.name) turns with the hand by itself.")
            }
        } }
    }

    func testNothingThatAPersonPosesIsHidden() throws {
        let base = imported, known = Dictionary(uniqueKeysWithValues: base.joints.map { ($0.id, $0.name) })
        var bones: [(String, String?, SIMD3<Double>)] = base.joints.map { ($0.name, $0.parentJointID.flatMap { known[$0] }, $0.restLocalTransform.translation) }
        bones += ["hand_ik.L", "elbow_pole.R", "knee_target.L", "index_ctrl.R", "eye_target.L", "root_ctrl", "MCH-foot_ik.L", "ORG-hand.R", "Head_end"].map { ($0, nil, [0, 0.5, 0]) }
        var rig = chain(bones)
        try rig.addReadyGroups()
        let groups = names(rig)
        XCTAssertTrue(groups["Left Arm"]?.contains("hand_ik.L") == true)
        XCTAssertTrue(groups["Right Arm"]?.contains("elbow_pole.R") == true)
        XCTAssertTrue(groups["Left Leg"]?.isSuperset(of: ["knee_target.L", "LeftFoot_IK"]) == true)
        XCTAssertTrue(groups["Fingers"]?.contains("index_ctrl.R") == true)
        XCTAssertTrue(groups["Face"]?.contains("eye_target.L") == true)
        XCTAssertTrue(groups["Body"]?.contains("root_ctrl") == true)
        XCTAssertEqual(groups["Helpers"], ["LeftForeArmTwist", "RightForeArmTwist", "MCH-foot_ik.L", "ORG-hand.R", "Head_end"])
        let all = rig.rigAuthoring?.collections.flatMap(\.joints) ?? []
        XCTAssertEqual(all.count, rig.joints.count, "Every bone is in exactly one group.")
        XCTAssertEqual(Set(all), Set(rig.joints.map(\.id)))
    }

    private var imported: SkeletonResource {
        func side(_ s: String, _ x: Double) -> [(String, String?, SIMD3<Double>)] {
            [("\(s)Shoulder", "Spine2", [x * 0.05, 0.1, 0]), ("\(s)Arm", "\(s)Shoulder", [x * 0.1, 0, 0]), ("\(s)ForeArm", "\(s)Arm", [x * 0.25, 0, 0]),
             ("\(s)ForeArmTwist", "\(s)ForeArm", [x * 0.1, 0, 0]), ("\(s)Hand", "\(s)ForeArm", [x * 0.25, 0, 0]), ("\(s)HandIndex1", "\(s)Hand", [x * 0.08, 0, 0]),
             ("\(s)UpLeg", "Hips", [x * 0.1, -0.05, 0]), ("\(s)Leg", "\(s)UpLeg", [0, -0.4, 0]), ("\(s)Foot", "\(s)Leg", [0, -0.4, 0]), ("\(s)ToeBase", "\(s)Foot", [0, -0.05, 0.1]),
             ("\(s)Foot_IK", nil, [x * 0.1, 0.1, 0])]
        }
        return chain([("Hips", nil, [0, 1, 0]), ("Spine", "Hips", [0, 0.1, 0]), ("Spine2", "Spine", [0, 0.2, 0]), ("Neck", "Spine2", [0, 0.15, 0]),
                      ("Head", "Neck", [0, 0.1, 0]), ("Jaw", "Head", [0, 0, 0.05]), ("LeftEye", "Head", [0.03, 0.05, 0.08])] + side("Left", 1) + side("Right", -1))
    }

    func testReadyGroupsStandNextToImportedOnes() throws {
        var rig = imported
        let own = BoneCollection(name: "Body", joints: [rig.joints[0].id])
        rig.rigAuthoring = RigAuthoring(collections: [own])
        try rig.addReadyGroups()
        let list = rig.rigAuthoring?.collections ?? [], groups = names(rig)
        XCTAssertEqual(list.first, own, "The imported group stays as it was.")
        XCTAssertEqual(list.map(\.name), ["Body", "Body 2", "Left Arm", "Right Arm", "Left Leg", "Right Leg", "Fingers", "Face", "Helpers"])
        XCTAssertEqual(groups["Body 2"], ["Hips", "Spine", "Spine2", "Neck", "Head"])
        XCTAssertEqual(groups["Fingers"], ["LeftHandIndex1", "RightHandIndex1"])
        XCTAssertEqual(groups["Face"], ["Jaw", "LeftEye"])
        XCTAssertEqual(groups["Helpers"], ["LeftForeArmTwist", "RightForeArmTwist"])
        XCTAssertEqual(groups["Left Leg"], ["LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "LeftFoot_IK"], "A goal stays in sight, with its leg.")
        XCTAssertEqual(rig.hiddenBones.count, 2, "Only the helpers start hidden.")
        XCTAssertNoThrow(try rig.validateRig())
    }

    func testAnimalsGetTheirOwnGroups() throws {
        var bones: [(String, String?, SIMD3<Double>)] = [("Hips", nil, [0, 1, -0.5]), ("Spine", "Hips", [0, 0, 0.3]), ("Chest", "Spine", [0, 0, 0.3]), ("Neck", "Chest", [0, 0.1, 0.2]),
                                                       ("Neck Top", "Neck", [0, 0.1, 0.1]), ("Head", "Neck Top", [0, 0.1, 0.1]), ("Tail 1", "Hips", [0, 0, -0.1]), ("Tail 2", "Tail 1", [0, 0, -0.1])]
        for (s, x) in [("L", 0.1), ("R", -0.1)] {
            bones += [("Hind Thigh.\(s)", "Hips", [x, 0, 0]), ("Hind Shin.\(s)", "Hind Thigh.\(s)", [0, -0.4, 0]), ("Hind Foot.\(s)", "Hind Shin.\(s)", [0, -0.4, 0]),
                      ("Shoulder Blade.\(s)", "Chest", [x, 0, 0]), ("Front Upper Leg.\(s)", "Shoulder Blade.\(s)", [0, -0.2, 0]), ("Front Foot.\(s)", "Front Upper Leg.\(s)", [0, -0.4, 0]),
                      ("Ear.\(s)", "Head", [x, 0.1, 0])]
        }
        var rig = chain(bones)
        try rig.addReadyGroups()
        let groups = names(rig)
        XCTAssertEqual(rig.rigAuthoring?.collections.map(\.name), ["Body", "Head", "Front Legs", "Hind Legs", "Tail"])
        XCTAssertEqual(groups["Body"], ["Hips", "Spine", "Chest", "Neck", "Neck Top"])
        XCTAssertEqual(groups["Head"], ["Head", "Ear.L", "Ear.R"])
        XCTAssertEqual(groups["Front Legs"]?.count, 6)
        XCTAssertEqual(groups["Hind Legs"]?.count, 6)
    }

    func testColorsForImportedGroups() throws {
        var rig = imported
        XCTAssertThrowsError(try rig.addGroupColors(), "No groups yet.")
        rig.rigAuthoring = RigAuthoring(collections: rig.joints.prefix(9).enumerated().map { .init(name: "Layer \($0.offset)", joints: [$0.element.id]) })
        var many = rig
        try many.addGroupColors()
        XCTAssertEqual(many.rigAuthoring?.collections.map(\.color), BoneGroupColor.allCases.map { $0 } + [nil, nil, nil], "The first six, no confetti.")
        XCTAssertThrowsError(try many.addGroupColors(), "They have colors now.")

        rig.rigAuthoring?.collections.append(.init(name: "Left Arm", joints: [rig.joints[0].id]))
        try rig.addGroupColors()
        XCTAssertEqual(rig.rigAuthoring?.collections.compactMap(\.color), [.teal], "With a ready group, only that one.")
    }

    func testHiddenAndColoredBones() throws {
        var rig = imported
        let ids = rig.joints.map(\.id)
        rig.rigAuthoring = RigAuthoring(collections: [.init(name: "Plain", joints: [ids[0], ids[1]]), .init(name: "Red", joints: [ids[1], ids[2]], color: .red),
                                                      .init(name: "Blue", joints: [ids[2], ids[3]], color: .blue, isHidden: true)])
        XCTAssertEqual(rig.hiddenBones, [ids[2], ids[3]], "Hidden as soon as one group is.")
        XCTAssertEqual(rig.boneColors, [ids[1]: .red, ids[2]: .red, ids[3]: .blue], "The first group with a color.")
        rig.showAllBones()
        XCTAssertTrue(rig.hiddenBones.isEmpty)
    }

    func testMakingNamingAndRemovingGroups() throws {
        var rig = imported
        func bones(_ names: String...) -> Set<JointID> { Set(rig.joints.filter { names.contains($0.name) }.map(\.id)) }
        let hand = try rig.addBoneGroup(joints: bones("LeftHand")), arm = try rig.addBoneGroup(joints: bones("LeftArm", "LeftHand"))
        _ = try rig.addBoneGroup(joints: bones("LeftForeArm", "LeftHand"))
        _ = try rig.addBoneGroup(joints: bones("LeftHand", "RightHand"))
        XCTAssertEqual(rig.rigAuthoring?.collections.map(\.name), ["Left Hand", "Left Arm", "Left Arm 2", "Group"])
        XCTAssertEqual(rig.rigAuthoring?.collections[1].joints, rig.joints.filter { ["LeftArm", "LeftHand"].contains($0.name) }.map(\.id))
        XCTAssertThrowsError(try rig.addBoneGroup(joints: []))
        XCTAssertThrowsError(try rig.addBoneGroup(joints: [JointID()]))
        XCTAssertThrowsError(try rig.addBoneGroup(name: " ", joints: bones("Hips")))
        XCTAssertThrowsError(try rig.editBoneGroup(hand) { $0.name = "Left Arm" }, "The name is taken.")
        XCTAssertThrowsError(try rig.editBoneGroup(hand) { $0.joints.append(JointID()) })
        try rig.editBoneGroup(hand) { $0.name = " Grip "; $0.color = .yellow }
        XCTAssertEqual(rig.rigAuthoring?.collections.first?.name, "Grip")
        let count = rig.joints.count
        try rig.removeBoneGroup(arm)
        XCTAssertThrowsError(try rig.removeBoneGroup(arm))
        XCTAssertEqual(rig.rigAuthoring?.collections.count, 3)
        XCTAssertEqual(rig.joints.count, count)
        XCTAssertNoThrow(try rig.validateRig())
    }
}
