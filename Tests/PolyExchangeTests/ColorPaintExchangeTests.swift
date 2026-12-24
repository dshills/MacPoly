import PolyCore
import PolyExchange
import PolyStorage
import simd
import XCTest

final class ColorPaintExchangeTests: XCTestCase {
    /// Colors by corner place, so a file may order its corners as it likes.
    private func shades(_ doc: DocumentSnapshot) throws -> [SIMD3<Int>: Set<SIMD3<Int>>] {
        let object = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        let mesh = try XCTUnwrap(object.kind.meshData.flatMap { doc.meshes[$0.meshID] })
        let stroke = try ColorStroke(mesh: mesh, world: doc.worldMatrix(objectID: object.id))
        var result = [SIMD3<Int>: Set<SIMD3<Int>>]()
        for (place, color) in zip(stroke.cornerPositions, stroke.colors) {
            let p = SIMD3(Int((Double(place.x) * 100).rounded()), Int((Double(place.y) * 100).rounded()), Int((Double(place.z) * 100).rounded()))
            result[p, default: []].insert(SIMD3(Int((color.x * 50).rounded()), Int((color.y * 50).rounded()), Int((color.z * 50).rounded())))
        }
        return result
    }

    func testPaintedColorsSurviveSavingGLBAndFBX() throws {
        let start = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        }
        var doc = try apply(ColorPainting.fill([id], color: [0, 0, 1], in: start), start)
        let corner = try XCTUnwrap(try shades(doc).keys.max { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) })
        let place = SIMD3(Double(corner.x), Double(corner.y), Double(corner.z)) / 100
        doc = try apply(ColorPainting.stroke([id], through: [place], brush: ColorBrush(radius: 0.1, color: [1, 0, 0]), in: doc).command, doc)
        let painted = try shades(doc)
        XCTAssertEqual(painted[corner], [[50, 0, 0]])
        XCTAssertEqual(painted.values.filter { $0 == [[0, 0, 50]] }.count, painted.count - 1)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(reopened.semanticHash(), doc.semanticHash())
        XCTAssertEqual(try shades(reopened), painted)

        let data = try GLBExporter.exportGLB(snapshot: doc, options: .init(selectedObjectIDs: [id], approvedLosses: [.lighting])).data
        XCTAssertEqual(try shades(GLBImporter.importGLB(data: data).snapshot), painted)

        let fbx = url.deletingPathExtension().appendingPathExtension("fbx")
        addTeardownBlock { try? FileManager.default.removeItem(at: fbx) }
        try ExchangeRegistry.write(.fbx, snapshot: doc, to: fbx, approved: ExchangeRegistry.preflight(.fbx, snapshot: doc).requiredLossCodes)
        XCTAssertEqual(try shades(FBXImporter.importFBX(data: Data(contentsOf: fbx), name: "Back").snapshot), painted)
    }
}
