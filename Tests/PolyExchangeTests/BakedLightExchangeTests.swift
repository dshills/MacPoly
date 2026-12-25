import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class BakedLightExchangeTests: XCTestCase {
    /// A lit cube with three UV maps: one for colors, another one of the person, and the light, made last.
    private func scene() throws -> (doc: DocumentSnapshot, object: ObjectID, image: PolyCore.ImageResource, light: [SIMD2<Float>]) {
        var doc = DocumentSnapshot.makeEmpty(name: "Lit")
        var mesh = try MeshHandle.cube().uvSmartUnwrap().get().mesh
        let count = mesh.cornerCount, light = (0..<count).map { SIMD2(Float($0) / Float(count), 0.25) }
        mesh = try mesh.addingUVLayer(name: "Extra", coordinates: [SIMD2<Float>](repeating: [0.5, 0.5], count: count))
        mesh = try mesh.addingUVLayer(name: "Light", coordinates: light)
        let layer = try XCTUnwrap(mesh.uvLayers.first { $0.name == "Light" }).id
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([255, 128, 0, 255]), width: 1, height: 1, isSRGB: true, preserveAlpha: false).get()
        let image = PolyCore.ImageResource(name: "Light.png", format: .png, width: 1, height: 1, encodedBytes: png)
        var wall = MaterialResource(name: "Wall", baseColorFactor: [0.5, 0.5, 0.5, 1])
        wall.bakedLight = BakedLight(texture: TextureBinding(imageID: image.id, wrapS: .clampToEdge, wrapT: .clampToEdge, uvLayerID: layer), strength: 2.5)
        let object = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [wall.id])))
        doc.images[image.id] = image
        doc.materials[wall.id] = wall
        doc.meshes[mesh.meshID] = mesh
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return (doc, object.id, image, light)
    }

    private let all = Set(ExchangeLossCode.allCases)

    func testGLBCarriesLightInTheSecondMapAndReadsItBack() throws {
        let made = try scene()
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: made.doc).losses.contains { $0.affectedEntities.contains { $0.contains("Baked light") } })
        let data = try GLBExporter.exportGLB(snapshot: made.doc, options: .init(approvedLosses: all)).data
        let length = Int(data[12]) | Int(data[13]) << 8 | Int(data[14]) << 16
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data.subdata(in: 20..<20 + length)) as? [String: Any])
        XCTAssertEqual(json["extensionsUsed"] as? [String], ["MOZ_lightmap"])
        XCTAssertNil(json["extensionsRequired"])
        let material = try XCTUnwrap((json["materials"] as? [[String: Any]])?.first { $0["name"] as? String == "Wall" })
        let light = try XCTUnwrap((material["extensions"] as? [String: Any])?["MOZ_lightmap"] as? [String: Any])
        XCTAssertEqual(light["texCoord"] as? Int, 1)
        XCTAssertEqual(try XCTUnwrap(light["intensity"] as? Double), 2.5, accuracy: 1e-9)

        let back = try GLBImporter.importGLB(data: data).snapshot
        let read = try XCTUnwrap(back.materials.values.first { $0.bakedLight != nil }?.bakedLight)
        XCTAssertEqual(read.strength, 2.5, accuracy: 1e-9)
        XCTAssertEqual(back.images[read.texture.imageID]?.sha256, made.image.sha256)
        let mesh = try XCTUnwrap(back.meshes.values.first), values = try XCTUnwrap(mesh.uvCoordinates(layerID: try XCTUnwrap(read.texture.uvLayerID)))
        XCTAssertEqual(Set(values.map { Int(($0.x * 1000).rounded()) }), Set(made.light.map { Int(($0.x * 1000).rounded()) }))
        XCTAssertTrue(values.allSatisfy { abs($0.y - 0.25) < 1e-6 })
    }

    func testFBXWritesTheSecondMapAndPutsTheImageBesideTheFile() throws {
        let made = try scene(), export = FBXExporter(made.doc, options: .init())
        XCTAssertFalse(export.report.isBlocked, "\(export.report.errors)")
        XCTAssertEqual(try XCTUnwrap(export.scene.geometries.first).maps.dropFirst().map(\.name), ["Light", "Extra"])
        XCTAssertTrue(export.report.informationalNotes.contains { $0.contains("Light.png") && $0.contains("2.5") }, "\(export.report.informationalNotes)")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        try ExchangeRegistry.write(.fbx, snapshot: made.doc, to: folder.appendingPathComponent("Crate.fbx"), approved: all)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        let image = try XCTUnwrap(files.first { $0.lastPathComponent == "Light.png" }, "\(files)")
        XCTAssertEqual(try Data(contentsOf: image), made.image.encodedBytes)
    }

    func testOtherFormatsSayThatLightStays() throws {
        let made = try scene()
        for format in [ExchangeFormat.obj, .usdc] {
            XCTAssertTrue(ExchangeRegistry.preflight(format, snapshot: made.doc).losses.contains { $0.affectedEntities.contains { $0.contains("Baked light") } }, "\(format)")
        }
        XCTAssertTrue(BlendSave.preflight(snapshot: made.doc).losses.contains { $0.contains("Baked light") })
    }

    /// Reduced levels have no such map, so they show the ordinary material instead of stopping the export.
    func testReducedLevelsGoWithoutLight() throws {
        var made = try scene()
        made.doc.objects[made.object]?.gameAsset = GameAssetSpec(levels: [.init(source: .reduced(ratio: 0.5, preserveBoundaries: false), screenCoverage: 0.3)])
        let result = GameAssetRealization(made.doc, owners: [made.object])
        XCTAssertTrue(result.errors.isEmpty, "\(result.errors)")
        XCTAssertTrue(result.warnings.contains { $0.message.contains("no baked light") }, "\(result.warnings)")
        let level = try XCTUnwrap(result.assets[made.object]?.levels.first?.objectID)
        let slot = try XCTUnwrap(result.snapshot.objects[level]?.kind.meshData?.materialSlots.first ?? nil)
        XCTAssertNil(result.snapshot.materials[slot]?.bakedLight)
        XCTAssertEqual(result.snapshot.materials[slot]?.baseColorFactor, [0.5, 0.5, 0.5, 1])
        XCTAssertNotNil(result.snapshot.objects[made.object]?.kind.meshData?.materialSlots.first?.flatMap { result.snapshot.materials[$0] }?.bakedLight)
    }
}
