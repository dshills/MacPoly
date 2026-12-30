import XCTest
import PolyCore
import simd
@testable import PolyEvaluation

final class DeformationCacheTests: XCTestCase {
    func testLastVertexLayersAndModifierInvalidateAtSameRevision() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = MeshHandle.plane(id: data.meshID, width: 8, depth: 8, segX: 32, segZ: 16)
        let last = try XCTUnwrap(mesh.vertices.last?.id)
        data.shapeKeys = [ShapeKey(name: "Tail", weight: 0.5, vertexDeltas: [last: SIMD3(0.05, 0, 0)])]
        let evaluator = SceneEvaluator(mode: .differential)
        func packet(_ source: MeshHandle) throws -> EvaluatedRenderMesh {
            scene.meshes[data.meshID] = source
            scene.objects[id]?.kind = .mesh(data)
            let result = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
            XCTAssertFalse(result.hasBlockingErrors)
            XCTAssertEqual(result.stats.replayDifferences, [])
            let instance = try XCTUnwrap(result.instances.first { $0.objectID == id })
            let evaluated = try XCTUnwrap(result.meshes[instance.contentKey])
            XCTAssertEqual(evaluated.evaluatedMeshHash, evaluated.meshHandle.contentHashHex)
            XCTAssertFalse(evaluated.canonicalContentKey.contains(EvaluatedRenderMesh.positionNamespace))
            return evaluated
        }
        let first = try packet(mesh)
        XCTAssertTrue(first.renderCacheKey.hasPrefix(EvaluatedRenderMesh.positionNamespace))
        XCTAssertEqual(first.canonicalContentKey,
                       ModifierStackEvaluator.contentKey(baseMesh: first.meshHandle, modifiers: [], quality: .full)
                       + ":limit=" + String(ModifierStackEvaluator.defaultMaxTriangles))
        let again = try packet(mesh)
        XCTAssertTrue(first.displayMesh === again.displayMesh)
        data.shapeKeys[0].weight = 0.8
        let second = try packet(mesh)
        XCTAssertNotEqual(first.renderCacheKey, second.renderCacheKey)
        XCTAssertNotEqual(first.evaluatedMeshHash, second.evaluatedMeshHash)
        let layer = try mesh.addingUVLayer(name: "Shift", coordinates:
            Array(repeating: SIMD2<Float>(0.7, 0.2), count: mesh.cornerCount)).settingRenderUVLayer(1)
        let third = try packet(layer)
        XCTAssertNotEqual(second.renderCacheKey, third.renderCacheKey)
        XCTAssertEqual(third.displayMesh.vertices[0].uv.x, 0.7)
        let recolored = try layer.addingColorLayer(name: "Paint")
        let fourth = try packet(recolored)
        XCTAssertNotEqual(third.renderCacheKey, fourth.renderCacheKey)
        data.modifiers = [.init(kind: .array(count: 2, offset: SIMD3(10, 0, 0),
                                            rotationDegrees: .zero, scale: SIMD3(repeating: 1)))]
        let stacked = try packet(mesh)
        XCTAssertEqual(stacked.renderCacheKey, EvaluatedRenderMesh.stackNamespace + stacked.contentKey)
        XCTAssertEqual(stacked.meshHandle.vertexCount, mesh.vertexCount * 2)
        XCTAssertTrue(try packet(mesh).displayMesh === stacked.displayMesh)
        data.shapeKeys[0].weight = 0.4
        let bent = try packet(mesh)
        XCTAssertNotEqual(stacked.renderCacheKey, bent.renderCacheKey)
        XCTAssertNotEqual(stacked.evaluatedMeshHash, bent.evaluatedMeshHash)
        data.modifiers.append(.init(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)))
        let refined = try packet(mesh)
        XCTAssertNotEqual(bent.renderCacheKey, refined.renderCacheKey)
        XCTAssertEqual(refined.triangleCount, bent.triangleCount * 4)
        XCTAssertNotEqual(try packet(layer).renderCacheKey, refined.renderCacheKey)
        data.shapeKeys[0].weight = 0.8
        data.modifiers = []
        XCTAssertEqual(try packet(mesh).renderCacheKey, second.renderCacheKey)
    }

    /// A face folded over itself needs triangles. The split is made once, and the picture is the same as without the cache.
    func testFoldedQuadsKeepOneSplitAndTheSameResult() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = MeshHandle.cube(id: data.meshID, size: [2, 2, 2]), corner = try XCTUnwrap(mesh.vertices.last)
        let across = SIMD3(-3 * corner.position.x, -corner.position.y, 0)
        scene.meshes[data.meshID] = mesh
        let evaluator = SceneEvaluator(mode: .differential)
        var keys = Set<String>()
        for weight in [0.95, 1] {
            data.shapeKeys = [ShapeKey(name: "Bend", weight: weight, vertexDeltas: [corner.id: across])]
            scene.objects[id]?.kind = .mesh(data)
            let result = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
            XCTAssertFalse(result.hasBlockingErrors)
            XCTAssertEqual(result.stats.replayDifferences, [])
            let shown = try XCTUnwrap(result.instances.first { $0.objectID == id }.flatMap { result.meshes[$0.contentKey] })
            XCTAssertTrue(shown.renderCacheKey.hasPrefix(EvaluatedRenderMesh.positionNamespace))
            keys.insert(shown.renderCacheKey)
            let fresh = SkinningEvaluator.deformMesh(baseMesh: mesh.clone(), meshWorldMatrix: matrix_identity_double4x4, shapeKeys: data.shapeKeys,
                                                     skinBinding: nil, evaluatedSkeleton: nil, pose: .init())
            XCTAssertEqual(shown.meshHandle.contentHashHex, fresh.contentHashHex)
            XCTAssertEqual(shown.meshHandle.faces.count, 12)
        }
        XCTAssertEqual(keys.count, 2)
        XCTAssertTrue(try XCTUnwrap(mesh.splitForBending()) === mesh.splitForBending())
        XCTAssertNil(try XCTUnwrap(mesh.splitForBending()).splitForBending(), "Triangles need no split.")
    }

    /// A pose that folds a face is shown in triangles. The lines of the selection still show the faces that the model has.
    func testLinesShowTheRealFacesInEveryPose() throws {
        func lines(_ mesh: MeshHandle) throws -> Set<Set<UInt64>> {
            let shown = try mesh.triangulateDisplay().get().displayMesh, ids = shown.vertices.map(\.vertexID), ends = Array(shown.wireIndices)
            return Set(stride(from: 0, to: ends.count, by: 2).map { [ids[Int(ends[$0])], ids[Int(ends[$0 + 1])]] })
        }
        let mesh = MeshHandle.cube(size: [1, 1, 1]), real = try lines(mesh), split = try XCTUnwrap(mesh.splitForBending())
        XCTAssertEqual(real.count, 12)
        XCTAssertEqual(split.faces.count, 12)
        XCTAssertEqual(try lines(split), real)
        let moved = try XCTUnwrap(split.deformed(to: split.vertices.map { SIMD3<Double>(pgVec3d: $0.position) * [1, 1.5, 1] }))
        XCTAssertEqual(try lines(moved), real)
        // Somebody who works on triangles sees all their edges, also on a copy of the split.
        XCTAssertEqual(try lines(try mesh.commitTriangulate().get().mesh).count, 18)
        XCTAssertEqual(try lines(moved.clone()).count, 18)
    }

    /// The quick check accepts and refuses exactly what full validation does, from mild bends to folded faces.
    func testDeformedPositionsAgreeWithFullValidation() throws {
        var state: UInt64 = 7
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 40) / Double(1 << 24) * 2 - 1
        }
        let pentagons = try MeshHandle.buildFromRaw(positions: [[0, 0, 0], [2, 0, 0], [2.5, 0, 1.5], [1, 0, 2.5], [-0.5, 0, 1.5], [1, 0, -2]],
            faceCornerCounts: [5, 3], faceVertexIndices: [4, 3, 2, 1, 0, 0, 1, 5]).get().mesh
        var accepted = 0, refused = 0
        for mesh in [MeshHandle.uvSphere(radius: 1, segments: 12, rings: 8), .cube(size: [1, 1, 1]), .plane(width: 2, depth: 2, segX: 4, segZ: 4), pentagons] {
            let rest = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            for step in 0..<240 {
                let size = pow(10, -4 + 4.3 * Double(step) / 240)
                var moved = rest.map { $0 + SIMD3(random(), random(), random()) * size }
                if step % 20 == 19 { moved[0] = moved[1] }
                if step % 80 == 79 { moved[2].y = .nan }
                let quick = mesh.deformed(to: moved)
                switch mesh.clone().rebuildingWithPositions(moved) {
                case .success(let full):
                    accepted += 1
                    XCTAssertEqual(quick?.contentHashHex, full.contentHashHex, "\(step)")
                    XCTAssertEqual(quick?.validate().isValid, true)
                case .failure:
                    refused += 1
                    XCTAssertNil(quick, "\(step)")
                }
            }
        }
        XCTAssertGreaterThan(accepted, 200)
        XCTAssertGreaterThan(refused, 100)
        XCTAssertNil(MeshHandle.cube(size: [1, 1, 1]).deformed(to: []))
    }

    /// Large meshes are checked and bent in slices. The answers must be those of full validation, and the positions those of one loop.
    func testLargeMeshesBendInSlicesWithTheSameBits() throws {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 160, rings: 80)
        XCTAssertGreaterThan(mesh.vertexCount, 8192)
        let rest = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }, last = rest.count - 1
        var gentle = rest.map { $0 + SIMD3(0.1 * $0.y * $0.y, 0, 0) }
        for broken in [nil, 0, last / 2, last] as [Int?] {
            if let broken {
                for value in [SIMD3(Double.nan, 0, 0), gentle[broken == 0 ? 1 : broken - 1]] {
                    var moved = gentle
                    moved[broken] = value
                    let full = try? mesh.clone().rebuildingWithPositions(moved).get()
                    XCTAssertEqual(mesh.deformed(to: moved)?.contentHashHex, full?.contentHashHex, "\(broken)")
                }
            } else {
                let full = try? mesh.clone().rebuildingWithPositions(gentle).get()
                XCTAssertEqual(mesh.deformed(to: gentle)?.contentHashHex, full?.contentHashHex)
            }
        }
        gentle = rest.map { $0 * 1.25 }
        XCTAssertEqual(try XCTUnwrap(mesh.deformed(to: gentle)).contentHashHex, try mesh.clone().rebuildingWithPositions(gentle).get().contentHashHex)

        for dual in [false, true] {
            var (scene, rig, id) = try skinned(mesh, dual: dual)
            let binding = try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding)
            @Sendable func move(_ point: SIMD3<Double>, _ influence: VertexSkinInfluence) -> SIMD3<Double> {
                point * Double(influence.weights.x) + SIMD3(0.1, 1 / 3, 0.7) * Double(influence.weights.y)
            }
            var one = rest, many = rest
            SkinningEvaluator.bend(&one, mesh.vertices, binding, slices: 1) { move($0, $1) }
            SkinningEvaluator.bend(&many, mesh.vertices, binding) { move($0, $1) }
            XCTAssertEqual(one, many)
            XCTAssertNotEqual(one, rest)

            var bent = rig.joints[1].restLocalTransform
            bent.rotation = Quatd(axis: [0, 0, 1], angleDegrees: 25)
            rig.poseOverrides[rig.joints[1].id] = bent
            scene.skeletons[rig.id] = rig
            let shown = try hash(SceneEvaluator(mode: .differential).evaluate(snapshot: scene, frame: 0), id)
            scene.meshes[mesh.meshID]!.prepareForBending()
            XCTAssertEqual(try hash(SceneEvaluator().evaluate(snapshot: scene, frame: 0), id), shown)
            XCTAssertNotEqual(shown, mesh.contentHashHex)
        }
    }

    /// Preparing in the background changes no result and leaves nothing for the first step to make.
    func testPreparedBendingMakesTheSplitOnceAcrossThreads() async throws {
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32), digest = mesh.contentHashHex
        let (scene, rig, id) = try skinned(mesh, dual: false)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { SceneEvaluator.prepareBending(scene, skeletonID: rig.id) } }
        }
        let splits = await withTaskGroup(of: ObjectIdentifier?.self) { group in
            for _ in 0..<8 { group.addTask { mesh.splitForBending().map { ObjectIdentifier($0) } } }
            return await group.reduce(into: Set<ObjectIdentifier?>()) { $0.insert($1) }
        }
        XCTAssertEqual(splits.count, 1)
        XCTAssertNotNil(splits.first!)
        XCTAssertEqual(mesh.contentHashHex, digest)
        XCTAssertNotNil(scene.objects[id])
        let other = MeshHandle.uvSphere(radius: 1, segments: 8, rings: 6)
        SceneEvaluator.prepareBending(try skinned(other, dual: false).0, skeletonID: SkeletonID())
    }

    private func hash(_ packet: RenderPacket, _ id: ObjectID) throws -> String {
        XCTAssertFalse(packet.hasBlockingErrors)
        XCTAssertEqual(packet.stats.replayDifferences, [])
        return try XCTUnwrap(packet.instances.first { $0.objectID == id }.flatMap { packet.meshes[$0.contentKey] }).meshHandle.contentHashHex
    }

    private func skinned(_ mesh: MeshHandle, dual: Bool) throws -> (DocumentSnapshot, SkeletonResource, ObjectID) {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let rig = SkeletonResource.makeTwoBoneRig(origin: [0, -1, 0])
        data.meshID = mesh.meshID
        data.skinBinding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: scene.worldMatrix(objectID: id), skeleton: rig, useDualQuaternion: dual)
        scene.meshes[mesh.meshID] = mesh
        scene.skeletons[rig.id] = rig
        scene.objects[id]?.kind = .mesh(data)
        return (scene, rig, id)
    }

    func testReplicaStackDefersOnlyTheOutputDigestAndInvalidatesAtConstantRevision() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = MeshHandle.plane(id: data.meshID, width: 2, depth: 2, segX: 6, segZ: 4)
        let evaluator = SceneEvaluator(mode: .differential)
        func packet(_ base: MeshHandle, _ axis: Axis3D, _ count: Int) throws -> EvaluatedRenderMesh {
            scene.meshes[data.meshID] = base
            data.modifiers = [
                .init(kind: .mirror(axis: axis, weldCenter: false, weldTolerance: 0.001, bisect: false)),
                .init(kind: .array(count: count, offset: SIMD3(3,0,0), rotationDegrees: .zero, scale: SIMD3(repeating: 1))),
                .init(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true, pinBoundaryCorners: false))
            ]
            scene.objects[id]?.kind = .mesh(data)
            let result = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
            XCTAssertFalse(result.hasBlockingErrors)
            XCTAssertEqual(result.stats.replayDifferences, [])
            let key = try XCTUnwrap(result.instances.first { $0.objectID == id }?.contentKey)
            let output = try XCTUnwrap(result.meshes[key])
            XCTAssertEqual(output.renderCacheKey, EvaluatedRenderMesh.stackNamespace + key)
            XCTAssertEqual(output.canonicalContentKey, key)
            XCTAssertEqual(output.evaluatedMeshHash, output.meshHandle.contentHashHex)
            return output
        }
        let first = try packet(mesh, .x, 2)
        let again = try packet(mesh, .x, 2)
        XCTAssertTrue(first.displayMesh === again.displayMesh)
        let edited = try packet(mesh, .z, 2)
        XCTAssertNotEqual(first.renderCacheKey, edited.renderCacheKey)
        XCTAssertNotEqual(first.evaluatedMeshHash, edited.evaluatedMeshHash)
        let more = try packet(mesh, .z, 4)
        XCTAssertEqual(edited.triangleCount * 2, more.triangleCount)
        let layer = try mesh.addingUVLayer(name: "Shift", coordinates:
            Array(repeating: SIMD2<Float>(0.7, 0.2), count: mesh.cornerCount)).settingRenderUVLayer(1)
        let uv = try packet(layer, .z, 4)
        XCTAssertNotEqual(more.renderCacheKey, uv.renderCacheKey)
        XCTAssertEqual(uv.displayMesh.vertices[0].uv.x, 0.7, accuracy: 1e-6)
    }

    func testUnweightedJointReusesSkinWhileParentEighthInfluenceAndCorrectivesInvalidate() throws {
        for dual in [false, true] {
            let mesh = MeshHandle.cube(size: [2, 2, 2])
            var (scene, rig, id) = try skinned(mesh, dual: dual)
            var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
            let evaluator = SceneEvaluator(mode: .differential)
            let reference = SceneEvaluator(mode: .reference)
            let root = rig.joints[0].id, tip = rig.joints[2].id
            func bind(_ influence: VertexSkinInfluence) {
                data.skinBinding?.vertexWeights = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, influence) })
            }
            func solve(hit: Bool, line: UInt = #line) throws -> String {
                scene.skeletons[rig.id] = rig
                scene.objects[id]?.kind = .mesh(data)
                let packet = evaluator.evaluate(snapshot: scene)
                XCTAssertFalse(packet.hasBlockingErrors, line: line)
                XCTAssertEqual(packet.stats.replayDifferences, [], line: line)
                XCTAssertEqual(packet.stats.deformationCacheHits, hit ? 1 : 0, line: line)
                XCTAssertEqual(packet.stats.deformationEvaluations, hit ? 0 : 1, line: line)
                func digest(_ p: RenderPacket) throws -> String {
                    let key = try XCTUnwrap(p.instances.first { $0.objectID == id }?.contentKey)
                    return try XCTUnwrap(p.meshes[key]?.meshHandle.contentHashHex)
                }
                let value = try digest(packet)
                XCTAssertEqual(value, try digest(reference.evaluate(snapshot: scene)), line: line)
                return value
            }
            let middle = VertexSkinInfluence(jointIndices: [1, 0, 0, 0])
            bind(middle)
            let first = try solve(hit: false)
            let turn = Quatd(axis: [0, 1, 0], angleDegrees: 30)
            rig.poseOverrides[tip] = Transform(translation: [0, 1, 0], rotation: turn)
            XCTAssertEqual(try solve(hit: true), first)
            rig.poseOverrides[root] = Transform(translation: [0, -1, 0], rotation: turn)
            let bent = try solve(hit: false)
            XCTAssertNotEqual(bent, first)
            rig.poseOverrides[tip] = nil
            XCTAssertEqual(try solve(hit: true), bent)

            // The eighth slot alone introduces a dependency on the tip.
            bind(VertexSkinInfluence(exactly: [1, 0, 0, 0, 0, 0, 0, 2], weights: [0.75, 0, 0, 0, 0, 0, 0, 0.25]))
            let weighted = try solve(hit: false)
            rig.poseOverrides[tip] = Transform(translation: [0, 1, 0], rotation: turn)
            XCTAssertNotEqual(try solve(hit: false), weighted)

            // A driver reads a joint even when no vertex is bound to it.
            bind(middle)
            let key = ShapeKey(name: "Tip bend", weight: 0, vertexDeltas: [mesh.vertices[0].id: [0, 0.1, 0]])
            data.shapeKeys = [key]
            rig.rigAuthoring = .init(correctives: [.init(shapeKeyID: key.id, jointID: tip, rotation: turn, falloffDegrees: 15)])
            let corrected = try solve(hit: false)
            rig.poseOverrides[tip] = nil
            XCTAssertNotEqual(try solve(hit: false), corrected)

            // Unknown indices and incomplete bindings keep full-pose checks.
            rig.rigAuthoring = nil
            data.shapeKeys = []
            bind(VertexSkinInfluence(jointIndices: [1, .max, 0, 0], weights: [0.75, 0.25, 0, 0]))
            let invalid = try solve(hit: false)
            rig.poseOverrides[tip] = Transform(translation: [0, 1, 0], rotation: turn)
            XCTAssertEqual(try solve(hit: false), invalid)
            bind(middle)
            data.skinBinding?.vertexWeights[mesh.vertices[0].id] = nil
            let incomplete = try solve(hit: false)
            rig.poseOverrides[tip] = nil
            XCTAssertEqual(try solve(hit: false), incomplete)
        }
    }

    func testJointChangesAndSkinWeightEditsUseFinalPositions() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var rig = SkeletonResource.makeTwoBoneRig(name: "Rig", origin: .zero, upperLength: 1, lowerLength: 1)
        let evaluator = SceneEvaluator(mode: .differential)
        func key(_ joint: UInt16, _ angle: Double) throws -> String {
            let weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map {
                ($0.id, VertexSkinInfluence(jointIndices: SIMD4(joint, 0, 0, 0), weights: SIMD4(1, 0, 0, 0)))
            })
            data.skinBinding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights)
            rig.poseOverrides[rig.joints[1].id] = Transform(translation: SIMD3(0, 1, 0),
                rotation: Quatd(axis: SIMD3(0, 1, 0), angleDegrees: angle))
            scene.skeletons[rig.id] = rig
            scene.objects[id]?.kind = .mesh(data)
            let result = evaluator.evaluate(snapshot: scene)
            XCTAssertTrue(result.stats.replayDifferences.isEmpty)
            XCTAssertFalse(result.hasBlockingErrors)
            let instance = try XCTUnwrap(result.instances.first { $0.objectID == id })
            let key = try XCTUnwrap(result.meshes[instance.contentKey]?.renderCacheKey)
            XCTAssertTrue(key.hasPrefix(EvaluatedRenderMesh.positionNamespace))
            return key
        }
        let first = try key(1, 10)
        let rotated = try key(1, 30)
        XCTAssertNotEqual(first, rotated)
        XCTAssertNotEqual(try key(0, 30), rotated)
        XCTAssertEqual(try key(1, 10), first)
    }
}
