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

    /// Every setting of an object that holds, watches and is held comes back after a save. `SceneObject`, `PackageSchema` and `SceneChanges` list settings by hand.
    func testBoneTargetsAndEverySettingComeBackAfterASave() throws {
        var scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let character = try XCTUnwrap(scene.objectOrder.first { $0 != owner })
        var rig = SkeletonResource(joints: [JointNode(name: "Hand", restLocalTransform: Transform(translation: [0, 1, 0]))])
        rig.recomputeInverseBindMatrices()
        scene.skeletons[rig.id] = rig
        let bones = [character, nil].map { BoneLink(skeletonID: rig.id, jointID: rig.joints[0].id, characterID: $0) }
        let kinds: [ObjectConstraintKind] = [.trackTo(targetObjectID: nil, trackAxis: .posX, upAxis: .z), .copyLocation(targetObjectID: nil, useX: true, useY: false, useZ: true, offset: [1, 2, 3]),
                                            .copyRotation(targetObjectID: nil, useX: false, useY: true, useZ: true), .copyScale(targetObjectID: nil, useX: true, useY: true, useZ: false)]
        let plain = scene
        scene.objects[owner]?.constraints = kinds.enumerated().map { ObjectConstraint(name: "Rule \($0)", enabled: $0 != 2, influence: 0.25 * Double($0 + 1), kind: $1, targetBone: bones[$0 % 2]) }
        scene.objects[owner]?.physics = ObjectPhysics()
        scene.objects[owner]?.gameAsset = GameAssetSpec(collisions: [.init(geometry: .box(size: [1, 2, 3]))])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("bone-attachments.v1"))
        let reopened = try PackageReader().read(at: url).snapshot
        let before = try XCTUnwrap(scene.objects[owner]), after = try XCTUnwrap(reopened.objects[owner])
        XCTAssertEqual(after.constraints, before.constraints)
        for (old, new) in zip(Mirror(reflecting: before).children, Mirror(reflecting: after).children) { XCTAssertEqual("\(new.value)", "\(old.value)", old.label ?? "") }
        XCTAssertEqual(after, before)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertEqual(try JSONDecoder().decode(SceneObject.self, from: JSONEncoder().encode(before)), before)

        // Agents hear about another bone, even when nothing else changed.
        var moved = scene
        moved.objects[owner]?.constraints[0].targetBone = bones[1]
        XCTAssertNotEqual(moved.semanticHash(), scene.semanticHash())
        XCTAssertNotEqual(scene.semanticHash(), plain.semanticHash())

        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: scene))
        var objects = try XCTUnwrap(json["objects"]?.arrayValue), unknown = [String: Data]()
        let index = try XCTUnwrap(objects.firstIndex { $0.objectValue?["id"]?.stringValue == owner.uuidString })
        var row = try XCTUnwrap(objects[index].objectValue)
        let good = try XCTUnwrap(row["constraints"]?.arrayValue?.first?.objectValue)
        for bad in [CanonicalJSONValue.null, .string("Hand"), .object([:]), .object(["skeletonID": .string(rig.id.uuidString), "jointID": .string("no")])] {
            var record = good
            record["targetBone"] = bad
            row["constraints"] = .array([.object(record)])
            objects[index] = .object(row)
            json["objects"] = .array(objects)
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown), "\(bad)")
        }
    }
}
