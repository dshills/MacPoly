import XCTest
import PolyCore
@testable import PolyEvaluation
import simd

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

extension ModifierResourceTests {
    func testWeldedMirrorFitsAfterRemovingTheCapAndStillReservesScratch() throws {
        let gap = 0.125
        let mesh = try MeshHandle.cube(size: [2, 2, 2]).applyTransform(Transform(translation: [1 + gap, 0, 0]).matrix).get().mesh
        let mirror = ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: gap, bisect: false))
        let estimate = mesh.preflightMirror(axis: .x, weldCenter: true, maxTriangles: 20)
        XCTAssertEqual(estimate.estimatedTriangles, 24)
        XCTAssertEqual(estimate.status, .limitExceeded)
        let bytes = Int(estimate.estimatedBytes)
        let short = ResourceBroker(limits: .init(cpuScratchBytes: bytes - 1))
        let refused = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [mirror], maxTriangles: 20, resourceBroker: short)
        XCTAssertEqual(refused.stageDiagnostics[mirror.id]?.code, "MODIFIER_RESOURCE_LIMIT")
        XCTAssertEqual(short.snapshot.highWater.cpuScratchBytes, 0)

        let broker = ResourceBroker(limits: .init(cpuScratchBytes: bytes))
        let denied = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [mirror], maxTriangles: 19, resourceBroker: broker)
        XCTAssertEqual(denied.firstFailingModifierID, mirror.id)
        XCTAssertTrue(denied.mesh === mesh)
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, 0)
        let native = try mesh.applyMirror(axis: .x, weldCenter: true, weldTolerance: gap, bisect: false, maxTriangles: 20).get().mesh
        let accepted = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [mirror], maxTriangles: 20, resourceBroker: broker)
        XCTAssertTrue(accepted.isValid)
        XCTAssertEqual(accepted.triangleCount, 20)
        XCTAssertEqual(accepted.mesh.contentHashHex, native.contentHashHex)
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, bytes)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)

        let separate = ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: gap.nextDown, bisect: false))
        XCTAssertFalse(ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [separate], maxTriangles: 20).isValid)
        let plain = ModifierSpec(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: gap, bisect: false))
        XCTAssertFalse(ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [plain], maxTriangles: 23).isValid)
        XCTAssertEqual(ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [plain], maxTriangles: 24).triangleCount, 24)
    }

    func testBisectedMirrorUsesEmittedFacesAndRecoversAtTheSameRevision() throws {
        let mesh = MeshHandle.plane(segX: 1, segZ: 2)
        for weld in [false, true] {
            let mirror = ModifierSpec(kind: .mirror(axis: .z, weldCenter: weld, weldTolerance: 0.001, bisect: true))
            let native = try mesh.applyMirror(axis: .z, weldCenter: weld, weldTolerance: 0.001, bisect: true, maxTriangles: 4).get().mesh
            var scene = DocumentSnapshot.makeEmpty()
            let object = SceneObject(name: "Sheet", collectionID: scene.rootCollectionID,
                                     kind: .mesh(.init(meshID: mesh.meshID, modifiers: [mirror])))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[object.id] = object
            scene.objectOrder = [object.id]
            scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
            let evaluator = SceneEvaluator()
            for limit in [8, 3, 4, 3, 4] {
                let packet = evaluator.evaluate(snapshot: scene, quality: .full, maxTriangles: limit)
                let instance = try XCTUnwrap(packet.instances.first)
                XCTAssertEqual(packet.hasBlockingErrors, limit < 4)
                XCTAssertEqual(instance.firstFailingModifierID, limit < 4 ? mirror.id : nil)
                let result = try XCTUnwrap(packet.meshes[instance.contentKey])
                XCTAssertEqual(result.meshHandle.contentHashHex, limit < 4 ? mesh.contentHashHex : native.contentHashHex)
            }
        }
    }

    func testBisectCountsTheCutOnTheClosingEdgeBeforeAllocating() throws {
        // The quad is discarded. The two cuts on the triangle produce a quad on each side.
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[-1, 0, 0], [1, 0, 0], [1, 1, 0], [-3, 0, 0], [-2, 0, 0], [-2, 1, 0], [-3, 1, 0]],
            faceCornerCounts: [3, 4], faceVertexIndices: [0, 1, 2, 3, 4, 5, 6]).get().mesh
        let mirror = ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 0, bisect: true))
        let broker = ResourceBroker()
        let denied = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [mirror], maxTriangles: 3, resourceBroker: broker)
        XCTAssertEqual(denied.firstFailingModifierID, mirror.id)
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, 0)
        let accepted = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [mirror], maxTriangles: 4, resourceBroker: broker)
        XCTAssertTrue(accepted.isValid)
        XCTAssertEqual(accepted.triangleCount, 4)
        XCTAssertEqual(accepted.mesh.faceCount, 2)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    func testBisectCanGrowATriangleEvenWhenTheEstimateFits() throws {
        let triangle = try MeshHandle.buildFromRaw(positions: [[-1, 0, 0], [1, 0, 0], [1, 1, 0]], faceCornerCounts: [3],
                                                   faceVertexIndices: [0, 1, 2]).get().mesh
        let mirror = ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 0, bisect: true))
        XCTAssertTrue(triangle.preflightMirror(axis: .x, weldCenter: true, maxTriangles: 2).isAcceptable)
        let broker = ResourceBroker()
        for limit in [4, 2, 3, 4] {
            let result = ModifierStackEvaluator.evaluate(baseMesh: triangle, modifiers: [mirror], maxTriangles: limit, resourceBroker: broker)
            XCTAssertEqual(result.isValid, limit == 4)
            XCTAssertEqual(result.triangleCount, limit == 4 ? 4 : 1)
            if limit < 4 {
                XCTAssertEqual(result.firstFailingModifierID, mirror.id)
                XCTAssertTrue(result.mesh === triangle)
            }
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
    }
}

extension ModifierResourceTests {
    func testScrewBudgetsOnlyTheCopiesItJoins() throws {
        let cube = MeshHandle.cube(size: [2, 2, 2])
        var cappedHash: String?
        for steps in [12, 48, 49, 128] {
            let screw = ModifierSpec(kind: .screw(angleDegrees: 360, steps: steps, screwOffset: 2, axis: .y))
            let copies = min(steps, 48)
            let limit = 12 * copies
            let broker = ResourceBroker()
            func run(_ cap: Int) -> EvaluatedStackResult {
                ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [screw], maxTriangles: cap, resourceBroker: broker)
            }
            let denied = run(limit - 1)
            XCTAssertEqual(denied.firstFailingModifierID, screw.id)
            XCTAssertEqual(denied.stageDiagnostics[screw.id]?.code, "MOD_SCREW_LIMIT")
            XCTAssertTrue(denied.mesh === cube)
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
            XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, 0)

            let reference = run(3_072)
            XCTAssertTrue(reference.isValid)
            XCTAssertEqual(reference.triangleCount, limit)
            XCTAssertEqual(reference.mesh.faceCount, 6 * copies)
            if steps == 48 { cappedHash = reference.mesh.contentHashHex }
            if steps > 48 { XCTAssertEqual(reference.mesh.contentHashHex, cappedHash) }

            let exact = run(limit)
            XCTAssertTrue(exact.isValid, "steps=\(steps), emitted=\(limit), \(exact.allDiagnostics.first?.message ?? "")")
            XCTAssertEqual(exact.mesh.contentHashHex, reference.mesh.contentHashHex)
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
    }

    // The raw face builder cannot author loose edges. Keep just the triangle's
    // first edge and its endpoints in the v1 mesh directory, then validate on decode.
    private func wireProfile() throws -> MeshHandle {
        let triangle = try MeshHandle.buildFromRaw(positions: [[1, 0, 0], [1, 1, 0], [2, 0, 0]],
            faceCornerCounts: [3], faceVertexIndices: [0, 1, 2]).get().mesh
        var bytes = try triangle.encodeMPMesh().get()
        for (index, count) in [2, 1, 0, 0].enumerated() {
            let entry = 40 + 32 * index
            bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
                let stride = raw.loadUnaligned(fromByteOffset: entry + 4, as: UInt32.self).littleEndian
                raw.storeBytes(of: UInt64(count).littleEndian, toByteOffset: entry + 16, as: UInt64.self)
                raw.storeBytes(of: (UInt64(count) * UInt64(stride)).littleEndian, toByteOffset: entry + 24, as: UInt64.self)
            }
        }
        let wire = try MeshHandle.decodeMPMesh(data: bytes).get().mesh
        XCTAssertEqual(wire.edgeCount, 1)
        XCTAssertEqual(wire.faceCount, 0)
        return wire
    }

    func testScrewSweepsWiresButJoinsFacesWithLooseEdges() throws {
        let wire = try wireProfile()
        let sheet = MeshHandle.plane(segX: 1, segZ: 1)
        let mixed = try sheet.join(secondary: wire).get().mesh
        let broker = ResourceBroker()
        for offset in [0.0, 2.0] {
            let screw = ModifierSpec(kind: .screw(angleDegrees: 360, steps: 128, screwOffset: offset, axis: .y))
            for (mesh, limit) in [(wire, 256), (mixed, 96)] {
                let denied = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [screw], maxTriangles: limit - 1, resourceBroker: broker)
                XCTAssertEqual(denied.stageDiagnostics[screw.id]?.code, "MOD_SCREW_LIMIT")
                XCTAssertTrue(denied.mesh === mesh)
                XCTAssertEqual(broker.snapshot.activeLeases, 0)
                let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [screw], maxTriangles: limit, resourceBroker: broker)
                XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
                XCTAssertEqual(result.triangleCount, limit)
                XCTAssertEqual(result.mesh.vertexCount, mesh === wire ? (offset == 0 ? 256 : 258) : mixed.vertexCount * 48)
                if mesh === mixed {
                    XCTAssertEqual(result.mesh.edgeCount, mixed.edgeCount * 48)
                    XCTAssertEqual(try result.mesh.selectTopology(.loose(.edge)).count, 48)
                }
                XCTAssertEqual(broker.snapshot.activeLeases, 0)
            }
        }
    }

    func testScrewReservesScratchForJoinsAndLoosePoints() throws {
        let cube = MeshHandle.cube()
        let capped = ModifierSpec(kind: .screw(angleDegrees: -360, steps: 48, screwOffset: 0, axis: .z))
        let more = ModifierSpec(kind: .screw(angleDegrees: -360, steps: 128, screwOffset: 0, axis: .z))
        let broker = ResourceBroker()
        let reference = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [capped], maxTriangles: 576, resourceBroker: broker)
        XCTAssertTrue(reference.isValid)
        let bytes = broker.snapshot.highWater.cpuScratchBytes
        XCTAssertEqual(bytes - cube.estimatedMemoryBytes, 589_824) // 48 copies × 12 edges × 2 × 512 bytes
        XCTAssertGreaterThanOrEqual(bytes, 2 * Int(cube.preflightArray(count: 48).estimatedBytes))
        let short = ResourceBroker(limits: .init(cpuScratchBytes: bytes - 1))
        let denied = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [more], maxTriangles: 576, resourceBroker: short)
        XCTAssertEqual(denied.stageDiagnostics[more.id]?.code, "MODIFIER_RESOURCE_LIMIT")
        XCTAssertTrue(denied.mesh === cube)
        XCTAssertEqual(short.snapshot.highWater.cpuScratchBytes, 0)
        XCTAssertEqual(short.snapshot.activeLeases, 0)

        let exact = ResourceBroker(limits: .init(cpuScratchBytes: bytes))
        let accepted = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [more], maxTriangles: 576, resourceBroker: exact)
        XCTAssertTrue(accepted.isValid)
        XCTAssertEqual(accepted.mesh.contentHashHex, reference.mesh.contentHashHex)
        XCTAssertEqual(exact.snapshot.highWater.cpuScratchBytes, bytes)
        XCTAssertEqual(exact.snapshot.activeLeases, 0)

        let points = try MeshHandle.plane().addingPolygons(points: (0..<256).map { [Double($0), 2, 0] })
        let layered = try cube.addingUVLayer(name: "Extra").addingColorLayer(name: "Tint")
        for mesh in [points, layered] {
            let tooLarge = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [more], maxTriangles: 576, resourceBroker: exact)
            XCTAssertEqual(tooLarge.stageDiagnostics[more.id]?.code, "MODIFIER_RESOURCE_LIMIT")
            XCTAssertTrue(tooLarge.mesh === mesh)
            XCTAssertEqual(exact.snapshot.activeLeases, 0)
        }
    }

    func testScrewChecksLayerCapacityBeforeAllocatingCopies() throws {
        // 44,100 corners × 8 color layers × 16 bytes fit the 256 MiB cap at 47 copies only.
        // A one-byte broker prevents expansion even if the layer check regresses.
        var mesh = MeshHandle.plane(segX: 105, segZ: 105)
        for index in 0..<8 { mesh = try mesh.addingColorLayer(name: "Tint \(index)") }
        for steps in [47, 48] {
            let broker = ResourceBroker(limits: .init(cpuScratchBytes: 1))
            let screw = ModifierSpec(kind: .screw(angleDegrees: 360, steps: steps, screwOffset: 0, axis: .y))
            let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [screw], maxTriangles: 2_000_000, resourceBroker: broker)
            XCTAssertEqual(result.stageDiagnostics[screw.id]?.code, "MODIFIER_RESOURCE_LIMIT")
            XCTAssertEqual(broker.snapshot.refusals, steps == 47 ? 1 : 0)
            XCTAssertTrue(result.mesh === mesh)
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
    }

    private func settingNextID(_ id: UInt64, on mesh: MeshHandle) throws -> MeshHandle {
        var bytes = try mesh.encodeMPMesh().get()
        withUnsafeBytes(of: id.littleEndian) { bytes.replaceSubrange(24..<32, with: $0) }
        return try MeshHandle.decodeMPMesh(data: bytes).get().mesh
    }

    private func checkSolidifyIDs(_ base: MeshHandle, weights: [Float], rim: Bool, required: UInt64,
                                  thickness: Double = 0.2, repairsFolds: Bool = false) throws {
        let stage = ModifierSpec(kind: .solidify(thickness: thickness, offset: 0, createRim: rim), reach: .init(.mask))
        let broker = ResourceBroker()
        for available in [required - 1, required] {
            let mesh = try settingNextID(UInt64.max - available, on: base)
            let original = try mesh.encodeMPMesh().get()
            let plan = mesh.preflightSolidify(createRim: rim, within: weights, maxTriangles: 100)
            let native = mesh.applySolidify(thickness: thickness, offset: 0, createRim: rim, within: weights)
            var context = ModifierSceneContext(hostWorldMatrix: matrix_identity_double4x4, targets: [:])
            let mask = VertexWeights(Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), weights)))
            context.reach = .init(weights: [.mask: mask], mesh: mesh)
            let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [stage], maxTriangles: 100,
                                                         sceneContext: context, resourceBroker: broker)
            if available < required {
                // Only the displaced candidate reveals which quads need splitting.
                XCTAssertEqual(plan.status, repairsFolds ? .ok : .overflow)
                guard case .failure(.geometryFailure(.overflow, _, _)) = native else {
                    return XCTFail("Direct Solidify should refuse the missing ID")
                }
                XCTAssertFalse(result.isValid)
                XCTAssertTrue(result.mesh === mesh)
                XCTAssertEqual(result.stageDiagnostics[stage.id]?.code, repairsFolds ? "MOD_STAGE_12" : "MOD_PREFLIGHT_12")
                XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, repairsFolds ? Int(plan.estimatedBytes) : 0)
            } else {
                XCTAssertTrue(plan.isAcceptable)
                XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
                XCTAssertEqual(result.mesh.nextElementID, .max)
                XCTAssertTrue(result.mesh.validate().isValid)
                XCTAssertEqual(result.mesh.contentHashHex, try native.get().mesh.contentHashHex)
            }
            XCTAssertEqual(try mesh.encodeMPMesh().get(), original)
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
            XCTAssertEqual(broker.snapshot.usage.cpuScratchBytes, 0)
        }
    }

    func testSelectedSolidifyChecksExactRemainingIDs() throws {
        let plane = MeshHandle.plane()
        // Four copies, a back face, four back edges and eight fresh corners.
        try checkSolidifyIDs(plane, weights: [1, 1, 0, 0], rim: false, required: 17)
        // Two tapers and a quad add three faces, ten corners, two vertical edges and two diagonals.
        try checkSolidifyIDs(plane, weights: [1, 1, 0, 0], rim: true, required: 34)
        try checkSolidifyIDs(plane, weights: [0.5, 0.5, 0.5, 0.5], rim: true, required: 41)

        let strip = MeshHandle.plane(segX: 2, segZ: 1)
        // The untouched front also gets new corners. Two backs share two vertices and one edge.
        try checkSolidifyIDs(strip, weights: [1, 0, 0, 1, 0, 0], rim: false, required: 21)
        try checkSolidifyIDs(strip, weights: [1, 0, 0, 1, 0, 0], rim: true, required: 38)
        try checkSolidifyIDs(strip, weights: [0, 1, 0, 0, 1, 0], rim: false, required: 31)

        let exhausted = try settingNextID(.max, on: plane)
        let idle: [Float] = [0, 0, 0, 0]
        let plan = exhausted.preflightSolidify(createRim: true, within: idle, maxTriangles: 2)
        XCTAssertTrue(plan.isAcceptable)
        XCTAssertEqual(plan.estimatedBytes, 0)
        let kept = try exhausted.applySolidify(thickness: 0.2, offset: 0, createRim: true, within: idle).get().mesh
        XCTAssertEqual(kept.rawRef, exhausted.rawRef)
    }

    func testSelectedSolidifyChargesOnlyActualFoldIDs() throws {
        let cube = MeshHandle.cube()
        // Eight copies, six back faces, twelve back edges, 48 corners. Each repaired quad needs four more IDs.
        let weights: [Float] = [0.25, 0.25, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
        try checkSolidifyIDs(cube, weights: weights, rim: true, required: 74)
        try checkSolidifyIDs(cube, weights: weights, rim: true, required: 82, thickness: 16, repairsFolds: true)
    }

    func testStationaryWireReleasesScratchWhenTheFallbackCannotJoin() throws {
        let wire = try settingNextID(.max, on: wireProfile())
        let broker = ResourceBroker()
        let still = ModifierSpec(kind: .screw(angleDegrees: 0, steps: 3, screwOffset: 0, axis: .y))
        let failed = ModifierStackEvaluator.evaluate(baseMesh: wire, modifiers: [still], maxTriangles: 6, resourceBroker: broker)
        XCTAssertEqual(failed.stageDiagnostics[still.id]?.code, "MOD_SCREW_OVERFLOW")
        XCTAssertTrue(failed.mesh === wire)
        XCTAssertGreaterThan(broker.snapshot.highWater.cpuScratchBytes, 0)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)

        // A real sweep creates a new mesh without consuming the input's IDs.
        let spin = ModifierSpec(kind: .screw(angleDegrees: 180, steps: 3, screwOffset: 0, axis: .y))
        let recovered = ModifierStackEvaluator.evaluate(baseMesh: wire, modifiers: [spin], maxTriangles: 6, resourceBroker: broker)
        XCTAssertTrue(recovered.isValid)
        XCTAssertEqual(recovered.triangleCount, 6)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    func testScrewChecksRemainingIDsBeforeJoining() throws {
        let cube = MeshHandle.cube()
        let screw = ModifierSpec(kind: .screw(angleDegrees: 180, steps: 3, screwOffset: 0, axis: .x))
        // The original keeps its IDs. The next two copies each need every domain.
        let required = 2 * UInt64(cube.vertexCount + cube.edgeCount + cube.faceCount + cube.cornerCount)
        let broker = ResourceBroker()
        for available in [required - 1, required] {
            let mesh = try settingNextID(UInt64.max - available, on: cube)
            let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [screw], maxTriangles: 36, resourceBroker: broker)
            if available < required {
                XCTAssertTrue(result.mesh === mesh)
                XCTAssertEqual(result.stageDiagnostics[screw.id]?.code, "MOD_SCREW_OVERFLOW")
                XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, 0)
            } else {
                XCTAssertTrue(result.isValid, "\(result.allDiagnostics)")
                XCTAssertEqual(result.mesh.nextElementID, .max)
                XCTAssertEqual(result.triangleCount, 36)
            }
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
    }

    func testScrewRejectsInvalidSettingsBeforeReservation() throws {
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        let invalid: [(Double, Int, Double)] = [
            (.nan, 12, 0), (3601, 12, 0), (180, 12, -.infinity), (180, 12, -101),
            (180, .min, 0), (180, 2, 0), (180, 129, 0), (180, .max, 0)
        ]
        for mesh in [MeshHandle.cube(), try wireProfile()] {
            for (angle, steps, offset) in invalid {
                let screw = ModifierSpec(kind: .screw(angleDegrees: angle, steps: steps, screwOffset: offset, axis: .x))
                let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [screw], resourceBroker: broker)
                XCTAssertEqual(result.stageDiagnostics[screw.id]?.code, "MOD_SCREW_INVALID")
                XCTAssertTrue(result.mesh === mesh)
            }
        }
        let empty = MeshHandle.empty()
        let valid = ModifierSpec(kind: .screw(angleDegrees: 360, steps: 3, screwOffset: 0, axis: .x))
        let result = ModifierStackEvaluator.evaluate(baseMesh: empty, modifiers: [valid], resourceBroker: broker)
        XCTAssertTrue(result.isValid && result.mesh === empty)
        XCTAssertEqual(broker.snapshot.refusals, 0)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    func testScrewRecoversAtTheSameRevision() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let screw = ModifierSpec(kind: .screw(angleDegrees: 360, steps: 128, screwOffset: 0, axis: .y))
        data.modifiers = [screw]
        scene.objects[id]?.kind = .mesh(data)
        let evaluator = SceneEvaluator(mode: .differential)
        for cap in [576, 575, 576] {
            let packet = evaluator.evaluate(snapshot: scene, quality: .full, maxTriangles: cap)
            XCTAssertEqual(packet.hasBlockingErrors, cap < 576)
            let instance = try XCTUnwrap(packet.instances.first)
            XCTAssertEqual(instance.firstFailingModifierID, cap < 576 ? screw.id : nil)
            let result = try XCTUnwrap(packet.meshes[instance.contentKey])
            XCTAssertEqual(result.meshHandle.triangleCount, cap < 576 ? 12 : 576)
            XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
        }
    }
}

extension ModifierResourceTests {
    private var reachArray: ModifierKind {
        .array(count: 3, offset: [8, 0.5, -2], rotationDegrees: [0, 31, 0], scale: .one)
    }

    private func reachWeights(_ mesh: MeshHandle, shift: Int) -> VertexWeights {
        let ramp: [Float] = [0, 0.125, 0.375, 0.75, 1]
        return VertexWeights(Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { index, vertex in
            (vertex.id, ramp[(index + shift) % ramp.count])
        }))
    }

    private func reachScene(_ prefix: ModifierKind, inverted: Bool) throws -> (DocumentSnapshot, ObjectID, MeshHandle) {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = MeshHandle.plane(id: data.meshID, segX: 9, segZ: 6)
        let group = VertexGroup(name: "Raised", weights: reachWeights(mesh, shift: 0))
        data.vertexGroups = [group, VertexGroup(name: "Other")]
        data.modifiers = [
            ModifierSpec(kind: prefix),
            ModifierSpec(kind: .displace(strength: 0.45, scale: 2.7, octaves: 3, seed: 853),
                         reach: .init(.group(group.id), inverted: inverted))
        ]
        scene.meshes[data.meshID] = mesh
        scene.objects[id]?.kind = .mesh(data)
        return (scene, id, mesh)
    }

    private func reachPositions(_ packet: RenderPacket, _ id: ObjectID, count: Int) throws -> [SIMD3<Double>] {
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle)
        XCTAssertEqual(mesh.vertexCount, count)
        return mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
    }

    func testArrayReachTracksWeightEditsAndHistory() throws {
        try checkReachHistory(reachArray, quality: .full, count: 210)
    }

    func testSubdivideReachTracksWeightEditsAndHistory() throws {
        let refine = ModifierKind.subdivide(levels: 2, viewportLevels: 1, preserveBoundaries: true)
        try checkReachHistory(refine, quality: .full, count: 925)
        try checkReachHistory(refine, quality: .viewport, count: 247)
    }

    private func checkReachHistory(_ prefix: ModifierKind, quality: EvaluationQuality, count: Int) throws {
        for inverted in [false, true] {
            let (scene, id, mesh) = try reachScene(prefix, inverted: inverted)
            let history = TransactionHistory(initialSnapshot: scene)
            let evaluator = SceneEvaluator()
            func check(_ step: String, repeatHit: Bool = false) throws -> [SIMD3<Double>] {
                let context = "\(step), \(quality), inverted \(inverted)"
                let current = history.currentSnapshot
                let warm = evaluator.evaluate(snapshot: current, frame: 0, quality: quality)
                let cold = SceneEvaluator().evaluate(snapshot: current, frame: 0, quality: quality)
                XCTAssertFalse(warm.hasBlockingErrors || cold.hasBlockingErrors, context)
                if repeatHit { XCTAssertEqual(warm.stats.meshCacheHits, 1, context) }
                let expected = try reachPositions(cold, id, count: count)
                let actual = try reachPositions(warm, id, count: count)
                let differences = zip(actual, expected).filter { $0.0 != $0.1 }.count
                XCTAssertEqual(differences, 0, "Mismatched positions out of \(count) at \(context)")
                return expected
            }
            func edit(shift: Int) throws -> [SIMD3<Double>] {
                var groups = try XCTUnwrap(history.currentSnapshot.objects[id]?.kind.meshData?.vertexGroups)
                groups[0].weights = reachWeights(mesh, shift: shift)
                XCTAssertTrue(history.commit(command: .setVertexGroups(objectID: id, groups: groups)).isCommitted)
                return try check("shift \(shift)")
            }

            let initial = try check("prime")
            let first = try edit(shift: 2)
            XCTAssertTrue(first != initial)
            if case .array = prefix { XCTAssertNotEqual(initial[0], first[0]) }
            XCTAssertTrue(try check("repeat first", repeatHit: true) == first)
            let second = try edit(shift: 4)
            XCTAssertTrue(second != first && second != initial)
            XCTAssertTrue(try check("repeat second", repeatHit: true) == second)
            _ = try history.undo().get()
            XCTAssertTrue(try check("undo second") == first)
            _ = try history.undo().get()
            XCTAssertTrue(try check("undo first") == initial)
            _ = try history.redo().get()
            XCTAssertTrue(try check("redo first") == first)
            _ = try history.redo().get()
            XCTAssertTrue(try check("redo second") == second)
        }
    }

    func testArrayReachRejectsStaleFieldWhenGroupIsMissing() throws {
        let (scene, id, _) = try reachScene(reachArray, inverted: true)
        let evaluator = SceneEvaluator()
        XCTAssertFalse(evaluator.evaluate(snapshot: scene, frame: 0, quality: .full).hasBlockingErrors)
        // The reducer refuses to delete a group in use. Exercise a missing reference directly.
        var missing = scene
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        data.vertexGroups.removeFirst()
        missing.objects[id]?.kind = .mesh(data)
        for reader in [evaluator, SceneEvaluator()] {
            let packet = reader.evaluate(snapshot: missing, frame: 0, quality: .full)
            XCTAssertTrue(packet.hasBlockingErrors)
            XCTAssertTrue(packet.diagnostics.contains { $0.code == "MOD_REACH_MISSING" })
            XCTAssertEqual(packet.instances.first { $0.objectID == id }?.firstFailingModifierID, data.modifiers[1].id)
        }
    }

    func testArrayReachReusesUnchangedFieldAcrossInversionAndUnrelatedEdits() throws {
        var (scene, id, mesh) = try reachScene(reachArray, inverted: false)
        let evaluator = SceneEvaluator()
        let initial = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        data.vertexGroups[1].weights = reachWeights(mesh, shift: 2)
        data.modifiers[1].reach?.inverted = true
        scene.objects[id]?.kind = .mesh(data)
        let warm = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
        let cold = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full)
        XCTAssertEqual(warm.stats.reusedModifierStages, 1)
        XCTAssertFalse(warm.hasBlockingErrors || cold.hasBlockingErrors)
        let expected = try reachPositions(cold, id, count: 210)
        XCTAssertTrue(try reachPositions(initial, id, count: 210) != expected)
        XCTAssertTrue(try reachPositions(warm, id, count: 210) == expected)
    }
}
