import Foundation
import PolyCore
@testable import PolyEvaluation
import PolyGeometry
import simd
import XCTest

/// A pose folds a few of the many small faces that Subdivide makes, for example at a shoulder. The surface has to stay
/// whole then, in the same faces from frame to frame.
final class SubdivideFoldTests: XCTestCase {
    private struct Hero {
        var doc: DocumentSnapshot, id: ObjectID, base: MeshHandle, clip: AnimationClip
        var frames: ClosedRange<Int> { clip.startFrame...clip.endFrame }
    }

    private func hero(_ move: HumanMove, modifiers: [ModifierSpec] = []) throws -> Hero {
        var doc = DocumentSnapshot.makeEmpty()
        let id = ObjectID()
        doc = try DocumentReducer.apply(command: doc.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, at: .zero, turn: 0, moves: .init(moves: [move])).command,
                                        to: doc, selection: .init()).get().snapshot
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        data.modifiers = modifiers
        doc.objects[id]?.kind = .mesh(data)
        return Hero(doc: doc, id: id, base: try XCTUnwrap(doc.meshes[data.meshID]), clip: try XCTUnwrap(doc.clips.values.first))
    }

    private func posed(_ h: Hero, _ frame: Int, keepsFolds: Bool = true) -> MeshHandle {
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: h.doc, clipID: h.clip.id, tick: h.clip.tick(atFrame: frame)).pose
        let rig = h.doc.skeletons.values.first!
        return SkinningEvaluator.deformForEvaluation(
            baseMesh: h.base, meshWorldMatrix: h.doc.worldMatrix(objectID: h.id), shapeKeys: [], skinBinding: h.doc.objects[h.id]!.kind.meshData!.skinBinding,
            evaluatedSkeleton: SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: [:], curves: h.doc.rigCurves), pose: pose, skeleton: rig, keepsFolds: keepsFolds).mesh
    }

    /// Split in two for tools that edit, or with the faces that every frame has.
    private func smooth(_ mesh: MeshHandle, _ levels: UInt32, keepsFolds: Bool = false) throws -> MeshHandle {
        try mesh.applySubdivide(levels: levels, preserveBoundaries: true, pinBoundaryCorners: true, keepsFolds: keepsFolds).get().mesh
    }

    /// Everything about the faces and nothing about places.
    private struct FaceList: Equatable {
        var points: [UInt64], faces: [[UInt64]], corners: [UInt64], edges: [[UInt64]]
        init(_ m: MeshHandle) {
            (points, faces, corners, edges) = withExtendedLifetime(m) {
                (m.vertices.map(\.id), m.faces.map { [$0.id, UInt64($0.cornerStart), UInt64($0.cornerCount), UInt64($0.materialSlot), UInt64($0.flags)] },
                 m.corners.flatMap { [$0.id, $0.vertexID, $0.edgeID] }, m.edges.map { [$0.id, $0.v0, $0.v1, UInt64($0.flags)] })
            }
        }
    }

    /// The new lines inside split faces, by their two ends.
    private func cuts(_ mesh: MeshHandle, in whole: Set<UInt64>) -> [SIMD2<UInt64>] {
        withExtendedLifetime(mesh) { mesh.edges.filter { !whole.contains($0.id) }.map { SIMD2(min($0.v0, $0.v1), max($0.v0, $0.v1)) } }
    }

    private func splitPlane() throws -> MeshHandle {
        let plane = MeshHandle.plane()
        return try plane.transformVertices(vertexIDs: [plane.vertices[0].id],
            transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh
    }

    private func normalGrid(_ n: Int, seam: Bool = false, normal: ((Int) -> SIMD3<Float>)?) throws -> MeshHandle {
        var points = [SIMD3<Double>](), indices = [UInt32]()
        var uv = [SIMD2<Float>](), normals = [SIMD3<Float>]()
        for z in 0...n {
            for x in 0...n {
                points.append([Double(x - n / 2), 0, Double(z - n / 2)])
                guard x < n && z < n else { continue }
                let i = z * (n + 1) + x
                for j in [i, i + n + 1, i + n + 2, i + 1] {
                    indices.append(UInt32(j))
                    if let normal { normals.append(normal(x)) }
                    let u = Float(j % (n + 1)) / Float(n)
                    uv.append([x < n / 2 ? u : u + 0.25, Float(j / (n + 1)) / Float(n)])
                }
            }
        }
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 4, count: n * n),
            faceVertexIndices: indices, cornerUVs: seam ? uv : nil, cornerNormals: normal == nil ? nil : normals).get().mesh
        guard seam else { return mesh }
        let middle = Set(mesh.vertices.filter { $0.position.x == 0 }.map(\.id))
        let edges = mesh.edges.filter { middle.contains($0.v0) && middle.contains($0.v1) }.map(\.id)
        return try mesh.setEdgeFlags(edgeIDs: edges, setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
    }

    private func normals(_ mesh: MeshHandle, at id: UInt64) -> [SIMD3<Float>] {
        withExtendedLifetime(mesh) {
            mesh.corners.filter { $0.vertexID == id }.map { SIMD3($0.splitNormal.x, $0.splitNormal.y, $0.splitNormal.z) }
        }
    }

    func testLiftTransportsAuthoredNormalsBeforeCuttingQuads() throws {
        // Blender 5.3, four unit quads. Lift the midpoint of the lower boundary.
        // The stationary center shares two turned and two untouched faces.
        let up = SIMD3<Float>(0, 1, 0), tilted = SIMD3<Float>(0.6, 0.8, 0)
        for initial in [up, tilted] {
            let base = try normalGrid(2) { _ in initial }
            let center = base.vertices[4].id, moving = base.vertices[1].id
            let bytes = try base.encodeMPMesh().get()
            func lift(_ mesh: MeshHandle, _ height: Double) throws -> MeshHandle {
                try mesh.transformVertices(vertexIDs: [moving], transform: Transform(translation: [0, height, 0]).matrix, pivot: .zero).get().mesh
            }
            let half = try lift(base, 0.125)
            let saved = try half.encodeMPMesh().get()
            let expected: SIMD3<Float> = initial == up ? [0, 0.99808234, 0.06190027] : [0.57976437, 0.81321996, 0.05046295]
            for cage in [try lift(base, 0.25), try lift(half, 0.125)] {
                XCTAssertEqual(cage.faceCount, 6)
                let samples = normals(cage, at: center)
                XCTAssertGreaterThanOrEqual(samples.count, 4)
                XCTAssertEqual(Set(samples).count, 1)
                let sample = try XCTUnwrap(samples.first)
                XCTAssertLessThan(simd_distance(sample, expected), 0.0001)
                let refined = try cage.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
                XCTAssertEqual(refined.faceCount, 16)
                XCTAssertEqual(normals(refined, at: center), Array(repeating: sample, count: 4))
            }
            XCTAssertEqual(try base.encodeMPMesh().get(), bytes)
            XCTAssertEqual(try half.encodeMPMesh().get(), saved)
        }
        for absent in [false, true] {
            let base = try normalGrid(2, normal: absent ? nil : { _ in .zero })
            let lift = try base.transformVertices(vertexIDs: [base.vertices[1].id],
                transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh
            XCTAssertTrue(lift.corners.allSatisfy { $0.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue) == 0 })
        }
    }

    func testSlideWithinCutTriangleUpdatesItsControlQuadNormals() throws {
        let points: [SIMD3<Double>] = [[0, 0, 0], [0, 0, 1], [1, 0, 1], [1, 0, 0]]
        func quad(_ normal: SIMD3<Float>?) throws -> MeshHandle {
            try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
                cornerNormals: normal.map { Array(repeating: $0, count: 4) }).get().mesh
        }
        func move(_ m: MeshHandle, _ i: Int, _ delta: SIMD3<Double>) throws -> MeshHandle {
            try m.transformVertices(vertexIDs: [m.vertices[i].id], transform: Transform(translation: delta).matrix, pivot: .zero).get().mesh
        }
        func compare(_ actual: MeshHandle, _ direct: MeshHandle) throws {
            // The two paths can cut different diagonals. Compare by position.
            for mesh in [actual, direct] { XCTAssertEqual(mesh.faceCount, 2) }
            let a = try actual.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
            let b = try direct.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
            XCTAssertEqual(a.faceCount, 4)
            XCTAssertEqual(b.faceCount, 4)
            for (lhs, rhs) in [(actual, direct), (a, b)] {
                for v in lhs.vertices {
                    let p = SIMD3<Double>(pgVec3d: v.position)
                    let other = try XCTUnwrap(rhs.vertices.first { SIMD3<Double>(pgVec3d: $0.position) == p })
                    let expected = try XCTUnwrap(normals(rhs, at: other.id).first)
                    let samples = normals(lhs, at: v.id)
                    XCTAssertEqual(Set(samples).count, 1)
                    XCTAssertTrue(samples.allSatisfy { simd_distance($0, expected) < 0.00001 })
                }
            }
        }

        let up = SIMD3<Float>(0, 1, 0)
        for initial in [up, SIMD3<Float>(0.6, 0.8, 0)] {
            let base = try quad(initial)
            let cut = try move(base, 0, [0, 0.25, 0])
            let reopened = try MeshHandle.decodeMPMesh(data: cut.encodeMPMesh().get()).get().mesh
            // The exact slide stays on y = (1 - x - z) / 4. A tiny
            // departure from that child plane must give the same behavior.
            for epsilon in [0.0, 0.000001] {
                let direct = try move(base, 0, [0.25, 0.1875 + epsilon, 0])
                for source in [cut, reopened] {
                    try compare(move(source, 0, [0.25, -0.0625 + epsilon, 0]), direct)
                }
            }
            let translated = try cut.transformVertices(vertexIDs: cut.vertices.map(\.id),
                transform: Transform(translation: [1, 2, 3]).matrix, pivot: .zero).get().mesh
            for v in cut.vertices { XCTAssertEqual(normals(translated, at: v.id), normals(cut, at: v.id)) }
            let flat = try move(cut, 0, [0, -0.25, 0])
            let slide = try move(flat, 2, [0.25, 0, 0])
            for v in flat.vertices { XCTAssertEqual(normals(slide, at: v.id), normals(flat, at: v.id)) }
            if initial == up {
                let shifted = try move(base, 2, [0.25, 0, 0])
                try compare(move(reopened, 2, [0.25, 0, 0]), move(shifted, 0, [0, 0.25, 0]))
            }
        }
        // Only the corner across the diagonal has an authored direction.
        let sparse = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3],
            cornerNormals: [.zero, .zero, up, .zero]).get().mesh
        let cut = try move(sparse, 0, [0, 0.25, 0])
        let second = try move(cut, 0, [0.25, -0.0625, 0])
        let opposite = sparse.vertices[2].id
        let direction = try XCTUnwrap(normals(second, at: opposite).first)
        XCTAssertLessThan(simd_distance(direction, [0.10593368, 0.98871440, 0.10593368]), 0.00001)
        for initial: SIMD3<Float>? in [nil, .zero] {
            let cut = try move(quad(initial), 0, [0, 0.25, 0])
            let shifted = try move(cut, 0, [0.25, -0.0625, 0])
            XCTAssertTrue(shifted.corners.allSatisfy { $0.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue) == 0 })
        }
    }

    func testNormalFansCrossUVSeamsAndPreserveDistantTilts() throws {
        let base = try normalGrid(8, seam: true) { x in
            (2..<6).contains(x) ? [0, 1, 0] : [x < 4 ? -0.6 : 0.6, 0.8, 0]
        }
        let center = base.vertices[40].id
        func move(_ offset: SIMD3<Double>) throws -> MeshHandle {
            try base.transformVertices(vertexIDs: [center], transform: Transform(translation: offset).matrix, pivot: .zero).get().mesh
        }
        let slide = try move([0.25, 0, 0])
        let lift = try move([0, 0.25, 0])
        XCTAssertEqual(lift.faceCount, 68)
        XCTAssertEqual(lift.edges.filter { $0.flags & UInt32(PG_EDGE_SEAM.rawValue) != 0 }.count, 8)
        let neighbor = base.vertices[49].id
        XCTAssertEqual(Set(lift.corners.filter { $0.vertexID == neighbor }.map(\.uv.x)), Set<Float>([0.5, 0.75]))
        for vertex in base.vertices {
            let original = normals(base, at: vertex.id)
            XCTAssertEqual(normals(slide, at: vertex.id), original)
            if abs(vertex.position.x) > 1 || abs(vertex.position.z) > 1 {
                XCTAssertEqual(normals(lift, at: vertex.id), original)
            }
        }
        let refined = try lift.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        XCTAssertEqual(refined.faceCount, 256)
        for mesh in [lift, refined] {
            for (id, expected) in [(neighbor, SIMD3<Float>(0, 0.99808234, 0.06190027)),
                                   (base.vertices[41].id, SIMD3<Float>(0.06190027, 0.99808234, 0))] {
                let samples = normals(mesh, at: id)
                XCTAssertGreaterThanOrEqual(samples.count, 4)
                XCTAssertTrue(samples.allSatisfy { simd_distance($0, expected) < 0.0001 })
            }
        }

        let tilted = try normalGrid(8, seam: true) { _ in [0.6, 0.8, 0] }
        let moving = tilted.vertices[40].id
        let result = try tilted.transformVertices(vertexIDs: [moving],
            transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh
        // The center's geometric normal stays vertical. Its polar reference changes.
        let turned = try XCTUnwrap(normals(result, at: moving).first)
        XCTAssertLessThan(simd_distance(turned, [0.67715871, 0.73583704, 0.00003228]), 0.0001)
    }

    func testDiscontinuousNormalsStaySeparateAndPlaybackLeavesThemAlone() throws {
        let base = try normalGrid(2, seam: true) { x in [x == 0 ? -0.6 : 0.6, 0.8, 0] }
        let center = base.vertices[4].id
        let cage = try base.transformVertices(vertexIDs: [base.vertices[1].id],
            transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh
        let samples = Set(normals(cage, at: center))
        XCTAssertEqual(samples.count, 2)
        for sign: Float in [-1, 1] {
            let expected = SIMD3<Float>(sign * 0.6158955, 0.7864474, 0.0466185)
            XCTAssertTrue(samples.contains { simd_distance($0, expected) < 0.0001 })
        }
        var points = base.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        points[1].y += 0.25
        let posed = try XCTUnwrap(base.deformedKeepingFolds(to: points))
        XCTAssertEqual(normals(posed, at: center), normals(base, at: center))
    }

    func testEditedCageKeepsItsRestFacesAcrossShapeKeysAndRemoteFolds() throws {
        let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
        let plane = MeshHandle.plane(segX: 2)
        let pair = try plane.transformVertices(vertexIDs: [plane.vertices[0].id],
            transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh
        for cage in [try splitPlane(), pair] {
            let remote = cage === pair
            let v = cage.vertices
            let k1 = ShapeKey(name: "K1", weight: 0, vertexDeltas: [v[remote ? 5 : 3].id: remote ? [0, 0, -1.2] : [-1.25, 0, 0]])
            let k2 = ShapeKey(name: "K2", weight: 0, vertexDeltas: [v[remote ? 2 : 3].id: remote ? [0, 0, 1.2] : [0, 0, -1.25]])
            var doc = DocumentSnapshot.makeEmpty()
            let object = SceneObject(name: "Lift", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cage.meshID)))
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: cage), to: doc, selection: .init()).get().snapshot
            var data = try XCTUnwrap(object.kind.meshData)
            data.shapeKeys = [k1, k2]
            data.modifiers = [sub]
            let bytes = try cage.encodeMPMesh().get()
            let rest = try cage.applySubdivide(levels: 1, preserveBoundaries: true, keepsFolds: true).get().mesh
            XCTAssertEqual(rest.vertexCount, remote ? 15 : 9)
            let evaluator = SceneEvaluator(mode: .differential)
            for (a, b) in [(0.0, 0.0), (1, 0), (0, 1), (0.5, 0.5), (1, 1), (0, 0), (1, 1)] {
                data.shapeKeys[0].weight = a
                data.shapeKeys[1].weight = b
                doc.objects[object.id]?.kind = .mesh(data)
                let packet = evaluator.evaluate(snapshot: doc, quality: .full)
                let label = "remote \(remote), weights \(a), \(b)"
                XCTAssertFalse(packet.hasBlockingErrors, label)
                XCTAssertEqual(packet.stats.replayDifferences, [], label)
                let shown = try XCTUnwrap(packet.instances.first { $0.objectID == object.id }.flatMap { packet.meshes[$0.contentKey] })
                if a == 0 && b == 0 {
                    XCTAssertEqual(shown.meshHandle.contentHashHex, rest.contentHashHex, label)
                } else {
                    XCTAssertNotEqual(shown.meshHandle.contentHashHex, rest.contentHashHex, label)
                }
                XCTAssertEqual(shown.meshHandle.vertexCount, rest.vertexCount, label)
                XCTAssertTrue(FaceList(shown.meshHandle) == FaceList(rest), label)
                XCTAssertEqual(shown.displayMesh.indexCount, rest.faceCount * 6, label)
                XCTAssertEqual(shown.meshHandle.withoutFolds.validate().status, .ok, label)
            }
            let selection = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: [object.id], activeObjectID: object.id)
            let preview = evaluator.evaluate(snapshot: doc, quality: .viewport, selection: selection, meshPreview: true)
            let instance = try XCTUnwrap(preview.instances.first { $0.objectID == object.id })
            let raw = try XCTUnwrap(instance.editCageContentKey.flatMap { preview.meshes[$0]?.meshHandle })
            XCTAssertEqual(try raw.encodeMPMesh().get(), bytes)
            XCTAssertEqual(try doc.meshes[cage.meshID]?.encodeMPMesh().get(), bytes)
        }
    }

    func testPosedAndEditedCoordinatesUseSeparateStackAndReplicaKeys() throws {
        let rest = try splitPlane()
        let move = SIMD3<Double>(-1.25, 0, -1.25)
        var positions = rest.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        positions[3] += move
        let edit = try XCTUnwrap(rest.deformed(to: positions))
        let pose = try XCTUnwrap(rest.deformedKeepingFolds(to: positions))
        XCTAssertEqual(edit.contentHashHex, pose.contentHashHex)
        XCTAssertEqual(try smooth(edit, 1).vertexCount, 11)
        XCTAssertEqual(try smooth(pose, 1, keepsFolds: true).vertexCount, 9)
        // A concave outline that was ineligible at rest cannot rejoin just because it opens.
        let opened = try XCTUnwrap(edit.deformedKeepingFolds(to: rest.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }))
        XCTAssertEqual(FaceList(try smooth(opened, 1, keepsFolds: true)), FaceList(try smooth(edit, 1, keepsFolds: true)))

        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Shared positions", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: rest.meshID)))
        doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: rest), to: doc, selection: .init()).get().snapshot
        var data = try XCTUnwrap(object.kind.meshData)
        let key = ShapeKey(name: "Pull", weight: 1, vertexDeltas: [rest.vertices[3].id: move])
        let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
        let array = ModifierSpec(kind: .array(count: 2, offset: [4, 0, 0], rotationDegrees: .zero, scale: .one))
        let evaluator = SceneEvaluator(mode: .differential)
        for animated in [false, true, false, true] {
            doc.meshes[rest.meshID] = animated ? rest : edit
            data.shapeKeys = animated ? [key] : []
            // Change the suffix too, so the second stack can reuse the subdivided array prefix.
            for count in [2, 3] {
                data.modifiers = [array, sub, .init(kind: .array(count: count, offset: [0, 0, 5], rotationDegrees: .zero, scale: .one))]
                doc.objects[object.id]?.kind = .mesh(data)
                let packet = evaluator.evaluate(snapshot: doc, quality: .viewport)
                XCTAssertFalse(packet.hasBlockingErrors)
                XCTAssertEqual(packet.stats.replayDifferences, [])
                let out = try XCTUnwrap(packet.instances.first { $0.objectID == object.id }.flatMap { packet.meshes[$0.contentKey] })
                XCTAssertEqual(out.meshHandle.vertexCount, (animated ? 9 : 11) * 2 * count)
            }
        }
    }

    func testPosedCageHonorsSplitAttributesPartialStagesAndLimits() throws {
        let rest = try splitPlane()
        var positions = rest.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        positions[3] += [-1.25, 0, -1.25]
        let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
        let diagonal = try XCTUnwrap(rest.edges.first { edge in rest.corners.filter { $0.edgeID == edge.id }.count == 2 })
        let seam = try rest.setEdgeFlags(edgeIDs: [diagonal.id], setFlags: PG_EDGE_SEAM.rawValue).get().mesh
        let twoSlots = try rest.setFaceAttributes(faceIDs: [rest.faces[0].id], materialSlot: 1).get().mesh
        for cage in [seam, twoSlots] {
            let posed = try XCTUnwrap(cage.deformedKeepingFolds(to: positions))
            let actual = try smooth(posed, 1, keepsFolds: true)
            XCTAssertEqual(actual.vertexCount, 11)
            XCTAssertEqual(FaceList(actual), FaceList(try smooth(cage, 1, keepsFolds: true)))
        }
        let posed = try XCTUnwrap(rest.deformedKeepingFolds(to: positions))
        let fit = ModifierStackEvaluator.evaluate(baseMesh: posed, modifiers: [sub], maxTriangles: 8)
        XCTAssertTrue(fit.isValid)
        XCTAssertEqual(fit.triangleCount, 8)
        let short = ModifierStackEvaluator.evaluate(baseMesh: posed, modifiers: [sub], maxTriangles: 7)
        XCTAssertEqual(short.firstFailingModifierID, sub.id)
        XCTAssertTrue(short.mesh === posed)
        XCTAssertEqual(short.mesh.validate().status, .ok)

        let limited = ModifierSpec(kind: .smooth(factor: 0.1, iterations: 1), reach: .init(.mask))
        var context = ModifierSceneContext(hostWorldMatrix: matrix_identity_double4x4, targets: [:])
        context.reach = .init(weights: [.mask: .empty], mesh: posed)
        let partial = ModifierStackEvaluator.evaluate(baseMesh: posed, modifiers: [limited, sub], sceneContext: context)
        XCTAssertTrue(partial.isValid)
        XCTAssertEqual(partial.mesh.vertexCount, 11)
        let weld = ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 0, bisect: false))
        let mirror = ModifierStackEvaluator.evaluate(baseMesh: posed, modifiers: [weld, sub])
        XCTAssertTrue(mirror.isValid)
        XCTAssertEqual(mirror.mesh.vertexCount, 22)
    }

    func testWarpHistoryAcrossObjectOriginAndWindingChanges() throws {
        let split = try splitPlane()
        let original = try split.encodeMPMesh().get()
        XCTAssertEqual(original[4], 3)
        XCTAssertEqual(split.faceCount, 2)
        let identity = try split.applyTransform(matrix_identity_double4x4).get().mesh
        XCTAssertEqual(try identity.encodeMPMesh().get(), original)
        let outward = try identity.recalculateNormals().get().mesh
        XCTAssertEqual(try outward.encodeMPMesh().get(), original)
        let inward = try outward.recalculateNormals(outward: false).get().mesh
        XCTAssertEqual(try inward.encodeMPMesh().get(), try split.flipNormals().get().mesh.encodeMPMesh().get())
        XCTAssertEqual(try inward.flipNormals().get().mesh.encodeMPMesh().get(), original)
        XCTAssertThrowsError(try split.flipNormals(faceIDs: [split.faces[0].id]).get())

        // Origin edits are allowed before adding any modifiers. Only the
        // selected instance should detach from its shared data.
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let a = SceneObject(name: "A", collectionID: root, kind: .mesh(.init(meshID: split.meshID)))
        let b = SceneObject(name: "B", collectionID: root, kind: .mesh(.init(meshID: split.meshID)))
        for command in [DocumentCommand.addObject(object: a, mesh: split), .addObject(object: b, mesh: nil),
                        .setOrigin(objectID: a.id, newWorldOrigin: [3, 2, 1])] {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        let movedID = try XCTUnwrap(scene.objects[a.id]?.kind.meshData?.meshID)
        XCTAssertNotEqual(movedID, split.meshID)
        XCTAssertEqual(scene.objects[b.id]?.kind.meshData?.meshID, split.meshID)
        let moved = try XCTUnwrap(scene.meshes[movedID])
        XCTAssertEqual(FaceList(moved), FaceList(split))
        let expected = try split.applyTransform(Transform(translation: [-3, -2, -1]).matrix).get().mesh
        XCTAssertEqual(try moved.clone(withNewID: split.meshID).encodeMPMesh().get(), try expected.encodeMPMesh().get())
        for candidate in [identity, outward, inward, moved] {
            let bytes = try candidate.encodeMPMesh().get()
            XCTAssertEqual(bytes[4], 3)
            let decoded = try MeshHandle.decodeMPMesh(data: bytes).get().mesh
            XCTAssertEqual(try smooth(decoded, 1).faceCount, 4)
        }
        XCTAssertEqual(try scene.meshes[split.meshID]?.encodeMPMesh().get(), original)
    }

    func testStraightCurveArrayMatchesLinearArrayAfterLift() throws {
        let split = try splitPlane()
        let path = CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([8, 0, 0])])
        let target = ObjectID()
        let context = ModifierSceneContext(hostWorldMatrix: matrix_identity_double4x4, targets: [
            target: .init(mesh: .empty(), worldMatrix: matrix_identity_double4x4, meshHash: "line", curve: path)
        ])
        let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
        for count in [1, 3] {
            let line = ModifierSpec(kind: .array(count: count, offset: [4, 0, 0], rotationDegrees: .zero, scale: .one))
            let curve = ModifierSpec(kind: .surface(.curveArray(.init(target: target, count: count))))
            XCTAssertFalse(ModifierStackEvaluator.keepsFoldsUntilSubdivision([curve, sub], quality: .full))
            let reference = ModifierStackEvaluator.evaluate(baseMesh: split, modifiers: [line, sub])
            XCTAssertTrue(reference.isValid)
            XCTAssertEqual(reference.mesh.faceCount, 4 * count)
            let prefix = ModifierStackEvaluator.evaluate(baseMesh: split, modifiers: [curve], sceneContext: context)
            XCTAssertTrue(prefix.isValid)
            let bytes = try prefix.mesh.encodeMPMesh().get()
            XCTAssertEqual(bytes[4], 3)
            let decoded = try MeshHandle.decodeMPMesh(data: bytes).get().mesh
            let output = ModifierStackEvaluator.evaluate(baseMesh: split, modifiers: [curve, sub], sceneContext: context)
            XCTAssertTrue(output.isValid)
            XCTAssertEqual(output.mesh.faceCount, 4 * count)
            XCTAssertEqual(try smooth(decoded, 1).faceCount, 4 * count)
            XCTAssertEqual(FaceList(output.mesh), FaceList(reference.mesh))
            for (a, b) in zip(output.mesh.vertices, reference.mesh.vertices) {
                XCTAssertEqual(SIMD3<Double>(pgVec3d: a.position), SIMD3<Double>(pgVec3d: b.position))
            }
        }
    }

    @MainActor func testLiftUsesControlQuadsOnlyForWholeSubdivision() throws {
        let plane = try MeshHandle.plane(segX: 8, segZ: 8)
            .applyTransform(Transform(translation: [2, 0, 0]).matrix).get().mesh
        let center = try XCTUnwrap(plane.vertices.first { SIMD3<Double>(pgVec3d: $0.position) == [2, 0, 0] }).id
        let mirror = ModifierSpec(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0, bisect: false))
        let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
        let array = ModifierSpec(kind: .array(count: 2, offset: [8, 0, 0], rotationDegrees: .zero, scale: .one))
        let stack = [mirror, sub, array]
        var doc = DocumentSnapshot.makeEmpty()
        let obj = SceneObject(name: "Grid", collectionID: doc.rootCollectionID,
                              kind: .mesh(.init(meshID: plane.meshID, modifiers: stack)))
        doc.objects[obj.id] = obj
        doc.objectOrder.append(obj.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
        doc.meshes[plane.meshID] = plane
        let selection = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: [obj.id],
                                       activeObjectID: obj.id, selectedVertexIDs: [center], activeElementID: center)
        let history = TransactionHistory(initialSnapshot: doc, initialSelection: selection)
        try history.beginPreview(label: "Lift").get()
        let lift = 0.0625
        _ = try MeshEditOperation.transform(.init(.move([0, lift, 0]), pivot: .zero)).preview(in: history)
        let cage = try XCTUnwrap(history.effectiveSnapshot.meshes[plane.meshID])
        XCTAssertEqual(cage.faceCount, 68)
        let display = try cage.triangulateDisplay().get().displayMesh
        XCTAssertEqual(Set(display.vertices.map(\.faceID)), Set(cage.faces.map(\.id)))
        XCTAssertEqual(display.indexCount, 3 * 128)
        let direct = ModifierStackEvaluator.evaluate(baseMesh: cage, modifiers: stack)
        XCTAssertTrue(direct.baseCage === cage)
        XCTAssertTrue(direct.isValid)
        XCTAssertEqual(direct.mesh.faceCount, 1024)
        XCTAssertEqual(direct.mesh.vertexCount, 1156)
        XCTAssertEqual(try XCTUnwrap(direct.mesh.vertices.first { $0.id == center }).position.y, lift * 9 / 16, accuracy: 1e-12)
        let expected = direct.mesh.contentHashHex
        let restored = try MeshHandle.decodeMPMesh(data: cage.encodeMPMesh().get()).get().mesh
        let applied = try ModifierStackEvaluator.applyThrough(modifierID: array.id, in: stack, baseMesh: restored)
        // Apply intentionally detaches linked meshes. Compare every encoded
        // sample and element ID with just the document mesh UUID normalized.
        XCTAssertNotEqual(applied.mesh.meshID, cage.meshID)
        let bytesBeforeApply = try direct.mesh.encodeMPMesh().get()
        XCTAssertEqual(try applied.mesh.clone(withNewID: cage.meshID).encodeMPMesh().get(), bytesBeforeApply)
        let prefix = try ModifierStackEvaluator.applyThrough(modifierID: mirror.id, in: stack, baseMesh: restored)
        XCTAssertEqual(prefix.mesh.faceCount, 136)
        XCTAssertNotEqual(prefix.mesh.meshID, cage.meshID)
        let resumed = ModifierStackEvaluator.evaluate(baseMesh: prefix.mesh, modifiers: prefix.remainingModifiers)
        XCTAssertTrue(resumed.isValid)
        XCTAssertEqual(try resumed.mesh.clone(withNewID: cage.meshID).encodeMPMesh().get(), bytesBeforeApply)

        let evaluator = SceneEvaluator()
        let preview = evaluator.evaluate(snapshot: history.effectiveSnapshot, quality: .viewport,
                                         selection: history.effectiveSelection, meshPreview: true)
        let instance = try XCTUnwrap(preview.instances.first)
        let key = try XCTUnwrap(instance.editCageContentKey)
        XCTAssertEqual(preview.meshes[key]?.meshHandle.contentHashHex, cage.contentHashHex)
        XCTAssertEqual(preview.meshes[instance.contentKey]?.meshHandle.contentHashHex, expected)
        XCTAssertTrue(history.commitPreview().isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.meshes[plane.meshID]?.contentHashHex, plane.contentHashHex)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSelection.selectedVertexIDs, [center])
        XCTAssertEqual(history.currentSnapshot.meshes[plane.meshID]?.contentHashHex, cage.contentHashHex)
        var linked = history.currentSnapshot
        let second = SceneObject(name: "Shared", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: plane.meshID)))
        linked.objects[second.id] = second
        linked.objectOrder.append(second.id)
        linked.collections[doc.rootCollectionID]?.objectIDs.append(second.id)
        let packet = evaluator.evaluate(snapshot: linked, quality: .full)
        for id in [obj.id, second.id] {
            let item = try XCTUnwrap(packet.instances.first { $0.objectID == id })
            XCTAssertEqual(packet.meshes[item.contentKey]?.meshHandle.contentHashHex, id == obj.id ? expected : cage.contentHashHex)
        }
        evaluator.clearCaches()
        XCTAssertEqual(evaluator.cacheSummary().estimatedCacheBytes, 0)

        let bytes = Int(cage.preflightSubdivide(levels: 1).estimatedBytes)
        for available in [bytes - 1, bytes] {
            let broker = ResourceBroker(limits: .init(cpuScratchBytes: available))
            let result = ModifierStackEvaluator.evaluate(baseMesh: cage, modifiers: [sub], resourceBroker: broker)
            XCTAssertEqual(result.isValid, available == bytes)
            XCTAssertEqual(result.mesh.faceCount, available == bytes ? 256 : 68)
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
        let failure = ModifierStackEvaluator.evaluate(baseMesh: cage, modifiers: stack, maxTriangles: 1023)
        XCTAssertEqual(failure.firstFailingModifierID, sub.id)
        XCTAssertEqual(failure.mesh.faceCount, 136)
    }

    func testDisjointCopiesRetainFoldedCageThroughSubdivision() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let mesh = MeshHandle.cube(id: data.meshID, size: [2,2,2])
        doc.meshes[data.meshID] = mesh
        let v = try XCTUnwrap(mesh.vertices.last)
        let delta = SIMD3(-3 * v.position.x, -v.position.y, 0)
        data.shapeKeys = [ShapeKey(name: "Fold", weight: 0, vertexDeltas: [v.id: delta])]
        let smooth = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 0, preserveBoundaries: true))
        let array = ModifierSpec(kind: .array(count: 2, offset: [5,0,0], rotationDegrees: .zero, scale: .one))
        let mirror = ModifierSpec(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0, bisect: false))
        let welded = ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 0, bisect: false))
        XCTAssertFalse(ModifierStackEvaluator.keepsFoldsUntilSubdivision([welded,smooth], quality: .full))
        XCTAssertFalse(ModifierStackEvaluator.keepsFoldsUntilSubdivision([array,smooth], quality: .viewport))
        XCTAssertFalse(ModifierStackEvaluator.keepsFoldsUntilSubdivision([mirror], quality: .full))
        let evaluator = SceneEvaluator(mode: .differential)
        for stack in [[array,smooth], [mirror,smooth], [array,mirror,smooth]] {
            data.modifiers = stack
            var rest: FaceList?
            for weight in [0.0, 0.95, 1, 0.95] {
                data.shapeKeys[0].weight = weight
                doc.objects[id]?.kind = .mesh(data)
                let packet = evaluator.evaluate(snapshot: doc, quality: .full)
                XCTAssertFalse(packet.hasBlockingErrors)
                XCTAssertEqual(packet.stats.replayDifferences, [])
                let out = try XCTUnwrap(packet.instances.first { $0.objectID == id }.flatMap { packet.meshes[$0.contentKey] })
                let topology = FaceList(out.meshHandle)
                if let rest { XCTAssertEqual(topology, rest) } else { rest = topology }
                XCTAssertEqual(out.meshHandle.faceCount, stack.count == 2 ? 48 : 96)
                XCTAssertEqual(out.meshHandle.withoutFolds.validate().status, .ok)
            }
        }
    }

    func testTheHeroStandsWalksAndRunsSmoothly() throws {
        for move in [HumanMove.idle, .walk, .run] {
            let h = try hero(move), rest = try smooth(h.base, 2)
            XCTAssertFalse(rest.hasFolds)
            var folded = 0
            for frame in h.frames {
                for levels: UInt32 in [1, 2] {
                    let mesh = try smooth(posed(h, frame), levels)
                    XCTAssertEqual(mesh.validate().status, .ok, "\(move) \(frame)")
                    XCTAssertFalse(mesh.hasFolds)
                    guard levels == 2 else { continue }
                    folded += mesh.faceCount == rest.faceCount ? 0 : 1
                    XCTAssertEqual(mesh.vertexCount, rest.vertexCount, "\(move) \(frame): other points than at rest")
                    withExtendedLifetime((mesh, rest)) { XCTAssertTrue(mesh.vertices.elementsEqual(rest.vertices) { $0.id == $1.id }, "\(move) \(frame)") }
                }
            }
            print("FOLDS \(move): \(folded) of \(h.frames.count) frames have split faces")
            XCTAssertGreaterThan(folded, 0, "\(move) no longer folds a face, so this test shows nothing.")
        }
    }

    /// Exports with motion, motion blur, noise filtering between frames and mesh caches count on this.
    func testEveryFrameHasTheFacesOfTheRestPose() throws {
        let spec = ModifierSpec(name: "Subdivide", kind: .subdivide(levels: 2, viewportLevels: 1, preserveBoundaries: true, pinBoundaryCorners: true))
        // Walks and stands with folds in frames next to frames without any, and runs with folds of the body itself.
        for move in [HumanMove.idle, .walk, .run, .bowReady, .jump] {
            let h = try hero(move, modifiers: [spec]), evaluator = SceneEvaluator()
            for (quality, levels) in [(EvaluationQuality.full, UInt32(2)), (.viewport, 1)] {
                let surface = try smooth(h.base, levels), rest = FaceList(surface), drawn = surface.faceCount * 6
                var folded = 0
                for frame in h.frames {
                    let packet = evaluator.evaluate(snapshot: h.doc, clipID: h.clip.id, frame: frame, quality: quality)
                    let shown = try XCTUnwrap(packet.instances.first { $0.objectID == h.id }.flatMap { packet.meshes[$0.contentKey] })
                    folded += shown.meshHandle.hasFolds ? 1 : 0
                    XCTAssertTrue(FaceList(shown.meshHandle) == rest, "\(move) \(quality) \(frame): other faces than at rest")
                    XCTAssertEqual(shown.displayMesh.indexCount, drawn, "\(move) \(quality) \(frame): another number of triangles")
                    XCTAssertEqual(shown.meshHandle.withoutFolds.validate().status, .ok)
                }
                print("FOLDS \(move) \(quality): \(folded) of \(h.frames.count) frames have folded faces")
                if move == .walk, quality == .full { XCTAssertTrue(folded > 0 && folded < h.frames.count, "This needs frames with and without folds.") }
            }
        }
    }

    /// Triangles for drawing, and for tools that want triangles, run along the same line in every frame too.
    func testTrianglesOfFoldedFacesNeverChangeSides() throws {
        let h = try hero(.walk), rest = try smooth(h.base, 2), whole = withExtendedLifetime(rest) { Set(rest.edges.map(\.id)) }
        let middle = withExtendedLifetime(rest) { Set(rest.faces.map { f in Set([rest.corners[Int(f.cornerStart)].vertexID, rest.corners[Int(f.cornerStart) + 2].vertexID]) }) }
        var seen = 0
        for frame in h.frames {
            let mesh = try smooth(posed(h, frame), 2, keepsFolds: true)
            guard mesh.hasFolds else { continue }
            let marked = Set(cuts(mesh.withoutFolds, in: whole)), triangles = Set(cuts(try mesh.commitTriangulate().get().mesh, in: whole))
            XCTAssertFalse(marked.isEmpty)
            XCTAssertTrue(marked.isSubset(of: triangles), "Frame \(frame)")
            XCTAssertTrue(marked.allSatisfy { middle.contains([$0.x, $0.y]) }, "Frame \(frame)")
            seen += marked.count
        }
        XCTAssertGreaterThan(seen, 0)
    }

    /// The same face is cut along the same line in every frame, always between a corner of its larger face and the middle of that face.
    func testCutsNeverChangeSides() throws {
        for move in [HumanMove.walk, .run] {
            let h = try hero(move), rest = try smooth(h.base, 2), whole = withExtendedLifetime(rest) { Set(rest.edges.map(\.id)) }
            var faces = [Set<UInt64>: UInt64](), side = [UInt64: SIMD2<UInt64>](), seen = 0
            withExtendedLifetime(rest) {
                for f in rest.faces {
                    let c = rest.corners[Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount)].map(\.vertexID)
                    XCTAssertEqual(c.count, 4)
                    faces[[c[0], c[2]]] = f.id; side[f.id] = SIMD2(min(c[0], c[2]), max(c[0], c[2]))
                }
            }
            for frame in h.frames {
                for cut in cuts(try smooth(posed(h, frame), 2), in: whole) {
                    seen += 1
                    let face = try XCTUnwrap(faces[[cut.x, cut.y]], "\(move) \(frame): a face is cut along its other line")
                    XCTAssertEqual(side[face], cut)
                }
            }
            XCTAssertGreaterThan(seen, 0)
        }
    }

    /// Subdivide only mixes the places of the points, so a frame between two others lies between them. A surface made of other faces does not.
    func testFoldedFramesHaveTheSameSurface() throws {
        let h = try hero(.run)
        let folding = h.frames.filter { posed(h, $0).hasFolds }
        XCTAssertFalse(folding.isEmpty, "The run no longer folds a face of the body.")
        for frame in folding.prefix(4) {
            let near = posed(h, frame), flat = h.base, half = zip(near.vertices, flat.vertices).map { (SIMD3<Double>(pgVec3d: $0.position) + SIMD3<Double>(pgVec3d: $1.position)) / 2 }
            let middle = try smooth(XCTUnwrap(flat.deformedKeepingFolds(to: half)), 2), a = try smooth(near, 2), b = try smooth(flat, 2)
            XCTAssertEqual(near.faceCount, flat.faceCount)
            withExtendedLifetime((middle, a, b, near)) {
                XCTAssertEqual(middle.vertexCount, a.vertexCount)
                let off = zip(middle.vertices, zip(a.vertices, b.vertices)).map { m, ends in
                    simd_distance(SIMD3<Double>(pgVec3d: m.position), (SIMD3<Double>(pgVec3d: ends.0.position) + SIMD3<Double>(pgVec3d: ends.1.position)) / 2)
                }.max() ?? 1
                XCTAssertLessThan(off, 1e-9, "Frame \(frame)")
            }
        }
    }

    func testSplitFacesKeepWhatTheyCarry() throws {
        let h = try hero(.run)
        var base = h.base
        let marked = withExtendedLifetime(base) { base.faces.enumerated().filter { $0.offset % 3 == 0 }.map(\.element.id) }
        base = try base.setFaceAttributes(faceIDs: marked, smooth: nil, materialSlot: 5).get().mesh
        let edges = withExtendedLifetime(base) { base.edges.enumerated().filter { $0.offset % 5 == 0 }.map(\.element.id) }
        base = try base.settingCreases(edgeIDs: edges, weights: edges.map { _ in 1 })
        var creased = h
        creased.base = base
        let rest = try smooth(base, 2)
        struct Corner: Hashable { let vertex: UInt64, u: Float, v: Float, slot: UInt32 }
        func corners(_ m: MeshHandle) -> Set<Corner> {
            withExtendedLifetime(m) { Set(m.faces.flatMap { f in m.corners[Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount)].map { Corner(vertex: $0.vertexID, u: $0.uv.x, v: $0.uv.y, slot: f.materialSlot) } }) }
        }
        let wanted = corners(rest), flags = withExtendedLifetime(rest) { Dictionary(uniqueKeysWithValues: rest.edges.map { ($0.id, $0.flags) }) }
        XCTAssertTrue(wanted.contains { $0.slot == 5 })
        var split = 0
        for frame in h.frames {
            let mesh = try smooth(posed(creased, frame), 2)
            split += mesh.faceCount - rest.faceCount
            XCTAssertEqual(corners(mesh), wanted, "Frame \(frame)")
            withExtendedLifetime(mesh) {
                for edge in mesh.edges { XCTAssertEqual(edge.flags, flags[edge.id] ?? UInt32(PG_EDGE_NONE.rawValue)) }
            }
        }
        XCTAssertGreaterThan(split, 0)
    }

    /// Through the scene, as the live view, renders and exports ask for it.
    func testTheSceneShowsTheSmoothHero() throws {
        let spec = ModifierSpec(name: "Subdivide", kind: .subdivide(levels: 2, viewportLevels: 1, preserveBoundaries: true, pinBoundaryCorners: true))
        let h = try hero(.run, modifiers: [spec]), rest = try smooth(h.base, 2), less = try smooth(h.base, 1), evaluator = SceneEvaluator()
        for frame in h.frames {
            for quality in [EvaluationQuality.full, .viewport] {
                let scene = evaluator.evaluate(snapshot: h.doc, clipID: h.clip.id, frame: frame, quality: quality)
                XCTAssertTrue(scene.diagnostics.filter { $0.severity == .error }.isEmpty, "\(frame): \(scene.diagnostics.map(\.message))")
                let shown = try XCTUnwrap(scene.instances.first { $0.objectID == h.id }.flatMap { scene.meshes[$0.contentKey] })
                XCTAssertEqual(shown.meshHandle.vertexCount, quality == .full ? rest.vertexCount : less.vertexCount, "Frame \(frame), \(quality)")
            }
        }
        // Where Subdivide cannot run, the plain body comes back without folded faces.
        let tight = ModifierStackEvaluator.evaluate(baseMesh: posed(h, h.frames.first { posed(h, $0).hasFolds }!), modifiers: [spec], maxTriangles: 100)
        XCTAssertFalse(tight.isValid)
        XCTAssertFalse(tight.mesh.hasFolds)
        XCTAssertEqual(tight.mesh.validate().status, .ok)
    }

    func testFacesWithoutAreaAreStillNamed() throws {
        // Two of the four corners meet the other two, so neither half of the face has an area.
        let good = try MeshHandle.cube().applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        var points = good.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
        let face = good.faces[0], ring = good.corners[Int(face.cornerStart)..<Int(face.cornerStart) + 4].map { Int(pg_mesh_vertex_index(good.rawRef, $0.vertexID)) }
        for k in 0..<4 { points[ring[k]] = SIMD3(Double(k), 0, 0) * 0.1 }
        XCTAssertNil(good.deformedKeepingFolds(to: points), "A face without area is no fold.")
        // A sheet thinner than anything MacPoly can tell apart gets even thinner when it is smoothed.
        let plane = MeshHandle.plane(), thin = plane.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z > 0 ? 1.5e-9 : 0) }
        let sheet = try XCTUnwrap(plane.deformed(to: thin))
        let result = ModifierStackEvaluator.evaluate(baseMesh: sheet, modifiers: [ModifierSpec(name: "Smooth", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true, pinBoundaryCorners: true))])
        XCTAssertFalse(result.isValid)
        XCTAssertEqual(result.allDiagnostics.first?.message, "Modifier 'Smooth' failed: some faces are squeezed flat or tangled, so they cannot be smoothed.")
    }
}
