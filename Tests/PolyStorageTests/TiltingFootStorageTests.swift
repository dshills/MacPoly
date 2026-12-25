import PolyCore
@testable import PolyStorage
import XCTest

/// Feet that tilt with their goals need a newer reader. All other rigs are written as before.
final class TiltingFootStorageTests: XCTestCase {
    func testOnlyATiltingFootChangesTheFile() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Rig"), rig = SkeletonResource.makeTwoBoneRig()
        let goal = SceneObject(name: "Foot Goal", collectionID: doc.rootCollectionID, kind: .empty)
        rig.ikConstraints = [.init(name: "Foot", endEffectorJointID: rig.joints[2].id, targetObjectID: goal.id)]
        doc.skeletons[rig.id] = rig
        doc.objects[goal.id] = goal
        doc.objectOrder = [goal.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [goal.id]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }

        let plain = try PackageCodec.encodeSkeleton(rig)
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("flatTurn"))
        XCTAssertFalse(try PackageWriter().write(snapshot: doc, to: file).manifest.requiredFeatures.contains("tilting-feet.v1"))

        rig.ikConstraints[0].flatTurn = Quatd(axis: [0, 1, 0], angleDegrees: 35)
        doc.skeletons[rig.id] = rig
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertTrue(written.manifest.requiredFeatures.contains("tilting-feet.v1"))
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.17.0")
        let read = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(read.skeletons[rig.id], rig)
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        var old = written.manifest
        old.requiredFeatures.removeAll { $0 == "tilting-feet.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: old, snapshot: doc, limits: .default))

        rig.ikConstraints[0].flatTurn = nil
        XCTAssertEqual(try PackageCodec.encodeSkeleton(rig), plain, "Switching it off gives the first bytes back.")
    }

    func testDamagedTurnsAreRefused() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.ikConstraints = [.init(endEffectorJointID: rig.joints[2].id, targetObjectID: ObjectID(), flatTurn: .identity)]
        for turn in [Quatd(x: 0, y: 0, z: 0, w: 0), Quatd(x: 3, y: 0, z: 0, w: 1)] {
            rig.ikConstraints[0].flatTurn = turn
            guard case .object(let value) = try CanonicalJSONParser.parse(data: PackageCodec.encodeSkeleton(rig)) else { return XCTFail("No object") }
            var extras = [String: Data]()
            XCTAssertThrowsError(try PackageCodec.decodeSkeleton(from: value, expectedID: rig.id, unknownOptionalJSON: &extras))
        }
    }
}
