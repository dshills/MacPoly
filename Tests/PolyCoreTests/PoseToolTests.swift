import XCTest
@testable import PolyCore
import simd

final class PoseToolTests: XCTestCase {
    private func document(_ rig: SkeletonResource, clip: AnimationClip? = nil) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        doc.skeletons[rig.id] = rig
        if let clip { doc.clips[clip.id] = clip }
        return doc
    }

    private func worlds(_ rig: SkeletonResource, _ pose: [JointID: Transform]) -> [String: simd_double4x4] {
        var result = [JointID: simd_double4x4]()
        for i in (try? rig.jointOrder()) ?? [] {
            let bone = rig.joints[i]
            result[bone.id] = (bone.parentJointID.flatMap { result[$0] } ?? matrix_identity_double4x4) * (pose[bone.id] ?? bone.restLocalTransform).matrix
        }
        return Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.name, result[$0.id]!) })
    }

    private func human() throws -> SkeletonResource {
        try HumanRigTests.markers().skeleton(name: "Rig")
    }

    func testMirroredPasteReflectsTheWholeFigure() throws {
        let rig = try human()
        var pose = [JointID: Transform]()
        for (i, bone) in rig.joints.enumerated() {
            var local = bone.restLocalTransform
            local.rotation = local.rotation * Quatd(axis: [0.3, Double(i % 3) - 1, 0.7], angleDegrees: Double(i * 13 % 50))
            if !rig.isConnected(bone.id) { local.translation += [0.02, 0.01 * Double(i % 4), -0.03] }
            pose[bone.id] = local
        }
        let copied = try rig.copiedPose(current: pose)
        let change = try rig.pasting(copied, mirrored: true)
        XCTAssertEqual(change.bones.count, rig.joints.count)
        let before = worlds(rig, pose), after = worlds(rig, change.bones)
        for bone in rig.joints {
            let other = SkeletonResource.oppositeSideName(bone.name) ?? bone.name
            let p = before[bone.name]!.columns.3, q = after[other]!.columns.3
            XCTAssertLessThan(simd_distance(SIMD3(-p.x, p.y, p.z), SIMD3(q.x, q.y, q.z)), 1e-9, bone.name)
            // The tail direction is mirrored as well.
            let u = before[bone.name]!.columns.1, v = after[other]!.columns.1
            XCTAssertLessThan(simd_distance(SIMD3(-u.x, u.y, u.z), SIMD3(v.x, v.y, v.z)), 1e-9, bone.name)
        }
        // Twice mirrored is the original.
        var flipped = rig
        for (id, value) in change.bones { flipped.poseOverrides[id] = value }
        let back = try flipped.pasting(flipped.copiedPose(), mirrored: true)
        for (id, value) in back.bones { XCTAssertLessThan(value.rotation.angularDistanceRadians(to: pose[id]!.rotation), 1e-6) }
        // One selected hand pastes to its other side only.
        let hand = try XCTUnwrap(rig.joints.first { $0.name == "Hand.L" })
        XCTAssertEqual(try rig.pasting(copied, mirrored: true, bones: [hand.id]).bones.count, 2)
        XCTAssertEqual(try rig.pasting(rig.copiedPose([hand.id]), mirrored: true).bones.keys.first, rig.joints.first { $0.name == "Hand.R" }?.id)
    }

    func testPasteWithoutPartnerAndForeignPose() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.joints[0].restLocalTransform.translation = [1, 0, 0]
        let pose = try rig.copiedPose()
        XCTAssertThrowsError(try rig.pasting(pose, mirrored: true)) { XCTAssertTrue($0.localizedDescription.contains("Upper")) }
        XCTAssertThrowsError(try rig.copiedPose([JointID()]))
        let other = SkeletonResource.makeTwoBoneRig()
        XCTAssertThrowsError(try other.pasting(pose))
        let names = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0.name) })
        XCTAssertEqual(try other.pasting(pose, names: names).bones.count, 3)
    }

    func testBlendResetAndOneUndoStepWithoutTouchingBinds() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let bone = rig.joints[1].id
        rig.poseOverrides[bone] = Transform(translation: [0, 1, 0], rotation: .init(axis: [0, 0, 1], angleDegrees: 80))
        let saved = try rig.capturePose(name: "Bent")
        rig.poseOverrides = [:]
        let doc = document(rig), history = TransactionHistory(initialSnapshot: doc)
        let half = try rig.blending(toward: saved, amount: 0.5)
        XCTAssertEqual(try XCTUnwrap(half.bones[bone]).rotation.angularDistanceDegrees(to: .identity), 40, accuracy: 1e-6)
        XCTAssertThrowsError(try rig.blending(toward: saved, amount: 1.5))
        XCTAssertThrowsError(try rig.blending(toward: UUID(), amount: 0.5))
        let hash = doc.semanticHash()
        guard case .committed = history.commit(command: try doc.poseCommand(half, skeletonID: rig.id, label: "Blend Pose")) else { return XCTFail("refused") }
        let posed = try XCTUnwrap(history.currentSnapshot.skeletons[rig.id])
        XCTAssertEqual(posed.joints, rig.joints, "Rest and bind matrices stay.")
        XCTAssertEqual(posed.poseOverrides.count, 1, "Bones at rest leave no overrides.")
        let reset = try history.currentSnapshot.poseCommand(posed.resetting([bone]), skeletonID: rig.id, label: "Reset")
        guard case .committed = history.commit(command: reset) else { return XCTFail("refused") }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.skeletons[rig.id]?.poseOverrides.count, 1)
    }

    func testAutoKeyWritesOnlyWhatMovedAndRefusesHiddenPoses() throws {
        let rig = SkeletonResource.makeTwoBoneRig(), bone = rig.joints[1]
        var clip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47)
        clip.tracks = [.init(target: .jointRotation(rig.id, bone.id), keyframes: [.init(tick: 0, value: .quat(.identity))])]
        let doc = document(rig, clip: clip)
        var value = bone.restLocalTransform
        value.rotation = Quatd(axis: [1, 0, 0], angleDegrees: 30)
        value.scale = [1, 2, 1]
        let change = PoseChange(bones: [bone.id: value])
        XCTAssertThrowsError(try doc.poseCommand(change, skeletonID: rig.id, activeClip: clip.id, label: "Turn")) {
            XCTAssertTrue($0.localizedDescription.contains("Auto Key"))
        }
        let tick = clip.tick(atFrame: 10)
        let command = try doc.poseCommand(change, skeletonID: rig.id, keys: .init(clipID: clip.id, tick: tick), activeClip: clip.id, label: "Turn")
        let next = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        let tracks = try XCTUnwrap(next.clips[clip.id]).tracks
        XCTAssertEqual(Set(tracks.map(\.target)), [.jointRotation(rig.id, bone.id), .jointScale(rig.id, bone.id)])
        XCTAssertEqual(tracks[0].keyframes.count, 2)
        XCTAssertThrowsError(try doc.poseCommand(.init(), skeletonID: rig.id, label: "Nothing"))
        XCTAssertThrowsError(try doc.poseCommand(change, skeletonID: SkeletonID(), label: "Nothing"))
    }

    func testMovedGoalGetsAnObjectWhenKeyed() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let goal = IKConstraint(name: "Reach", endEffectorJointID: rig.joints[2].id, targetWorldPosition: [0, 2, 0])
        rig.ikConstraints = [goal]
        let clip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47), doc = document(rig, clip: clip)
        let change = PoseChange(goals: [goal.id: [1, 1, 0]])
        let plain = try DocumentReducer.apply(command: doc.poseCommand(change, skeletonID: rig.id, label: "Move"), to: doc, selection: .init()).get().snapshot
        XCTAssertEqual(plain.skeletons[rig.id]?.ikConstraints[0].targetWorldPosition, [1, 1, 0])
        XCTAssertTrue(plain.objects.isEmpty)
        let keyed = try DocumentReducer.apply(command: doc.poseCommand(change, skeletonID: rig.id, keys: .init(clipID: clip.id, tick: 0), label: "Move"),
                                              to: doc, selection: .init()).get().snapshot
        let object = try XCTUnwrap(keyed.objects.values.first)
        XCTAssertEqual(object.name, "Reach Goal")
        XCTAssertEqual(keyed.skeletons[rig.id]?.ikConstraints[0].targetObjectID, object.id)
        XCTAssertEqual(keyed.clips[clip.id]?.tracks.map(\.target), [.objectTranslation(object.id)])
    }

    func testGoalsFollowCopyMirrorResetAndBlend() throws {
        var rig = try human()
        let left = try XCTUnwrap(rig.joints.first { $0.name == "Hand.L" }?.id), right = try XCTUnwrap(rig.joints.first { $0.name == "Hand.R" }?.id)
        let a = try XCTUnwrap(rig.ikConstraints.firstIndex { $0.endEffectorJointID == left }), b = try XCTUnwrap(rig.ikConstraints.firstIndex { $0.endEffectorJointID == right })
        let home = rig.ikConstraints[a].targetWorldPosition, other = rig.ikConstraints[b].targetWorldPosition
        rig.ikConstraints[a].targetWorldPosition = home + [-0.2, 0.3, 0.1]
        let change = try rig.pasting(rig.copiedPose([left]), mirrored: true)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(change.goals[rig.ikConstraints[b].id]), other + [0.2, 0.3, 0.1]), 1e-9)
        XCTAssertEqual(change.goals.count, 1)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(rig.resetting([left]).goals[rig.ikConstraints[a].id]), home), 1e-9)
        XCTAssertNil(rig.resetting([rig.joints[0].id]).goals[rig.ikConstraints[a].id])
        let saved = try rig.copiedPose(name: "Wave")
        rig.rigAuthoring?.poses = [saved]
        rig.ikConstraints[a].targetWorldPosition = home
        let half = try rig.blending(toward: saved.id, amount: 0.5)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(half.goals[rig.ikConstraints[a].id]), home + [-0.1, 0.15, 0.05]), 1e-9)
        try rig.applyPose(saved.id)
        XCTAssertLessThan(simd_distance(rig.ikConstraints[a].targetWorldPosition, home + [-0.2, 0.3, 0.1]), 1e-9)

        // A goal that follows an object. Its parent is placed by a clip, which only the evaluated matrices know.
        var doc = document(rig)
        let cart = SceneObject(name: "Cart", collectionID: doc.rootCollectionID, kind: .empty)
        var grip = SceneObject(name: "Grip", collectionID: doc.rootCollectionID, kind: .empty)
        grip.parentID = cart.id
        doc.objects = [cart.id: cart, grip.id: grip]
        doc.objectOrder = [cart.id, grip.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        rig.ikConstraints[a].targetObjectID = grip.id
        doc.skeletons[rig.id] = rig
        XCTAssertNil(try rig.copiedPose([left]).goals, "Without its place an object goal is not guessed.")
        let moved = Transform(translation: [5, 0, 0]).matrix, placed = [cart.id: moved, grip.id: moved]
        let goals = doc.goalPositions(of: rig.id, objects: placed)
        XCTAssertEqual(goals[rig.ikConstraints[a].id], [5, 0, 0])
        XCTAssertEqual(try rig.copiedPose([left], goals: goals).goals?.count, 1)
        let reset = try DocumentReducer.apply(command: doc.poseCommand(rig.resetting([left]), skeletonID: rig.id, objects: placed, label: "Reset"),
                                              to: doc, selection: .init()).get().snapshot
        let local = try XCTUnwrap(reset.objects[grip.id]).transform.translation
        XCTAssertLessThan(simd_distance(moved.transformPoint(local), home), 1e-9, "The goal stands at the wrist under its moved parent.")
    }

    func testAutoKeyLeavesThePoseOfOtherClipsAlone() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let bone = rig.joints[1]
        rig.ikConstraints = [IKConstraint(name: "Reach", endEffectorJointID: rig.joints[2].id, targetWorldPosition: [0, 2, 0], weight: 0.5)]
        let wave = AnimationClip(name: "Wave", fps: 24, startFrame: 0, endFrame: 47), walk = AnimationClip(name: "Walk", fps: 24, startFrame: 0, endFrame: 47)
        var doc = document(rig, clip: wave)
        doc.clips[walk.id] = walk
        var value = bone.restLocalTransform
        value.rotation = Quatd(axis: [1, 0, 0], angleDegrees: 30)
        let change = PoseChange(bones: [bone.id: value], goals: [rig.ikConstraints[0].id: [1, 1, 0]])
        let next = try DocumentReducer.apply(command: doc.poseCommand(change, skeletonID: rig.id, keys: .init(clipID: wave.id, tick: 0), label: "Turn"),
                                             to: doc, selection: .init()).get().snapshot
        XCTAssertEqual(next.skeletons[rig.id]?.poseOverrides, [:])
        XCTAssertEqual(next.clips[wave.id]?.tracks.count, 2)
        XCTAssertEqual(next.clips[walk.id]?.tracks.count, 0)
        XCTAssertEqual(next.objects.values.first?.transform.translation, [0, 2, 0], "Without the key the goal stays where it was.")
    }

    func testInBetweenKeys() throws {
        let rig = SkeletonResource.makeTwoBoneRig(), bone = rig.joints[1].id
        var clip = AnimationClip(name: "Main", fps: 24, startFrame: 0, endFrame: 47)
        let end = clip.tick(atFrame: 20), middle = clip.tick(atFrame: 5)
        let target = TrackTarget.jointRotation(rig.id, bone)
        clip.tracks = [.init(target: target, keyframes: [.init(tick: 0, value: .quat(.identity)), .init(tick: end, value: .quat(.init(axis: [0, 0, 1], angleDegrees: 90)))])]
        let doc = document(rig, clip: clip)
        let next = try DocumentReducer.apply(command: doc.inBetweenCommand(clipID: clip.id, tick: middle, targets: [target], amount: 0.8), to: doc, selection: .init()).get().snapshot
        let key = try XCTUnwrap(next.clips[clip.id]?.tracks[0].keyframes.first { $0.tick == middle })
        guard case .quat(let q) = key.value else { return XCTFail("type") }
        XCTAssertEqual(q.angularDistanceDegrees(to: .identity), 72, accuracy: 1e-6)
        XCTAssertThrowsError(try doc.inBetweenCommand(clipID: clip.id, tick: end, targets: [target], amount: 0.5))
        XCTAssertThrowsError(try doc.inBetweenCommand(clipID: clip.id, tick: middle, targets: [target], amount: -1))
        XCTAssertThrowsError(try doc.inBetweenCommand(clipID: clip.id, tick: middle, targets: [], amount: 0.5))
    }
}

final class HumanRigTests: XCTestCase {
    static func markers() -> HumanRigMarkers {
        HumanRigMarkers(points: [.hips: [0.2, 0.95, 0], .spine: [0, 1.15, -0.01], .neck: [0, 1.5, -0.02], .shoulder: [0.18, 1.42, -0.02],
                                 .elbow: [0.42, 1.38, -0.04], .wrist: [0.66, 1.36, 0], .knee: [0.1, 0.5, 0.03], .ankle: [0.11, 0.09, -0.02]],
                        bounds: BoundingBox3d(min: [-0.85, 0, -0.15], max: [0.85, 1.8, 0.2]))
    }

    /// A body in a T pose out of one closed surface.
    static func body(cell: Double = 0.03) throws -> MeshHandle {
        try VoxelFigure.mesh(cell: cell, contains: { p in
            let x = abs(p.x)
            if p.y > 1.52 { return simd_distance(p, [0, 1.66, 0]) < 0.14 }
            if p.y > 1.45 { return x < 0.06 && abs(p.z) < 0.06 }
            if p.y > 1.33 { return x < 0.84 && abs(p.z) < 0.06 }
            if p.y > 0.87 { return x < 0.18 && abs(p.z) < 0.11 }
            return p.y > 0 && x > 0.035 && x < 0.17 && abs(p.z) < 0.09
        }, x: -30...30, y: 0...62, z: -8...8)
    }

    func testCreatesConnectedMirroredBonesWithGoalsInOneStep() throws {
        let mesh = try Self.body()
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: "Body", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        doc.meshes[mesh.meshID] = mesh
        let markers = try HumanRigMarkers(mesh: mesh, world: matrix_identity_double4x4)
        XCTAssertNil(markers.problem)
        // The first guess lands inside the figure.
        XCTAssertEqual(markers[.wrist].y, 1.39, accuracy: 0.08)
        XCTAssertGreaterThan(markers[.wrist].x, 0.5)
        XCTAssertEqual(markers[.knee].x, 0.1, accuracy: 0.04)
        let history = TransactionHistory(initialSnapshot: doc), hash = doc.semanticHash()
        let made = try doc.humanRigCommand(objectID: object.id, markers: markers)
        XCTAssertEqual(made.weights.unsolvedVertexIDs, [])
        guard case .committed = history.commit(command: made.command) else { return XCTFail("refused") }
        let rig = try XCTUnwrap(history.currentSnapshot.skeletons[made.skeletonID])
        let binding = try XCTUnwrap(history.currentSnapshot.objects[object.id]?.kind.meshData?.skinBinding)
        XCTAssertEqual(rig.joints.count, 21)
        XCTAssertEqual(rig.ikConstraints.count, 4)
        XCTAssertTrue(binding.weightReport(mesh: mesh, skeleton: rig).isValid)
        XCTAssertEqual(rig.mirroredBones().count, 21)
        XCTAssertEqual(rig.leftSide, .positiveToNegative)
        let shin = try XCTUnwrap(rig.joints.firstIndex { $0.name == "Shin.L" }), other = try XCTUnwrap(rig.joints.firstIndex { $0.name == "Shin.R" })
        for vertex in mesh.vertices where vertex.position.y < 0.4 && vertex.position.y > 0.2 && vertex.position.x > 0 {
            XCTAssertGreaterThan(binding.weight(forVertexID: vertex.id, jointIndex: shin), 0.6)
            XCTAssertLessThan(binding.weight(forVertexID: vertex.id, jointIndex: other), 0.01)
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hash)
        XCTAssertThrowsError(try doc.humanRigCommand(objectID: ObjectID(), markers: markers))
        // A clip can carry the body away from where the document has it. Weights are solved where the markers are.
        let away = Transform(translation: [0, 4, 0]).matrix
        let there = try HumanRigMarkers(mesh: mesh, world: away)
        func difference(_ other: MeshSkinBinding) -> Float {
            mesh.vertices.reduce(0) { worst, vertex in
                (0..<rig.joints.count).reduce(worst) { max($0, abs(other.weight(forVertexID: vertex.id, jointIndex: $1) - binding.weight(forVertexID: vertex.id, jointIndex: $1))) }
            }
        }
        // The solver stops at a tolerance, so equal shapes agree to about a hundredth.
        XCTAssertLessThan(difference(try doc.humanRigCommand(objectID: object.id, markers: there, meshWorldMatrix: away).weights.binding), 0.02)
        XCTAssertGreaterThan(difference(try doc.humanRigCommand(objectID: object.id, markers: there).weights.binding), 0.3, "Solving at the document's place would be wrong.")
    }

    func testMarkersMirrorAndExplainProblems() throws {
        var markers = Self.markers()
        XCTAssertEqual(markers[.hips].x, 0)
        markers[.elbow] = [-0.4, 1.38, 0]
        XCTAssertEqual(markers[.elbow].x, 0.4)
        XCTAssertNil(markers.problem)
        markers[.ankle] = markers[.knee]
        XCTAssertNotNil(markers.problem)
        XCTAssertThrowsError(try markers.skeleton(name: "Rig"))
        XCTAssertThrowsError(try HumanRigMarkers(mesh: .empty(), world: matrix_identity_double4x4))
    }
}
