import XCTest
import PolyCore
import PolyStorage

final class RigAuthoringStorageTests: XCTestCase {
    func testLegacyRigRequiresNewReaderOnlyAfterAuthoringControls() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Rig")
        var rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let legacy = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertFalse(legacy.manifest.requiredFeatures.contains("rig-authoring.v1"))
        rig.rigAuthoring = RigAuthoring(lockedJoints: [rig.joints[0].id])
        doc.skeletons[rig.id] = rig
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.7.0")
        XCTAssertTrue(written.manifest.requiredFeatures.contains("rig-authoring.v1"))
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.skeletons[rig.id], rig)
        doc.skeletons[rig.id]?.rigAuthoring?.lockedJoints = [JointID()]
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: file))
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.skeletons[rig.id], rig)
    }

    func testRigPoseLocksAndCorrectivesPersist() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let id = rig.joints[0].id
        rig.rigAuthoring = RigAuthoring(mode: .pose, collections: [.init(name: "Arm", joints: [id])],
            lockedJoints: [id], constraints: [.init(jointID: id, space: .world, target: .identity)],
            correctives: [.init(shapeKeyID: ShapeKeyID(), jointID: id, rotation: .identity)])
        try rig.capturePose(name: "Idle")
        let data = try PackageCodec.encodeSkeleton(rig)
        var extras = [String:Data]()
        var value = try CanonicalJSONParser.parseObject(data: data)
        let result = try PackageCodec.decodeSkeleton(from: value, expectedID: rig.id, unknownOptionalJSON: &extras)
        XCTAssertEqual(result.skeleton,rig)
        XCTAssertEqual(try PackageCodec.encodeSkeleton(result.skeleton),data)
        XCTAssertTrue(extras.isEmpty)
        var settings = try XCTUnwrap(value["rigAuthoring"]?.objectValue)
        settings["futureRigProperty"] = .string("Preserve me")
        value["rigAuthoring"] = .object(settings)
        XCTAssertThrowsError(try PackageCodec.decodeSkeleton(from: value, expectedID: rig.id, unknownOptionalJSON: &extras))
        rig.rigAuthoring?.lockedJoints = [JointID()]
        XCTAssertThrowsError(try PackageCodec.encodeSkeleton(rig))
    }
}
