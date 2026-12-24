import PolyCore
@testable import PolyStorage
import XCTest

/// Elbows and knees that aim at an object need a newer reader. All other rigs are written as before.
final class MovingPoleStorageTests: XCTestCase {
    func testOnlyAMovingAimChangesTheFile() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Rig"), rig = SkeletonResource.makeTwoBoneRig()
        rig.ikConstraints = [.init(name: "Reach", endEffectorJointID: rig.joints[2].id, targetWorldPosition: [1, 1, 0], poleTargetPosition: [0, 1, 3])]
        doc.skeletons[rig.id] = rig
        let aim = SceneObject(name: "Reach Pole", collectionID: doc.rootCollectionID, kind: .empty)
        doc.objects[aim.id] = aim
        doc.objectOrder = [aim.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [aim.id]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }

        let plain = try PackageCodec.encodeSkeleton(rig)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("poleObjectID"))
        XCTAssertFalse(try PackageWriter().write(snapshot: doc, to: file).manifest.requiredFeatures.contains("moving-poles.v1"))
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.skeletons[rig.id], rig)

        rig.ikConstraints[0].poleObjectID = aim.id
        doc.skeletons[rig.id] = rig
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertTrue(written.manifest.requiredFeatures.contains("moving-poles.v1"))
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.17.0")
        let read = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(read.skeletons[rig.id], rig)
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        var old = written.manifest
        old.requiredFeatures.removeAll { $0 == "moving-poles.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: old, snapshot: doc, limits: .default))

        rig.ikConstraints[0].poleObjectID = nil
        XCTAssertEqual(try PackageCodec.encodeSkeleton(rig), plain, "Taking the aim away gives the first bytes back.")
    }
}
