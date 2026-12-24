import XCTest
import PolyCore
@testable import PolyEvaluation
import simd

final class BoneRelationTests: XCTestCase {
    /// Bones stacked upward, each half a meter long.
    private func chain(_ count: Int, connected: Bool = false) throws -> SkeletonResource {
        var joints = [JointNode]()
        for i in 0..<count {
            joints.append(JointNode(name: "Bone \(i)", parentJointID: joints.last?.id,
                                    restLocalTransform: Transform(translation: i == 0 ? .zero : [0, 0.5, 0]), boneLength: 0.5))
        }
        var rig = SkeletonResource(name: "Tail", joints: joints)
        rig.recomputeInverseBindMatrices()
        if connected { rig.rigAuthoring = RigAuthoring(); rig.rigAuthoring?.connectedJoints = joints.dropFirst().map(\.id) }
        try rig.validateRig()
        return rig
    }

    private func solve(_ rig: SkeletonResource, objects: [ObjectID: simd_double4x4] = [:], curves: [ObjectID: CurveSource] = [:]) throws -> EvaluatedSkeleton {
        try SkinningEvaluator.checkedSkeleton(rig, pose: .init(), objectWorldMatrices: objects, curves: curves)
    }

    private func axis(_ matrix: simd_double4x4?, _ k: Int) throws -> SIMD3<Double> {
        let m = try XCTUnwrap(matrix)[k]
        return simd_normalize(SIMD3(m.x, m.y, m.z))
    }

    private func line(_ points: [SIMD3<Double>]) -> CurveSource {
        CurveSource(points: points.map { CurvePoint($0) }, basis: .poly)
    }

    func testDampedTrackAimsEveryAxisWithoutRoll() throws {
        var rig = try chain(2)
        let target = ObjectID(), place = SIMD3<Double>(2, 1.5, -1)
        for choice in TrackAimAxis.allCases {
            try rig.setRelations([.init(jointID: rig.joints[1].id, kind: .dampedTrack(target: .object(target), axis: choice))])
            let solved = try solve(rig, objects: [target: Transform(translation: place).matrix])
            let world = try XCTUnwrap(solved.jointWorldMatrices[rig.joints[1].id])
            let aim = SkinningEvaluator.extractRotation(world).rotate(choice.unitVector)
            XCTAssertLessThan(simd_distance(aim, simd_normalize(place - [0, 0.5, 0])), 1e-9)
        }
        // Half influence turns half the angle.
        try rig.setRelations([.init(jointID: rig.joints[1].id, kind: .dampedTrack(target: .point([1, 0.5, 0]), axis: .posY), influence: 0.5)])
        XCTAssertLessThan(simd_distance(try axis(solve(rig).jointWorldMatrices[rig.joints[1].id], 1), simd_normalize([1, 1, 0])), 1e-9)
        try rig.setRelations([.init(jointID: rig.joints[1].id, kind: .dampedTrack(target: .object(target), axis: .posY))])
        // The object is gone: this bone has no effect, the others keep their pose, and the rig says so.
        let lost = try solve(rig)
        XCTAssertEqual(lost.missing.map(\.severity), [.warning])
        XCTAssertEqual(lost.missing.first?.message.contains("Damped Track"), true)
        try rig.setRelations([])
        XCTAssertEqual(lost.jointWorldMatrices, try solve(rig).jointWorldMatrices)
    }

    func testLimitRotationIsMeasuredFromRest() throws {
        var rig = try chain(2)
        let bone = rig.joints[1].id
        rig.joints[1].restLocalTransform.rotation = Quatd(axis: [0, 1, 0], angleDegrees: 40)
        rig.recomputeInverseBindMatrices()
        try rig.setRelations([.init(jointID: bone, kind: .limitRotation(minDegrees: [-20, -180, 0], maxDegrees: [20, 180, 0]))])
        for (turn, kept) in [(70.0, 20.0), (-70, -20), (12, 12)] {
            rig.poseOverrides[bone] = Transform(translation: [0, 0.5, 0], rotation: rig.joints[1].restLocalTransform.rotation * Quatd(axis: [1, 0, 0], angleDegrees: turn))
            let expected = rig.joints[1].restLocalTransform.rotation * Quatd(axis: [1, 0, 0], angleDegrees: kept)
            XCTAssertLessThan(SkinningEvaluator.extractRotation(try XCTUnwrap(solve(rig).jointWorldMatrices[bone])).angularDistanceDegrees(to: expected), 1e-6)
        }
        XCTAssertThrowsError(try rig.setRelations([.init(jointID: bone, kind: .limitRotation(minDegrees: [10, 0, 0], maxDegrees: [-10, 0, 0]))]))
    }

    func testCopyRotationFromRestAndFromWorld() throws {
        let a = JointNode(name: "A", restLocalTransform: Transform(translation: [0, 0, 0]), boneLength: 0.5)
        let b = JointNode(name: "B", restLocalTransform: Transform(translation: [1, 0, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90)), boneLength: 0.5)
        // The source comes later in the list, so the order has to follow the relation.
        var rig = SkeletonResource(name: "Pair", joints: [b, a])
        rig.recomputeInverseBindMatrices()
        let turn = Quatd(axis: [0, 1, 0], angleDegrees: 50)
        rig.poseOverrides[a.id] = Transform(rotation: turn)
        try rig.setRelations([.init(jointID: b.id, kind: .copyRotation(source: a.id, fromRest: true))])
        XCTAssertLessThan(SkinningEvaluator.extractRotation(try XCTUnwrap(solve(rig).jointWorldMatrices[b.id])).angularDistanceDegrees(to: b.restLocalTransform.rotation * turn), 1e-6)
        try rig.setRelations([.init(jointID: b.id, kind: .copyRotation(source: a.id, fromRest: false))])
        XCTAssertLessThan(SkinningEvaluator.extractRotation(try XCTUnwrap(solve(rig).jointWorldMatrices[b.id])).angularDistanceDegrees(to: turn), 1e-6)
    }

    func testEveryCurveIsOfferedAlsoOneNoBoneFollowsYet() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube(size: [1, 1, 1])
        let curve = SceneObject(name: "Tail", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        doc.objects[curve.id] = curve
        doc.meshes[mesh.meshID] = mesh
        XCTAssertEqual(doc.curveObjects.count, 0)
        doc.geometrySources[mesh.meshID] = .curve(CurveSource(points: [CurvePoint(.zero), CurvePoint([1, 0, 0])]))
        XCTAssertEqual(doc.curveObjects.map(\.id), [curve.id])
        XCTAssertTrue(doc.rigCurves.isEmpty)
    }

    func testStretchReachesTheTargetAndKeepsVolume() throws {
        var rig = try chain(3, connected: true)
        let bone = rig.joints[1].id, target = SIMD3<Double>(1.2, 0.9, 0.3)
        try rig.setRelations([.init(jointID: bone, kind: .stretchTo(target: .point(target), keepVolume: true))])
        let solved = try solve(rig)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(solved.bones[2].headWorld), target), 1e-9)
        let m = try XCTUnwrap(solved.jointWorldMatrices[bone])
        XCTAssertEqual(abs(simd_determinant(m.upperLeft3x3)), 1, accuracy: 1e-9)
        XCTAssertEqual(rig.joints[1].inverseBindMatrix, try chain(3).joints[1].inverseBindMatrix)
    }

    func testSplineKeepsLengthsOrFillsTheCurve() throws {
        let curve = ObjectID(), source = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [1, 0, 0]), CurvePoint([2, 1.5, 1], incoming: [1, 1.5, 0])], basis: .bezier)
        let placed = [curve: Transform(translation: [3, 0, 0], scale: [2, 2, 2]).matrix]
        var rig = try chain(5, connected: true)
        let last = rig.joints[4].id
        for stretch in [false, true] {
            try rig.setRelations([.init(jointID: last, kind: .splineIK(curve: curve, chainLength: 5, stretch: stretch, twistDegrees: 0))])
            let solved = try solve(rig, objects: placed, curves: [curve: source])
            let path = try CurvePath(source, transform: XCTUnwrap(placed[curve]))
            XCTAssertLessThan(simd_distance(solved.bones[0].headWorld, [3, 0, 0]), 1e-9)
            for (a, b) in zip(solved.bones, solved.bones.dropFirst()) {
                if !stretch { XCTAssertEqual(simd_distance(a.headWorld, b.headWorld), 0.5, accuracy: 1e-8) }
                let near = (0...4000).map { simd_distance(path.frame(at: path.length * Double($0) / 4000).position, b.headWorld) }.min()
                XCTAssertLessThan(try XCTUnwrap(near), 2e-3)
            }
            if stretch {
                // Spread evenly over the whole curve. Bones move, they do not shear.
                XCTAssertLessThan(simd_distance(solved.bones[4].headWorld, path.frame(at: path.length * 0.8).position), 1e-9)
                for bone in rig.joints { XCTAssertEqual(abs(simd_determinant(try XCTUnwrap(solved.jointWorldMatrices[bone.id]).upperLeft3x3)), 1, accuracy: 1e-9) }
            }
            XCTAssertEqual(rig.headsMovedByRelations.count, 5)
        }
        XCTAssertThrowsError(try solve(rig, objects: placed)) { XCTAssertTrue(($0 as? WorldEvaluationError)?.diagnostic.message.contains("curve") == true) }
    }

    func testSplineTwistDoesNotFlipWhileTheCurveSweepsThroughVertical() throws {
        let curve = ObjectID()
        var rig = try chain(6), prior: [SIMD3<Double>]?
        try rig.setRelations([.init(jointID: rig.joints[5].id, kind: .splineIK(curve: curve, chainLength: 6, stretch: false, twistDegrees: 0))])
        for step in 0...200 {
            // The start of the curve passes straight through the up axis and out the other side.
            let angle = (Double(step) / 200 - 0.5) * 2.4
            let points: [SIMD3<Double>] = (0...8).map { i in
                let t = Double(i) / 8 * 3
                return [sin(angle) * t, cos(angle) * t, 0.3 * sin(t) * angle]
            }
            let solved = try solve(rig, objects: [curve: matrix_identity_double4x4], curves: [curve: line(points)])
            let sides = try rig.joints.map { try axis(solved.jointWorldMatrices[$0.id], 0) }
            if let prior { for (a, b) in zip(prior, sides) { XCTAssertGreaterThan(simd_dot(a, b), 0.98, "step \(step)") } }
            prior = sides
        }
        // An authored twist arrives at the tail.
        let up = line([.zero, [0, 4, 0]])
        try rig.setRelations([.init(jointID: rig.joints[5].id, kind: .splineIK(curve: curve, chainLength: 6, stretch: false, twistDegrees: 90))])
        let twisted = try solve(rig, objects: [curve: matrix_identity_double4x4], curves: [curve: up])
        XCTAssertLessThan(simd_distance(try axis(twisted.jointWorldMatrices[rig.joints[5].id], 0), [0, 0, -1]), 1e-9)
        XCTAssertLessThan(simd_distance(try axis(twisted.jointWorldMatrices[rig.joints[0].id], 0), [cos(.pi / 12), 0, -sin(.pi / 12)]), 1e-9)
    }

    func testIKOnABranchReachesItsGoalAfterTheSpineMoves() throws {
        var rig = try chain(3)
        let curve = ObjectID()
        var arm = [JointNode]()
        for i in 0..<3 {
            arm.append(JointNode(name: "Arm \(i)", parentJointID: i == 0 ? rig.joints[2].id : arm[i - 1].id,
                                 restLocalTransform: Transform(translation: i == 0 ? [0.2, 0.3, 0] : [0, 0.6, 0]), boneLength: 0.6))
        }
        // The arm comes first in the list and its goal is authored before the spine.
        rig = SkeletonResource(name: "Body", joints: arm + rig.joints, ikConstraints: [
            IKConstraint(name: "Hand", endEffectorJointID: arm[2].id, targetWorldPosition: [1.2, 0.9, 0.4], poleTargetPosition: [1, 0, 2])])
        rig.recomputeInverseBindMatrices()
        let spine = rig.joints[5].id
        try rig.setRelations([.init(jointID: spine, kind: .splineIK(curve: curve, chainLength: 3, stretch: false, twistDegrees: 0))])
        let solved = try solve(rig, objects: [curve: matrix_identity_double4x4], curves: [curve: line([.zero, [0.5, 0.8, 0], [0.7, 2, 0]])])
        XCTAssertLessThan(simd_distance(solved.bones[2].headWorld, [1.2, 0.9, 0.4]), 1e-6)
        XCTAssertGreaterThan(solved.bones[4].headWorld.x, 0.2)
    }

    func testRigsWithoutActiveRelationsKeepTheirResult() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.ikConstraints = [.init(endEffectorJointID: rig.joints[2].id, targetWorldPosition: [1, 1, 0.2], poleTargetPosition: [0, 0, 1])]
        let plain = try solve(rig)
        try rig.setRelations([.init(jointID: rig.joints[1].id, kind: .dampedTrack(target: .point(.zero), axis: .posY), enabled: false),
                              .init(jointID: rig.joints[1].id, kind: .dampedTrack(target: .point(.zero), axis: .posY), influence: 0)])
        XCTAssertEqual(try solve(rig).jointWorldMatrices, plain.jointWorldMatrices)
        // The path with relations solves the same IK.
        try rig.setRelations([.init(jointID: rig.joints[2].id, kind: .limitRotation(minDegrees: [-180, -180, -180], maxDegrees: [180, 180, 180]))])
        let through = try solve(rig)
        for (id, matrix) in plain.jointWorldMatrices { for k in 0..<4 { XCTAssertLessThan(simd_distance(try XCTUnwrap(through.jointWorldMatrices[id])[k], matrix[k]), 1e-12) } }
        try rig.setRelations([])
        XCTAssertNil(rig.rigAuthoring?.relations)
    }

    func testInvalidRelationsAreRefused() throws {
        var rig = try chain(4)
        let ids = rig.joints.map(\.id), curve = ObjectID()
        func refused(_ values: [BoneRelation], _ word: String, line: UInt = #line) {
            XCTAssertThrowsError(try rig.setRelations(values), line: line) { XCTAssertTrue($0.localizedDescription.contains(word), $0.localizedDescription, line: line) }
        }
        refused([.init(jointID: ids[1], kind: .copyRotation(source: ids[1], fromRest: true))], "circle")
        refused([.init(jointID: ids[1], kind: .stretchTo(target: .joint(ids[3]), keepVolume: false))], "circle")
        refused([.init(jointID: JointID(), kind: .copyRotation(source: ids[1], fromRest: true))], "missing")
        refused([.init(jointID: ids[1], kind: .splineIK(curve: curve, chainLength: 3, stretch: false, twistDegrees: 0))], "more bones")
        refused([.init(jointID: ids[1], kind: .splineIK(curve: curve, chainLength: 2, stretch: false, twistDegrees: 0)),
                 .init(jointID: ids[2], kind: .splineIK(curve: curve, chainLength: 2, stretch: false, twistDegrees: 0))], "shares")
        refused([.init(jointID: ids[1], kind: .dampedTrack(target: .point(.zero), axis: .posY), influence: 2)], "influence")
        XCTAssertEqual(rig.relations, [])
        // A document refuses a missing curve, and refuses to delete one in use.
        var doc = DocumentSnapshot.makeEmpty()
        doc.skeletons[rig.id] = rig
        try rig.setRelations([.init(jointID: ids[3], kind: .splineIK(curve: curve, chainLength: 4, stretch: false, twistDegrees: 0))])
        guard case .failure = DocumentReducer.apply(command: .updateSkeleton(skeleton: rig), to: doc, selection: .init()) else { return XCTFail("missing curve accepted") }
        let empty = SceneObject(name: "Aim", collectionID: doc.rootCollectionID, kind: .empty)
        doc = try DocumentReducer.apply(command: .addObject(object: empty), to: doc, selection: .init()).get().snapshot
        try rig.setRelations([.init(name: "Look", jointID: ids[3], kind: .dampedTrack(target: .object(empty.id), axis: .posY))])
        doc = try DocumentReducer.apply(command: .updateSkeleton(skeleton: rig), to: doc, selection: .init()).get().snapshot
        guard case .failure(let error) = DocumentReducer.apply(command: .deleteObjects(objectIDs: [empty.id], keepChildren: false), to: doc, selection: .init()) else { return XCTFail("target deleted") }
        XCTAssertTrue(error.localizedDescription.contains("Look"))
    }
}
