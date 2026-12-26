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
