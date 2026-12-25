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

        scene.materials[material.id]?.bakedLight?.strength = .infinity
        XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default))
    }
}
