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

    func testScannedModelsKeepTheirPointColors() throws {
        func open(_ properties: String, _ rows: [String]) throws -> [SIMD3<Int>: Set<SIMD3<Int>>] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ply")
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            let text = "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\n\(properties)"
                + "element face 1\nproperty list uchar int vertex_indices\nend_header\n\(rows.joined(separator: "\n"))\n3 2 0 1\n"
            try Data(text.utf8).write(to: url)
            let scene = try AdditionalExchange.read(.ply, from: url, authorizedRoot: nil).snapshot
            XCTAssertEqual(scene.materials.values.map(\.baseColorFactor), properties.isEmpty ? [] : [.one])
            return try shades(scene)
        }
        // A gray of 188 is half as bright as white.
        let expected: [SIMD3<Int>: Set<SIMD3<Int>>] = [[0, 0, 0]: [[50, 0, 0]], [100, 0, 0]: [[0, 25, 0]], [0, 100, 0]: [[25, 25, 50]]]
        XCTAssertEqual(try open("property uchar red\nproperty uchar green\nproperty uchar blue\nproperty uchar alpha\n",
                                ["0 0 0 255 0 0 255", "1 0 0 0 188 0 255", "0 1 0 188 188 255 0"]), expected)
        XCTAssertEqual(try open("property ushort diffuse_blue\nproperty ushort diffuse_green\nproperty ushort diffuse_red\n",
                                ["0 0 0 0 0 65535", "1 0 0 0 48316 0", "0 1 0 65535 48316 48316"]), expected)
        XCTAssertEqual(try open("property float red\nproperty float green\nproperty float blue\n",
                                ["0 0 0 1 0 0", "1 0 0 0 0.7373 0", "0 1 0 0.7373 0.7373 1"]), expected)
        XCTAssertEqual(try open("", ["0 0 0", "1 0 0", "0 1 0"]).values.reduce(into: Set()) { $0.formUnion($1) }, [[50, 50, 50]])
    }
}
