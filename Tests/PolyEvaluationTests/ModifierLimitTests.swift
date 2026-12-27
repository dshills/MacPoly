import PolyCore
import PolyGeometry
@testable import PolyEvaluation
import simd
import XCTest

/// Limits by bone and sculpt mask, on the modifiers that move points, and where modifiers are left out.
final class ModifierLimitTests: XCTestCase {
    private func points(_ mesh: MeshHandle) -> [SIMD3<Double>] { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }

    private func world(_ mesh: MeshHandle, _ edit: (inout MeshObjectData, inout DocumentSnapshot) throws -> Void) throws -> (DocumentSnapshot, ObjectID) {
        var scene = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Part", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        scene.meshes[mesh.meshID] = mesh
        scene.objects[object.id] = object
        scene.objectOrder = [object.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [object.id]
        guard var data = object.kind.meshData else { throw PolyCoreError.objectNotFound(object.id) }
        try edit(&data, &scene)
        scene.objects[object.id]?.kind = .mesh(data)
        return (scene, object.id)
    }

    private func shown(_ scene: DocumentSnapshot, _ id: ObjectID, quality: EvaluationQuality = .viewport, selection: SelectionState = .init()) throws -> MeshHandle {
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: quality, selection: selection)
        return try XCTUnwrap(packet.instances.first { $0.objectID == id }.flatMap { packet.meshes[$0.contentKey] }).meshHandle
    }

    private func ball() throws -> MeshHandle { try PrimitiveKind.uvSphere().makeMesh(id: MeshID()) }

    func testRelativeArrayUsesEachInputExtentAndAddsTheFixedStep() throws {
        for width in [2.0, 3.0] {
            let cube = MeshHandle.cube(size: [width, 1, 0.5])
            let (scene, id) = try world(cube) { data, _ in
                data.modifiers = [
                    .init(kind: .array(count: 2, offset: [0.25,0,0], rotationDegrees: .zero,
                                       scale: .one, relativeOffset: [1,0,0])),
                    .init(kind: .array(count: 3, offset: .zero, rotationDegrees: .zero,
                                       scale: .one, relativeOffset: [-1,1.25,0]))
                ]
            }
            let result = try shown(scene, id)
            XCTAssertEqual(result.vertexCount, 48)
            let box = result.bounds
            XCTAssertEqual(box.max.x - box.min.x, 3 * (width * 2 + 0.25), accuracy: 1e-8)
            XCTAssertEqual(box.max.y - box.min.y, 3.5, accuracy: 1e-8)
            XCTAssertEqual(box.min.x, -width / 2 - 2 * (width * 2 + 0.25), accuracy: 1e-8)
        }
    }

    func testBoneAndMaskLimitTheTwist() throws {
        let twist = ModifierKind.simpleDeform(mode: .twist, axis: .y, angleDegrees: 90, factor: 0)
        let ball = try ball(), upper = points(ball).map { Float($0.y > 0.1 ? 1 : 0) }
        // By mask.
        let masked = try XCTUnwrap(ball.withMask(upper))
        let (byMask, a) = try world(masked) { data, _ in data.modifiers = [ModifierSpec(kind: twist, reach: .init(.mask))] }
        // By a bone that owns the upper half.
        let rig = SkeletonResource.makeTwoBoneRig()
        let (byBone, b) = try world(ball) { data, scene in
            scene.skeletons[rig.id] = rig
            data.skinBinding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues: zip(ball.vertices.map(\.id), upper).map {
                ($0, VertexSkinInfluence(jointIndices: SIMD4($1 == 1 ? 1 : 0, 0, 0, 0)))
            }))
            data.modifiers = [ModifierSpec(kind: twist, reach: .init(.bone(rig.joints[1].id)))]
        }
        for (scene, id) in [(byMask, a), (byBone, b)] {
            var moved = 0
            for (before, after) in zip(points(ball), points(try shown(scene, id))) {
                if before.y > 0.1 { moved += simd_distance(before, after) > 1e-3 ? 1 : 0 } else { XCTAssertLessThan(simd_distance(before, after), 1e-6) }
            }
            XCTAssertGreaterThan(moved, 50)
        }
    }

    func testLimitedShrinkwrapPullsOnlyTheArea() throws {
        let ball = try ball(), target = SceneObject(name: "Wall", collectionID: CollectionID(), kind: .mesh(.init(meshID: MeshID())))
        let big = MeshHandle.cube(size: [6, 6, 6])
        let (scene, id) = try world(ball) { data, scene in
            var wall = target
            wall.collectionID = scene.rootCollectionID
            wall.kind = .mesh(.init(meshID: big.meshID))
            scene.meshes[big.meshID] = big
            scene.objects[wall.id] = wall
            scene.objectOrder.append(wall.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(wall.id)
            data.modifiers = [ModifierSpec(kind: .surface(.shrinkwrap(.init(target: wall.id))), reach: .init(.height(.init(from: 0, to: 0))))]
        }
        for (before, after) in zip(points(ball), points(try shown(scene, id))) {
            if before.y >= 0 { XCTAssertEqual(simd_reduce_max(abs(after)), 3, accuracy: 1e-4) } else { XCTAssertLessThan(simd_distance(before, after), 1e-6) }
        }
    }

    func testLeftOutOfEditModeOnlyThere() throws {
        let (scene, id) = try world(.cube()) { data, _ in
            data.modifiers = [ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true), hiddenIn: .editMode)]
        }
        let edit = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: [id], activeObjectID: id)
        XCTAssertGreaterThan(try shown(scene, id).faceCount, 50)
        XCTAssertLessThan(try shown(scene, id, selection: edit).faceCount, 13)
    }

    func testAPictureFallsFromTheCamera() throws {
        let sheet = MeshHandle.plane(width: 0.2, depth: 0.2), camera = SceneObject(name: "Camera", collectionID: CollectionID(),
            transform: Transform(translation: [0, 5, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)), kind: .camera(CameraData()))
        let (scene, id) = try world(sheet) { data, scene in
            var eye = camera
            eye.collectionID = scene.rootCollectionID
            scene.objects[eye.id] = eye
            scene.objectOrder.append(eye.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(eye.id)
            data.modifiers = [ModifierSpec(kind: .shape(.project(.init(source: eye.id))))]
        }
        let mesh = try shown(scene, id), uv = try XCTUnwrap(mesh.uvCoordinates()), places = points(mesh)
        for (corner, at) in zip(mesh.corners, uv) {
            let p = places[try XCTUnwrap(mesh.index(ofVertex: corner.vertexID))]
            // The middle of the view is the middle of the picture, right is right and away from the viewer is up.
            XCTAssertEqual(Double(at.x) > 0.5, p.x > 0)
            XCTAssertEqual(Double(at.y) > 0.5, p.z < 0)
            XCTAssertEqual(Double(at.x), 0.5, accuracy: 0.2)
        }
    }

    func testAGroupInUseCannotBeRemovedOnItsOwn() throws {
        let group = VertexGroup(name: "Top")
        let (scene, id) = try world(.cube()) { data, _ in
            data.vertexGroups = [group]
            data.modifiers = [ModifierSpec(kind: .bevel(width: 0.1, segments: 1, filter: .angle, angleDegrees: 30), reach: .init(.group(group.id)))]
        }
        let result = DocumentReducer.apply(command: .setVertexGroups(objectID: id, groups: [], label: "Remove"), to: scene, selection: .init())
        guard case .failure(let error) = result else { return XCTFail("the bevel lost its area in silence") }
        XCTAssertTrue(error.localizedDescription.contains("works on this vertex group"), error.localizedDescription)
    }
}

extension ModifierLimitTests {
    private func limited(_ mesh: MeshHandle, _ kind: ModifierKind, _ weights: [Float], cap: Int,
                         broker: ResourceBroker = ResourceBroker(), inverted: Bool = false) -> EvaluatedStackResult {
        let group = VertexGroup(name: "Area", weights: VertexWeights(Dictionary(uniqueKeysWithValues: zip(mesh.vertices.map(\.id), weights))))
        let stage = ModifierSpec(kind: kind, reach: ModifierReach(.group(group.id), inverted: inverted))
        var data = MeshObjectData(meshID: mesh.meshID)
        data.vertexGroups = [group]
        data.modifiers = [stage]
        var context = ModifierSceneContext(hostWorldMatrix: matrix_identity_double4x4, targets: [:])
        context.reach = ModifierReachScene.make(data: data, mesh: mesh, skeleton: nil)
        let result = ModifierStackEvaluator.evaluate(baseMesh: mesh, modifiers: [stage], maxTriangles: cap,
            sceneContext: context, resourceBroker: broker, documentID: DocumentID())
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        XCTAssertEqual(broker.snapshot.usage.cpuScratchBytes, 0)
        if !result.isValid {
            XCTAssertTrue(result.mesh === mesh)
            XCTAssertEqual(result.firstFailingModifierID, stage.id)
            XCTAssertNotNil(result.stageDiagnostics[stage.id])
        }
        return result
    }

    private func checkLimited(_ mesh: MeshHandle, _ kind: ModifierKind, _ weights: [Float], expected: MeshHandle) {
        let cap = expected.triangleCount
        let broker = ResourceBroker()
        let denied = limited(mesh, kind, weights, cap: cap - 1, broker: broker)
        XCTAssertEqual(denied.allDiagnostics.first?.code, "MOD_PREFLIGHT_6")
        XCTAssertTrue(denied.allDiagnostics.first?.rawDetails?.contains("estTriangles=\(cap),") == true)
        let exact = limited(mesh, kind, weights, cap: cap, broker: broker)
        XCTAssertTrue(exact.isValid, "\(exact.allDiagnostics)")
        XCTAssertEqual(exact.triangleCount, cap)
        XCTAssertEqual(exact.mesh.contentHashHex, expected.contentHashHex)
        let bytes = broker.snapshot.highWater.cpuScratchBytes
        XCTAssertGreaterThan(bytes, mesh.estimatedMemoryBytes)
        let tight = ResourceBroker(limits: .init(cpuScratchBytes: bytes), documentLimits: .init(cpuScratchBytes: bytes - 1))
        XCTAssertEqual(limited(mesh, kind, weights, cap: cap, broker: tight).allDiagnostics.first?.code, "MODIFIER_RESOURCE_LIMIT")
        let fits = ResourceBroker(limits: .init(cpuScratchBytes: bytes))
        XCTAssertTrue(limited(mesh, kind, weights.map { 1 - $0 }, cap: cap, broker: fits, inverted: true).isValid)
    }

    func testLimitedBevelIgnoresNarrowUnselectedCube() throws {
        let big = MeshHandle.cube(size: SIMD3(repeating: 2)), tiny = MeshHandle.cube(size: SIMD3(repeating: 0.1))
        let pair = try big.join(secondary: tiny, secondaryToPrimary: Transform(translation: [5, 0, 0]).matrix).get().mesh
        let weights: [Float] = pair.vertices.map { $0.position.x < 2 ? 1 : 0 }
        let bevel = ModifierKind.bevel(width: 0.2, segments: 2, filter: .all, angleDegrees: 30)
        let expected = try pair.applyBevel(width: 0.2, segments: 2, filter: .all, angleDegrees: 30, shape: .init(), within: weights).get().mesh
        XCTAssertEqual(expected.triangleCount, 104)
        XCTAssertEqual(Set(points(expected).filter { $0.x > 2 }), Set(points(pair).filter { $0.x > 2 }))
        checkLimited(pair, bevel, weights, expected: expected)
        let broker = ResourceBroker()
        let narrow = limited(pair, bevel, weights, cap: 1000, broker: broker, inverted: true)
        XCTAssertEqual(narrow.allDiagnostics.first?.code, "MOD_STAGE_7")
        XCTAssertTrue(limited(pair, bevel, weights, cap: 1000, broker: broker).isValid)
        let all = limited(pair, bevel, Array(repeating: 1, count: pair.vertexCount), cap: 1000)
        XCTAssertEqual(all.allDiagnostics.first?.code, "MOD_STAGE_7")
    }

    private func stripOfTenQuads() throws -> MeshHandle {
        let rows = (0...10).flatMap { i in [SIMD3(Double(i), 0, 0), SIMD3(Double(i), 0, 1)] }
        var corners: [UInt32] = []
        for i in 0..<10 {
            let a = UInt32(2 * i)
            corners += [a, a + 1, a + 3, a + 2]
        }
        return try MeshHandle.buildFromRaw(positions: rows, faceCornerCounts: Array(repeating: 4, count: 10), faceVertexIndices: corners).get().mesh
    }

    func testLimitedSolidifyCountsNeighborsAndTaperedRims() throws {
        let strip = try stripOfTenQuads()
        let solid = ModifierKind.solidify(thickness: 0.2, offset: 0, createRim: true)
        // Weighting all vertices of a quad also reaches faces sharing those vertices.
        for (columns, count) in [(0...0, 26), (0...1, 32), (4...5, 34)] {
            let weights: [Float] = strip.vertices.map { columns.contains(Int($0.position.x)) ? 1 : 0 }
            let expected = try strip.applySolidify(thickness: 0.2, offset: 0, createRim: true, within: weights).get().mesh
            XCTAssertEqual(expected.triangleCount, count)
            XCTAssertEqual(limited(strip, solid, weights, cap: 40).triangleCount, count)
            checkLimited(strip, solid, weights, expected: expected)
        }
        let all = [Float](repeating: 1, count: strip.vertexCount)
        XCTAssertEqual(limited(strip, solid, all, cap: 40).allDiagnostics.first?.code, "MOD_PREFLIGHT_6")
        XCTAssertEqual(limited(strip, solid, all, cap: 84).triangleCount, 84)
    }

    func testSolidifyBelowAndAtThresholdKeepsIdentityAndValidatesSettings() throws {
        let strip = try stripOfTenQuads()
        let solid = ModifierKind.solidify(thickness: 0.2, offset: 0, createRim: true)
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        let threshold: Float = 1e-4
        for value in [0, threshold.nextDown, threshold] {
            let weights = strip.vertices.map { $0.position.x == 0 ? value : 0 }
            let plan = strip.preflightSolidify(createRim: true, within: weights, maxTriangles: 20)
            XCTAssertTrue(plan.isAcceptable)
            XCTAssertEqual(plan.estimatedBytes, 0)
            XCTAssertEqual(plan.estimatedFaces, 10)
            let native = try strip.applySolidify(thickness: 0.2, offset: 0, createRim: true, within: weights).get().mesh
            XCTAssertEqual(native.rawRef, strip.rawRef)
            XCTAssertEqual(native.corners.map(\.id), strip.corners.map(\.id))
            XCTAssertEqual(native.nextElementID, strip.nextElementID)
            let output = limited(strip, solid, weights, cap: 20, broker: broker)
            XCTAssertTrue(output.isValid && output.mesh === strip)
            for (kind, code) in [(ModifierKind.solidify(thickness: 0, offset: 0, createRim: true), "MOD_SOLIDIFY_INVALID_THICKNESS"),
                                 (.solidify(thickness: 0.2, offset: .nan, createRim: true), "MOD_SOLIDIFY_INVALID_OFFSET")] {
                XCTAssertEqual(limited(strip, kind, weights, cap: 20, broker: broker).allDiagnostics.first?.code, code)
            }
        }
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, 0)
        let above = strip.vertices.map { $0.position.x == 0 ? threshold.nextUp : 0 }
        XCTAssertEqual(limited(strip, solid, above, cap: 26).triangleCount, 26)
    }

    private func checkSolidifyScratch(_ mesh: MeshHandle, _ weights: [Float], triangles: Int) throws {
        let solid = ModifierKind.solidify(thickness: 0.2, offset: 0, createRim: true)
        let expected = try mesh.applySolidify(thickness: 0.2, offset: 0, createRim: true, within: weights).get().mesh
        XCTAssertEqual(expected.triangleCount, triangles)
        let plan = mesh.preflightSolidify(createRim: true, within: weights, maxTriangles: UInt64(triangles))
        let bytes = Int(plan.estimatedBytes)
        XCTAssertGreaterThan(bytes, 0)
        let tight = ResourceBroker(limits: .init(cpuScratchBytes: bytes - 1))
        let refused = limited(mesh, solid, weights, cap: triangles, broker: tight)
        XCTAssertEqual(refused.allDiagnostics.first?.code, "MODIFIER_RESOURCE_LIMIT")
        XCTAssertEqual(refused.allDiagnostics.first?.rawDetails, "estimatedScratchBytes=\(bytes)")
        XCTAssertEqual(tight.snapshot.highWater.cpuScratchBytes, 0)
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: bytes))
        let denied = limited(mesh, solid, weights, cap: triangles - 1, broker: broker)
        XCTAssertEqual(denied.allDiagnostics.first?.code, "MOD_PREFLIGHT_6")
        XCTAssertTrue(denied.allDiagnostics.first?.rawDetails?.contains("estBytes=\(bytes),") == true)
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, 0)
        let output = limited(mesh, solid, weights, cap: triangles, broker: broker)
        XCTAssertTrue(output.isValid)
        XCTAssertEqual(output.mesh.contentHashHex, expected.contentHashHex)
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, bytes)
    }

    func testSolidifyScratchTracksNearFullAndSparseSurfaces() throws {
        let strip = try stripOfTenQuads()
        var near = [Float](repeating: 1, count: strip.vertexCount)
        near[0] = 0.99
        try checkSolidifyScratch(strip, near, triangles: 84)
        let end: [Float] = strip.vertices.map { $0.position.x <= 1 ? 1 : 0 }
        try checkSolidifyScratch(strip, end, triangles: 32)
        let whole = strip.preflightSolidify(createRim: true).estimatedBytes
        XCTAssertLessThan(strip.preflightSolidify(createRim: true, within: end, maxTriangles: 84).estimatedBytes, whole)
        XCTAssertGreaterThan(strip.preflightSolidify(createRim: true, within: near, maxTriangles: 84).estimatedBytes, whole)

        var points = [SIMD3<Double>](), corners = [UInt32]()
        for x in 0...20 {
            for z in 0...20 {
                points.append([Double(x), 0, Double(z)])
                guard x < 20, z < 20 else { continue }
                let a = UInt32(x * 21 + z)
                corners += [a, a + 1, a + 22, a, a + 22, a + 21]
            }
        }
        let grid = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3, count: 800),
                                               faceVertexIndices: corners).get().mesh
        var sparse = [Float](repeating: 0, count: grid.vertexCount)
        sparse[220] = 1
        let plan = grid.preflightSolidify(createRim: true, within: sparse, maxTriangles: 806)
        XCTAssertEqual(plan.estimatedFaces, 806)
        XCTAssertLessThan(plan.estimatedBytes, grid.preflightSolidify(createRim: true).estimatedBytes)
        try checkSolidifyScratch(grid, sparse, triangles: 806)
    }

    func testSolidifyPinchedRimReleasesScratchAndRecovers() throws {
        let strip = try stripOfTenQuads()
        let solid = ModifierKind.solidify(thickness: 0.2, offset: 0, createRim: true)
        var weights = [Float](repeating: 0, count: strip.vertexCount)
        weights[0] = 1
        let broker = ResourceBroker()
        let rejected = limited(strip, solid, weights, cap: 40, broker: broker)
        XCTAssertEqual(rejected.allDiagnostics.first?.code, "MOD_STAGE_2")
        XCTAssertTrue(rejected.allDiagnostics.first?.message.contains("single vertex") == true)
        let open = ModifierKind.solidify(thickness: 0.2, offset: 0, createRim: false)
        XCTAssertEqual(limited(strip, open, weights, cap: 40, broker: broker).triangleCount, 22)
        weights[1] = 1
        XCTAssertEqual(limited(strip, solid, weights, cap: 40, broker: broker).triangleCount, 26)
    }

    func testSolidifyFoldRepairReservesOnlyWhileCandidateIsLive() throws {
        let cube = MeshHandle.cube(size: SIMD3(repeating: 2))
        let weights: [Float] = [0.25, 0.25, 0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
        let solid = ModifierKind.solidify(thickness: 16, offset: 0, createRim: true)
        let base = Int(cube.preflightSolidify(createRim: true, within: weights, maxTriangles: 24).estimatedBytes)
        let broker = ResourceBroker()
        let repaired = limited(cube, solid, weights, cap: 24, broker: broker)
        XCTAssertTrue(repaired.isValid)
        XCTAssertEqual(repaired.mesh.faceCount, 14) // Two folded inner quads split.
        let peak = broker.snapshot.highWater.cpuScratchBytes
        XCTAssertGreaterThan(peak, base)
        let tight = ResourceBroker(limits: .init(cpuScratchBytes: peak - 1))
        let denied = limited(cube, solid, weights, cap: 24, broker: tight)
        XCTAssertEqual(denied.allDiagnostics.first?.code, "MODIFIER_RESOURCE_LIMIT")
        XCTAssertEqual(denied.allDiagnostics.first?.rawDetails, "estimatedScratchBytes=\(peak)")
        XCTAssertTrue(denied.allDiagnostics.first?.message.contains("fold repair") == true)
        XCTAssertEqual(tight.snapshot.highWater.cpuScratchBytes, base)
        let exact = ResourceBroker(limits: .init(cpuScratchBytes: peak))
        XCTAssertEqual(limited(cube, solid, weights, cap: 24, broker: exact).mesh.contentHashHex, repaired.mesh.contentHashHex)
    }

    func testLimitedTopologyKeepsPrefixAndRecoversAfterBudgetFailure() throws {
        let plane = MeshHandle.plane()
        let copies = ModifierSpec(kind: .array(count: 2, offset: [5, 0, 0], rotationDegrees: .zero, scale: .one))
        let solid = ModifierSpec(kind: .solidify(thickness: 0.2, offset: 0, createRim: true),
                                 reach: .init(.height(.init(axis: .x, from: 3, to: 3))))
        let broker = ResourceBroker()
        func run(_ cap: Int) -> EvaluatedStackResult {
            ModifierStackEvaluator.evaluate(baseMesh: plane, modifiers: [copies, solid], maxTriangles: cap, resourceBroker: broker)
        }
        let failed = run(13)
        XCTAssertFalse(failed.isValid)
        XCTAssertEqual(failed.firstFailingModifierID, solid.id)
        XCTAssertEqual(failed.triangleCount, 4)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        let recovered = run(14)
        XCTAssertTrue(recovered.isValid, "\(recovered.allDiagnostics)")
        XCTAssertEqual(recovered.triangleCount, 14)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    func testLimitedBevelThresholdsMatchKernelSelection() throws {
        let cube = MeshHandle.cube()
        for points in [false, true] {
            let shape = BevelShape(points: points)
            let kind = ModifierKind.bevel(width: 0.1, segments: 2, filter: .all, angleDegrees: 30, shape: shape)
            let threshold: Float = points ? 0.5 : 0.02
            for weight in [threshold.nextDown, threshold] {
                let weights = Array(repeating: weight, count: cube.vertexCount)
                let native = try cube.applyBevel(width: 0.1, segments: 2, filter: .all, angleDegrees: 30,
                                                shape: shape, within: weights).get().mesh
                let output = limited(cube, kind, weights, cap: weight < threshold ? cube.triangleCount : 1000)
                XCTAssertTrue(output.isValid)
                XCTAssertEqual(output.mesh.contentHashHex, native.contentHashHex)
                XCTAssertEqual(output.triangleCount > cube.triangleCount, weight >= threshold)
            }
        }
    }

    func testLimitedTopologyValidatesBeforeNarrowingAndSkipsEmptyAreas() {
        let cube = MeshHandle.cube()
        let partial: [Float] = cube.vertices.map { $0.position.x > 0 ? 1 : 0 }
        let invalid: [(ModifierKind, String)] = [
            (.bevel(width: 0, segments: 2, filter: .all, angleDegrees: 30), "MOD_BEVEL_INVALID_WIDTH"),
            (.bevel(width: 0.2, segments: -1, filter: .all, angleDegrees: 30), "MOD_BEVEL_INVALID_SEGMENTS"),
            (.bevel(width: 0.2, segments: 33, filter: .all, angleDegrees: 30), "MOD_BEVEL_INVALID_SEGMENTS"),
            (.bevel(width: 0.2, segments: 2, filter: .all, angleDegrees: .infinity), "MOD_BEVEL_INVALID_ANGLE"),
            (.bevel(width: 0.2, segments: 2, filter: .all, angleDegrees: 30, shape: .init(profile: 2)), "MOD_BEVEL_INVALID_PROFILE"),
            (.solidify(thickness: 0, offset: 0, createRim: true), "MOD_SOLIDIFY_INVALID_THICKNESS"),
            (.solidify(thickness: 0.2, offset: .nan, createRim: true), "MOD_SOLIDIFY_INVALID_OFFSET")
        ]
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        for (kind, code) in invalid {
            XCTAssertEqual(limited(cube, kind, partial, cap: 1000, broker: broker).allDiagnostics.first?.code, code)
        }
        for kind in [ModifierKind.bevel(width: 0.1, segments: 2, filter: .all, angleDegrees: 30),
                     .solidify(thickness: 0.1, offset: 0, createRim: true)] {
            let empty = limited(cube, kind, Array(repeating: 0, count: cube.vertexCount), cap: 12, broker: broker)
            XCTAssertTrue(empty.isValid && empty.mesh === cube)
            XCTAssertEqual(limited(cube, kind, partial, cap: 1000, broker: broker).allDiagnostics.first?.code, "MODIFIER_RESOURCE_LIMIT")
        }
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, 0)
    }
}

extension ModifierLimitTests {
    func testSelectedPointBevelOnUnitCubeCorners() throws {
        let mesh = MeshHandle.cube(size: .one)
        let shape = BevelShape(points: true)
        for count in [1, 2, 4] {
            // Start at the minimum XYZ corner, then select its edge and its face.
            let weights: [Float] = mesh.vertices.map { vertex in
                let p = vertex.position
                return p.x < 0 && (count == 4 || p.y < 0) && (count >= 2 || p.z < 0) ? 0.875 : 0
            }
            XCTAssertEqual(weights.filter { $0 > 0 }.count, count)
            for (segments, perCorner) in [(1, 4), (2, 12), (4, 48)] {
                let bevel = ModifierKind.bevel(width: 0.07, segments: segments, filter: .all, angleDegrees: 30, shape: shape)
                let native = try mesh.applyBevel(width: 0.07, segments: UInt32(segments), filter: .all,
                                                 angleDegrees: 30, shape: shape, within: weights).get().mesh
                XCTAssertEqual(native.triangleCount, 12 + count * perCorner, "corners=\(count), segments=\(segments)")
                checkLimited(mesh, bevel, weights, expected: native)
            }
        }
    }

    func testSelectedPointBevelBudgetsCuboidPatches() throws {
        try checkCuboidPatches(.smooth, [(1, 4), (2, 12), (3, 36), (4, 48), (5, 90)])
    }

    func testSelectedFlatPointBevelBudgetsOnePolygonPerCorner() throws {
        try checkCuboidPatches(.flat, [(1, 4), (2, 10), (3, 16), (4, 22), (5, 28), (8, 46), (32, 190)])
    }

    private func checkCuboidPatches(_ corner: MeshBevelCorner, _ counts: [(Int, Int)]) throws {
        let mesh = MeshHandle.cube(size: [1.37, 0.89, 2.04])
        let weights: [Float] = [0.875, 0.75, 0.25, 0.625, 0.125, 0.5, 0, 0.375]
        let original = mesh.contentHashHex
        let shape = BevelShape(points: true, corner: corner)
        // Half weight is active in either direction, giving four points or five.
        for inverted in [false, true] {
            let selected = inverted ? 5 : 4
            let effective = inverted ? weights.map { 1 - $0 } : weights
            for (segments, perPoint) in counts {
                let cap = 12 + selected * perPoint
                let bevel = ModifierKind.bevel(width: 0.075, segments: segments, filter: .all, angleDegrees: 30, shape: shape)
                let native = try mesh.applyBevel(width: 0.075, segments: UInt32(segments), filter: .all,
                                                 angleDegrees: 30, shape: shape, within: effective).get().mesh
                XCTAssertEqual(native.triangleCount, cap)
                let plan = mesh.preflightBevel(segments: UInt32(segments), filter: .all, angleDegrees: 30, shape: shape,
                                               within: effective, maxTriangles: UInt64(cap))
                XCTAssertEqual(plan.estimatedTriangles, UInt64(cap), "segments=\(segments), inverted=\(inverted)")
                XCTAssertTrue(plan.isAcceptable)
                let legacy = pg_modifier_preflight_bevel_within(mesh.rawRef, PG_DOMAIN_VERTEX, UInt32(segments),
                    PG_BEVEL_FILTER_ALL, .pi / 6, effective, effective.count, UInt64(cap))
                XCTAssertEqual(legacy.estimatedBytes, plan.estimatedBytes)
                if corner == .flat && segments > 1 {
                    XCTAssertEqual(legacy.status, PG_ERR_LIMIT_EXCEEDED)
                } else {
                    XCTAssertEqual(legacy.estimatedTriangles, plan.estimatedTriangles)
                }
                // Preserve the previous capacity for two triangular grids per incident face.
                let growth = UInt64(selected * 6 * segments * segments)
                XCTAssertEqual(plan.estimatedVertices, 8 + growth)
                XCTAssertEqual(plan.estimatedFaces, 6 + growth)
                let peak = mesh.estimatedMemoryBytes + Int(plan.estimatedBytes)
                let broker = ResourceBroker(limits: .init(cpuScratchBytes: peak))
                let denied = limited(mesh, bevel, weights, cap: cap - 1, broker: broker, inverted: inverted)
                XCTAssertEqual(denied.allDiagnostics.first?.code, "MOD_PREFLIGHT_6")
                XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, mesh.estimatedMemoryBytes)
                let exact = limited(mesh, bevel, weights, cap: cap, broker: broker, inverted: inverted)
                XCTAssertTrue(exact.isValid, "\(exact.allDiagnostics)")
                XCTAssertEqual(exact.triangleCount, cap)
                XCTAssertEqual(exact.mesh.contentHashHex, native.contentHashHex)
                XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, peak)

                let short = ResourceBroker(limits: .init(cpuScratchBytes: peak - 1))
                let refused = limited(mesh, bevel, weights, cap: cap, broker: short, inverted: inverted)
                XCTAssertEqual(refused.allDiagnostics.first?.code, "MODIFIER_RESOURCE_LIMIT")
                XCTAssertEqual(short.snapshot.highWater.cpuScratchBytes, mesh.estimatedMemoryBytes)
                XCTAssertEqual(mesh.contentHashHex, original)
            }
        }
    }

    func testSelectedPointBevelCountsTheBorderGapAndClosedPatch() throws {
        let bevel = ModifierKind.bevel(width: 0.075, segments: 3, filter: .all, angleDegrees: 30, shape: .init(points: true))
        // The selected origin lies on a straight border, on a turning border, or inside a four-face fan.
        let cases: [([SIMD3<Double>], [UInt32], Int)] = [
            ([[1,0,0], [0,0,-1], [-1,0,0]], [0,1,2, 0,2,3], 13),
            ([[1,0,0], [1,0,-1], [0,0,-1]], [0,1,2, 0,2,3], 7),
            ([[1,0,0], [0,0,-1], [-1,0,0], [0,0,1]], [0,1,2, 0,2,3, 0,3,4, 0,4,1], 52)
        ]
        for (rim, indices, cap) in cases {
            let mesh = try MeshHandle.buildFromRaw(positions: [.zero] + rim,
                faceCornerCounts: Array(repeating: 3, count: indices.count / 3), faceVertexIndices: indices).get().mesh
            let weights: [Float] = [0.5] + Array(repeating: 0, count: rim.count)
            let native = try mesh.applyBevel(width: 0.075, segments: 3, filter: .all, angleDegrees: 30,
                                             shape: .init(points: true), within: weights).get().mesh
            XCTAssertEqual(native.triangleCount, cap)
            checkLimited(mesh, bevel, weights, expected: native)
        }
    }

    func testSelectedFlatPointBevelChecksTheActualFallbackPatch() throws {
        // The four arcs would close with a single octagon, but it folds on this uneven fan.
        let mesh = try MeshHandle.buildFromRaw(positions: [.zero, [1,-1,3], [-1,-1,3], [-2,3,-2], [1,-3,-3]],
            faceCornerCounts: [3,3,3,3], faceVertexIndices: [0,1,2, 0,2,3, 0,3,4, 0,4,1]).get().mesh
        let weights: [Float] = [0.5, 0, 0, 0, 0]
        let shape = BevelShape(points: true, corner: .flat)
        let kind = ModifierKind.bevel(width: 0.075, segments: 2, filter: .all, angleDegrees: 30, shape: shape)
        let plan = mesh.preflightBevel(segments: 2, filter: .all, angleDegrees: 30, shape: shape, within: weights, maxTriangles: 18)
        XCTAssertEqual(plan.estimatedTriangles, 18)
        XCTAssertTrue(plan.isAcceptable)
        let broker = ResourceBroker()
        let denied = limited(mesh, kind, weights, cap: 19, broker: broker)
        XCTAssertEqual(denied.allDiagnostics.first?.code, "MOD_PREFLIGHT_6")
        XCTAssertEqual(denied.allDiagnostics.first?.rawDetails, "triangles=20, limit=19")
        XCTAssertEqual(broker.snapshot.highWater.cpuScratchBytes, mesh.estimatedMemoryBytes + Int(plan.estimatedBytes))
        let exact = limited(mesh, kind, weights, cap: 20, broker: broker)
        XCTAssertTrue(exact.isValid, "\(exact.allDiagnostics)")
        XCTAssertEqual(exact.triangleCount, 20)
    }

    func testSelectedPointBevelStillRejectsALargerAlternatePatch() throws {
        // The estimate assumes the default round patch. A hollow profile can build
        // triangular grids instead of rings, so publication must check the result.
        let mesh = MeshHandle.cube(size: [1.37, 0.89, 2.04])
        let weights: [Float] = [0.875, 0.75, 0.25, 0.625, 0.125, 0.5, 0, 0.375]
        let shape = BevelShape(points: true, profile: 0.2)
        let bevel = ModifierKind.bevel(width: 0.075, segments: 2, filter: .all, angleDegrees: 30, shape: shape)
        let native = try mesh.applyBevel(width: 0.075, segments: 2, filter: .all, angleDegrees: 30,
                                         shape: shape, within: weights).get().mesh
        XCTAssertEqual(native.triangleCount, 84)
        let broker = ResourceBroker()
        let denied = limited(mesh, bevel, weights, cap: 83, broker: broker)
        XCTAssertEqual(denied.allDiagnostics.first?.code, "MOD_PREFLIGHT_6")
        XCTAssertGreaterThan(broker.snapshot.highWater.cpuScratchBytes, mesh.estimatedMemoryBytes)
        let exact = limited(mesh, bevel, weights, cap: 84, broker: broker)
        XCTAssertTrue(exact.isValid, "\(exact.allDiagnostics)")
        XCTAssertEqual(exact.mesh.contentHashHex, native.contentHashHex)
    }
}
