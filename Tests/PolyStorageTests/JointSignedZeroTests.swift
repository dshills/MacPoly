import Foundation
import PolyCore
import PolyStorage
import XCTest
import simd

final class JointSignedZeroTests: XCTestCase {
    func testEquivalentInverseBindZerosKeepSameHashAndReopen() throws {
        var positive = DocumentSnapshot.makeEmpty()
        var rig = SkeletonResource.makeTwoBoneRig()
        for i in rig.joints.indices {
            for column in 0..<4 {
                for row in 0..<4 where rig.joints[i].inverseBindMatrix[column][row] == 0 {
                    rig.joints[i].inverseBindMatrix[column][row] = 0.0
                }
            }
        }
        positive.skeletons[rig.id] = rig
        var negative = positive
        var changed = rig
        changed.joints[1].inverseBindMatrix[1][3] = -0.0
        negative.skeletons[rig.id] = changed
        XCTAssertEqual(changed.joints[1].inverseBindMatrix[1][3].sign,.minus)
        XCTAssertEqual(rig.joints[1].inverseBindMatrix[1][3].sign,.plus)
        XCTAssertEqual(negative.semanticHash(),positive.semanticHash())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(rig)
        XCTAssertEqual(try encoder.encode(changed),bytes)
        changed.joints[1].inverseBindMatrix[1][3] = -1e-12
        XCTAssertNotEqual(try encoder.encode(changed),bytes)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        for (name,doc) in [("negative",negative),("positive",positive)] {
            let url = dir.appendingPathComponent(name+".macpoly")
            _ = try PackageWriter().write(snapshot:doc,to:url)
            let restored = try PackageReader().read(at:url).snapshot
            XCTAssertEqual(restored.semanticHash(),doc.semanticHash())
            XCTAssertEqual(restored.skeletons[rig.id],rig)
        }
    }
}
