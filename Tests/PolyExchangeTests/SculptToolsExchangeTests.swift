import XCTest
import PolyCore
@testable import PolyExchange

final class SculptToolsExchangeTests: XCTestCase {
    func testFaceSetsAreNamedAsALossAndHiddenFacesAreWritten() throws {
        var doc = DocumentSnapshot.makeDefault()
        let mesh = try XCTUnwrap(doc.meshes.values.first)
        func names(_ format: ExchangeFormat) -> Bool {
            ExchangeRegistry.preflight(format, snapshot: doc).losses.contains { ($0.affectedEntities + [$0.message]).contains { $0.localizedCaseInsensitiveContains("face sets") } }
        }
        for format in [ExchangeFormat.glb, .fbx, .usda, .obj] { XCTAssertFalse(names(format), format.rawValue) }
        doc.meshes[mesh.meshID] = try mesh.settingFaceSetValues((0..<mesh.faceCount).map { $0 == 0 ? 1 << 8 | 1 << 24 : 1 << 8 })
        for format in [ExchangeFormat.glb, .fbx, .usda, .obj] { XCTAssertTrue(names(format), format.rawValue) }
        XCTAssertTrue(BlendSave.preflight(snapshot: doc).losses.contains { $0.contains("face sets") })
        let glb = ExchangeRegistry.preflight(.glb, snapshot: doc)
        let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: glb.requiredLossCodes)).data).snapshot
        let triangles = mesh.cornerCount - 2 * mesh.faceCount
        XCTAssertEqual(back.meshes.values.map(\.faceCount).max(), triangles)
    }

    /// Every format gets the split surface of a folded detail level.
    func testFoldedLevelsAreExported() throws {
        var doc = DocumentSnapshot.makeDefault()
        let cage = try XCTUnwrap(doc.meshes.values.first), flat = try MultiresSculpt(cage: cage, levels: 4)
        let points = flat.activeMesh.vertices.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        let top = points.max { $0.z + 0.2 * $0.x < $1.z + 0.2 * $1.x }!, size = (top * top).sum().squareRoot()
        let folded = try flat.applying(MultiresBrush(kind: .twist, radius: 0.4 * size, strength: 1),
                                       samples: .init(repeating: SculptSample(position: top, normal: top / size, pressure: 1), count: 30), cage: cage)
        XCTAssertTrue(folded.activeMesh.hasFolds)
        doc.sculpts[cage.meshID] = folded
        let triangles = 2 * folded.activeMesh.faceCount
        let glb = ExchangeRegistry.preflight(.glb, snapshot: doc)
        let back = try GLBImporter.importGLB(data: GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: glb.requiredLossCodes)).data).snapshot
        XCTAssertEqual(back.meshes.values.map(\.faceCount).max(), triangles)
        XCTAssertTrue(back.meshes.values.allSatisfy { $0.validate().isValid })
        let obj = ExchangeRegistry.preflight(.obj, snapshot: doc)
        let text = try OBJExchange.exportOBJ(snapshot: doc, options: .init(approvedLosses: obj.requiredLossCodes)).data
        let read = try OBJExchange.importOBJ(data: text, name: "Folded")
        XCTAssertGreaterThanOrEqual(read.snapshot.meshes.values.map(\.faceCount).max() ?? 0, folded.surface.faceCount)
        XCTAssertTrue(read.snapshot.meshes.values.allSatisfy { $0.validate().isValid })
        let usd = ExchangeRegistry.preflight(.usda, snapshot: doc)
        XCTAssertFalse(usd.isBlocked)
        XCTAssertGreaterThan(try USDExporter.exportUSDA(snapshot: doc, options: .init(approvedLosses: usd.requiredLossCodes)).usdaString.count, 10_000)
        // A .blend file takes no sculpt levels at all, but it takes the detail copy of a folded one.
        XCTAssertTrue(BlendSave.preflight(snapshot: doc).isBlocked)
        doc.sculpts = [:]
        doc.meshes[cage.meshID] = folded.surface
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Folded.blend")
        _ = try BlendSave.write(snapshot: doc, to: file, acceptLosses: true)
        let blend = try BlendProject(from: file).convert(acceptLosses: true)
        XCTAssertEqual(blend.meshes.values.map(\.faceCount).max(), folded.surface.faceCount)
    }
}
