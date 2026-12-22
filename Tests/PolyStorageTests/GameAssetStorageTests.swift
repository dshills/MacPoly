import XCTest
import PolyCore
@testable import PolyStorage

final class GameAssetStorageTests: XCTestCase {
    func testSurvivesSaveAndDeclaresItsFeature() throws {
        var scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var proxy = try XCTUnwrap(scene.objects[owner])
        proxy = SceneObject(name: "Proxy", collectionID: proxy.collectionID, kind: proxy.kind)
        scene.objects[proxy.id] = proxy
        scene.objectOrder.append(proxy.id)
        scene.collections[proxy.collectionID]?.objectIDs.append(proxy.id)
        let legacy = try PackageFeature.requirements(for: scene, limits: .default)
        XCTAssertEqual(legacy.minimumReader, "1.0.0")
        XCTAssertFalse(String(decoding: try PackageCodec.encodeScene(from: scene), as: UTF8.self).contains("gameAsset"),
                       "Ordinary packages keep their bytes.")

        let turn = Quatd(axis: [1, 2, 3], angleRadians: 0.7)
        let spec = GameAssetSpec(
            levels: [.init(source: .reduced(ratio: 0.5, preserveBoundaries: false), screenCoverage: 0.4), .init(source: .authored(proxy.id), screenCoverage: 0.1)],
            cullCoverage: 0.02,
            collisions: [.init(geometry: .box(size: [1, 2, 3]), transform: .init(translation: [0.1, 0.2, 0.3], rotation: turn)),
                         .init(geometry: .sphere(radius: 0.5)), .init(geometry: .capsule(radius: 0.25, height: 2)),
                         .init(geometry: .convexHull()), .init(geometry: .mesh(source: proxy.id))])
        scene.objects[owner]?.gameAsset = spec
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["game-assets.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.12.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.objects[owner]?.gameAsset, spec)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        manifest.requiredFeatures = []
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))

        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: scene))
        var rows = try XCTUnwrap(json["objects"]?.arrayValue)
        let index = try XCTUnwrap(rows.firstIndex { $0.objectValue?["gameAsset"] != nil })
        var row = try XCTUnwrap(rows[index].objectValue)
        row["gameAsset"] = .object(["levels": .string("three")])
        rows[index] = .object(row)
        json["objects"] = .array(rows)
        var unknown = [String: Data]()
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown))
        scene.objects[owner]?.gameAsset?.levels[1].source = .authored(ObjectID())
        XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default))
    }
}
