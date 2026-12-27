import PolyCore
import PolyGeometry
@testable import PolyEvaluation
import XCTest
import simd

final class MeshCachePlaybackTests: XCTestCase {
    private func points(_ mesh: MeshHandle) -> [SIMD3<Double>] {
        withExtendedLifetime(mesh) { mesh.vertices.map { SIMD3(pgVec3d: $0.position) } }
    }

    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    private func shown(_ doc: DocumentSnapshot, _ id: ObjectID, _ clip: ClipID, _ frame: Int, _ evaluator: SceneEvaluator = .init()) throws -> [SIMD3<Double>] {
        let packet = evaluator.evaluate(snapshot: doc, clipID: clip, frame: frame)
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        return points(try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle))
    }

    private func assertClose(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>], line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, line: line)
        XCTAssertLessThan(zip(a, b).map { simd_distance($0, $1) }.max() ?? 1, 1e-4, line: line)
    }

    /// A sheet that physics lifts by one metre in four frames.
    private func solved() throws -> (doc: DocumentSnapshot, id: ObjectID, clip: AnimationClip, frames: [[SIMD3<Double>]]) {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.plane(width: 2, depth: 2, segX: 2, segZ: 2)
        doc = try run(doc, .addObject(object: SceneObject(name: "Sheet", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID))), mesh: mesh))
        let id = doc.objectOrder.last!, frames = (0...4).map { step in points(mesh).map { $0 + [0, Double(step) / 4, 0] } }
        let clip = AnimationClip(name: "Physics", fps: 24, startFrame: 0, endFrame: 4)
        doc = try run(doc, .setPhysicsResult(PhysicsBake(clip: clip, inputs: "x", motions: [id: MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: frames)])))
        return (doc, id, clip, frames)
    }

    private func foldedSheet(columns: Int = 2, lift: Bool = true) throws -> (DocumentSnapshot, ObjectID, MeshHandle, MeshMotion) {
        let plane = MeshHandle.plane(segX: UInt32(columns))
        let cage = lift ? try plane.transformVertices(vertexIDs: [plane.vertices[0].id],
            transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh : plane
        let rest = points(cage)
        var end = rest
        if columns == 2 {
            end[2].z += 1.2
            end[5].z -= 1.2
        } else {
            end[3] += [-1.25, 0, -1.25]
        }
        let motion = try MeshMotion(mesh: cage, fps: 24, startFrame: 0, frames: [rest, end])
        let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Fold", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cage.meshID, modifiers: [sub])))
        doc = try run(doc, .addObject(object: object, mesh: cage))
        doc = try run(doc, .setMeshCaches([object.id: MeshCache(motion: motion, name: "Fold")]))
        return (doc, object.id, cage, motion)
    }

    private func surface(_ packet: RenderPacket, _ id: ObjectID) throws -> MeshHandle {
        XCTAssertFalse(packet.hasBlockingErrors)
        XCTAssertEqual(packet.stats.replayDifferences, [])
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == id })
        return try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle)
    }

    func testCachedFoldsMatchLiveSubdivision() throws {
        for (columns, lift) in [(2, true), (2, false), (1, true)] {
            var (doc, id, cage, motion) = try foldedSheet(columns: columns, lift: lift)
            let original = try cage.encodeMPMesh().get()
            let rest = points(cage)
            let evaluator = SceneEvaluator(mode: .differential)
            let playback = MeshMotionPlayback()
            let frame = TimeClock.frameToTicks(frame: 1, fps: 24)
            // A loaded cache already includes the effects of these bones and keys.
            var rig = SkeletonResource.makeTwoBoneRig()
            rig.poseOverrides[rig.joints[0].id] = Transform(translation: [0, 3, 0])
            doc.skeletons[rig.id] = rig
            var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
            data.skinBinding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: [cage.vertices[0].id: VertexSkinInfluence()])
            data.shapeKeys = [ShapeKey(name: "Already baked", weight: 1, vertexDeltas: [cage.vertices[0].id: [0, 2, 0]])]
            doc.objects[id]?.kind = .mesh(data)
            for tick in [0, frame / 2, frame, frame, 0, frame] {
                let sample = motion.positions(at: Double(tick) / Double(frame))
                let played = playback.playing(doc, clipID: nil, tick: tick, reference: false)
                let moved = try XCTUnwrap(played.snapshot.objects[id]?.kind.meshData)
                XCTAssertNil(moved.skinBinding)
                XCTAssertTrue(moved.shapeKeys.isEmpty)
                let raw = try XCTUnwrap(played.snapshot.meshes[moved.meshID])
                XCTAssertEqual(points(raw), sample)
                XCTAssertEqual(raw.hasQuadSplits, lift)
                XCTAssertEqual(raw.hasFolds, columns == 2 && tick == frame)
                XCTAssertEqual(raw.faceCount, cage.faceCount)

                // Use the exact decoded sample so quantization cannot disguise a different stencil.
                var live = doc
                live.meshCaches[id] = nil
                var model = data
                model.skinBinding = nil
                let deltas = Dictionary(uniqueKeysWithValues: rest.indices.map { (cage.vertices[$0].id, sample[$0] - rest[$0]) })
                model.shapeKeys = [ShapeKey(name: "Pose", weight: 1, vertexDeltas: deltas)]
                live.objects[id]?.kind = .mesh(model)
                let expected = try surface(SceneEvaluator(mode: .reference).evaluate(snapshot: live, quality: .full), id)
                let output = try surface(evaluator.evaluate(snapshot: doc, tick: tick, quality: .full), id)
                XCTAssertEqual(expected.vertexCount, columns == 2 ? 15 : 9)
                XCTAssertEqual(output.vertexCount, expected.vertexCount)
                XCTAssertEqual(MeshMotion.topology(of: output), MeshMotion.topology(of: expected))
                XCTAssertEqual(output.faces.map(\.id), expected.faces.map(\.id))
                assertClose(points(output), points(expected))
                XCTAssertEqual(output.withoutFolds.validate().status, .ok)
            }
            XCTAssertEqual(try doc.meshes[cage.meshID]?.encodeMPMesh().get(), original)
        }
    }

    func testSameCacheFrameRechecksTheStackAndTriangleLimit() throws {
        var (doc, id, _, motion) = try foldedSheet()
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let sub = data.modifiers[0], zero = ModifierSpec(kind: .subdivide(levels: 0, viewportLevels: 0, preserveBoundaries: true))
        let tick = TimeClock.frameToTicks(frame: 1, fps: 24)
        let evaluator = SceneEvaluator(mode: .differential)
        for stack in [[sub], [], [sub], [zero], [sub]] {
            data.modifiers = stack
            doc.objects[id]?.kind = .mesh(data)
            let mesh = try surface(evaluator.evaluate(snapshot: doc, tick: tick, quality: .full, maxTriangles: 16), id)
            if stack == [sub] {
                XCTAssertEqual(mesh.vertexCount, 15)
                XCTAssertEqual(mesh.faceCount, 8)
            } else {
                XCTAssertEqual(mesh.validate().status, .ok)
                XCTAssertFalse(mesh.hasFolds)
                XCTAssertEqual(points(mesh), motion.positions(at: 1))
            }
        }
        let short = evaluator.evaluate(snapshot: doc, tick: tick, quality: .full, maxTriangles: 15)
        XCTAssertTrue(short.hasBlockingErrors)
        XCTAssertEqual(short.stats.replayDifferences, [])
        let fallback = try XCTUnwrap(short.instances.first { $0.objectID == id }.flatMap { short.meshes[$0.contentKey]?.meshHandle })
        XCTAssertEqual(fallback.validate().status, .ok)
        XCTAssertFalse(fallback.hasFolds)
    }

    func testStaticEditAndCacheWithIdenticalPositionsChooseDifferentParents() throws {
        let (doc, id, cage, motion) = try foldedSheet(columns: 1)
        var edit = doc
        edit.meshCaches[id] = nil
        edit.meshes[cage.meshID] = try XCTUnwrap(cage.deformed(to: motion.positions(at: 1)))
        let evaluator = SceneEvaluator(mode: .differential)
        for cached in [false, true, false, true] {
            let packet = evaluator.evaluate(snapshot: cached ? doc : edit, frame: 1, quality: .full)
            XCTAssertEqual(try surface(packet, id).vertexCount, cached ? 9 : 11)
        }
    }

    func testMaterialBoundaryStaysExplicitBesideACachedFold() throws {
        var (doc, id, cage, motion) = try foldedSheet()
        let half = try XCTUnwrap(cage.faces.first { $0.cornerCount == 3 })
        let marked = try cage.setFaceAttributes(faceIDs: [half.id], materialSlot: 1).get().mesh
        doc.meshes[cage.meshID] = marked
        let evaluator = SceneEvaluator(mode: .differential)
        for frame in [0, 1, 0] {
            let actual = try surface(evaluator.evaluate(snapshot: doc, frame: frame, quality: .full), id)
            let posed = try XCTUnwrap(marked.deformedKeepingFolds(to: motion.positions(at: Double(frame))))
            let expected = try posed.applySubdivide(levels: 1, preserveBoundaries: true, keepsFolds: true).get().mesh
            XCTAssertEqual(actual.vertexCount, 17)
            XCTAssertEqual(MeshMotion.topology(of: actual), MeshMotion.topology(of: expected))
            XCTAssertEqual(actual.faces.map(\.materialSlot), expected.faces.map(\.materialSlot))
            assertClose(points(actual), points(expected))
        }
    }

    func testInvalidSamplesDoNotGetAFoldCertificate() throws {
        var (doc, id, cage, _) = try foldedSheet()
        var bad = points(cage)
        bad[0].y = .nan
        XCTAssertThrowsError(try MeshMotion(mesh: cage, fps: 24, startFrame: 0, frames: [bad]))
        bad[0] = bad[1]
        XCTAssertNil(cage.deformedKeepingFolds(to: bad))
        doc.meshCaches[id]?.motion = try MeshMotion(mesh: cage, fps: 24, startFrame: 0, frames: [bad])
        let played = MeshMotionPlayback().playing(doc, clipID: nil, tick: 0, reference: false)
        let data = try XCTUnwrap(played.snapshot.objects[id]?.kind.meshData)
        let moved = try XCTUnwrap(played.snapshot.meshes[data.meshID])
        XCTAssertNil(played.keys[id])
        XCTAssertFalse(moved.hasFolds)
        XCTAssertTrue(moved.isReadOnlyPreview || moved.validate().status == .ok)
    }

    func testRecordedMotionPlaysWithoutWhatItCameFrom() throws {
        let (doc, id, clip, frames) = try solved()
        let motion = try MotionRecording(doc, objectID: id, clipID: clip.id).motion()
        XCTAssertEqual(motion.frameCount, 5)
        var still = doc
        still.physics = nil
        still.meshMotions = [:]
        still.clips[clip.id] = clip
        assertClose(try shown(still, id, clip.id, 4), frames[0])
        let playing = try run(still, .setMeshCaches([id: MeshCache(motion: motion, name: "Sheet")])), evaluator = SceneEvaluator()
        for frame in [0, 1, 3, 4, 2] { assertClose(try shown(playing, id, clip.id, frame, evaluator), frames[frame]) }
        assertClose(try shown(playing, id, clip.id, 9, evaluator), frames[4])
    }

    func testSpeedStartRepeatAndSwitch() throws {
        let (doc, id, clip, frames) = try solved()
        var still = doc
        still.physics = nil
        still.meshMotions = [:]
        still.clips[clip.id] = clip
        let motion = try MotionRecording(doc, objectID: id, clipID: clip.id).motion()
        func at(_ frame: Int, _ edit: (inout MeshCache) -> Void) throws -> [SIMD3<Double>] {
            var cache = MeshCache(motion: motion, name: "Sheet")
            edit(&cache)
            return try shown(run(still, .setMeshCaches([id: cache])), id, clip.id, frame)
        }
        assertClose(try at(2) { $0.speed = 2 }, frames[4])
        assertClose(try at(3) { $0.delay = 1.0 / 24 }, frames[2])
        assertClose(try at(5) { $0.repeats = true }, frames[1])
        assertClose(try at(4) { $0.isPlaying = false }, frames[0])
    }

    func testAChangedMeshSaysWhyItStandsStill() throws {
        let (doc, id, clip, _) = try solved()
        var changed = try run(doc, .setMeshCaches([id: MeshCache(motion: MotionRecording(doc, objectID: id, clipID: clip.id).motion(), name: "Sheet")]))
        changed.physics = nil
        changed.meshMotions = [:]
        changed.clips[clip.id] = clip
        let other = MeshHandle.plane(width: 2, depth: 2, segX: 3, segZ: 3), meshID = try XCTUnwrap(changed.objects[id]?.kind.meshData?.meshID)
        changed.meshes[meshID] = other
        let packet = SceneEvaluator().evaluate(snapshot: changed, clipID: clip.id, frame: 4)
        XCTAssertTrue(packet.diagnostics.contains { $0.code == "MOTION_CACHE_MISMATCH" })
        assertClose(try shown(changed, id, clip.id, 4), points(other))
    }
}
