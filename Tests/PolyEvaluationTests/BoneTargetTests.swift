import XCTest
import simd
@testable import PolyCore
import PolyAutomation
@testable import PolyEvaluation

/// Copy Location, Rotation, Scale and Track To with a bone in place of an object.
final class BoneTargetTests: XCTestCase {
    private func scene(_ kind: ObjectConstraintKind) throws -> HeroScene {
        var s = HeroScene(sword: Transform(translation: [4, 0, 0]))
        let link = try s.link(s.hand)
        try s.apply(.addConstraint(objectID: s.sword, constraint: ObjectConstraint(kind: kind).following(link)))
        s.pose(s.arm, [10, 35, 60])
        s.doc.objects[s.hero]?.transform = Transform(translation: [1, 2, -3], rotation: .fromEulerXYZDegrees([0, 70, 0]), scale: SIMD3(repeating: 2))
        return s
    }

    /// The hand at rest, carried along by the drawn skin.
    private func hand(_ s: HeroScene) throws -> simd_double4x4 {
        let rest = try XCTUnwrap(s.rig.joints.last).inverseBindMatrix.inverse
        return try s.skin(s.hand) * rest
    }

    func testCopyingAndTrackingFollowTheBoneOnTheSkin() throws {
        let place = try scene(.copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero)), bone = try hand(place)
        XCTAssertLessThan(simd_distance(try place.world(place.sword).transformPoint(.zero), bone.transformPoint(.zero)), 1e-9)

        let turn = try scene(.copyRotation(targetObjectID: nil, useX: true, useY: true, useZ: true)), turned = try turn.world(turn.sword)
        XCTAssertEqual(turned.transformPoint(.zero), [4, 0, 0])
        for axis in [SIMD3<Double>(1, 0, 0), [0, 1, 0], [0, 0, 1]] {
            XCTAssertGreaterThan(simd_dot(simd_normalize(turned.transformDirection(axis)), simd_normalize(try hand(turn).transformDirection(axis))), 1 - 1e-9)
        }

        let size = try scene(.copyScale(targetObjectID: nil, useX: true, useY: true, useZ: true)), sized = try size.world(size.sword)
        for axis in [SIMD3<Double>(1, 0, 0), [0, 1, 0], [0, 0, 1]] { XCTAssertEqual(simd_length(sized.transformDirection(axis)), 2, accuracy: 1e-9) }

        let look = try scene(.trackTo(targetObjectID: nil, trackAxis: .negZ, upAxis: .y)), world = try look.world(look.sword)
        let way = simd_normalize(try hand(look).transformPoint(.zero) - world.transformPoint(.zero))
        XCTAssertGreaterThan(simd_dot(simd_normalize(world.transformDirection([0, 0, -1])), way), 1 - 1e-9)
    }

    /// A light that looks at a hand which holds it cannot be solved, and other kinds do not take a bone.
    func testCirclesAndWrongKindsAreRefused() throws {
        var s = try scene(.trackTo(targetObjectID: nil, trackAxis: .negZ, upAxis: .y))
        let reach = IKConstraint(name: "Reach", endEffectorJointID: s.hand, targetObjectID: s.sword)
        s.doc.skeletons[s.rig.id]?.ikConstraints = [reach]
        XCTAssertThrowsError(try s.doc.validateBoneAttachments()) { XCTAssertTrue("\($0)".contains("Sword") && "\($0)".contains("Hand.R"), "\($0)") }
        var wrong = HeroScene()
        let link = try wrong.link(wrong.hand)
        wrong.doc.objects[wrong.sword]?.constraints = [ObjectConstraint(kind: .limitLocation(min: nil, max: .zero), targetBone: link)]
        XCTAssertThrowsError(try wrong.doc.validateBoneAttachments())
    }

    /// A pole is an object that aims an elbow, so it moves what the hand holds, and must not hang on that hand itself.
    func testAPoleMovesWhatTheHandHoldsAndCannotHangOnIt() throws {
        var s = HeroScene()
        let pole = SceneObject(name: "Elbow", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [0, 2, 4]), kind: .empty)
        try s.apply(.addObject(object: pole, mesh: nil))
        var goal = IKConstraint(name: "Reach", endEffectorJointID: s.hand, chainLength: 3, targetWorldPosition: [1, 1.6, 0.2])
        goal.poleObjectID = pole.id
        s.doc.skeletons[s.rig.id]?.ikConstraints = [goal]
        try s.attach()
        let before = try s.world(s.sword), skin = try s.skin(s.hand)
        s.doc.objects[pole.id]?.transform.translation = [0, 2, -4]
        let after = try s.world(s.sword)
        XCTAssertGreaterThan(simd_distance(after.transformPoint([0, 0.5, 0]), before.transformPoint([0, 0.5, 0])), 0.01, "The elbow turned the hand.")
        assertSamePlace(after, try s.skin(s.hand) * skin.inverse * before, 1e-9, "The sword stays with the skin.")
        XCTAssertTrue(s.doc.skeletons[s.rig.id]!.followedObjects.contains(pole.id))
        XCTAssertThrowsError(try s.apply(.changeAttachments(BoneAttachmentMotion.attach([pole.id], to: s.link(s.hand), place: .keep, in: s.doc, at: s.still)))) {
            XCTAssertTrue("\($0)".contains("Elbow"), "\($0)")
        }
    }

    /// The commands of scripts, with the same services that the app gives them.
    func testScriptsAttachPickUpLetGoAndDetach() throws {
        var s = HeroScene()
        let ids = [s.sword.uuidString], hand: [String: Any] = ["skeletonID": s.rig.id.uuidString, "boneID": s.hand.uuidString]
        func run(_ op: String, _ fields: [String: Any]) throws -> [String: Any] {
            let request = try JSONSerialization.data(withJSONObject: ["version": 1, "commands": [fields.merging(["op": op, "ids": ids]) { $1 }]] as [String: Any])
            let plan = try AutomationRegistry.prepare(request, snapshot: s.doc, services: .evaluated())
            try s.apply(XCTUnwrap(plan.command))
            let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: plan.reply) as? [String: Any])
            return try XCTUnwrap((reply["results"] as? [[String: Any]])?.first)
        }
        let lying = try s.world(s.sword)
        XCTAssertNotNil(try run("object.attachToBone", hand)["notes"] as? [String])
        XCTAssertTrue(s.doc.usesBoneAttachments)
        assertSamePlace(try s.world(s.sword), lying, 1e-9)
        _ = try run("object.detachFromBone", [:])
        XCTAssertFalse(s.doc.usesBoneAttachments)
        _ = try run("object.pickUp", hand.merging(["frame": 12]) { $1 })
        let clip = try XCTUnwrap(s.doc.clips.keys.first, "Picking up makes an animation.")
        _ = try run("object.letGo", ["frame": 30])
        for (frame, holds) in [(5, false), (20, true), (40, false)] {
            XCTAssertEqual(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: .init(clipID: clip, frame: frame))?.jointID, holds ? s.hand : nil, "frame \(frame)")
        }
        XCTAssertThrowsError(try run("object.attachToBone", [:]), "It needs a bone.")
        XCTAssertThrowsError(try run("object.attachToBone", hand.merging(["place": "near"]) { $1 }))
    }

    func testDeletingTheCharacterRemovesTheRuleAndCopiesFollowTheirOwnCharacter() throws {
        var s = try scene(.copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero))
        let hero = s.hero, sword = s.sword, copied = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [hero, sword], linked: false, offset: .zero), to: s.doc,
                                                                              selection: SelectionState(), nextRevision: 9).get().snapshot
        let copy = try XCTUnwrap(copied.objects.values.first { $0.id != sword && $0.followsBone })
        XCTAssertNotEqual(copy.constraints[0].targetBone?.characterID, hero)
        XCTAssertNotNil(copy.constraints[0].targetBone?.characterID)
        try s.apply(BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: [hero], keepChildren: false), in: s.doc, at: s.still))
        XCTAssertEqual(s.doc.objects[sword]?.constraints.count, 0)
        XCTAssertNoThrow(try s.world(sword))
    }
}
