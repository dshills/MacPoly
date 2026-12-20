import XCTest
import PolyCore
@testable import PolyStorage

final class ChildOfStorageTests: XCTestCase {
    func testChildOfRequiredFeatureAndValidatedInverse() throws {
        var scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let target = try XCTUnwrap(scene.objectOrder.first { $0 != owner })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let legacy = try PackageFeature.requirements(for: scene, limits: .default)
        XCTAssertEqual(legacy.minimumReader, "1.0.0")
        XCTAssertFalse(legacy.features.contains("child-of.v1"))
        let matrix = Transform(translation: [1,2,3], rotation: .fromEulerXYZDegrees([23,35,77]), scale: [1,2,0.75]).matrix
        let inverse = try ChildOfInverse(targetWorld: matrix)
        let child = ObjectConstraint(enabled: false, influence: 0.75, kind: .childOf(targetObjectID: target, inverse: inverse))
        scene.objects[owner]?.constraints = [child]
        var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(manifest.minimumReaderVersion, "1.12.0")
        XCTAssertEqual(manifest.requiredFeatures, ["child-of.v1"])
        let reopened = try PackageReader().read(at: url)
        XCTAssertEqual(reopened.snapshot.objects[owner]?.constraints, [child])
        XCTAssertEqual(reopened.snapshot.semanticHash(), scene.semanticHash())
        manifest.minimumReaderVersion = "1.11.0"
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
        manifest.minimumReaderVersion = "1.12.0"
        manifest.requiredFeatures = []
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))

        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: scene))
        var objects = try XCTUnwrap(json["objects"]?.arrayValue)
        let index = try XCTUnwrap(objects.firstIndex { $0.objectValue?["id"]?.stringValue == owner.uuidString })
        var row = try XCTUnwrap(objects[index].objectValue)
        var record = try XCTUnwrap(row["constraints"]?.arrayValue?.first?.objectValue)
        var unknown = [String: Data]()
        for bad in [CanonicalJSONValue.null, .array([]), .array(Array(repeating: .double(0), count: 16))] {
            record["inverse"] = bad
            row["constraints"] = .array([.object(record)])
            objects[index] = .object(row)
            json["objects"] = .array(objects)
            XCTAssertThrowsError(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown))
        }
        scene.objects[owner]?.constraints[0].kind = .childOf(targetObjectID: ObjectID())
        XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default))
    }
}
