import XCTest
import simd
import PolyCore
import PolyEvaluation

final class SurfaceModifierTests: XCTestCase {
    func testQ11ProjectedCageTracksOnlyItsTargetAndMissingTargetsBlockApply() throws {
        let cage = MeshHandle.plane(segX: 6, segZ: 5)
        let surface = MeshHandle.plane(width: 5, depth: 5)
        let target = ObjectID()
        let wrap = ModifierSpec(kind: .surface(.shrinkwrap(.init(target: target, projectionAxis: .y))))
        let transfer = ModifierSpec(kind: .surface(.transfer(.init(target: target))))
        let unrelated = ObjectID()
        func context(height: Double, other: Double) -> ModifierSceneContext {
            func info(_ height: Double) -> ModifierTargetMeshInfo {
                let placement = Transform(translation: SIMD3(0, height, 0))
                return ModifierTargetMeshInfo(mesh: surface, worldMatrix: placement.matrix, meshHash: surface.contentHashHex)
            }
            return ModifierSceneContext(hostWorldMatrix: matrix_identity_double4x4,
                                        targets: [target: info(height), unrelated: info(other)])
        }
        func evaluate(_ h: Double, _ other: Double) -> EvaluatedStackResult {
            ModifierStackEvaluator.evaluate(baseMesh: cage, modifiers: [wrap, transfer],
                                             sceneContext: context(height: h, other: other))
        }
        let nearest = ModifierSpec(kind: .surface(.shrinkwrap(.init(target: target))))
        let byDistance = ModifierStackEvaluator.evaluate(baseMesh: cage, modifiers: [nearest],
            sceneContext: context(height: 1, other: 0))
        XCTAssertTrue(byDistance.isValid)
        for vertex in byDistance.mesh.vertices { XCTAssertEqual(vertex.position.y, 1, accuracy: 1e-8) }
        let a = evaluate(1, 0)
        let b = evaluate(2, 0)
        let c = evaluate(2, 3)
        XCTAssertTrue(a.isValid && b.isValid && c.isValid, "\(a.allDiagnostics)")
        XCTAssertNotEqual(a.contentKey, b.contentKey)
        XCTAssertEqual(b.contentKey, c.contentKey)
        XCTAssertEqual(b.mesh.vertexCount, cage.vertexCount)
        XCTAssertEqual(b.mesh.faceCount, cage.faceCount)
        for vertex in b.mesh.vertices { XCTAssertEqual(vertex.position.y, 2, accuracy: 1e-8) }
        let missing = ModifierStackEvaluator.evaluate(baseMesh: cage, modifiers: [wrap])
        XCTAssertEqual(missing.firstFailingModifierID, wrap.id)
        XCTAssertEqual(missing.mesh.contentHashHex, cage.contentHashHex)
        XCTAssertThrowsError(try ModifierStackEvaluator.applyThrough(modifierID: wrap.id, in: [wrap], baseMesh: cage))
        let applied = try ModifierStackEvaluator.applyThrough(modifierID: wrap.id, in: [wrap, transfer],
            baseMesh: cage, sceneContext: context(height: 1, other: 0))
        XCTAssertNotEqual(applied.mesh.meshID, cage.meshID)
        XCTAssertEqual(applied.remainingModifiers.map(\.id), [transfer.id])
        XCTAssertEqual(cage.vertices[0].position.y, 0)
    }

    func testQ11LatticeSettingsChangeStackAndUndo() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let data = try XCTUnwrap(object.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var fit = try LatticeSource.fitting(mesh)
        fit.lattice.offsets[0].x = 0.15
        let modifier = ModifierSpec(kind: .surface(.lattice(.init(source: fit.lattice, transform: fit.transform))))
        let history = TransactionHistory(initialSnapshot: scene)
        XCTAssertTrue(history.commit(command: .addModifier(objectID: object.id, modifier: modifier)).isCommitted)
        let evaluator = SceneEvaluator()
        func key() throws -> String {
            let packet = evaluator.evaluate(snapshot: history.committedSnapshot, frame: 0, quality: .full)
            XCTAssertFalse(packet.hasBlockingErrors)
            return try XCTUnwrap(packet.instances.first { $0.objectID == object.id }?.contentKey)
        }
        let edited = try key()
        _ = try history.undo().get()
        XCTAssertNotEqual(try key(), edited)
        _ = try history.redo().get()
        XCTAssertEqual(try key(), edited)
        var invalid = fit.lattice
        invalid.offsets.removeLast()
        XCTAssertThrowsError(try SurfaceModifier.lattice(.init(source: invalid, transform: fit.transform)).validate())
    }
}
