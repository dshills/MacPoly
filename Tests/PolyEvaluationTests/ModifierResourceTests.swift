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
