import PolyCore
import PolyGeometry
@testable import PolyEvaluation
import XCTest
import simd

final class PhysicsPlaybackTests: XCTestCase {
    private func points(_ mesh: MeshHandle) -> [SIMD3<Double>] {
        withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
    }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    /// A sheet that turns a quarter about X and rises by one metre in two frames.
    private func scene(fps: Int = 24, modifiers: [ModifierSpec] = []) throws
        -> (doc: DocumentSnapshot, id: ObjectID, clip: ClipID, frames: [[SIMD3<Double>]]) {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 4, segZ: 4)
        let object = SceneObject(name: "Flag", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, modifiers: modifiers)))
        doc = try run(doc, .addObject(object: object, mesh: mesh))
        let id = doc.objectOrder.last!
        let frames = (0...2).map { step -> [SIMD3<Double>] in
            let turn = simd_quatd(angle: Double(step) * .pi / 4, axis: [1, 0, 0])
            return points(mesh).map { turn.act($0) + [0, Double(step) / 2, 0] }
        }
        let clip = AnimationClip(name: "Physics", fps: fps, startFrame: 10, endFrame: 12)
        let motion = try MeshMotion(mesh: mesh, fps: Double(fps), startFrame: 10, frames: frames)
        doc = try run(doc, .setPhysicsResult(PhysicsBake(clip: clip, inputs: "x", motions: [id: motion])))
        return (doc, id, clip.id, frames)
    }

    private func shown(_ packet: RenderPacket, _ id: ObjectID) throws -> EvaluatedRenderMesh {
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        return try XCTUnwrap(packet.meshes[instance.contentKey])
    }

    private func assertClose(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>], _ limit: Double = 1e-4, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        XCTAssertLessThan(zip(a, b).map { simd_distance($0, $1) }.max() ?? .infinity, limit, line: line)
    }

    func testAnEditableCopySaysThatClothStaysWithTheOriginal() throws {
        let sheet = try scene()
        XCTAssertTrue(try XCTUnwrap(sheet.doc.editableCopyNote(of: sheet.clip)).hasPrefix("Cloth and soft body motion stays with ‘Physics’."))
        let copy = try sheet.doc.editableCopyCommand(of: sheet.clip), doc = try run(sheet.doc, copy.command)
        XCTAssertNil(doc.editableCopyNote(of: copy.clip.id))
        XCTAssertNil(doc.meshMotion(for: sheet.id, clipID: copy.clip.id))
        XCTAssertNotNil(doc.meshMotion(for: sheet.id, clipID: sheet.clip))
    }

    func testMotionPlaysAtWholeAndFractionalFrames() throws {
        let (doc, id, clip, frames) = try scene()
        let evaluator = SceneEvaluator(mode: .differential)
        for (frame, wanted) in [(0, frames[0]), (10, frames[0]), (11, frames[1]), (12, frames[2]), (40, frames[2])] {
            let packet = evaluator.evaluate(snapshot: doc, clipID: clip, frame: frame)
            XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
            let mesh = try shown(packet, id)
            defer { withExtendedLifetime(mesh) {} }
            assertClose(points(mesh.meshHandle), wanted)
            // Bounds, triangles and normals belong to the moved mesh.
            XCTAssertEqual(mesh.localBounds.max.y, wanted.map(\.y).max()!, accuracy: 1e-4)
            let normal = simd_quatd(angle: Double(max(0, min(2, frame - 10))) * .pi / 4, axis: [1, 0, 0]).act([0, 1, 0])
            for vertex in mesh.displayMesh.vertices {
                XCTAssertGreaterThan(simd_dot(simd_double3(Double(vertex.normal.x), Double(vertex.normal.y), Double(vertex.normal.z)), normal), 0.9999)
            }
        }
        let half = evaluator.evaluate(snapshot: doc, clipID: clip, tick: (TimeClock.frameToTicks(frame: 10, fps: 24) + TimeClock.frameToTicks(frame: 11, fps: 24)) / 2)
        assertClose(points(try shown(half, id).meshHandle), zip(frames[0], frames[1]).map { ($0 + $1) / 2 })
        // Only the clip that physics made moves the mesh.
        for other in [nil, ClipID()] as [ClipID?] {
            assertClose(points(try shown(evaluator.evaluate(snapshot: doc, clipID: other, tick: 13_000_000), id).meshHandle), frames[0], 1e-12)
        }
    }

    func testFractionalFrameRateStillLandsOnWholeFrames() throws {
        let (doc, id, _, _) = try scene()
        let motion = try XCTUnwrap(doc.meshMotions[id])
        let film = try MeshMotion(fps: 24000.0 / 1001, startFrame: 0, vertexCount: motion.vertexCount, topology: motion.topology,
                                  lower: motion.lower, upper: motion.upper, samples: motion.samples)
        for frame in 0...2 {
            let tick = Int64((Double(frame) * 1001 / 24000 * Double(TimeClock.ticksPerSecond)).rounded())
            XCTAssertEqual(MeshMotionPlayback.place(of: tick, in: film), Double(frame))
        }
        XCTAssertEqual(MeshMotionPlayback.place(of: TimeClock.ticksPerSecond / 48, in: film), 0.4995, accuracy: 1e-4)
    }

    func testModifiersLinkedCopiesAndCachesUseTheMovedMesh() throws {
        let array = ModifierSpec(name: "Array", kind: .array(count: 2, offset: [5, 0, 0], rotationDegrees: .zero, scale: .one))
        var (doc, id, clip, frames) = try scene(modifiers: [array])
        doc = try run(doc, .duplicateObjects(objectIDs: [id], linked: true, offset: [0, 0, 9]))
        let twin = doc.objectOrder.last!
        let evaluator = SceneEvaluator(mode: .differential)
        var keys = Set<String>()
        for frame in [10, 11, 12] {
            let packet = evaluator.evaluate(snapshot: doc, clipID: clip, frame: frame)
            XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
            let mesh = try shown(packet, id)
            keys.insert(mesh.contentKey)
            assertClose(points(mesh.meshHandle), frames[frame - 10] + frames[frame - 10].map { $0 + [5, 0, 0] })
            assertClose(points(try shown(packet, twin).meshHandle), frames[0] + frames[0].map { $0 + [5, 0, 0] }, 1e-12)
        }
        XCTAssertEqual(keys.count, 3)

        // The same frame again comes from the cache, and a new run does not.
        let live = SceneEvaluator(), plain = try scene()
        let first = try shown(live.evaluate(snapshot: plain.doc, clipID: plain.clip, frame: 12), plain.id)
        let again = live.evaluate(snapshot: plain.doc, clipID: plain.clip, frame: 12)
        XCTAssertEqual(again.stats.displayTriangulations, 0)
        XCTAssertTrue(try shown(again, plain.id).meshHandle.rawRef == first.meshHandle.rawRef)
        var next = plain.doc
        let base = next.meshes[next.objects[plain.id]!.kind.meshData!.meshID]!
        next.meshMotions[plain.id] = try MeshMotion(mesh: base, fps: 24, startFrame: 10, frames: [plain.frames[0].map { $0 + [0, 7, 0] }])
        XCTAssertEqual(try shown(live.evaluate(snapshot: next, clipID: plain.clip, frame: 12), plain.id).localBounds.max.y, 7, accuracy: 1e-4)
    }

    func testShapeKeysAddToTheMotion() throws {
        var (doc, id, clip, frames) = try scene()
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let sheet = try XCTUnwrap(doc.meshes[data.meshID]), first = withExtendedLifetime(sheet) { sheet.vertices[0].id }
        data.shapeKeys = [ShapeKey(name: "Pull", weight: 1, vertexDeltas: [first: [0, 0, 3]])]
        doc.objects[id]?.kind = .mesh(data)
        let packet = SceneEvaluator(mode: .differential).evaluate(snapshot: doc, clipID: clip, frame: 12)
        XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
        var wanted = frames[2]
        wanted[0] += [0, 0, 3]
        assertClose(points(try shown(packet, id).meshHandle), wanted)
    }

    func testAnEditedMeshShowsAsModelledWithADiagnostic() throws {
        var (doc, id, clip, _) = try scene()
        let evaluator = SceneEvaluator(), meshID = doc.objects[id]!.kind.meshData!.meshID
        XCTAssertFalse(evaluator.evaluate(snapshot: doc, clipID: clip, frame: 12).diagnostics.contains { $0.code == "PHYSICS_MESH_CHANGED" })
        // Moving a point keeps the motion. New topology does not.
        let nudged = try doc.meshes[meshID]!.rebuildingWithPositions(points(doc.meshes[meshID]!).map { $0 + [1, 0, 0] }).get()
        var moved = doc
        moved.meshes[meshID] = nudged
        XCTAssertFalse(evaluator.evaluate(snapshot: moved, clipID: clip, frame: 12).diagnostics.contains { $0.code == "PHYSICS_MESH_CHANGED" })
        let edited = MeshHandle.plane(id: meshID, width: 2, depth: 2, segX: 3, segZ: 3)
        doc.meshes[meshID] = edited
        let packet = evaluator.evaluate(snapshot: doc, clipID: clip, frame: 12, quality: .full)
        assertClose(points(try shown(packet, id).meshHandle), points(edited), 1e-12)
        XCTAssertFalse(packet.hasBlockingErrors)
        let note = try XCTUnwrap(packet.diagnostics.first { $0.code == "PHYSICS_MESH_CHANGED" })
        XCTAssertTrue(note.message.contains("Flag"))
        XCTAssertEqual(note.severity, .warning)
    }

    func testAuthoredNormalsTurnWithTheSurface() throws {
        let cube = MeshHandle.cube()
        defer { withExtendedLifetime(cube) {} }
        let tilted = simd_normalize(SIMD3<Float>(0.3, 0.8, 0.52))
        let index = Dictionary(uniqueKeysWithValues: cube.vertices.enumerated().map { ($1.id, UInt32($0)) })
        let mesh = try MeshHandle.buildFromRaw(positions: points(cube), faceCornerCounts: cube.faces.map(\.cornerCount),
            faceVertexIndices: cube.corners.map { index[$0.vertexID]! }, cornerNormals: cube.corners.map { _ in tilted }).get().mesh
        let turn = simd_quatd(angle: 2, axis: simd_normalize([1, 2, 3]))
        let moved = try mesh.moving(to: points(mesh).map { turn.act($0) * 1.5 + [4, 5, 6] }).get()
        defer { withExtendedLifetime(moved) {} }
        for corner in moved.corners {
            let normal = SIMD3(Double(corner.splitNormal.x), Double(corner.splitNormal.y), Double(corner.splitNormal.z))
            XCTAssertLessThan(simd_distance(normal, turn.act(SIMD3<Double>(tilted))), 1e-6)
        }
    }

    func testScenesWithoutMotionAreUntouched() throws {
        var (doc, id, clip, _) = try scene()
        doc.meshMotions = [:]
        let result = MeshMotionPlayback().playing(doc, clipID: clip, tick: 0, reference: false)
        XCTAssertEqual(result.snapshot.objects[id]?.kind.meshData?.meshID, doc.objects[id]?.kind.meshData?.meshID)
        XCTAssertTrue(result.keys.isEmpty && result.diagnostics.isEmpty)
        XCTAssertEqual(result.snapshot.meshes.count, doc.meshes.count)
    }

    func testNodesReadTheMovedMeshAtEachFrame() throws {
        var (doc, flag, clip, frames) = try scene()
        let mesh = MeshHandle.cube()
        let reader = SceneObject(name: "Reader", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        doc = try run(doc, .addObject(object: reader, mesh: mesh))
        var info = GeometryNode.fresh(.objectInfo)
        info.parameters["object"] = .string(flag.uuidString)
        info.parameters["asInstance"] = .bool(false)
        let out = GeometryNode(name: "Out", kind: .groupOutput)
        let graph = GeometryNodeGraph(nodes: [info, out], links: [NodeLink(fromNodeID: info.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")],
                                      formatVersion: 2)
        doc = try run(doc, .setGeometryGraph(objectID: reader.id, graph: graph))
        let live = SceneEvaluator()
        for evaluator in [SceneEvaluator(mode: .differential), live, live] {
            for frame in [10, 12, 11] {
                let packet = evaluator.evaluate(snapshot: doc, clipID: clip, frame: frame)
                XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
                assertClose(points(try shown(packet, reader.id).meshHandle), frames[frame - 10])
                let read = try XCTUnwrap(evaluator.geometryScene(for: reader.id, graph: graph, snapshot: doc, clipID: clip, frame: frame)?.objects[flag]?.mesh)
                assertClose(points(read), frames[frame - 10])
            }
        }
    }
}
