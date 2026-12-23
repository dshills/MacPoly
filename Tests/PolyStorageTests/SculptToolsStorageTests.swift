import XCTest
import PolyCore
@testable import PolyStorage

final class SculptToolsStorageTests: XCTestCase {
    private func url() -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    func testFaceSetsAndHiddenFacesSurviveSaving() throws {
        var scene = DocumentSnapshot.makeDefault()
        let file = url()
        XCTAssertFalse(try PackageWriter().write(snapshot: scene, to: file).manifest.requiredFeatures.contains("sculpt-tools.v1"))
        let mesh = try XCTUnwrap(scene.meshes.values.first)
        let values = (0..<mesh.faceCount).map { UInt32($0 % 3) << 8 | ($0 == 0 ? 1 << 24 : 0) }
        scene.meshes[mesh.meshID] = try mesh.settingFaceSetValues(values)
        var manifest = try PackageWriter().write(snapshot: scene, to: file).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["sculpt-tools.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.14.0")
        let reopened = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.meshes[mesh.meshID]?.faceSetValues, values)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        // A package that hides its need from older readers is refused.
        manifest.requiredFeatures = []
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))
        // Without sets the package opens in older versions again.
        scene.meshes[mesh.meshID] = try XCTUnwrap(scene.meshes[mesh.meshID]).settingFaceSetValues(.init(repeating: 0, count: values.count))
        XCTAssertFalse(try PackageWriter().write(snapshot: scene, to: file).manifest.requiredFeatures.contains("sculpt-tools.v1"))
    }

    func testSetNumbersOnDetailLevels() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cage = try XCTUnwrap(scene.meshes.values.first), file = url()
        // Named parts from before the face set tools still open in older versions.
        let parts = try MultiresSculpt(cage: cage, levels: 1).settingFaceSet("Nose", indices: [1], hidden: true, cage: cage)
        scene.sculpts[cage.meshID] = parts
        XCTAssertEqual(try PackageWriter().write(snapshot: scene, to: file).manifest.requiredFeatures, ["multires-sculpt.v1"])
        scene.sculpts[cage.meshID] = try parts.settingFaceSetValues(parts.faceSetValues.enumerated().map { $0 == 5 ? 9 << 8 : $1 })
        XCTAssertEqual(try PackageWriter().write(snapshot: scene, to: file).manifest.requiredFeatures, ["multires-sculpt.v1", "sculpt-tools.v1"])
        let reopened = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.sculpts[cage.meshID]?.record, scene.sculpts[cage.meshID]?.record)
        XCTAssertEqual(reopened.sculpts[cage.meshID]?.faceSetNames, [1: "Nose", 9: "Set 9"])
    }

    func testFoldedLevelsSurviveSaving() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cage = try XCTUnwrap(scene.meshes.values.first), file = url(), flat = try MultiresSculpt(cage: cage, levels: 4)
        let points = flat.activeMesh.vertices.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        let top = points.max { $0.z + 0.2 * $0.x < $1.z + 0.2 * $1.x }!, size = (top * top).sum().squareRoot()
        let folded = try flat.applying(MultiresBrush(kind: .twist, radius: 0.4 * size, strength: 1),
                                       samples: .init(repeating: SculptSample(position: top, normal: top / size, pressure: 1), count: 30), cage: cage)
        XCTAssertTrue(folded.activeMesh.hasFolds)
        scene.sculpts[cage.meshID] = flat
        XCTAssertEqual(try PackageWriter().write(snapshot: scene, to: file).manifest.requiredFeatures, ["multires-sculpt.v1"])
        scene.sculpts[cage.meshID] = folded
        let manifest = try PackageWriter().write(snapshot: scene, to: file).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["multires-sculpt.v1", "sculpt-tools.v1"])
        XCTAssertEqual(manifest.minimumReaderVersion, "1.14.0")
        let reopened = try PackageReader().read(at: file).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertEqual(reopened.sculpts[cage.meshID], folded)
        XCTAssertEqual(reopened.sculpts[cage.meshID]?.surface.contentHashHex, folded.surface.contentHashHex)
        // A detail copy is an ordinary mesh.
        scene.sculpts[cage.meshID] = nil
        scene.meshes[cage.meshID] = folded.surface
        _ = try PackageWriter().write(snapshot: scene, to: file)
        XCTAssertEqual(try PackageReader().read(at: file).snapshot.meshes[cage.meshID]?.contentHashHex, folded.surface.contentHashHex)
    }

    func testSavedBrushOptions() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cage = try XCTUnwrap(scene.meshes.values.first), file = url()
        var sculpt = try MultiresSculpt(cage: cage, levels: 1)
        let plain = MultiresBrush(kind: .draw, radius: 0.5, strength: 0.2)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("options"))
        sculpt = try sculpt.savingBrush(plain, name: "Plain", cage: cage)
        scene.sculpts[cage.meshID] = sculpt
        XCTAssertEqual(try PackageWriter().write(snapshot: scene, to: file).manifest.requiredFeatures, ["multires-sculpt.v1"])
        let options = SculptBrushOptions(autoMask: [.faceSet, .cavities], creaseAmount: 0.5,
                                         stamp: SculptStamp(pattern: .scales, placement: .rolled, scale: 2, angle: 30, randomTurn: 0.1), spacing: 0.5)
        sculpt = try sculpt.savingBrush(MultiresBrush(kind: .blob, radius: 0.5, strength: 0.2, options: options), name: "Scales", cage: cage)
        scene.sculpts[cage.meshID] = sculpt
        let manifest = try PackageWriter().write(snapshot: scene, to: file).manifest
        XCTAssertEqual(manifest.requiredFeatures, ["multires-sculpt.v1", "sculpt-tools.v1"])
        let reopened = try PackageReader().read(at: file).snapshot
        XCTAssertEqual(reopened.sculpts[cage.meshID]?.record.brushes, sculpt.record.brushes)
        XCTAssertFalse(reopened.isReadOnly)
        var broken = options
        broken.creaseAmount = 2
        XCTAssertThrowsError(try sculpt.savingBrush(MultiresBrush(kind: .blob, radius: 0.5, strength: 0.2, options: broken), name: "Broken", cage: cage))
    }
}
