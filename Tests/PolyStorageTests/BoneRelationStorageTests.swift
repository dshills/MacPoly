import XCTest
import PolyCore
@testable import PolyStorage

final class BoneRelationStorageTests: XCTestCase {
    func testRelationsAndScaleKeysNeedTheirReaderAndNothingElseDoes() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Rig")
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.rigAuthoring = RigAuthoring(mode: .pose)
        doc.skeletons[rig.id] = rig
        let aim = SceneObject(name: "Aim", collectionID: doc.rootCollectionID, kind: .empty)
        doc.objects[aim.id] = aim
        doc.objectOrder = [aim.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [aim.id]
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        let plainBytes = try PackageCodec.encodeSkeleton(rig)
        XCTAssertFalse(String(decoding: plainBytes, as: UTF8.self).contains("relations"), "Rigs without relations keep their bytes.")
        let plain = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(plain.manifest.requiredFeatures, ["rig-authoring.v1"])

        let ids = rig.joints.map(\.id)
        try rig.setRelations([
            .init(name: "Look", jointID: ids[2], kind: .dampedTrack(target: .object(aim.id), axis: .negZ), influence: 0.5),
            .init(name: "Hinge", jointID: ids[1], kind: .limitRotation(minDegrees: [0, 0, 0], maxDegrees: [120, 0, 0]), enabled: false),
            .init(name: "Copy", jointID: ids[1], kind: .copyRotation(source: ids[0], fromRest: true)),
            .init(name: "Reach", jointID: ids[0], kind: .stretchTo(target: .point([0, 3, 0]), keepVolume: true))])
        doc.skeletons[rig.id] = rig
        let written = try PackageWriter().write(snapshot: doc, to: file)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.14.0")
        XCTAssertEqual(written.manifest.requiredFeatures, ["bone-relations.v1", "rig-authoring.v1"])
        let read = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(read.skeletons[rig.id], rig)
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        var old = written.manifest
        old.requiredFeatures.removeAll { $0 == "bone-relations.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: old, snapshot: doc, limits: .default))
        // A missing target never reaches the disk.
        doc.objects[aim.id] = nil
        doc.objectOrder = []
        doc.collections[doc.rootCollectionID]?.objectIDs = []
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: file))
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.skeletons[rig.id], rig)

        // Removing all relations gives the first bytes back.
        try rig.setRelations([])
        XCTAssertEqual(try PackageCodec.encodeSkeleton(rig), plainBytes)
        // A saved pose with an IK goal needs the reader too. Without IK it does not.
        doc.objects[aim.id] = aim
        doc.objectOrder = [aim.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [aim.id]
        var saved = rig
        let still = try saved.copiedPose(name: "Plain"); saved.rigAuthoring?.poses = [still]
        doc.skeletons[rig.id] = saved
        XCTAssertEqual(try PackageWriter().write(snapshot: doc, to: file).manifest.requiredFeatures, ["rig-authoring.v1"])
        saved.ikConstraints = [.init(name: "Reach", endEffectorJointID: ids[2], targetWorldPosition: [1, 1, 0])]
        let reach = try saved.copiedPose(name: "Reach"); saved.rigAuthoring?.poses = [reach]
        doc.skeletons[rig.id] = saved
        XCTAssertEqual(try PackageWriter().write(snapshot: doc, to: file).manifest.requiredFeatures, ["bone-relations.v1", "rig-authoring.v1"])
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.skeletons[rig.id], saved)
        doc.skeletons[rig.id] = rig
        var clip = AnimationClip(name: "Grow", fps: 24, startFrame: 0, endFrame: 10)
        clip.tracks = [.init(target: .jointScale(rig.id, ids[0]), keyframes: [.init(tick: 0, value: .vec3([1, 2, 1]))])]
        doc.clips[clip.id] = clip
        XCTAssertEqual(try PackageWriter().write(snapshot: doc, to: file).manifest.requiredFeatures, ["bone-relations.v1", "rig-authoring.v1"])
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.clips[clip.id]?.tracks, clip.tracks)
    }
}
