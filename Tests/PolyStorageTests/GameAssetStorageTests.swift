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

final class FittedHullStorageTests: XCTestCase {
    func testFittedHullsSurviveSaveAndDeclareTheirFeature() throws {
        var scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let corners: [SIMD3<Double>] = [[0, 0, 0], [1.25, 0, 0], [0, 1 / 3, 0], [0, 0, 2]]
        let spec = GameAssetSpec(collisions: [.init(geometry: .fittedHull(points: corners)), .init(geometry: .sphere(radius: 1))])
        scene.objects[owner]?.gameAsset = spec
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(Set(manifest.requiredFeatures), ["game-assets.v1", "hollow-collision.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.objects[owner]?.gameAsset, spec)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())

        // Shapes that follow the mesh, and the mark on hulls, survive as well.
        var following = scene
        following.objects[owner]?.gameAsset = GameAssetSpec(collisions: spec.collisions + [try .fitting(.box, to: corners)], hullsFittedTo: "8-6-24-abc")
        let second = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: second) }
        let needs = try PackageWriter().write(snapshot: following, to: second).manifest.requiredFeatures
        XCTAssertEqual(Set(needs), ["game-assets.v1", "hollow-collision.v1", "following-collision.v1"])
        let kept = try PackageReader().read(at: second).snapshot
        XCTAssertEqual(kept.objects[owner]?.gameAsset, following.objects[owner]?.gameAsset)
        XCTAssertFalse(kept.isReadOnly)

        // The size on screen survives on its own.
        var sized = scene
        sized.objects[owner]?.gameAsset = GameAssetSpec(screenPixels: 256)
        let third = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: third) }
        XCTAssertEqual(Set(try PackageWriter().write(snapshot: sized, to: third).manifest.requiredFeatures), ["game-assets.v1", "screen-size.v1"])
        XCTAssertEqual(try PackageReader().read(at: third).snapshot.objects[owner]?.gameAsset?.screenPixels, 256)

        // So does how a far-away picture was drawn.
        var far = scene
        var cards = SceneObject(name: "Far", collectionID: far.rootCollectionID, kind: try XCTUnwrap(far.objects[owner]).kind)
        cards.renderVisible = false
        far.objects[cards.id] = cards
        far.objectOrder.append(cards.id)
        far.collections[cards.collectionID]?.objectIDs.append(cards.id)
        let picture = FarPicture(cards: 3, fromAbove: true, pixels: 108, madeFrom: "abc 1+ 2-")
        far.objects[owner]?.gameAsset = GameAssetSpec(levels: [.init(source: .authored(cards.id), screenCoverage: 0.1, picture: picture)])
        let fourth = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: fourth) }
        XCTAssertEqual(Set(try PackageWriter().write(snapshot: far, to: fourth).manifest.requiredFeatures), ["game-assets.v1", "far-pictures.v1"])
        XCTAssertEqual(try PackageReader().read(at: fourth).snapshot.objects[owner]?.gameAsset?.levels.first?.picture, picture)
        far.objects[owner]?.gameAsset?.levels[0].source = .reduced(ratio: 0.5)
        XCTAssertThrowsError(try PackageFeature.requirements(for: far, limits: .default), "a generated level is no picture")

        let flat: [SIMD3<Double>] = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0]]
        let line: [SIMD3<Double>] = (0..<4).map { SIMD3(Double($0), 0, 0) }
        let many: [SIMD3<Double>] = (0..<65).map { (n: Int) -> SIMD3<Double> in
            let x = Double(n)
            return SIMD3(x, x * x, x * x * x)
        }
        let broken: [SIMD3<Double>] = corners + [SIMD3(.nan, 0, 0)]
        let refused: [[SIMD3<Double>]] = [Array(corners.prefix(3)), flat, line, broken, many]
        for bad in refused {
            scene.objects[owner]?.gameAsset = GameAssetSpec(collisions: [.init(geometry: .fittedHull(points: bad))])
            XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default), "\(bad.count) corners")
        }
    }
}
