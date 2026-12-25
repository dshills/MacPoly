import Foundation
import PolyCore
@testable import PolyStorage
import XCTest

final class BoneGroupStorageTests: XCTestCase {
    /// Group names alone are the format of 1.12.0. Colors and hiding need 1.17.0, and taking them back restores the old file to the byte.
    func testOnlyColorsAndHidingNeedTheNewReader() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let hand = rig.joints[1].id
        rig.rigAuthoring = RigAuthoring(mode: .pose, collections: [.init(name: "Arm", joints: [rig.joints[0].id, hand])])
        rig.joints[1].restLocalTransform.translation = [0, rig.joints[0].boneLength, 0]
        rig.rigAuthoring?.connectedJoints = [hand]
        rig.recomputeInverseBindMatrices()
        var doc = DocumentSnapshot.makeEmpty(name: "Rig")
        doc.skeletons[rig.id] = rig
        let folder = FileManager.default.temporaryDirectory.appending(path: "bone-groups-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func save(_ doc: DocumentSnapshot, _ name: String) throws -> (reader: String, features: [String], skeleton: Data) {
            let file = folder.appending(path: name + ".macpoly"), written = try PackageWriter().write(snapshot: doc, to: file)
            XCTAssertEqual(try PackageReader().read(at: file).snapshot.skeletons, doc.skeletons)
            return (written.manifest.minimumReaderVersion, written.manifest.requiredFeatures, try PackageCodec.encodeSkeleton(XCTUnwrap(doc.skeletons[rig.id])))
        }
        let before = try save(doc, "names"), hash = doc.semanticHash()
        XCTAssertEqual(before.reader, "1.12.0")
        XCTAssertEqual(before.features, ["connected-bones.v1", "rig-authoring.v1"])
        let text = try XCTUnwrap(String(data: before.skeleton, encoding: .utf8))
        XCTAssertFalse(text.contains("\"color\"") || text.contains("\"hidden\""))

        func change(_ edit: (inout SkeletonResource) throws -> Void) throws -> DocumentSnapshot {
            var next = rig
            try edit(&next)
            return try DocumentReducer.apply(command: .updateSkeleton(skeleton: next), to: doc, selection: .init()).get().snapshot
        }
        let group = try XCTUnwrap(rig.rigAuthoring?.collections.first?.id)
        for (name, next) in [("colors", try change { try $0.addGroupColors() }), ("hidden", try change { try $0.editBoneGroup(group) { $0.isHidden = true } })] {
            let after = try save(next, name)
            XCTAssertEqual(after.reader, "1.17.0", name)
            XCTAssertEqual(after.features, ["bone-groups.v1", "connected-bones.v1", "rig-authoring.v1"], name)
            XCTAssertNotEqual(next.semanticHash(), hash, name)
            let back = try DocumentReducer.apply(command: .updateSkeleton(skeleton: rig), to: next, selection: .init()).get().snapshot
            let undone = try save(back, name + "-undone")
            XCTAssertEqual(undone.reader, "1.12.0", name)
            XCTAssertEqual(undone.features, before.features, name)
            XCTAssertEqual(undone.skeleton, before.skeleton, "\(name): the same bytes as before")
            XCTAssertEqual(back.semanticHash(), hash, name)
        }
    }

    /// A file that does not name the feature is refused, so nothing gets lost without a word.
    func testColorsWithoutTheFeatureAreRefused() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.rigAuthoring = RigAuthoring(collections: [.init(name: "Arm", joints: [rig.joints[0].id], color: .teal)])
        var doc = DocumentSnapshot.makeEmpty(name: "Rig")
        doc.skeletons[rig.id] = rig
        let file = FileManager.default.temporaryDirectory.appending(path: "bone-groups-\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: file) }
        var old = try PackageWriter().write(snapshot: doc, to: file).manifest
        XCTAssertNoThrow(try PackageReader().read(at: file))
        old.requiredFeatures.removeAll { $0 == "bone-groups.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: old, snapshot: doc, limits: .default))
    }
}
