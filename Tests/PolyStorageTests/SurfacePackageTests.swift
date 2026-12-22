import XCTest
import PolyCore
import PolyStorage

final class SurfacePackageTests: XCTestCase {
    func testWeightedCreasesRequireFeatureOnlyForFractionalValues() throws {
        var scene = DocumentSnapshot.makeDefault()
        let mesh = try XCTUnwrap(scene.meshes.values.first)
        for weight: Float in [0, 1, 0.65] {
            let edited = try mesh.settingCreases(edgeIDs: [mesh.edges[0].id], weights: [weight])
            scene.meshes[mesh.meshID] = edited
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            let saved = try PackageWriter().write(snapshot: scene, to: url)
            XCTAssertEqual(saved.manifest.requiredFeatures.contains("weighted-creases.v1"), weight > 0 && weight < 1)
            let restored = try XCTUnwrap(PackageReader().read(at: url).snapshot.meshes[mesh.meshID])
            XCTAssertEqual(restored.edges[0].flags, edited.edges[0].flags)
        }
    }

    func testQ11SurfaceSettingsRoundTripAndReaderFence() throws {
        var scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        var data = try XCTUnwrap(object.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var fit = try LatticeSource.fitting(mesh, resolutionU: 4)
        fit.lattice.offsets[1] = SIMD3(0.1, 0.2, -0.4)
        let target = ObjectID()
        let ops: [SurfaceModifier] = [
            .lattice(.init(source: fit.lattice, transform: fit.transform, strength: 0.45)),
            .weightedNormal(.init(mode: .faceAreaAndAngle)),
            .weld(.init(distance: 0.004, connectedOnly: true)),
            .transfer(.init(target: target, channels: [.uv, .normal, .mask])),
            .shrinkwrap(.init(target: target, projectionAxis: .x, negativeDirection: true, offset: -0.01))
        ]
        data.modifiers = ops.map { ModifierSpec(enabled: false, kind: .surface($0)) }
        scene.objects[object.id]?.kind = .mesh(data)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.3.0")
        XCTAssertTrue(saved.manifest.requiredFeatures.contains("surface-modifiers.v1"))
        let result = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(result.isReadOnly)
        XCTAssertEqual(result.objects[object.id]?.kind.meshData?.modifiers, data.modifiers)
    }
}
