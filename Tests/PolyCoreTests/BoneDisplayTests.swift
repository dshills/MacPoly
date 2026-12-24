import XCTest
@testable import PolyCore

final class BoneDisplayTests: XCTestCase {
    func testClearNamesReadLikeWordsAndDoubtfulOnesStayExact() {
        for name in ["Hand.L", "hand_l", "LeftHand", "mixamorig:LeftHand", "l_hand", "Left Hand", "hand.left"] { XCTAssertEqual(BoneDisplayName.readable(name), "Left Hand", name) }
        XCTAssertEqual(BoneDisplayName.readable("Upper Arm.R"), "Right Upper Arm")
        XCTAssertEqual(BoneDisplayName.readable("mixamorig:RightUpLeg"), "Right Upper Leg")
        XCTAssertEqual(BoneDisplayName.readable("mixamorig:Head"), "Head")
        for name in ["Hand", "Hand.L.001", "LeftHandIndex1", "L", "Bone.L", "hand_l_r", "Tentacle", "", ":", "spine_01", "Leftover"] { XCTAssertNil(BoneDisplayName.readable(name), name) }
    }

    func testBonesOfOneSkeletonNeverShareAName() {
        let names = ["Hand.L", "hand_l", "Head", "Foot.R"], rig = SkeletonResource(name: "Rig", joints: names.map { JointNode(name: $0) })
        let shown = BoneDisplayName.names(of: rig)
        XCTAssertEqual(rig.joints.compactMap { shown[$0.id] }, ["Hand.L", "hand_l", "Head", "Right Foot"])
    }

    func testTheNameStandsBesideTheBoneAndTheObject() {
        let bone: BoneLabelPlacement.Segment = ([400, 300], [440, 340]), arm: BoneLabelPlacement.Segment = ([300, 200], [400, 300])
        let sword: BoneLabelPlacement.Segment = ([420, 120], [520, 360]), size = SIMD2<Double>(80, 24)
        let at = BoneLabelPlacement(bone: bone, others: [arm], objects: [sword], canvas: [900, 600]).center(for: size)
        let box: BoneLabelPlacement.Segment = (at - size / 2, at + size / 2)
        XCTAssertEqual(BoneLabelPlacement.length(of: bone, in: box), 0)
        XCTAssertEqual(BoneLabelPlacement.length(of: arm, in: box), 0)
        XCTAssertTrue(box.b.x <= sword.a.x || box.a.x >= sword.b.x || box.b.y <= sword.a.y || box.a.y >= sword.b.y, "\(at)")
        XCTAssertLessThan(((at - [420, 320]) * (at - [420, 320])).sum().squareRoot(), 180)
        // In a corner it stays on the canvas.
        let corner = BoneLabelPlacement(bone: ([2, 2], [8, 8]), others: [], objects: [], canvas: [300, 200]).center(for: size)
        XCTAssertTrue(corner.x >= 40 && corner.y >= 12)
        XCTAssertEqual(BoneLabelPlacement.length(of: ([0, 5], [10, 5]), in: ([2, 0], [6, 10])), 4, accuracy: 1e-9)
    }
}
