import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class EditableCurveEvaluationTests: XCTestCase {
    func testQ12FollowCurveRespondsToLocalEditsAndWorldTransformAtSameTick() throws {
        let history = TransactionHistory(initialSnapshot: .makeEmpty())
        let root = history.currentSnapshot.rootCollectionID
        let id = MeshID()
        let path = SceneObject(name: "Orbit", collectionID: root, transform: Transform(translation: SIMD3(4, 0, 0)),
                               kind: .mesh(MeshObjectData(meshID: id)))
        let driver = ObjectConstraint(kind: .followCurve(targetObjectID: path.id, speed: 0.25, phase: 0, alignToTangent: true))
        let child = SceneObject(name: "Marker", collectionID: root, kind: .empty, constraints: [driver])
        XCTAssertTrue(history.commit(command: .addGeometry(object: path, source: .curve(.circle()))).isCommitted)
        XCTAssertTrue(history.commit(command: .addObject(object: child)).isCommitted)
        let pose = EvaluatedPose(evaluatedTick: TimeClock.ticksPerSecond)
        let first = try ConstraintEvaluator.resolve(snapshot: history.currentSnapshot, pose: pose,
            previous: TransformPlan(documentID: history.currentSnapshot.documentID))
        let before = try XCTUnwrap(first.matrices[child.id])
        XCTAssertEqual(simd_distance(before.transformPoint(.zero), SIMD3(4, -2, 0)), 0, accuracy: 1e-8)
        XCTAssertEqual(simd_distance(before.transformDirection(SIMD3(0, 0, -1)), SIMD3(-1, 0, 0)), 0, accuracy: 1e-7)
        XCTAssertTrue(history.commit(command: .reviseGeometry(objectID: path.id, source: .curve(.circle(radius: 3)))).isCommitted)
        let edited = try ConstraintEvaluator.resolve(snapshot: history.currentSnapshot, pose: pose, previous: first)
        let after = try XCTUnwrap(edited.matrices[child.id])
        XCTAssertEqual(simd_distance(after.transformPoint(.zero), SIMD3(4, -3, 0)), 0, accuracy: 1e-8)
        XCTAssertEqual(edited.recomputed, 2)
        let unchanged = try ConstraintEvaluator.resolve(snapshot: history.currentSnapshot, pose: pose, previous: edited)
        XCTAssertEqual(unchanged.recomputed, 0)
    }
}
