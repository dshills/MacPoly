import PolyCore
@testable import PolyExchange
import simd
import XCTest

final class PaletteExportTests: XCTestCase {
    private static let swatches: [PaletteSheet.Swatch] = [(0x5F, 0xA0, 0x3C), (0x8A, 0x5A, 0x34), (0x9C, 0x9C, 0xA0), (0xC0, 0x30, 0x40)]
        .map { .init(red: $0.0, green: $0.1, blue: $0.2, roughness: 255, metallic: 0) }

    private func image(_ png: Data?) throws -> PolyCore.ImageResource {
        PolyCore.ImageResource(name: "colors", format: .png, width: PaletteSheet.pixels, height: PaletteSheet.pixels, encodedBytes: try XCTUnwrap(png))
    }

    /// Cubes whose sides take their colors from one picture. `colors` has a swatch for each side.
    private func scene(_ things: [(name: String, colors: [Int])], picture: Data? = nil) throws -> (doc: DocumentSnapshot, ids: [ObjectID], material: MaterialID) {
        let sheet = try image(picture ?? PaletteSheet(Self.swatches).images()?.colors)
        let material = MaterialResource(name: "colormap", roughnessFactor: 1, baseColorTexture: TextureBinding(imageID: sheet.id))
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        (doc.images[sheet.id], doc.materials[material.id]) = (sheet, material)
        for (index, thing) in things.enumerated() {
            let cube = MeshHandle.cube()
            var uvs = [SIMD2<Float>](repeating: .zero, count: cube.cornerCount)
            for (side, face) in cube.faces.enumerated() {
                let middle = PaletteSheet.uv(thing.colors[side % thing.colors.count])
                for (n, corner) in (Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)).enumerated() {
                    uvs[corner] = middle + SIMD2<Float>(n % 4 == 0 || n % 4 == 3 ? -0.01 : 0.01, n % 4 < 2 ? -0.01 : 0.01)
                }
            }
            let mesh = try cube.replacingActiveUVs(uvs)
            doc.meshes[mesh.meshID] = mesh
            let object = SceneObject(name: thing.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [Double(index) * 3, 0, 0]),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            ids.append(object.id)
        }
        return (doc, ids, material.id)
    }

    func testExtractedSheetKeepsTheOriginalTextureOnExport() throws {
        let (doc, _, id) = try scene([("Crate", [1, 0, 1, 0, 1, 3])])
        let color = try XCTUnwrap(doc.materials[id]?.baseColorTexture?.imageID)
        let original = try XCTUnwrap(doc.images[color]?.encodedBytes)
        let sheet = try XCTUnwrap(doc.texturePalette(for: id))
        XCTAssertEqual(sheet.swatches.map(\.hex), [1, 0, 3].map { Self.swatches[$0].hex })
        XCTAssertNotNil(sheet.images())
        let losses = GLBExporter.preflightGLBExport(snapshot: doc, options: .init()).requiredLossCodes
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses)).data
        XCTAssertNotNil(glb.range(of: original))
    }
}
