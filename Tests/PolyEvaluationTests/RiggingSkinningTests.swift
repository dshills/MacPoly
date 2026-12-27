import XCTest
import simd
import PolyGeometry
import PolyCore
@testable import PolyEvaluation

final class RiggingSkinningTests: XCTestCase {
    func testRetopoKeepsCorrectivesFaceKeysAndAnimatedParentInOneUndoStep() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, id = ObjectID(), cube = MeshHandle.cube()
        var rig = SkeletonResource.makeTwoBoneRig()
        let joint = rig.joints[0].id, rotation = Quatd(axis: [0, 0, 1], angleDegrees: 35)
        rig.poseOverrides[joint] = Transform(rotation: rotation)
        let points = cube.vertices.map(\.id)
        let skin = MeshSkinBinding(skeletonID: rig.id, vertexWeights: Dictionary(uniqueKeysWithValues:
            points.map { ($0, VertexSkinInfluence()) }), useDualQuaternion: true)
        let area = VertexGroup(name: "Fold", weights: VertexWeights(Dictionary(uniqueKeysWithValues: points.map { ($0, Float(0.5)) })))
        let bulge = ShapeKey(name: "Bulge", vertexDeltas: Dictionary(uniqueKeysWithValues:
            points.map { ($0, SIMD3<Double>(0, 0, 0.04)) }), area: ShapeKeyArea(area.id))
        let expression = ShapeKey(name: "Expression", vertexDeltas: [points[0]: [0, 0.01, 0]])
        let slider = FaceControl(name: "Raise", position: .zero, links: [.init(expression.id, .up)])
        rig.rigAuthoring = .init(lockedJoints: [joint], correctives: [.init(shapeKeyID: bulge.id, jointID: joint, rotation: rotation)])
        let clip = AnimationClip(name: "Move", fps: 24, startFrame: 0, endFrame: 24, tracks: [
            .init(target: .shapeKeyWeight(id, expression.id), keyframes: [.init(tick: 0, value: .scalar(0.25))]),
            .init(target: .objectTranslation(id), keyframes: [.init(tick: 0, value: .vec3([1, 0, 0]))])
        ])
        scene.clips[clip.id] = clip
        scene.renderSettings.activeClipID = clip.id
        scene.skeletons[rig.id] = rig
        scene.objects[id] = SceneObject(id: id, name: "Arm", collectionID: root, kind: .mesh(.init(
            meshID: cube.meshID, skinBinding: skin, shapeKeys: [bulge, expression], faceControls: [slider], vertexGroups: [area])))
        scene.objectOrder = [id]
        scene.collections[root]?.objectIDs = [id]
        scene.meshes[cube.meshID] = cube
        let key = try scene.movingFaceControl(slider.id, of: id, to: [0, 0.5], key: (clip.id, 10))
        scene = try DocumentReducer.apply(command: key, to: scene, selection: .init()).get().snapshot
        let prop = SceneObject(name: "Grip", collectionID: root, kind: .empty)
        scene.objects[prop.id] = prop
        scene.objectOrder.append(prop.id)
        scene.collections[root]?.objectIDs.append(prop.id)
        let link = try BoneAttachmentMotion.link(rig.id, rig.joints[1].id, in: scene)
        let attach = try BoneAttachmentMotion.attach([prop.id], to: link, in: scene, at: .init(clipID: clip.id, frame: 0))
        scene = try DocumentReducer.apply(command: .changeAttachments(attach), to: scene, selection: .init()).get().snapshot
        let edit = try SceneEvaluator(particles: .hidden).prepareQuadRemesh(
            objectID: id, in: scene, settings: .init(targetFaces: 240), frame: 12)
        let check = try XCTUnwrap(edit.pose)
        XCTAssertEqual(check.frame, 12)
        XCTAssertEqual(check.vertices, edit.result.mesh.vertexCount)
        XCTAssertEqual(check.correctives, 1)
        XCTAssertLessThan(check.maximumDistance, 0.01)
        let history = TransactionHistory(initialSnapshot: scene)
        let outcome = history.commit(command: edit.command)
        guard case .committed = outcome else { return XCTFail("Remesh failed \(outcome)") }
        let after = history.currentSnapshot
        let target = try XCTUnwrap(history.currentSelection.activeObjectID)
        XCTAssertNotEqual(target, id)
        XCTAssertEqual(after.objects[target]?.parentID, id)
        XCTAssertFalse(after.effectiveViewportVisible(objectID: id))
        XCTAssertFalse(after.effectiveRenderVisible(objectID: id))
        XCTAssertTrue(after.effectiveViewportVisible(objectID: target))
        XCTAssertTrue(after.effectiveRenderVisible(objectID: target))
        let copy = try XCTUnwrap(after.objects[target]?.kind.meshData)
        let mesh = try XCTUnwrap(after.meshes[copy.meshID])
        XCTAssertEqual(copy.skinBinding?.useDualQuaternion, true)
        XCTAssertTrue(try XCTUnwrap(copy.skinBinding).weightReport(mesh: mesh, skeleton: rig).isValid)
        let folded = try XCTUnwrap(copy.shapeKeys.first), region = try XCTUnwrap(copy.vertexGroups.first)
        XCTAssertNotEqual(folded.id, bulge.id)
        XCTAssertNotEqual(region.id, area.id)
        XCTAssertEqual(folded.area?.group, region.id)
        XCTAssertEqual(folded.vertexDeltas.count, mesh.vertexCount)
        XCTAssertTrue(folded.vertexDeltas.values.allSatisfy { abs($0.z - 0.04) < 1e-8 })
        XCTAssertTrue(region.weights.values.allSatisfy { abs($0 - 0.5) < 1e-6 })
        XCTAssertEqual(after.skeletons[rig.id]?.rigAuthoring?.correctives.map(\.shapeKeyID), [bulge.id, folded.id])
        let control = try XCTUnwrap(copy.faceControls.first), shape = try XCTUnwrap(copy.shapeKeys.last)
        XCTAssertEqual(control.links.first?.shapeKeyID, shape.id)
        XCTAssertTrue(after.isFaceControlKeyed(control.id, of: target, clip: clip.id, tick: 10))
        XCTAssertTrue(after.clips[clip.id]?.tracks.contains { $0.target == .shapeKeyWeight(target, shape.id) } == true)
        XCTAssertEqual(scene.objects[prop.id], after.objects[prop.id])
        func worlds(_ snapshot: DocumentSnapshot) throws -> [ObjectID: simd_double4x4] {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: clip.id, frame: 12).pose
            return try AnimationEvaluator.evaluatedWorldMatrices(snapshot: snapshot, pose: pose)
        }
        let original = try worlds(scene), changed = try worlds(after)
        XCTAssertEqual(try XCTUnwrap(original[prop.id]), try XCTUnwrap(changed[prop.id]))
        XCTAssertEqual(try XCTUnwrap(original[id]), try XCTUnwrap(changed[target]))
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
    }

    func testGuidedElbowTransfersWeightsAndFollowsABend() throws {
        // A two-metre tubular sleeve with a painted band at the joint.
        let sides = 48, rows = 64, radius = 0.12
        var points = [SIMD3<Double>](), corners = [UInt32]()
        for row in 0...rows {
            for i in 0..<sides {
                let a = 2 * Double.pi * Double(i) / Double(sides)
                points.append([radius * cos(a), 2 * Double(row) / Double(rows), radius * sin(a)])
                if row == rows { continue }
                let v = row * sides + i, next = row * sides + (i + 1) % sides
                corners += [v, v + sides, next + sides, next].map { UInt32($0) }
            }
        }
        let sleeve = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: sides * rows),
                                                 faceVertexIndices: corners).get().mesh
        let source = try XCTUnwrap(sleeve.withMask(sleeve.vertices.map { abs($0.position.y - 1) < 0.25 ? 1 : 0 }))
        var settings = QuadRemeshSettings(targetFaces: 1200)
        settings.maskStrength = 1
        settings.flowGuide = Array(points[(rows / 2 * sides)..<(rows / 2 * sides + sides)])
        settings.flowGuide.append(settings.flowGuide[0])
        let mesh = try source.quadRemesh(settings).mesh
        let joint = mesh.vertices.count { abs($0.position.y - 1) < 0.2 }
        let wrist = mesh.vertices.count { abs($0.position.y - 1.7) < 0.2 }
        XCTAssertGreaterThan(joint, wrist * 2)
        var rig = SkeletonResource.makeTwoBoneRig()
        var skin = MeshSkinBinding(skeletonID: rig.id, useDualQuaternion: true)
        for v in source.vertices {
            let t = Float(min(1, max(0, (v.position.y - 0.65) / 0.70)))
            skin.vertexWeights[v.id] = VertexSkinInfluence(jointIndices: [0, 1, 0, 0], weights: [1 - t, t, 0, 0])
        }
        let world = matrix_identity_double4x4
        let bound = try MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: world, skeleton: rig, useDualQuaternion: true)
            .transferringWeights(from: skin, sourceMesh: source, sourceWorld: world, to: mesh, world: world, skeleton: rig)
        XCTAssertTrue(bound.weightReport(mesh: mesh, skeleton: rig).isValid)
        for angle in [30.0, 60.0, 90.0] {
            rig.poseOverrides[rig.joints[1].id] = Transform(translation: [0, 1, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: angle))
            let pose = EvaluatedPose()
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: [:])
            func bent(_ flat: MeshHandle, _ binding: MeshSkinBinding) -> MeshHandle {
                SkinningEvaluator.deformMesh(baseMesh: flat, meshWorldMatrix: world, shapeKeys: [],
                    skinBinding: binding, evaluatedSkeleton: solved, pose: pose, skeleton: rig)
            }
            let reference = try bent(source, skin).makeSurfaceIndex().get()
            let posed = bent(mesh, bound)
            XCTAssertTrue(posed.validate().isValid)
            XCTAssertLessThan(posed.bounds.min.x, -0.9 * sin(angle * .pi / 180))
            var maximum = 0.0
            for v in posed.vertices {
                let p = v.position
                maximum = max(maximum, try XCTUnwrap(reference.nearest(to: [p.x, p.y, p.z])).distance)
            }
            print("GUIDED_ELBOW", angle, "joint", joint, "wrist", wrist, "maximum_m", maximum)
            XCTAssertLessThan(maximum, 0.005)
        }
    }

    // MARK: - 1. 2-Bone Analytic IK & Arm Bend Deformation

    func testTwoBoneAnalyticIKAndArmBendDeformation() {
        var skel = SkeletonResource.makeTwoBoneRig(
            name: "TestArm",
            origin: .zero,
            upperLength: 1.0,
            lowerLength: 1.0
        )
        let rootID = skel.joints[0].id
        let midID = skel.joints[1].id
        let tipID = skel.joints[2].id

        // 1. Bend elbow 90° around +Z: local (0, 1, 0) rotates to (-1, 0, 0), so tip moves to (-1, 1, 0).
        skel.poseOverrides[midID] = Transform(
            translation: SIMD3<Double>(0, 1.0, 0),
            rotation: Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: 90.0)
        )
        let bentEval = SkinningEvaluator.evaluateSkeleton(skel, pose: EvaluatedPose(), objectWorldMatrices: [:])
        let bentTipMat = try! XCTUnwrap(bentEval.jointWorldMatrices[tipID])
        let bentTipPos = SIMD3<Double>(bentTipMat.columns.3.x, bentTipMat.columns.3.y, bentTipMat.columns.3.z)

        XCTAssertEqual(bentTipPos.x, -1.0, accuracy: 1e-6)
        XCTAssertEqual(bentTipPos.y, 1.0, accuracy: 1e-6)
        XCTAssertEqual(bentTipPos.z, 0.0, accuracy: 1e-6)

        // 2. Solve 2-bone analytic IK to reachable target (0.8, 1.2, 0.2) within < 0.1 mm.
        skel.poseOverrides.removeAll()
        let target = SIMD3<Double>(0.8, 1.2, 0.2)
        let pole = SIMD3<Double>(0.0, 1.0, 2.0)
        skel.ikConstraints = [
            IKConstraint(
                name: "HandIK",
                endEffectorJointID: tipID,
                chainLength: 2,
                targetObjectID: nil,
                targetWorldPosition: target,
                poleTargetPosition: pole,
                weight: 1.0,
                maxIterations: 12
            )
        ]

        let ikEval = SkinningEvaluator.evaluateSkeleton(skel, pose: EvaluatedPose(), objectWorldMatrices: [:])
        let rootMat = try! XCTUnwrap(ikEval.jointWorldMatrices[rootID])
        let midMat = try! XCTUnwrap(ikEval.jointWorldMatrices[midID])
        let tipMat = try! XCTUnwrap(ikEval.jointWorldMatrices[tipID])

        let pRoot = SIMD3<Double>(rootMat.columns.3.x, rootMat.columns.3.y, rootMat.columns.3.z)
        let pMid = SIMD3<Double>(midMat.columns.3.x, midMat.columns.3.y, midMat.columns.3.z)
        let pTip = SIMD3<Double>(tipMat.columns.3.x, tipMat.columns.3.y, tipMat.columns.3.z)

        let errorMeters = simd_length(pTip - target)
        XCTAssertLessThan(errorMeters, 1e-4, "2-Bone Analytic IK must reach target within < 0.1 mm (got \(errorMeters * 1000.0) mm)")
        XCTAssertEqual(simd_length(pMid - pRoot), 1.0, accuracy: 1e-6, "Upper bone length must be preserved")
        XCTAssertEqual(simd_length(pTip - pMid), 1.0, accuracy: 1e-6, "Lower bone length must be preserved")
        XCTAssertGreaterThan(pMid.z, 0.0, "Elbow should bend toward the +Z pole target")

        // Verify EvaluatedBoneSegment end-effector flag and segment geometry.
        XCTAssertEqual(ikEval.bones.count, 3)
        XCTAssertFalse(ikEval.bones[0].isEndEffector)
        XCTAssertFalse(ikEval.bones[1].isEndEffector)
        XCTAssertTrue(ikEval.bones[2].isEndEffector)
        XCTAssertLessThan(simd_length(ikEval.bones[0].tailWorld - pMid), 1e-6)
        XCTAssertLessThan(simd_length(ikEval.bones[1].tailWorld - pTip), 1e-6)

        // 3. Unreachable target extends cleanly along target ray with exact full length (2.0 m).
        let farTarget = SIMD3<Double>(3.0, 4.0, 0.0)
        skel.ikConstraints[0].targetWorldPosition = farTarget
        let farEval = SkinningEvaluator.evaluateSkeleton(skel, pose: EvaluatedPose(), objectWorldMatrices: [:])
        let farTipMat = try! XCTUnwrap(farEval.jointWorldMatrices[tipID])
        let farTip = SIMD3<Double>(farTipMat.columns.3.x, farTipMat.columns.3.y, farTipMat.columns.3.z)
        let expectedFarTip = simd_normalize(farTarget) * 2.0
        XCTAssertLessThan(simd_length(farTip - expectedFarTip), 1e-5)

        // 4. Verify SceneEvaluator populates RenderPacket.skeletons and deforms a bound mesh live.
        skel.ikConstraints[0].targetWorldPosition = target
        var snapshot = DocumentSnapshot.makeEmpty(name: "IKScene")
        let rootCol = snapshot.rootCollectionID
        let rawCyl = MeshHandle.cylinder(radius: 0.12, height: 2.0, segments: 12, capEnds: true)
        var shiftUp = matrix_identity_double4x4
        shiftUp.columns.3 = SIMD4<Double>(0, 1.0, 0, 1)
        let armMesh = try! rawCyl.applyTransform(shiftUp).get().mesh
        let subdividedArm = try! armMesh.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        let binding = MeshSkinBinding.computeAutomaticWeights(
            mesh: subdividedArm,
            meshWorldMatrix: matrix_identity_double4x4,
            skeleton: skel,
            useDualQuaternion: false
        )
        let objID = ObjectID()
        snapshot.meshes[subdividedArm.meshID] = subdividedArm
        snapshot.skeletons[skel.id] = skel
        snapshot.objects[objID] = SceneObject(
            id: objID,
            name: "SkinnedArm",
            collectionID: rootCol,
            kind: .mesh(MeshObjectData(meshID: subdividedArm.meshID, skinBinding: binding))
        )
        snapshot.objectOrder = [objID]
        snapshot.collections[rootCol]?.objectIDs = [objID]

        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, tick: 0, quality: .full)
        XCTAssertEqual(packet.skeletons.count, 1)
        XCTAssertEqual(packet.skeletons[0].id, skel.id)
        let inst = try! XCTUnwrap(packet.instances.first)
        let evalMesh = try! XCTUnwrap(packet.meshes[inst.contentKey]?.meshHandle)
        XCTAssertNotEqual(evalMesh.contentHashHex, subdividedArm.contentHashHex, "Skinned mesh should deform under IK")
        XCTAssertGreaterThan(evalMesh.bounds.max.x, 0.5, "Arm mesh should bend toward +X target")
    }

    // MARK: - 2. Multi-Bone FABRIK Chain

    func testFABRIKMultiBoneChain() {
        // 4-bone chain (5 joints along +Y, each bone length 0.5 m, total reach 2.0 m).
        let j0 = JointID()
        let j1 = JointID()
        let j2 = JointID()
        let j3 = JointID()
        let j4 = JointID()

        let joints: [JointNode] = [
            JointNode(id: j0, name: "Bone0", parentJointID: nil, restLocalTransform: .identity, boneLength: 0.5),
            JointNode(id: j1, name: "Bone1", parentJointID: j0, restLocalTransform: Transform(translation: SIMD3<Double>(0, 0.5, 0)), boneLength: 0.5),
            JointNode(id: j2, name: "Bone2", parentJointID: j1, restLocalTransform: Transform(translation: SIMD3<Double>(0, 0.5, 0)), boneLength: 0.5),
            JointNode(id: j3, name: "Bone3", parentJointID: j2, restLocalTransform: Transform(translation: SIMD3<Double>(0, 0.5, 0)), boneLength: 0.5),
            JointNode(id: j4, name: "Tip", parentJointID: j3, restLocalTransform: Transform(translation: SIMD3<Double>(0, 0.5, 0)), boneLength: 0.2)
        ]

        let target = SIMD3<Double>(0.7, 1.1, -0.5)
        var skel = SkeletonResource(
            name: "Tentacle",
            joints: joints,
            ikConstraints: [
                IKConstraint(
                    name: "FABRIK_4Bone",
                    endEffectorJointID: j4,
                    chainLength: 4,
                    targetWorldPosition: target,
                    poleTargetPosition: SIMD3<Double>(0, 1.0, 1.0),
                    weight: 1.0,
                    maxIterations: 24
                )
            ]
        )
        skel.recomputeInverseBindMatrices()

        let eval = SkinningEvaluator.evaluateSkeleton(skel, pose: EvaluatedPose(), objectWorldMatrices: [:])
        let ids = [j0, j1, j2, j3, j4]
        let positions: [SIMD3<Double>] = ids.map { id in
            let m = eval.jointWorldMatrices[id]!
            return SIMD3<Double>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        }

        // Root stays fixed at origin.
        XCTAssertLessThan(simd_length(positions[0]), 1e-9)

        // End effector reaches arbitrary 3D target within < 1 mm.
        let distError = simd_length(positions[4] - target)
        XCTAssertLessThan(distError, 1e-3, "4-bone FABRIK must reach target within < 1 mm (got \(distError * 1000.0) mm)")

        // Every bone segment length must remain strictly preserved at 0.5 m.
        for i in 0..<4 {
            let segLen = simd_length(positions[i + 1] - positions[i])
            XCTAssertEqual(segLen, 0.5, accuracy: 1e-5, "Bone segment \(i) length must remain 0.5 m")
        }
    }

    // MARK: - 3. LBS vs Dual-Quaternion Skinning & Shape Keys (Static + Animated)

    func testLBSAndDualQuaternionSkinningAndShapeKeys() {
        // Build a subdivided cylinder spanning y in [0, 2] with radius 0.25 m.
        let baseCyl = MeshHandle.cylinder(radius: 0.25, height: 2.0, segments: 16, capEnds: true)
        var shiftUp = matrix_identity_double4x4
        shiftUp.columns.3 = SIMD4<Double>(0, 1.0, 0, 1)
        let shiftedCyl = try! baseCyl.applyTransform(shiftUp).get().mesh
        let subdividedCyl = try! shiftedCyl.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        XCTAssertTrue(subdividedCyl.validate().isValid)

        // Bind to a 2-bone rig spanning y in [0, 2] with elbow at y = 1.
        var skel = SkeletonResource.makeTwoBoneRig(
            name: "TwistRig",
            origin: .zero,
            upperLength: 1.0,
            lowerLength: 1.0
        )
        let midID = skel.joints[1].id

        // Create explicit smooth blend weights around y = 1.0 so the midsection has strong 50/50 blending
        // between bone 0 (0° twist) and bone 1 (170° twist around Y).
        var customWeights: [UInt64: VertexSkinInfluence] = [:]
        for v in subdividedCyl.vertices {
            let y = v.position.y
            let t = max(0.0, min(1.0, (y - 0.5) / 1.0))
            let w1 = Float(t)
            let w0 = Float(1.0 - t)
            customWeights[v.id] = VertexSkinInfluence(
                jointIndices: SIMD4<UInt16>(0, 1, 0, 0),
                weights: SIMD4<Float>(w0, w1, 0, 0)
            )
        }

        // Apply a severe 170° twist around the bone Y axis on the mid joint.
        skel.poseOverrides[midID] = Transform(
            translation: SIMD3<Double>(0, 1.0, 0),
            rotation: Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: 170.0)
        )
        let evalSkel = SkinningEvaluator.evaluateSkeleton(skel, pose: EvaluatedPose(), objectWorldMatrices: [:])

        let lbsBinding = MeshSkinBinding(skeletonID: skel.id, vertexWeights: customWeights, useDualQuaternion: false)
        let dqsBinding = MeshSkinBinding(skeletonID: skel.id, vertexWeights: customWeights, useDualQuaternion: true)

        let lbsMesh = SkinningEvaluator.deformMesh(
            baseMesh: subdividedCyl,
            meshWorldMatrix: matrix_identity_double4x4,
            shapeKeys: [],
            skinBinding: lbsBinding,
            evaluatedSkeleton: evalSkel,
            pose: EvaluatedPose()
        )
        let dqsMesh = SkinningEvaluator.deformMesh(
            baseMesh: subdividedCyl,
            meshWorldMatrix: matrix_identity_double4x4,
            shapeKeys: [],
            skinBinding: dqsBinding,
            evaluatedSkeleton: evalSkel,
            pose: EvaluatedPose()
        )

        // Both LBS and DQS must produce valid manifold meshes with matching topology counts.
        XCTAssertTrue(lbsMesh.validate().isValid, "LBS deformed mesh must remain valid manifold")
        XCTAssertTrue(dqsMesh.validate().isValid, "DQS deformed mesh must remain valid manifold")
        XCTAssertEqual(lbsMesh.vertexCount, subdividedCyl.vertexCount)
        XCTAssertEqual(dqsMesh.vertexCount, subdividedCyl.vertexCount)
        XCTAssertNotEqual(lbsMesh.contentHashHex, dqsMesh.contentHashHex, "LBS and DQS must have distinct twist behavior")

        // Measure average radial distance of midsection vertices (0.85 <= y <= 1.15):
        // DQS preserves cylinder volume without candy-wrapper collapse!
        func avgMidRadius(_ mesh: MeshHandle) -> Double {
            var sum = 0.0
            var count = 0
            for v in mesh.vertices {
                if v.position.y >= 0.85 && v.position.y <= 1.15 {
                    let r = hypot(v.position.x, v.position.z)
                    if r > 1e-4 {
                        sum += r
                        count += 1
                    }
                }
            }
            return count > 0 ? sum / Double(count) : 0.0
        }

        let restRadius = avgMidRadius(subdividedCyl)
        let lbsRadius = avgMidRadius(lbsMesh)
        let dqsRadius = avgMidRadius(dqsMesh)

        XCTAssertGreaterThan(restRadius, 0.15)
        XCTAssertGreaterThan(dqsRadius, lbsRadius * 1.5, "DQS must preserve radius under 170° twist without LBS candy-wrapper collapse (DQS=\(dqsRadius), LBS=\(lbsRadius))")
        XCTAssertEqual(dqsRadius, restRadius, accuracy: 0.02, "DQS midsection radius should stay close to rest radius")

        // Verify ShapeKey morph blending: static weight AND animated clip track!
        let cube = MeshHandle.cube(size: SIMD3<Double>(1, 1, 1))
        var bulgeDeltas: [UInt64: SIMD3<Double>] = [:]
        for v in cube.vertices {
            if v.position.y > 0.0 {
                bulgeDeltas[v.id] = SIMD3<Double>(0, 2.0, 0)
            }
        }
        let stretchKey = ShapeKey(name: "StretchTop", weight: 0.5, vertexDeltas: bulgeDeltas)

        // Static weight = 0.5 -> top y moves from +0.5 to +0.5 + 0.5 * 2.0 = +1.5.
        let staticMorphed = SkinningEvaluator.deformMesh(
            baseMesh: cube,
            meshWorldMatrix: matrix_identity_double4x4,
            shapeKeys: [stretchKey],
            skinBinding: nil,
            evaluatedSkeleton: nil,
            pose: EvaluatedPose()
        )
        XCTAssertTrue(staticMorphed.validate().isValid)
        XCTAssertEqual(staticMorphed.bounds.max.y, 1.5, accuracy: 1e-6)
        XCTAssertEqual(staticMorphed.bounds.min.y, -0.5, accuracy: 1e-6)

        // Animated ShapeKey clip track + JointRotation slerp clip track via SceneEvaluator!
        var snapshot = DocumentSnapshot.makeEmpty(name: "ShapeKeyAnimScene")
        let rootCol = snapshot.rootCollectionID
        let cubeObjID = ObjectID()
        snapshot.meshes[cube.meshID] = cube
        snapshot.objects[cubeObjID] = SceneObject(
            id: cubeObjID,
            name: "MorphCube",
            collectionID: rootCol,
            kind: .mesh(MeshObjectData(meshID: cube.meshID, shapeKeys: [stretchKey]))
        )
        snapshot.objectOrder = [cubeObjID]
        snapshot.collections[rootCol]?.objectIDs = [cubeObjID]

        let animSkel = SkeletonResource.makeTwoBoneRig(name: "AnimArm")
        let animMidID = animSkel.joints[1].id
        let animTipID = animSkel.joints[2].id
        snapshot.skeletons[animSkel.id] = animSkel

        let fps = 24
        let shapeTrack = AnimationTrack(
            target: .shapeKeyWeight(cubeObjID, stretchKey.id),
            keyframes: [
                Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: fps), value: .scalar(0.0), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: fps), value: .scalar(1.0), interpolation: .linear)
            ]
        )
        let jointRotTrack = AnimationTrack(
            target: .jointRotation(animSkel.id, animMidID),
            keyframes: [
                Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: fps), value: .quat(.identity), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: fps), value: .quat(Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: 90.0)), interpolation: .linear)
            ]
        )
        let clip = AnimationClip(
            name: "RigAndMorph",
            fps: fps,
            startFrame: 0,
            endFrame: 24,
            tracks: [shapeTrack, jointRotTrack]
        )
        snapshot.clips[clip.id] = clip

        let evaluator = SceneEvaluator()
        let pkt0 = evaluator.evaluate(snapshot: snapshot, clipID: clip.id, frame: 0, quality: .full)
        let pkt12 = evaluator.evaluate(snapshot: snapshot, clipID: clip.id, frame: 12, quality: .full)
        let pkt24 = evaluator.evaluate(snapshot: snapshot, clipID: clip.id, frame: 24, quality: .full)

        let mesh0 = pkt0.meshes[pkt0.instances[0].contentKey]!.meshHandle
        let mesh12 = pkt12.meshes[pkt12.instances[0].contentKey]!.meshHandle
        let mesh24 = pkt24.meshes[pkt24.instances[0].contentKey]!.meshHandle

        XCTAssertEqual(mesh0.bounds.max.y, 0.5, accuracy: 1e-6, "Frame 0 shape key weight 0.0")
        XCTAssertEqual(mesh12.bounds.max.y, 1.5, accuracy: 1e-6, "Frame 12 shape key weight 0.5")
        XCTAssertEqual(mesh24.bounds.max.y, 2.5, accuracy: 1e-6, "Frame 24 shape key weight 1.0")

        // Verify midpoint joint slerp (45° around +Z at frame 12 -> tip at (-sin(45°), 1 + cos(45°), 0)).
        let tip12Mat = try! XCTUnwrap(pkt12.skeletons.first?.jointWorldMatrices[animTipID])
        let tip12 = SIMD3<Double>(tip12Mat.columns.3.x, tip12Mat.columns.3.y, tip12Mat.columns.3.z)
        XCTAssertEqual(tip12.x, -sin(.pi / 4.0), accuracy: 1e-5)
        XCTAssertEqual(tip12.y, 1.0 + cos(.pi / 4.0), accuracy: 1e-5)
        XCTAssertEqual(tip12.z, 0.0, accuracy: 1e-5)
    }

    func testDenseSkinningCacheValidatesOrderedVertexIDs() throws {
        // Same MeshSkinBinding weighted only on vertex ID 2, applied to [1,2,3,4] and then [1,3,2,4].
        let binding = MeshSkinBinding(
            skeletonID: SkeletonID(),
            vertexWeights: [2: VertexSkinInfluence(jointIndices: SIMD4(0, 0, 0, 0), weights: SIMD4(1, 0, 0, 0))],
            useDualQuaternion: false
        )
        let makeVerts: ([UInt64]) -> [PGVertexRecord] = { ids in
            ids.map { id in
                var r = PGVertexRecord()
                r.id = id
                r.position = PGVec3d(x: Double(id), y: 0, z: 0)
                return r
            }
        }
        let move: @Sendable (SIMD3<Double>, VertexSkinInfluence) -> SIMD3<Double> = { p, _ in
            p + SIMD3<Double>(0, 10, 0)
        }

        let vertsA = makeVerts([1, 2, 3, 4])
        var posA = vertsA.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        vertsA.withUnsafeBufferPointer { buf in
            SkinningEvaluator.bend(&posA, buf, binding, move)
        }
        XCTAssertEqual(posA[0].y, 0, accuracy: 1e-9)
        XCTAssertEqual(posA[1].y, 10, accuracy: 1e-9, "Vertex ID 2 at index 1 must move")
        XCTAssertEqual(posA[2].y, 0, accuracy: 1e-9)
        XCTAssertEqual(posA[3].y, 0, accuracy: 1e-9)

        let vertsB = makeVerts([1, 3, 2, 4])
        var posB = vertsB.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
        vertsB.withUnsafeBufferPointer { buf in
            SkinningEvaluator.bend(&posB, buf, binding, move)
        }
        XCTAssertEqual(posB[0].y, 0, accuracy: 1e-9)
        XCTAssertEqual(posB[1].y, 0, accuracy: 1e-9, "Vertex ID 3 at index 1 must NOT move")
        XCTAssertEqual(posB[2].y, 10, accuracy: 1e-9, "Vertex ID 2 at index 2 must move")
        XCTAssertEqual(posB[3].y, 0, accuracy: 1e-9)
    }
}
