import XCTest
import simd
import PolyCore
import PolyEvaluation

final class ChildOfTests: XCTestCase {
    func testChildOfMatchesBlenderDepsgraph() throws {
        struct Reference: Decodable {
            let initialInverse: [Double]
            let samples: [String: [Double]]
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/ChildOf/samples.json")
        let expected = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
        var scene = DocumentSnapshot.makeEmpty()
        func empty(_ name: String, _ t: SIMD3<Double>, _ r: SIMD3<Double>, _ s: SIMD3<Double>) -> ObjectID {
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID,
                transform: Transform(translation: t, rotation: .fromEulerXYZDegrees(r), scale: s), kind: .empty)
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            return object.id
        }
        let owner = empty("Owner", [1,3,2], [10,20,30], [1,1.5,0.7])
        let parent = empty("Parent", [1,2,3], [0,-25,0], [1,1,1])
        scene.objects[owner]?.parentID = parent
        let target = empty("Aim", [2,-2,1], [34,25,86], [2,1,0.5])
        let other = empty("Other", [0,0,-1], [0,0,15], [1,1,1])
        let evaluator = SceneEvaluator()
        var visited = Set<String>()
        var maximumError = 0.0
        func compare(_ name: String) throws {
            let packet = evaluator.evaluate(snapshot: scene, frame: 0)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            let actual = try XCTUnwrap(packet.worldMatrices[owner])
            let reference = try XCTUnwrap(expected.samples[name])
            XCTAssertEqual(reference.count, 16)
            for i in reference.indices {
                let delta = abs(actual[i / 4][i % 4] - reference[i])
                maximumError = max(maximumError, delta)
                XCTAssertLessThan(delta, 1e-5, "\(name) element \(i)")
            }
            visited.insert(name)
        }

        let initial = try ChildOfMotion.inverse(snapshot: scene, target: target, clipID: nil, frame: 0)
        XCTAssertEqual(expected.initialInverse.count, 16)
        for (value, reference) in zip(initial.values, expected.initialInverse) {
            XCTAssertEqual(value, reference, accuracy: 1e-5)
        }
        scene.objects[owner]?.constraints = [ObjectConstraint(kind: .childOf(targetObjectID: target, inverse: initial))]
        try compare("auto")
        scene.objects[target]?.transform.translation = [-2,1,1]
        scene.objects[target]?.transform.scale = [1.9,1.1,0.6]
        try compare("moved")
        scene.objects[owner]?.constraints[0].influence = 0.35
        try compare("partial")
        scene.objects[owner]?.constraints[0].kind = .childOf(targetObjectID: other, inverse: initial)
        try compare("retarget")
        let rebound = try ChildOfMotion.inverse(snapshot: scene, target: other, clipID: nil, frame: 0)
        scene.objects[owner]?.constraints[0].kind = .childOf(targetObjectID: other, inverse: rebound)
        try compare("set")
        scene.objects[owner]?.constraints[0].kind = .childOf(targetObjectID: other)
        try compare("clear")
        scene.objects[owner]?.constraints[0].kind = .childOf(targetObjectID: target)
        try compare("shear")
        scene.objects[target]?.transform.scale = [-1.5,-1.5,-1.5]
        try compare("reflection")
        scene.objects[owner]?.constraints[0].influence = 0
        try compare("zero")
        scene.objects[owner]?.constraints[0].influence = 1
        scene.objects[owner]?.constraints[0].enabled = false
        try compare("muted")
        XCTAssertEqual(visited, Set(expected.samples.keys))
        print("Child Of \(visited.count) Blender matrices, maximum absolute element error \(maximumError)")
    }

    func testChildOfUndoAndCycleSafety() throws {
        let scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let target = try XCTUnwrap(scene.objectOrder.first { $0 != owner })
        let history = TransactionHistory(initialSnapshot: scene)
        let inverse = try ChildOfMotion.inverse(snapshot: scene, target: target, clipID: nil, frame: 0)
        var child = ObjectConstraint(kind: .childOf(targetObjectID: target, inverse: inverse))
        XCTAssertTrue(history.commit(command: .addConstraint(objectID: owner, constraint: child)).isCommitted)
        let bound = history.currentSnapshot.semanticHash()
        child.kind = .childOf(targetObjectID: target)
        XCTAssertTrue(history.commit(command: .updateConstraint(objectID: owner, constraint: child)).isCommitted)
        let cleared = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(bound, cleared)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), bound)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), cleared)
        let back = ObjectConstraint(kind: .copyLocation(targetObjectID: owner, useX: true, useY: true, useZ: true, offset: .zero))
        XCTAssertFalse(history.commit(command: .addConstraint(objectID: target, constraint: back)).isCommitted)
        XCTAssertFalse(history.commit(command: .addConstraint(objectID: owner, constraint: child)).isCommitted)
        XCTAssertFalse(history.commit(command: .deleteObjects(objectIDs: [target], keepChildren: true)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), cleared)
        var corrupt = history.currentSnapshot
        corrupt.objects[target]?.parentID = owner
        let failed = SceneEvaluator().evaluate(snapshot: corrupt, frame: 0)
        XCTAssertTrue(failed.worldMatrices.isEmpty)
        XCTAssertTrue(failed.diagnostics.contains { $0.code == "EVAL_CONSTRAINT_CYCLE" })
        corrupt.objects[owner]?.constraints[0].enabled = false
        XCTAssertFalse(SceneEvaluator().evaluate(snapshot: corrupt, frame: 0).hasBlockingErrors)
        XCTAssertThrowsError(try ChildOfInverse(targetWorld: simd_double4x4(diagonal: [0,1,1,1])))
    }

    func testEvaluatedBindStackOrderingAndKeyedInfluence() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let goal = SceneObject(name: "Goal", collectionID: doc.rootCollectionID, kind: .empty, constraints: [
            .init(kind: .followPath(controlPoints: [.zero, [4,0,0]], cyclic: false, speed: 0.5, phase: 0, alignToTangent: false))
        ])
        let host = SceneObject(name: "Host", collectionID: doc.rootCollectionID, kind: .empty)
        doc.objects = [host.id: host, goal.id: goal]
        doc.objectOrder = [host.id, goal.id]
        let clip = AnimationClip(name: "Switch", endFrame: 48)
        doc.clips[clip.id] = clip
        let inverse = try ChildOfMotion.inverse(snapshot: doc, target: goal.id, clipID: clip.id, frame: 24)
        XCTAssertEqual(inverse.matrix[3].x, -2, accuracy: 1e-10)
        let child = ObjectConstraint(influence: 0, kind: .childOf(targetObjectID: goal.id, inverse: inverse))
        doc.objects[host.id]?.constraints = [
            .init(kind: .limitLocation(min: [1,0,0], max: nil)), child,
            .init(kind: .limitLocation(min: nil, max: [2,1,1]))
        ]
        let path = AnimatedPath(host.id.rawValue, .constraintInfluence, element: child.id)
        doc.propertyAnimation = PropertyAnimation(curves: [.init(clipID: clip.id, target: path, keys: [
            .init(tick: 0, value: .scalar(0)), .init(tick: clip.endTick, value: .scalar(1))
        ])])
        let evaluator = SceneEvaluator()
        let baked = try AnimationEvaluator.bakedAction(snapshot: doc, clipID: clip.id)
        doc.clips[baked.id] = baked
        // Two-point Catmull–Rom with repeated endpoint controls, then the keyed influence and outer limit.
        for (frame, x) in [(0,1.0), (12,0.703125), (24,1.0), (36,1.890625), (48,2.0), (12,0.703125)] {
            let packet = evaluator.evaluate(snapshot: doc, clipID: clip.id, frame: frame)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            XCTAssertEqual(try XCTUnwrap(packet.worldMatrices[host.id])[3].x, x, accuracy: 1e-9)
            let bakedPose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: baked.id, frame: frame).pose
            XCTAssertEqual(try XCTUnwrap(bakedPose.objectTransforms[host.id]).translation.x, x, accuracy: 1e-9)
        }
    }

    func testTwoTargetHandoffAndPoseDependentCycle() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let left = SceneObject(name: "Left", collectionID: scene.rootCollectionID,
            transform: Transform(translation: [-3,0,0]), kind: .empty)
        let right = SceneObject(name: "Right", collectionID: scene.rootCollectionID,
            transform: Transform(translation: [2,0,0]), kind: .empty)
        let first = ObjectConstraint(influence: 0, kind: .childOf(targetObjectID: left.id))
        let second = ObjectConstraint(influence: 0, kind: .childOf(targetObjectID: right.id))
        let item = SceneObject(name: "Item", collectionID: scene.rootCollectionID,
            kind: .empty, constraints: [first, second])
        scene.objects = [left.id: left, right.id: right, item.id: item]
        scene.objectOrder = [item.id, left.id, right.id]
        let clip = AnimationClip(name: "Pass", endFrame: 24)
        scene.clips[clip.id] = clip
        func switchAtTwelve(_ constraint: ObjectConstraint, from value: Double) -> PropertyCurve {
            let path = AnimatedPath(item.id.rawValue, .constraintInfluence, element: constraint.id)
            return PropertyCurve(clipID: clip.id, target: path, keys: [
                .init(tick: 0, value: .scalar(value), interpolation: .step),
                .init(tick: clip.tick(atFrame: 12), value: .scalar(1 - value))
            ])
        }
        scene.propertyAnimation = PropertyAnimation(curves: [switchAtTwelve(first, from: 1), switchAtTwelve(second, from: 0)])
        let evaluator = SceneEvaluator()
        for (frame, x) in [(11,-3.0), (12,2.0), (24,2.0), (11,-3.0)] {
            let packet = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame)
            XCTAssertEqual(try XCTUnwrap(packet.worldMatrices[item.id])[3].x, x, accuracy: 1e-10)
        }
        scene.objects[right.id]?.parentID = item.id
        XCTAssertFalse(evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 11).hasBlockingErrors)
        let cycle = evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 12)
        XCTAssertTrue(cycle.worldMatrices.isEmpty)
        XCTAssertTrue(cycle.diagnostics.contains { $0.code == "EVAL_CONSTRAINT_CYCLE" })
        XCTAssertFalse(evaluator.evaluate(snapshot: scene, clipID: clip.id, frame: 11).hasBlockingErrors)
    }
}
