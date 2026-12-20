import XCTest
import PolyCore
import PolyStorage
import Foundation

final class MaterialIRStorageTests: XCTestCase {
    func testTypedGroupsUVLayerUDIMAndAlphaSurviveReopen() throws {
        var doc = DocumentSnapshot.makeDefault()
        let original = try XCTUnwrap(doc.meshes.values.first)
        let layered = try original.addingUVLayer(name: "Paint").addingColorLayer(name: "Dirt")
        let map = try XCTUnwrap(layered.uvLayers.first { $0.name == "Paint" })
        doc.meshes[original.meshID] = layered
        var mat = try XCTUnwrap(doc.materials.values.first)
        func image(_ red: UInt8) throws -> PolyCore.ImageResource {
            let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data([red, 0, 0, 255]), width: 1, height: 1,
                                                     isSRGB: true, preserveAlpha: true).get()
            return PolyCore.ImageResource(name: "Tile \(red)", format: .png, width: 1, height: 1, encodedBytes: png)
        }
        let a = try image(15), b = try image(30)
        doc.images[a.id] = a
        doc.images[b.id] = b
        mat.baseColorTexture = TextureBinding(imageID: a.id, uvLayerID: map.id, udimTiles: [2000: b.id])
        mat.alphaMode = .blend
        mat.shaderGraph = MaterialPreset.continuous.graph()
        mat.anisotropy = 0.42
        mat.volumeDensity = 0.15
        mat.hairRoughness = 0.25
        doc.materials[mat.id] = mat
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = try PackageWriter().write(snapshot: doc, to: url)
        XCTAssertEqual(saved.manifest.requiredFeatures, ["material-programs.v2", "surface-layers.v1"])
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.5.0")
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(read.isReadOnly)
        XCTAssertEqual(read.materials[mat.id], mat)
        XCTAssertEqual(read.meshes[original.meshID]?.uvLayers, layered.uvLayers)
        XCTAssertEqual(read.meshes[original.meshID]?.colorLayers, layered.colorLayers)
        XCTAssertEqual(read.semanticHash(), doc.semanticHash())
        let history = TransactionHistory(initialSnapshot: read)
        mat.shaderGraph?.program?.groups[0].nodes[1].value = .float(0.93)
        XCTAssertTrue(history.commit(command: .updateMaterial(material: mat)).isCommitted)
        XCTAssertNotEqual(history.currentSnapshot.semanticHash(), read.semanticHash())
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), read.semanticHash())
        mat.baseColorTexture?.udimTiles = [2001: b.id]
        XCTAssertFalse(history.commit(command: .updateMaterial(material: mat)).isCommitted)
    }
}
