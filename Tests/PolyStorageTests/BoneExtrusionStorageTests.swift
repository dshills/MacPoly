import XCTest
import PolyCore
@testable import PolyStorage

final class BoneExtrusionStorageTests: XCTestCase {
    func testConnectedFeatureWithAndWithoutEmptyGroom() throws {
        var doc = DocumentSnapshot.makeDefault()
        var rig = SkeletonResource.makeTwoBoneRig()
        let original = rig.joints[0].id
        let branch = try rig.extrudeBone(from: original, endpoint: .tail, delta: [0.45,0.35,-0.5], rollDegrees: 17)
        doc.skeletons[rig.id] = rig
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.12.0")
        XCTAssertEqual(written.manifest.requiredFeatures, ["connected-bones.v1", "rig-authoring.v1"])
        let read = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        XCTAssertEqual(read.skeletons[rig.id]?.isConnected(branch.id), true)
        let owner = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let meshID = try XCTUnwrap(doc.objects[owner]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(doc.meshes[meshID])
        doc.grooms[owner] = try .empty(on: mesh)
        let combined = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(combined.manifest.requiredFeatures,
                       ["connected-bones.v1", "empty-groom.v1", "groom-guides.v1", "rig-authoring.v1"])
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.semanticHash(), doc.semanticHash())
        var invalid = combined.manifest
        invalid.requiredFeatures.removeAll { $0 == "connected-bones.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: invalid, snapshot: doc, limits: .default))
        doc.grooms[owner] = nil
        doc.skeletons[rig.id]?.rigAuthoring?.connectedJoints = [original]
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: file))
        try rig.disconnectBone(branch.id)
        doc.skeletons[rig.id] = rig
        let released = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(released.manifest.requiredFeatures, ["rig-authoring.v1"])
        XCTAssertEqual(released.manifest.minimumReaderVersion, "1.7.0")
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.semanticHash(), doc.semanticHash())
    }
}
