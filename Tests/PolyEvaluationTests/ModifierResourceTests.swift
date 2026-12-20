import XCTest
import PolyCore
import PolyEvaluation

final class ModifierResourceTests: XCTestCase {
    func testPreflightEstimateIsEnforcedBeforeArrayExpansion() throws {
        let cube = MeshHandle.cube(size: SIMD3<Double>(1, 1, 1))
        let modifier = ModifierSpec(kind: .array(count: 4, offset: SIMD3(2, 0, 0), rotationDegrees: .zero,
                                                scale: SIMD3(repeating: 1)))
        let bytes = Int(cube.preflightArray(count: 4, maxTriangles: 5_000_000).estimatedBytes)
        XCTAssertGreaterThan(bytes, 0)
        let limited = ResourceBroker(limits: .init(cpuScratchBytes: bytes - 1))
        let result = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [modifier], resourceBroker: limited)
        XCTAssertFalse(result.isValid)
        XCTAssertEqual(result.firstFailingModifierID, modifier.id)
        XCTAssertEqual(result.mesh.vertexCount, cube.vertexCount)
        let failure = try XCTUnwrap(result.stageDiagnostics[modifier.id])
        XCTAssertEqual(failure.code, "MODIFIER_RESOURCE_LIMIT")
        XCTAssertTrue(failure.message.contains(String(bytes)))
        XCTAssertNotNil(failure.suggestedAction)
        XCTAssertEqual(limited.snapshot.highWater.cpuScratchBytes, 0)

        let exact = ResourceBroker(limits: .init(cpuScratchBytes: bytes))
        let ok = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [modifier], resourceBroker: exact)
        XCTAssertTrue(ok.isValid)
        XCTAssertEqual(ok.mesh.vertexCount, 4 * cube.vertexCount)
        XCTAssertEqual(exact.snapshot.highWater.cpuScratchBytes, bytes)
        XCTAssertEqual(exact.snapshot.activeLeases, 0)
    }

    func testPreservesLastValidPrefixAndReturnsScratchOnFailure() {
        let cube = MeshHandle.cube(size: SIMD3<Double>(1, 1, 1))
        let mirror = ModifierSpec(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false))
        let wire = ModifierSpec(kind: .wireframe(thickness: 0.1, replaceOriginal: true))
        let bytes = Int(cube.preflightMirror(axis: .x, weldCenter: false, maxTriangles: 5_000_000).estimatedBytes)
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: bytes))
        let failed = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [mirror, wire], resourceBroker: broker)
        XCTAssertFalse(failed.isValid)
        XCTAssertEqual(failed.firstFailingModifierID, wire.id)
        XCTAssertEqual(failed.mesh.vertexCount, 2 * cube.vertexCount)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }
}

extension ModifierResourceTests {
    func testQ08BudgetedGrowthAndLastValidPrefix() throws {
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2))
        let array = ModifierSpec(kind: .array(count: 257, offset: SIMD3(3, 0, 0),
                                              rotationDegrees: .zero, scale: SIMD3(repeating: 1)))
        let refine = ModifierSpec(kind: .subdivide(levels: 4, viewportLevels: 1, preserveBoundaries: true))
        for (stage, count) in [(array, 12 * 257), (refine, 12 * 256)] {
            let accepted = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [stage], maxTriangles: count)
            XCTAssertTrue(accepted.isValid)
            XCTAssertEqual(accepted.triangleCount, count)
            let denied = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [stage], maxTriangles: count - 1)
            XCTAssertFalse(denied.isValid)
            XCTAssertTrue(denied.mesh === cube)
            XCTAssertTrue(denied.allDiagnostics.first?.message.contains("bytes") == true)
        }
        let limit = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [array, refine], maxTriangles: 4000)
        XCTAssertEqual(limit.firstFailingModifierID, refine.id)
        XCTAssertEqual(limit.triangleCount, 12 * 257)
        XCTAssertEqual(cube.vertexCount, 8)
    }

    func testQ08ReusesOnlyValidPrefixes() throws {
        var scene = DocumentSnapshot.makeDefault()
        let oid = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[oid]?.kind.meshData)
        let refine = ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: 1, preserveBoundaries: true))
        let copies = ModifierSpec(kind: .array(count: 4, offset: SIMD3(3, 0, 0),
                                               rotationDegrees: .zero, scale: SIMD3(repeating: 1)))
        let mirror = ModifierSpec(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false))
        data.modifiers = [refine, copies, mirror]
        scene.objects[oid]?.kind = .mesh(data)
        let evaluator = SceneEvaluator(mode: .differential)
        let initial = evaluator.evaluate(snapshot: scene, quality: .viewport)
        XCTAssertEqual(initial.stats.reusedModifierStages, 0)
        data.modifiers[2].kind = .mirror(axis: .z, weldCenter: false, weldTolerance: 0.001, bisect: false)
        scene.objects[oid]?.kind = .mesh(data)
        let changed = evaluator.evaluate(snapshot: scene, quality: .viewport)
        XCTAssertTrue(changed.stats.replayDifferences.isEmpty)
        XCTAssertEqual(changed.stats.reusedModifierStages, 2)
        XCTAssertTrue(try XCTUnwrap(changed.instances.first).usedReducedViewportLevel)
        let full = evaluator.evaluate(snapshot: scene, quality: .full)
        XCTAssertEqual(full.stats.reusedModifierStages, 0)
        XCTAssertTrue(full.stats.replayDifferences.isEmpty)
        let tight = evaluator.evaluate(snapshot: scene, quality: .full, maxTriangles: 100)
        XCTAssertTrue(tight.hasBlockingErrors)
        XCTAssertEqual(tight.instances.first?.firstFailingModifierID, refine.id)
        XCTAssertEqual(tight.stats.reusedModifierStages, 0)
        data.modifiers[1].kind = .array(count: 2, offset: SIMD3(0, 3, 0),
                                         rotationDegrees: .zero, scale: SIMD3(repeating: 1))
        scene.objects[oid]?.kind = .mesh(data)
        let middle = evaluator.evaluate(snapshot: scene, quality: .full)
        XCTAssertEqual(middle.stats.reusedModifierStages, 1)
        XCTAssertTrue(middle.stats.replayDifferences.isEmpty)
    }
}
