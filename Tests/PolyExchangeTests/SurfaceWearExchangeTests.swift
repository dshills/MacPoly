import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class SurfaceWearExchangeTests: XCTestCase {
    /// A cube that wears through its own UV map, or through a second one because an image relies on the first.
    private func worn(mapped: Bool) throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Wear")
        var paint = MaterialResource(name: "Paint", baseColorFactor: [0.6, 0.1, 0.1, 1])
        if mapped {
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([200, 40, 40, 255]), width: 1, height: 1).get()
            let image = ImageResource(name: "Red", format: .png, width: 1, height: 1, encodedBytes: png)
            doc.images[image.id] = image
            paint.baseColorTexture = TextureBinding(imageID: image.id)
        }
        let mesh = MeshHandle.cube()
        let object = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [paint.id])))
        doc.meshes[mesh.meshID] = mesh
        doc.materials[paint.id] = paint
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let made = try SurfaceWearBaker.bake(objects: [object.id], recipe: SurfaceWearPreset.paintedMetal.recipe(size: 2, resolution: 256), in: doc, unwrap: true)
        return try DocumentReducer.apply(command: made.command, to: doc, selection: SelectionState()).get().snapshot
    }

    func testMapsReachGLBAndUSD() throws {
        for mapped in [false, true] {
            let doc = try worn(mapped: mapped), slot = try XCTUnwrap(doc.objects.values.first?.surfaceWear?.slots.first)
            let color = try XCTUnwrap(doc.images[slot.images[0]]), layer = doc.materials[try XCTUnwrap(slot.worn)]?.baseColorTexture?.uvLayerID
            XCTAssertEqual(layer != nil, mapped)
            let glb = GLBExporter.preflightGLBExport(snapshot: doc)
            let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: glb.requiredLossCodes)).data).snapshot
            let material = try XCTUnwrap(back.materials.values.first { $0.baseColorTexture != nil })
            XCTAssertEqual(material.baseColorTexture.flatMap { back.images[$0.imageID]?.sha256 }, color.sha256)
            XCTAssertNotNil(material.metallicRoughnessTexture)
            let source = try XCTUnwrap(doc.meshes.values.first), target = try XCTUnwrap(back.meshes.values.first)
            let sent = try XCTUnwrap(source.uvCoordinates(layerID: layer)), got = try XCTUnwrap(target.uvCoordinates(layerID: material.baseColorTexture?.uvLayerID))
            // Triangles repeat corners, and glTF keeps single precision.
            func places(_ uv: [SIMD2<Float>]) -> Set<SIMD2<Int>> { Set(uv.map { SIMD2(Int(($0.x * 1000).rounded()), Int(($0.y * 1000).rounded())) }) }
            XCTAssertEqual(places(got), places(sent))
            let options = USDExportOptions(approvedLosses: USDExporter.preflightUSDExport(snapshot: doc).requiredLossCodes)
            let usd = try USDExporter.exportUSDA(snapshot: doc, options: options)
            XCTAssertTrue(usd.textures.values.contains(color.encodedBytes))
            let first = try XCTUnwrap(sent.first), text = try XCTUnwrap(usd.usdaString.components(separatedBy: "primvars:st = [").last?.components(separatedBy: "]").first)
            let written = text.components(separatedBy: CharacterSet(charactersIn: "(), ")).compactMap(Double.init)
            XCTAssertTrue(stride(from: 0, to: written.count - 1, by: 2).contains { abs(written[$0] - Double(first.x)) < 1e-3 },
                          "The file carries the map that the wear uses.")
            XCTAssertEqual(Set(stride(from: 0, to: written.count - 1, by: 2).map { Int((written[$0] * 1000).rounded()) }), Set(sent.map { Int(($0.x * 1000).rounded()) }))
        }
    }

    func testBlenderCopyCarriesMapsAndNamesTheLoss() throws {
        var doc = try worn(mapped: false)
        XCTAssertTrue(BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("Wear and dirt") })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).blend")
        defer { try? FileManager.default.removeItem(at: url) }
        try BlendSave.write(snapshot: doc, to: url, acceptLosses: true)
        let color = try XCTUnwrap(doc.objects.values.first?.surfaceWear?.slots.first.flatMap { doc.images[$0.images[0]] })
        XCTAssertNotNil(try Data(contentsOf: url).range(of: color.encodedBytes))
        doc = try DocumentReducer.apply(command: SurfaceWearBaker.removal(of: doc.objectOrder), to: doc, selection: SelectionState()).get().snapshot
        XCTAssertFalse(BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("Wear and dirt") })
    }

    /// Its emission and occlusion pictures hold dust and wetness, which other apps would show as glow and shadow.
    func testWearOverARealSizeNeverBecomesGlow() throws {
        var doc = try worn(mapped: true)
        doc = try DocumentReducer.apply(command: SurfaceWearBaker.removal(of: doc.objectOrder), to: doc, selection: SelectionState()).get().snapshot
        let object = try XCTUnwrap(doc.objectOrder.first), paint = try XCTUnwrap(doc.objects[object]?.kind.meshData?.materialSlots.first ?? nil)
        doc.materials[paint]?.realSize = RealSize(meters: 0.5)
        func check(_ doc: DocumentSnapshot, wear: Bool) throws {
            let report = GLBExporter.preflightGLBExport(snapshot: doc)
            XCTAssertTrue(report.informationalNotes.contains { $0.contains("Real size stays in MacPoly") })
            XCTAssertEqual(report.informationalNotes.contains { $0.contains("dust and wetness") }, wear)
            let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data).snapshot
            let material = try XCTUnwrap(back.materials.values.first { $0.baseColorTexture != nil })
            XCTAssertNil(material.emissiveTexture)
            XCTAssertNil(material.occlusionTexture)
            let usd = USDExporter.preflightUSDExport(snapshot: doc)
            XCTAssertTrue(usd.informationalNotes.contains { $0.contains("Real size stays in MacPoly") })
            let text = try USDExporter.exportUSDA(snapshot: doc, options: USDExportOptions(approvedLosses: usd.requiredLossCodes)).usdaString
            XCTAssertFalse(text.contains("inputs:emissiveColor.connect"))
            XCTAssertTrue(BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("real size stays in MacPoly") })
        }
        try check(doc, wear: false)
        let made = try SurfaceWearBaker.bake(objects: [object], recipe: .init(dust: 0.8, wetness: 0.5, resolution: 256), in: doc, unwrap: true)
        doc = try DocumentReducer.apply(command: made.command, to: doc, selection: SelectionState()).get().snapshot
        let covered = try XCTUnwrap(doc.materials.values.first { $0.realSize?.covered == true })
        XCTAssertNotNil(covered.emissiveTexture)
        try check(doc, wear: true)
    }
}
