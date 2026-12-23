import PolyCore
@testable import PolyStorage
import XCTest

final class SurfaceWearStorageTests: XCTestCase {
    func testSurvivesSaveAndDeclaresItsFeature() throws {
        let plain = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(plain.objects.values.first { $0.kind.meshData != nil }?.id)
        XCTAssertFalse(String(decoding: try PackageCodec.encodeScene(from: plain), as: UTF8.self).contains("surfaceWear"),
                       "Ordinary packages keep their bytes.")
        XCTAssertEqual(try PackageFeature.requirements(for: plain, limits: .default).minimumReader, "1.0.0")

        let original = plain.objects[owner]?.kind.meshData?.materialSlots.first ?? nil
        let source = original.flatMap { plain.materials[$0] } ?? MaterialResource(name: "Plain")
        let images = try [UInt8(200), 90].map { value in
            ImageResource(name: "\(value).png", format: .png, width: 1, height: 1,
                          encodedBytes: try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([value, value, value, 255]), width: 1, height: 1).get())
        }
        let worn = SurfaceWear.wornMaterial(from: source, id: MaterialID(), name: "Worn", baseColor: images[0].id, metallicRoughness: images[1].id, uvLayerID: nil)
        let record = SurfaceWear(recipe: SurfaceWearPreset.wood.recipe(size: 2, seed: .max, resolution: 512),
                                 slots: [.init(index: 0, original: original, worn: worn.id, images: images.map(\.id))],
                                 slotCount: plain.objects[owner]?.kind.meshData?.materialSlots.count ?? 0, uvLayerID: 0, source: "abc")
        var scene = try DocumentReducer.apply(command: .setSurfaceWear(objectID: owner, wear: record, materials: [worn], images: images),
                                              to: plain, selection: SelectionState()).get().snapshot
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["surface-wear.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.13.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.objects[owner]?.surfaceWear, record)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        XCTAssertFalse(reopened.isReadOnly)
        if let original { XCTAssertEqual(reopened.materials[original], plain.materials[original]) }
        manifest.requiredFeatures = []
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))

        var json = try CanonicalJSONParser.parseObject(data: PackageCodec.encodeScene(from: scene))
        var rows = try XCTUnwrap(json["objects"]?.arrayValue)
        let index = try XCTUnwrap(rows.firstIndex { $0.objectValue?["surfaceWear"] != nil })
        var row = try XCTUnwrap(rows[index].objectValue)
        row["surfaceWear"] = .object(["recipe": .string("rust")])
        rows[index] = .object(row)
        json["objects"] = .array(rows)
        var unknown = [String: Data]()
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: json, unknownOptionalJSON: &unknown))
        scene.objects[owner]?.surfaceWear?.slots[0].worn = MaterialID()
        XCTAssertThrowsError(try PackageFeature.requirements(for: scene, limits: .default))
    }
}
