import PolyCore
@testable import PolyExchange
import XCTest
import simd

final class PaintLayerExchangeTests: XCTestCase {
    func testFlattenedMapsReachEveryFormatAndTheLayersAreNamed() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Paint")
        let mesh = try MeshHandle.cube().uvSmartUnwrap().get().mesh, clay = MaterialResource(name: "Clay")
        let object = SceneObject(name: "Crate", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [clay.id])))
        doc.meshes[mesh.meshID] = mesh
        doc.materials[clay.id] = clay
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        let layer = PaintLayer(name: "Paint"), compositor = PaintCompositor(images: [:])
        let surface = try PaintSurface(mesh: mesh, transform: matrix_identity_double4x4, width: 256, height: 256, isTiled: false)
        let hit = try XCTUnwrap(surface.hit(origin: [0, 5, 0], direction: [0, -1, 0]))
        let stack = try PaintStack.start(for: clay, images: [:], renderUVLayer: 0, tiles: [1001], size: 256).applying(.add(layer))
            .filling(.island(hit), layer: layer.id, values: .init(color: [1, 0, 0], roughness: 0.1, metalness: 1, height: 1), surface: surface, slot: 0, compositor: compositor)
        let change = try compositor.change("Paint", materialID: clay.id, name: "Clay", from: nil, to: stack, images: [:])
        XCTAssertFalse(ExchangeRegistry.preflight(.glb, snapshot: doc).losses.contains { $0.affectedEntities.contains { $0.contains("Paint layers") } })
        doc = try DocumentReducer.apply(command: .setPaintLayers(change), to: doc, selection: .init()).get().snapshot

        let maps = Set(doc.images.values.map(\.sha256))
        XCTAssertEqual(maps.count, 3)
        for format in [ExchangeFormat.glb, .usdc, .fbx] {
            XCTAssertTrue(ExchangeRegistry.preflight(format, snapshot: doc).losses.contains { $0.affectedEntities.contains { $0.contains("Paint layers") } }, "\(format)")
        }
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: Set(ExchangeLossCode.allCases))).data
        let back = try GLBImporter.importGLB(data: glb).snapshot
        // The bumps are turned on the way out and back again, which packs the same pixels into another PNG.
        let bumps = try XCTUnwrap(change.after?.maps[.normal]?.values.first.flatMap { doc.images[$0] })
        XCTAssertTrue(Set(back.images.values.map(\.sha256)).isSuperset(of: maps.subtracting([bumps.sha256])))
        let material = try XCTUnwrap(back.materials.values.first { $0.baseColorTexture != nil })
        let returned = try XCTUnwrap(material.normalTexture.flatMap { back.images[$0.imageID] })
        XCTAssertEqual(ColorService.decodeRGBA8(data: returned.encodedBytes, isSRGB: false)?.bytes, try XCTUnwrap(ColorService.decodeRGBA8(data: bumps.encodedBytes, isSRGB: false)).bytes)
        XCTAssertNotNil(material.metallicRoughnessTexture)
        let usd = try USDExporter.exportUSDA(snapshot: doc, options: .init(approvedLosses: Set(ExchangeLossCode.allCases)))
        for id in change.after!.maps.filter({ $0.key != .normal }).values.flatMap(\.values) {
            XCTAssertTrue(usd.textures.values.contains(try XCTUnwrap(doc.images[id]).encodedBytes))
        }
        XCTAssertTrue(ExchangeRegistry.preflight(.usda, snapshot: doc).losses.contains { $0.message.contains("Painted bumps") }, "USD names what it leaves out.")

        XCTAssertTrue(BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("Paint layers") })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).blend")
        defer { try? FileManager.default.removeItem(at: url) }
        try BlendSave.write(snapshot: doc, to: url, acceptLosses: true)
        let file = try Data(contentsOf: url)
        XCTAssertTrue(doc.images.values.allSatisfy { file.range(of: $0.encodedBytes) != nil })
    }
}
