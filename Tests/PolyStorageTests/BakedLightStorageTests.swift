import XCTest
import PolyCore
@testable import PolyStorage

final class BakedLightStorageTests: XCTestCase {
    func testBakedLightSurvivesSavingAndNamesItsFeature() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([255, 128, 0, 255]), width: 1, height: 1, isSRGB: true, preserveAlpha: false).get()
        let image = ImageResource(name: "Light.png", format: .png, width: 1, height: 1, encodedBytes: png)
        var material = MaterialResource(name: "Wall")
        scene.images[image.id] = image
        scene.materials[material.id] = material
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(try PackageWriter().write(snapshot: scene, to: url).manifest.requiredFeatures.contains("baked-light.v1"))
        try FileManager.default.removeItem(at: url)

        let before = scene.semanticHash()
        material.bakedLight = BakedLight(texture: TextureBinding(imageID: image.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: 3), strength: 2.5)
        scene.materials[material.id] = material
        XCTAssertNotEqual(scene.semanticHash(), before)
        XCTAssertTrue(material.referencedImageIDs.contains(image.id))
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("baked-light.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.materials[material.id], material)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)

        // A record of the bake needs a feature of its own, and comes back as it was.
        XCTAssertFalse(manifest.requiredFeatures.contains("bake-records.v1"))
        let source = BakeRecord.Source(object: ObjectID(), shape: "8-6-24-abc-def", place: [1, 0, 0, 0.1, 0, 1, 0, -2.345678, 0, 0, 1, 3])
        var detail = DetailBakeSettings(maps: [.normal, .color, .height], distance: 0.05)
        detail.packs = true
        material.bakedLight?.record = BakeRecord(parts: [.init(low: source)], lamps: "1f", recipe: .light(LightBakeSettings(size: 128)))
        material.detailBake = BakeRecord(parts: [.init(low: .init(object: source.object, shape: "a", place: []), high: [source])], recipe: .detail(detail))
        let unmarked = scene.semanticHash()
        scene.materials[material.id] = material
        XCTAssertNotEqual(scene.semanticHash(), unmarked)
        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(try PackageWriter().write(snapshot: scene, to: url).manifest.requiredFeatures.contains("bake-records.v1"))
        let remembered = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(remembered.materials[material.id], material)
        XCTAssertEqual(remembered.semanticHash(), scene.semanticHash())
        scene.materials[material.id]?.detailBake?.parts = []
        XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default))
        scene.materials[material.id]?.detailBake = nil

        scene.materials[material.id]?.bakedLight?.strength = .infinity
        XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default))
    }

    func testLightInPointsComesBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        var scene = DocumentSnapshot.makeEmpty(name: "Points")
        let cube = MeshHandle.cube(), light = (0..<cube.cornerCount).map { SIMD3<Float>(Float($0) / 7, 0.3, 1.5) }
        let mark = PointLightMark(samples: 64, bounces: 3, lamps: "1f", shape: "8-6-24-abc", place: "9d"), mesh = try cube.settingPointLight(light, mark: mark)
        let object = SceneObject(name: "Crate", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        scene.meshes[mesh.meshID] = cube
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
        XCTAssertFalse(try PackageFeature.requirements(for: scene, limits: .default).features.contains("point-light.v1"))
        let before = scene.semanticHash()
        scene.meshes[mesh.meshID] = mesh
        XCTAssertNotEqual(scene.semanticHash(), before)
        XCTAssertTrue(try PackageWriter().write(snapshot: scene, to: url).manifest.requiredFeatures.contains("point-light.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.meshes[mesh.meshID]?.pointLight, light)
        XCTAssertEqual(read.meshes[mesh.meshID]?.pointLightMarks, [mark])
        XCTAssertEqual(read.semanticHash(), scene.semanticHash())
    }
}
