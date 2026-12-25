import XCTest
import simd
@testable import PolyCore

final class SignedZeroTests: XCTestCase {
    func testOnlyMinusZeroLosesItsSign() {
        func plain(_ s: String) -> String { String(decoding: Data(s.utf8).withoutSignedZeros(), as: UTF8.self) }
        XCTAssertEqual(plain("[-0,-0.0,-0.5,-1,-10,1e-05,-0]"), "[0,0.0,-0.5,-1,-10,1e-05,0]")
        XCTAssertEqual(plain(#"{"a-0":"-0 \"-0","b":-0}"#), #"{"a-0":"-0 \"-0","b":0}"#)
        XCTAssertEqual(plain("-0"), "0")
    }

    /// A file keeps no sign on a zero. A bone that has one must not make its document look changed.
    func testTheSignOfAZeroIsNoChange() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let joint = JointNode(name: "Bone")
        var rig = SkeletonResource(name: "Rig", joints: [joint])
        scene.skeletons[rig.id] = rig
        let plain = scene.semanticHash()
        rig.joints[0].restLocalTransform.translation.y = -0.0
        scene.skeletons[rig.id] = rig
        XCTAssertEqual(scene.semanticHash(), plain)
        rig.joints[0].restLocalTransform.translation.y = -0.5
        scene.skeletons[rig.id] = rig
        XCTAssertNotEqual(scene.semanticHash(), plain)
    }
}
