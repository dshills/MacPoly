import Foundation
import PolyCore
import PolyExchange
import XCTest

final class GLBLayerTests: XCTestCase {
    private func prop() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Maps")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let pixels = Data(repeating: 255, count: 16)
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: pixels, width: 2, height: 2).get()
        let image = ImageResource(name: "Map", format: .png, width: 2, height: 2, encodedBytes: png)
        doc.images[image.id] = image
        let material = MaterialResource(name: "Surface", alphaMode: .blend,
            baseColorTexture: TextureBinding(imageID: image.id, uvLayerID: 0),
            normalTexture: TextureBinding(imageID: image.id, uvLayerID: 1))
        doc.materials[material.id] = material
        let base = MeshHandle.plane(width: 4, depth: 4, segX: 2, segZ: 2)
        let first = try XCTUnwrap(base.uvCoordinates())
        let second = first.map { SIMD2<Float>($0.y + 1, $0.x + 2) }
        let colors = first.map { SIMD4<Float>($0.x, $0.y, 0.125, 0.75) }
        let mesh = try base.addingUVLayer(name: "Bake", coordinates: second)
            .addingColorLayer(name: "Paint", colors: colors)
            .movingLayer(1, to: 0).settingRenderUVLayer(1)
        doc.meshes[mesh.meshID] = mesh
        let obj = SceneObject(name: "Canvas", collectionID: doc.rootCollectionID,
            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        doc.objects[obj.id] = obj
        doc.objectOrder = [obj.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [obj.id]
        return doc
    }

    func testQ15GLBPerBindingUVColorAndAlphaRoundTrip() throws {
        let source = try prop()
        let data = try GLBExporter.exportGLB(snapshot: source).data
        let restored = try GLBImporter.importGLB(data: data).snapshot
        let mesh = try XCTUnwrap(restored.meshes.values.first)
        let material = try XCTUnwrap(restored.materials.values.first)
        XCTAssertEqual(material.alphaMode, .blend)
        XCTAssertEqual(material.baseColorTexture?.uvLayerID, 1)
        XCTAssertEqual(material.normalTexture?.uvLayerID, 0)
        let original = try XCTUnwrap(mesh.uvCoordinates(layerID: 1))
        let flipped = try XCTUnwrap(mesh.uvCoordinates(layerID: 0))
        let colors = try XCTUnwrap(mesh.cornerColors())
        XCTAssertEqual(original.count, 24)
        XCTAssertEqual(flipped, original.map { SIMD2($0.y + 1, $0.x + 2) })
        XCTAssertEqual(colors, original.map { SIMD4($0.x, $0.y, 0.125, 0.75) })
    }

    func testQ15GLBRefusesUnmappedTextureSetsAndTiles() throws {
        var doc = try prop()
        let matID = try XCTUnwrap(doc.materials.keys.first)
        let imageID = try XCTUnwrap(doc.images.keys.first)
        doc.materials[matID]?.normalTexture?.udimTiles = [1002: imageID]
        doc.materials[matID]?.baseColorTexture?.uvLayerID = 444
        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertTrue(report.isBlocked)
        XCTAssertTrue(report.errors.contains { $0.code == "GLB_MISSING_TEXCOORD" })
        XCTAssertTrue(report.errors.contains { $0.code == "GLB_UDIM_UNSUPPORTED" })
        XCTAssertThrowsError(try GLBExporter.exportGLB(snapshot: doc))
    }

    func testQ15AtlasCopyPreservesSourceAndIndependentUntiledBinding() throws {
        var doc = try prop()
        let matID = try XCTUnwrap(doc.materials.keys.first)
        let meshID = try XCTUnwrap(doc.meshes.keys.first)
        let mesh = try XCTUnwrap(doc.meshes[meshID])
        var tiles: [Int: ImageID] = [:]
        let table: [[UInt8]] = [[255,0,0,255], [0,255,0,255], [0,0,255,255], [255,255,0,255]]
        for (index, id) in [1001,1002,1011,1012].enumerated() {
            let data = Data(Array(repeating: table[index], count: 16).flatMap { $0 })
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: data, width: 4, height: 4).get()
            let image = ImageResource(name: "Tile", format: .png, width: 4, height: 4, encodedBytes: png)
            tiles[id] = image.id
            doc.images[image.id] = image
        }
        let first = try XCTUnwrap(tiles[1001])
        let binding = TextureBinding(imageID: first, uvLayerID: 0, udimTiles: tiles)
        doc.materials[matID]?.baseColorTexture = binding
        doc.materials[matID]?.normalTexture?.uvLayerID = 0
        let copy = try doc.atlasingUDIM2x2()
        XCTAssertEqual(doc.materials[matID]?.baseColorTexture, binding)
        XCTAssertEqual(mesh.uvLayers.count, 2)
        let mapped = try XCTUnwrap(copy.materials[matID]?.baseColorTexture)
        XCTAssertNil(mapped.udimTiles)
        XCTAssertEqual(mapped.uvLayerID, 2)
        XCTAssertEqual(copy.materials[matID]?.normalTexture?.uvLayerID, 0)
        let original = try XCTUnwrap(mesh.uvCoordinates(layerID: 0))
        XCTAssertEqual(copy.meshes[meshID]?.uvCoordinates(layerID: 2), original.map { $0*0.5 })
        XCTAssertEqual(copy.meshes[meshID]?.uvCoordinates(layerID: 0), original)
        let glb = try GLBExporter.exportGLB(snapshot: copy).data
        let reloaded = try GLBImporter.importGLB(data: glb).snapshot
        let atlasID = try XCTUnwrap(reloaded.materials.values.first?.baseColorTexture?.imageID)
        let image = try XCTUnwrap(reloaded.images[atlasID])
        let pixels = try XCTUnwrap(ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true))
        XCTAssertEqual(pixels.width, 8)
        XCTAssertEqual(pixels.height, 8)
        for i in table.indices {
            let offset = ((i / 2 * 4 + 2) * 8 + i % 2 * 4 + 2) * 4
            XCTAssertEqual(Array(pixels.bytes[offset..<(offset+4)]), table[i])
        }
        doc.materials[matID]?.baseColorTexture?.udimTiles?[1011] = nil
        XCTAssertThrowsError(try doc.atlasingUDIM2x2())
    }
}
