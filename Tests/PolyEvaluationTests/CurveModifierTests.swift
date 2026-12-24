import XCTest
import simd
import PolyCore
import PolyEvaluation

final class CurveModifierTests: XCTestCase {
    private struct Fixture {
        var scene: DocumentSnapshot
        let host: ObjectID, curve: ObjectID, modifier: ModifierID
    }

    private let arc = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [1, 0, 0]), CurvePoint([3, 2, 1], incoming: [3, 1, 0])], basis: .bezier)

    private func fixture(_ curve: CurveSource? = nil, at place: Transform = .identity,
                         _ kind: (ObjectID) -> SurfaceModifier) throws -> Fixture {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let mesh = MeshHandle.plane(width: 2, depth: 0.5, segX: 20, segZ: 2)
        let path = SceneObject(name: "Path", collectionID: root, transform: place, kind: .mesh(.init(meshID: MeshID())))
        let modifier = ModifierSpec(kind: .surface(kind(path.id)))
        let host = SceneObject(name: "Strip", collectionID: root, kind: .mesh(.init(meshID: mesh.meshID)))
        for command in [DocumentCommand.addObject(object: host, mesh: mesh), .addGeometry(object: path, source: .curve(curve ?? arc)),
                        .addModifier(objectID: host.id, modifier: modifier)] {
            scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        return Fixture(scene: scene, host: host.id, curve: path.id, modifier: modifier.id)
    }

    private func result(_ f: Fixture, clip: ClipID? = nil, frame: Int = 0, evaluator: SceneEvaluator = SceneEvaluator()) throws
        -> (key: String, points: [SIMD3<Double>], messages: [String]) {
        let packet = evaluator.evaluate(snapshot: f.scene, clipID: clip, frame: frame)
        let instance = try XCTUnwrap(packet.instances.first { $0.objectID == f.host })
        let mesh = try XCTUnwrap(packet.meshes[instance.contentKey])
        defer { withExtendedLifetime(packet) {} }
        return (instance.contentKey, mesh.meshHandle.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) },
                packet.diagnostics.filter { $0.severity != .info }.map(\.message))
    }

    func testEditingTiltingAndMovingTheCurveUpdateTheResult() throws {
        let place = Transform(translation: [5, 1, -2], rotation: Quatd(axis: [0, 0, 1], angleRadians: 0.5))
        for kind in [{ SurfaceModifier.curve(.init(target: $0)) }, { SurfaceModifier.curveArray(.init(target: $0, count: 3)) }] {
            var f = try fixture(at: place, kind)
            let evaluator = SceneEvaluator()
            let first = try result(f, evaluator: evaluator)
            XCTAssertEqual(first.messages, [])
            let path = try CurvePath(arc, transform: place.matrix)
            let expected = path.frame(at: 0).position
            XCTAssertLessThan(first.points.map { simd_distance($0, expected) }.min() ?? 1, 1.01, "The result is not at the curve")
            XCTAssertEqual(try result(f, evaluator: evaluator).key, first.key)
            // Moving both together keeps the shape in the object's own space.
            var both = f
            for id in [f.host, f.curve] { both.scene.objects[id]?.transform.translation += [0, 4, 0] }
            XCTAssertEqual(try result(both, evaluator: evaluator).key, first.key)

            f.scene.objects[f.curve]?.transform.translation.x += 1
            let moved = try result(f, evaluator: evaluator)
            XCTAssertNotEqual(moved.key, first.key)
            for (a, b) in zip(first.points, moved.points) { XCTAssertEqual(simd_distance(a + SIMD3(1, 0, 0), b), 0, accuracy: 1e-9) }
            var edited = arc
            edited.points[1].tilt = 0.8
            f.scene = try DocumentReducer.apply(command: .reviseGeometry(objectID: f.curve, source: .curve(edited)), to: f.scene, selection: .init()).get().snapshot
            let tilted = try result(f, evaluator: evaluator)
            XCTAssertNotEqual(tilted.key, moved.key)
            XCTAssertNotEqual(tilted.points, moved.points)
        }
    }

    func testKeyedCurveMovesTheResultOnEachFrame() throws {
        var f = try fixture { .curve(.init(target: $0)) }
        let clip = AnimationClip(name: "Move", tracks: [AnimationTrack(target: .objectTranslation(f.curve), keyframes: [
            Keyframe(tick: 0, value: .vec3(.zero), interpolation: .linear),
            Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .vec3([0, 2, 0]), interpolation: .linear)])])
        f.scene.clips[clip.id] = clip
        let evaluator = SceneEvaluator()
        let start = try result(f, clip: clip.id, evaluator: evaluator).points
        let middle = try result(f, clip: clip.id, frame: 12, evaluator: evaluator).points
        for (a, b) in zip(start, middle) { XCTAssertLessThan(simd_distance(a + SIMD3(0, 1, 0), b), 1e-6) }
    }

    func testUnusableCurvesSayWhyAndLeaveTheMeshAlone() throws {
        let good = try fixture { .curveArray(.init(target: $0)) }
        let original = try XCTUnwrap(good.scene.objects[good.host]?.kind.meshData.flatMap { good.scene.meshes[$0.meshID] })
        let points = original.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        func check(_ scene: DocumentSnapshot, _ target: ObjectID?, _ message: String, line: UInt = #line) throws {
            for operation in [SurfaceModifier.curve(.init(target: target)), .curveArray(.init(target: target))] {
                var f = good
                f.scene = scene
                let spec = ModifierSpec(id: good.modifier, kind: .surface(operation))
                f.scene = try DocumentReducer.apply(command: .updateModifier(objectID: f.host, modifier: spec), to: f.scene, selection: .init()).get().snapshot
                let now = try result(f)
                XCTAssertEqual(now.points, points, line: line)
                XCTAssertTrue(now.messages.contains { $0.contains(message) }, "\(now.messages)", line: line)
            }
        }
        try check(good.scene, nil, "Choose a curve")
        try check(good.scene, ObjectID(), "was deleted")
        try check(good.scene, good.host, "this object itself")
        // Deleting the curve takes the modifier along.
        let deleted = try DocumentReducer.apply(command: .deleteObjects(objectIDs: [good.curve], keepChildren: true), to: good.scene, selection: .init()).get().snapshot
        XCTAssertEqual(deleted.objects[good.host]?.kind.meshData?.modifiers, [])
        let converted = try DocumentReducer.apply(command: .convertGeometry(objectID: good.curve, duplicate: false), to: good.scene, selection: .init()).get().snapshot
        try check(converted, good.curve, "not an editable curve")
        var flat = good.scene
        let source = try XCTUnwrap(flat.objects[good.curve]?.kind.meshData?.meshID)
        flat.geometrySources[source] = .curve(CurveSource(points: [CurvePoint(.zero), CurvePoint([1e-7, 0, 0])]))
        try check(flat, good.curve, "too short")
    }

    func testCopyAndTriangleLimitsAreNamedBeforeWorkStarts() throws {
        for (settings, message) in [(CurveArraySettings(target: nil, spacing: .distance, distance: 1e-5), "more than 100000 copies"),
                                    (CurveArraySettings(target: nil, count: 100), "8000 triangles, over the limit of 1000")] {
            let f = try fixture { id in
                var copy = settings
                copy.target = id
                return .curveArray(copy)
            }
            let packet = SceneEvaluator().evaluate(snapshot: f.scene, frame: 0, maxTriangles: 1000)
            XCTAssertTrue(packet.diagnostics.contains { $0.message.contains(message) }, "\(packet.diagnostics.map(\.message))")
        }
    }

    func testApplyDuplicateAndUndo() throws {
        let f = try fixture { .curveArray(.init(target: $0, spacing: .fit)) }
        let shown = try result(f).points
        let history = TransactionHistory(initialSnapshot: f.scene)
        XCTAssertTrue(history.commit(command: .duplicateObjects(objectIDs: [f.host, f.curve], linked: false, offset: [0, 0, 3])).isCommitted)
        let copies = history.committedSnapshot.objects.values.filter { ![f.host, f.curve].contains($0.id) }
        let copiedCurve = try XCTUnwrap(copies.first { history.committedSnapshot.curveSource(for: $0.id) != nil }?.id)
        XCTAssertEqual(copies.compactMap { $0.kind.meshData?.modifiers.first?.kind.targetObjectID }, [copiedCurve])
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot.semanticHash(), f.scene.semanticHash())
        // Alone, a copy keeps following the same curve.
        let alone = try DocumentReducer.apply(command: .duplicateObjects(objectIDs: [f.host], linked: false, offset: .zero), to: f.scene, selection: .init()).get()
        XCTAssertEqual(alone.createdObjectIDs.compactMap { alone.snapshot.objects[$0]?.kind.meshData?.modifiers.first?.kind.targetObjectID }, [f.curve])

        let applied = try ModifierStackEvaluator.applyThrough(modifierID: f.modifier, on: f.host, snapshot: f.scene, clipID: nil, frame: 0)
        defer { withExtendedLifetime(applied.mesh) {} }
        XCTAssertEqual(applied.mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }, shown)
        XCTAssertTrue(applied.remainingModifiers.isEmpty)
    }

    func testStraightArrayIsUntouched() throws {
        let kind = ModifierKind.array(count: 3, offset: [2, 0, 0], rotationDegrees: .zero, scale: .one)
        XCTAssertFalse(kind.isCurveModifier || kind.isSurfaceModifier)
        XCTAssertEqual(kind.retargetingCurve([ObjectID(): ObjectID()]), kind)
        let cube = MeshHandle.cube(size: .one)
        let mesh = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [ModifierSpec(kind: kind)]).mesh
        XCTAssertEqual(mesh.bounds.max.x, 4.5, accuracy: 1e-9)
    }
}
