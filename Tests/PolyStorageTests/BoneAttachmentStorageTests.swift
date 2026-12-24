import XCTest
import simd
import PolyCore
@testable import PolyStorage

final class BoneAttachmentStorageTests: XCTestCase {
    func testRoundTripRequiredFeatureAndMalformedRecords() throws {
        var scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let character = try XCTUnwrap(scene.objectOrder.first { $0 != owner })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        var rig = SkeletonResource(joints: [JointNode(name: "Hand", restLocalTransform: Transform(translation: [0, 1, 0]))])
        rig.recomputeInverseBindMatrices()
        scene.skeletons[rig.id] = rig
        let plain = try PackageFeature.requirements(for: scene, limits: .default)
        XCTAssertFalse(plain.features.contains("bone-attachments.v1"))
        let plainScene = try PackageCodec.encodeScene(from: scene)

        let offset = try ChildOfInverse(targetWorld: Transform(translation: [1, 2, 3], rotation: .fromEulerXYZDegrees([23, 35, 77]), scale: [1, 2, 0.75]).matrix)
        for characterID in [character, nil] {
            let held = ObjectConstraint(name: "Hand", influence: 0.75, kind: .attachToBone(.init(bone: .init(skeletonID: rig.id, jointID: rig.joints[0].id, characterID: characterID), offset: offset)))
            scene.objects[owner]?.constraints = [held]
            var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
            XCTAssertTrue(manifest.requiredFeatures.contains("bone-attachments.v1"))
            let reopened = try PackageReader().read(at: url)
            XCTAssertEqual(reopened.snapshot.objects[owner]?.constraints, [held])
            XCTAssertEqual(reopened.snapshot.semanticHash(), scene.semanticHash())
            manifest.minimumReaderVersion = "1.16.0"
            XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
            manifest.minimumReaderVersion = "1.17.0"
            manifest.requiredFeatures.removeAll { $0 == "bone-attachments.v1" }
            XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
        }

        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: scene))
        var objects = try XCTUnwrap(json["objects"]?.arrayValue)
        let index = try XCTUnwrap(objects.firstIndex { $0.objectValue?["id"]?.stringValue == owner.uuidString })
        var row = try XCTUnwrap(objects[index].objectValue)
        let good = try XCTUnwrap(row["constraints"]?.arrayValue?.first?.objectValue)
        var unknown = [String: Data]()
        for (key, bad) in [("offset", CanonicalJSONValue.array([])), ("offset", .null), ("jointID", .string("no")), ("skeletonID", .null), ("characterID", .string("no")), ("influence", .double(2))] {
            var record = good
            record[key] = bad
            row["constraints"] = .array([.object(record)])
            objects[index] = .object(row)
            json["objects"] = .array(objects)
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown), key)
        }
        scene.objects[owner]?.constraints[0].kind = .attachToBone(.init(bone: .init(skeletonID: rig.id, jointID: JointID())))
        XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default))
        scene.objects[owner]?.constraints = []
        XCTAssertEqual(try PackageCodec.encodeScene(from: scene), plainScene)
    }
}
