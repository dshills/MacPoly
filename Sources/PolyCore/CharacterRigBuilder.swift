import Foundation
import simd

// MARK: - V2.6 One-Click Articulated IK Character / Studio Robot Rig Builder

public enum CharacterPosePreset: String, CaseIterable, Codable, Sendable, Hashable {
    case neutral
    case heroWave
    case stride
}

public struct ArticulatedCharacterPlan: Sendable {
    public let meshObject: SceneObject
    public let mesh: MeshHandle
    public let skeleton: SkeletonResource
    public let binding: MeshSkinBinding
    public let materials: [MaterialResource]
    public let clip: AnimationClip?
}

public enum CharacterRigBuilder {

    /// Builds a sleek multi-part Studio Robot / Articulated Figure mesh + complete 13-joint hierarchical
    /// `SkeletonResource` + Dual-Quaternion automatic skin weights + 2-Bone Analytic IK constraints,
    /// packaged into a single atomic undoable `DocumentCommand.batch`.
    public static func makeAtomicCommand(
        for snapshot: DocumentSnapshot,
        name: String = "StudioRobot",
        height: Double = 1.85,
        pose: CharacterPosePreset = .heroWave,
        bodyMaterialID: MaterialID? = nil,
        accentMaterialID: MaterialID? = nil,
        visorMaterialID: MaterialID? = nil,
        translation: SIMD3<Double> = .zero
    ) throws -> (command: DocumentCommand, plan: ArticulatedCharacterPlan) {
        let s = max(0.4, min(10.0, height)) / 1.85

        // Materials (use provided or create sleek defaults)
        var createdMaterials: [MaterialResource] = []
        let bodyMatID: MaterialID
        if let provided = bodyMaterialID {
            bodyMatID = provided
        } else {
            let m = MaterialResource(
                name: "\(name)_Titanium",
                baseColorFactor: SIMD4<Double>(0.78, 0.81, 0.86, 1.0),
                metallicFactor: 0.86,
                roughnessFactor: 0.24,
                clearcoatFactor: 0.45,
                clearcoatRoughness: 0.10
            )
            createdMaterials.append(m)
            bodyMatID = m.id
        }

        let accentMatID: MaterialID
        if let provided = accentMaterialID {
            accentMatID = provided
        } else {
            let m = MaterialResource(
                name: "\(name)_CobaltJoints",
                baseColorFactor: SIMD4<Double>(0.08, 0.28, 0.72, 1.0),
                metallicFactor: 0.35,
                roughnessFactor: 0.26,
                clearcoatFactor: 0.85,
                clearcoatRoughness: 0.08
            )
            createdMaterials.append(m)
            accentMatID = m.id
        }

        let visorMatID: MaterialID
        if let provided = visorMaterialID {
            visorMatID = provided
        } else {
            let m = MaterialResource(
                name: "\(name)_VisorGlow",
                baseColorFactor: SIMD4<Double>(0.06, 0.14, 0.22, 1.0),
                metallicFactor: 0.1,
                roughnessFactor: 0.08,
                emissiveFactor: SIMD3<Double>(0.25, 0.88, 1.0)
            )
            createdMaterials.append(m)
            visorMatID = m.id
        }

        // Build clean articulated figure geometry resting on Y = 0 (3 material slots: 0=body, 1=accent, 2=visor)
        var positions: [SIMD3<Double>] = []
        var vertexJointIdx: [UInt16] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceMaterialSlots: [UInt32] = []

        func appendCapsule(a: SIMD3<Double>, b: SIMD3<Double>, radius: Double, slot: UInt32, joint: UInt16, segs: Int = 14) {
            let axis = b - a
            let len = simd_length(axis)
            let dir = len > 1e-5 ? (axis / len) : SIMD3<Double>(0, 1, 0)
            let ref = abs(dir.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
            let u = simd_normalize(simd_cross(dir, ref))
            let v = simd_normalize(simd_cross(dir, u))

            // 6 latitude stations: bottom pole cap -> lower hemi -> a -> b -> upper hemi -> top pole cap
            struct Ring { let center: SIMD3<Double>; let rad: Double }
            let rings: [Ring] = [
                Ring(center: a - dir * (radius * 0.95), rad: radius * 0.28),
                Ring(center: a - dir * (radius * 0.55), rad: radius * 0.84),
                Ring(center: a,                         rad: radius),
                Ring(center: b,                         rad: radius),
                Ring(center: b + dir * (radius * 0.55), rad: radius * 0.84),
                Ring(center: b + dir * (radius * 0.95), rad: radius * 0.28)
            ]
            let base = positions.count
            for ring in rings {
                for i in 0..<segs {
                    let ang = (Double(i) / Double(segs)) * 2.0 * .pi
                    let off = (u * cos(ang) + v * sin(ang)) * ring.rad
                    positions.append(ring.center + off)
                    vertexJointIdx.append(joint)
                }
            }
            for rIdx in 0..<(rings.count - 1) {
                for i in 0..<segs {
                    let nxt = (i + 1) % segs
                    let i0 = UInt32(base + rIdx * segs + i)
                    let i1 = UInt32(base + rIdx * segs + nxt)
                    let i2 = UInt32(base + (rIdx + 1) * segs + nxt)
                    let i3 = UInt32(base + (rIdx + 1) * segs + i)
                    faceCounts.append(4)
                    faceMaterialSlots.append(slot)
                    faceIndices.append(contentsOf: [i0, i3, i2, i1])
                    cornerUVs.append(contentsOf: [
                        SIMD2<Float>(Float(i) / Float(segs), Float(rIdx) / 5.0),
                        SIMD2<Float>(Float(i) / Float(segs), Float(rIdx + 1) / 5.0),
                        SIMD2<Float>(Float(i + 1) / Float(segs), Float(rIdx + 1) / 5.0),
                        SIMD2<Float>(Float(i + 1) / Float(segs), Float(rIdx) / 5.0)
                    ])
                }
            }
            let botPole = UInt32(positions.count); positions.append(a - dir * radius); vertexJointIdx.append(joint)
            let topPole = UInt32(positions.count); positions.append(b + dir * radius); vertexJointIdx.append(joint)
            let lastBase = base + (rings.count - 1) * segs
            for i in 0..<segs {
                let nxt = (i + 1) % segs
                faceCounts.append(3); faceMaterialSlots.append(slot)
                faceIndices.append(contentsOf: [botPole, UInt32(base + i), UInt32(base + nxt)])
                cornerUVs.append(contentsOf: [SIMD2<Float>(0.5, 0), SIMD2<Float>(0, 0.1), SIMD2<Float>(1, 0.1)])
                faceCounts.append(3); faceMaterialSlots.append(slot)
                faceIndices.append(contentsOf: [topPole, UInt32(lastBase + nxt), UInt32(lastBase + i)])
                cornerUVs.append(contentsOf: [SIMD2<Float>(0.5, 1), SIMD2<Float>(1, 0.9), SIMD2<Float>(0, 0.9)])
            }
        }

        func appendRoundedSegment(center: SIMD3<Double>, sx: Double, sy: Double, sz: Double, slot: UInt32, joint: UInt16) {
            let hx = sx * 0.5, hy = sy * 0.5, hz = sz * 0.5
            let base = UInt32(positions.count)
            let pts: [SIMD3<Double>] = [
                center + SIMD3<Double>(-hx, -hy, -hz), center + SIMD3<Double>( hx, -hy, -hz),
                center + SIMD3<Double>( hx,  hy, -hz), center + SIMD3<Double>(-hx,  hy, -hz),
                center + SIMD3<Double>(-hx, -hy,  hz), center + SIMD3<Double>( hx, -hy,  hz),
                center + SIMD3<Double>( hx,  hy,  hz), center + SIMD3<Double>(-hx,  hy,  hz)
            ]
            positions.append(contentsOf: pts)
            vertexJointIdx.append(contentsOf: repeatElement(joint, count: 8))
            let quads: [(UInt32, UInt32, UInt32, UInt32)] = [
                (4, 5, 6, 7), (1, 0, 3, 2), (5, 1, 2, 6), (0, 4, 7, 3), (7, 6, 2, 3), (0, 1, 5, 4)
            ]
            for (a, b, c, d) in quads {
                faceCounts.append(4)
                faceMaterialSlots.append(slot)
                faceIndices.append(contentsOf: [base + a, base + b, base + c, base + d])
                cornerUVs.append(contentsOf: [SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)])
            }
        }

        // Joint indices: 0=Pelvis, 1=Chest, 2=Head, 3=LShoulder, 4=LElbow, 5=LHand, 6=RShoulder, 7=RElbow, 8=RHand, 9=LHip, 10=LKnee, 11=LFoot, 12=RHip, 13=RKnee, 14=RFoot
        // Pelvis & Sculpted Torso (exact rigid bone weights for zero shoulder-armpit distortion!)
        appendCapsule(a: SIMD3<Double>(-0.10, 0.95, 0) * s, b: SIMD3<Double>(0.10, 0.95, 0) * s, radius: 0.105 * s, slot: 1, joint: 0)
        appendCapsule(a: SIMD3<Double>(0, 1.02, 0) * s, b: SIMD3<Double>(0, 1.36, 0) * s, radius: 0.155 * s, slot: 0, joint: 1)
        appendCapsule(a: SIMD3<Double>(-0.11, 1.33, 0.01) * s, b: SIMD3<Double>(0.11, 1.33, 0.01) * s, radius: 0.115 * s, slot: 0, joint: 1)
        appendRoundedSegment(center: SIMD3<Double>(0, 1.31, 0.14) * s, sx: 0.14 * s, sy: 0.08 * s, sz: 0.03 * s, slot: 2, joint: 1)
        // Neck & Head + glowing panoramic Visor
        appendCapsule(a: SIMD3<Double>(0, 1.46, 0) * s, b: SIMD3<Double>(0, 1.56, 0) * s, radius: 0.055 * s, slot: 1, joint: 2)
        appendCapsule(a: SIMD3<Double>(0, 1.66, 0) * s, b: SIMD3<Double>(0, 1.72, 0) * s, radius: 0.135 * s, slot: 0, joint: 2)
        appendRoundedSegment(center: SIMD3<Double>(0, 1.70, 0.125) * s, sx: 0.18 * s, sy: 0.068 * s, sz: 0.045 * s, slot: 2, joint: 2)

        // Left & Right Arms
        for (idx, sign) in [(-1.0, 3 as UInt16), (1.0, 6 as UInt16)].enumerated() {
            let _ = idx
            let shJ = sign.1, elJ = sign.1 + 1, haJ = sign.1 + 2
            let sgn = sign.0
            let shoulder = SIMD3<Double>(sgn * 0.27, 1.38, 0.0) * s
            let elbow    = SIMD3<Double>(sgn * 0.48, 1.15, 0.0) * s
            let wrist    = SIMD3<Double>(sgn * 0.64, 0.92, 0.05) * s
            appendCapsule(a: shoulder, b: shoulder + SIMD3<Double>(0, 0.005, 0) * s, radius: 0.075 * s, slot: 1, joint: shJ, segs: 12)
            appendCapsule(a: shoulder, b: elbow, radius: 0.056 * s, slot: 0, joint: shJ)
            appendCapsule(a: elbow, b: elbow + SIMD3<Double>(0, 0.005, 0) * s, radius: 0.058 * s, slot: 1, joint: elJ, segs: 12)
            appendCapsule(a: elbow, b: wrist, radius: 0.048 * s, slot: 0, joint: elJ)
            appendCapsule(a: wrist, b: wrist + SIMD3<Double>(sgn * 0.04, -0.05, 0.02) * s, radius: 0.046 * s, slot: 1, joint: haJ, segs: 10)
        }

        // Left & Right Legs + Boots resting on Y = 0
        for pair in [(-1.0, 9 as UInt16), (1.0, 12 as UInt16)] {
            let sgn = pair.0
            let hiJ = pair.1, knJ = pair.1 + 1, foJ = pair.1 + 2
            let hip   = SIMD3<Double>(sgn * 0.13, 0.92, 0.0) * s
            let knee  = SIMD3<Double>(sgn * 0.14, 0.50, 0.02) * s
            let ankle = SIMD3<Double>(sgn * 0.14, 0.10, 0.0) * s
            appendCapsule(a: hip, b: knee, radius: 0.072 * s, slot: 0, joint: hiJ)
            appendCapsule(a: knee, b: knee + SIMD3<Double>(0, 0.005, 0) * s, radius: 0.074 * s, slot: 1, joint: knJ, segs: 12)
            appendCapsule(a: knee, b: ankle, radius: 0.058 * s, slot: 0, joint: knJ)
            appendRoundedSegment(center: SIMD3<Double>(sgn * 0.14, 0.045, 0.055) * s, sx: 0.12 * s, sy: 0.09 * s, sz: 0.24 * s, slot: 1, joint: foJ)
        }

        let meshID = MeshID()
        let built = try MeshHandle.buildFromRaw(
            id: meshID,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceMaterialSlots: faceMaterialSlots,
            allowReadOnlyFallback: true
        ).get()
        let finalMesh: MeshHandle
        if !built.mesh.isReadOnlyPreview {
            let allIDs = built.mesh.faces.map(\.id)
            finalMesh = (try? built.mesh.setFaceAttributes(faceIDs: allIDs, smooth: true).get().mesh) ?? built.mesh
        } else {
            finalMesh = built.mesh
        }

        // Hierarchical 13-joint SkeletonResource
        let pelvisID = JointID(), chestID = JointID(), headID = JointID()
        let lShoulderID = JointID(), lElbowID = JointID(), lHandID = JointID()
        let rShoulderID = JointID(), rElbowID = JointID(), rHandID = JointID()
        let lHipID = JointID(), lKneeID = JointID(), lFootID = JointID()
        let rHipID = JointID(), rKneeID = JointID(), rFootID = JointID()

        let joints: [JointNode] = [
            JointNode(id: pelvisID, name: "Pelvis", parentJointID: nil, restLocalTransform: Transform(translation: SIMD3<Double>(0, 0.95, 0) * s), boneLength: 0.38 * s),
            JointNode(id: chestID, name: "Chest", parentJointID: pelvisID, restLocalTransform: Transform(translation: SIMD3<Double>(0, 0.42, 0) * s), boneLength: 0.28 * s),
            JointNode(id: headID, name: "Head", parentJointID: chestID, restLocalTransform: Transform(translation: SIMD3<Double>(0, 0.29, 0) * s), boneLength: 0.20 * s),

            JointNode(id: lShoulderID, name: "Shoulder_L", parentJointID: chestID, restLocalTransform: Transform(translation: SIMD3<Double>(-0.27, 0.01, 0) * s), boneLength: 0.30 * s),
            JointNode(id: lElbowID, name: "Elbow_L", parentJointID: lShoulderID, restLocalTransform: Transform(translation: SIMD3<Double>(-0.21, -0.23, 0) * s), boneLength: 0.28 * s),
            JointNode(id: lHandID, name: "Hand_L", parentJointID: lElbowID, restLocalTransform: Transform(translation: SIMD3<Double>(-0.16, -0.23, 0.05) * s), boneLength: 0.12 * s),

            JointNode(id: rShoulderID, name: "Shoulder_R", parentJointID: chestID, restLocalTransform: Transform(translation: SIMD3<Double>(0.27, 0.01, 0) * s), boneLength: 0.30 * s),
            JointNode(id: rElbowID, name: "Elbow_R", parentJointID: rShoulderID, restLocalTransform: Transform(translation: SIMD3<Double>(0.21, -0.23, 0) * s), boneLength: 0.28 * s),
            JointNode(id: rHandID, name: "Hand_R", parentJointID: rElbowID, restLocalTransform: Transform(translation: SIMD3<Double>(0.16, -0.23, 0.05) * s), boneLength: 0.12 * s),

            JointNode(id: lHipID, name: "Hip_L", parentJointID: pelvisID, restLocalTransform: Transform(translation: SIMD3<Double>(-0.13, -0.03, 0) * s), boneLength: 0.42 * s),
            JointNode(id: lKneeID, name: "Knee_L", parentJointID: lHipID, restLocalTransform: Transform(translation: SIMD3<Double>(-0.01, -0.42, 0.02) * s), boneLength: 0.40 * s),
            JointNode(id: lFootID, name: "Foot_L", parentJointID: lKneeID, restLocalTransform: Transform(translation: SIMD3<Double>(0.0, -0.40, -0.02) * s), boneLength: 0.15 * s),

            JointNode(id: rHipID, name: "Hip_R", parentJointID: pelvisID, restLocalTransform: Transform(translation: SIMD3<Double>(0.13, -0.03, 0) * s), boneLength: 0.42 * s),
            JointNode(id: rKneeID, name: "Knee_R", parentJointID: rHipID, restLocalTransform: Transform(translation: SIMD3<Double>(0.01, -0.42, 0.02) * s), boneLength: 0.40 * s),
            JointNode(id: rFootID, name: "Foot_R", parentJointID: rKneeID, restLocalTransform: Transform(translation: SIMD3<Double>(0.0, -0.40, -0.02) * s), boneLength: 0.15 * s)
        ]

        var ikConstraints: [IKConstraint] = []
        switch pose {
        case .neutral:
            break
        case .heroWave:
            // Raise right hand cleanly in a friendly studio hero wave using 2-Bone Analytic IK!
            ikConstraints.append(IKConstraint(
                name: "RightHandWaveIK",
                endEffectorJointID: rHandID,
                chainLength: 2,
                targetWorldPosition: translation + SIMD3<Double>(0.54, 1.72, 0.24) * s,
                poleTargetPosition: translation + SIMD3<Double>(0.75, 1.15, -0.35) * s,
                weight: 1.0
            ))
        case .stride:
            ikConstraints.append(IKConstraint(
                name: "LeftHandSwingIK",
                endEffectorJointID: lHandID,
                chainLength: 2,
                targetWorldPosition: translation + SIMD3<Double>(-0.48, 1.12, 0.34) * s,
                poleTargetPosition: translation + SIMD3<Double>(-0.7, 1.1, -0.4) * s,
                weight: 1.0
            ))
            ikConstraints.append(IKConstraint(
                name: "RightHandBackIK",
                endEffectorJointID: rHandID,
                chainLength: 2,
                targetWorldPosition: translation + SIMD3<Double>(0.48, 1.05, -0.22) * s,
                poleTargetPosition: translation + SIMD3<Double>(0.7, 1.1, -0.4) * s,
                weight: 1.0
            ))
        }

        var skeleton = SkeletonResource(
            name: "\(name)_Rig",
            joints: joints,
            ikConstraints: ikConstraints
        )
        skeleton.recomputeInverseBindMatrices()

        let objTransform = Transform(translation: translation)
        // Exact per-part mechanical bone weights (zero cross-joint torso pinching during extreme IK poses!)
        var exactWeights: [UInt64: VertexSkinInfluence] = [:]
        let meshVerts = finalMesh.vertices
        exactWeights.reserveCapacity(meshVerts.count)
        for (i, v) in meshVerts.enumerated() {
            let jIdx = i < vertexJointIdx.count ? vertexJointIdx[i] : 0
            exactWeights[v.id] = VertexSkinInfluence(
                jointIndices: SIMD4<UInt16>(jIdx, 0, 0, 0),
                weights: SIMD4<Float>(1.0, 0.0, 0.0, 0.0)
            )
        }
        let binding = MeshSkinBinding(
            skeletonID: skeleton.id,
            vertexWeights: exactWeights,
            useDualQuaternion: true
        )

        let obj = SceneObject(
            name: name,
            collectionID: snapshot.rootCollectionID,
            transform: objTransform,
            kind: .mesh(MeshObjectData(
                meshID: meshID,
                materialSlots: [bodyMatID, accentMatID, visorMatID],
                skinBinding: binding
            ))
        )

        // Optional lively head-nod + wave animation clip
        let fps = 24
        let headTrack = AnimationTrack(
            target: .jointRotation(skeleton.id, headID),
            keyframes: [
                Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: fps), value: .quat(.identity), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: fps), value: .quat(Quatd.fromEulerXYZDegrees(SIMD3<Double>(-4, 14, 5))), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 48, fps: fps), value: .quat(.identity), interpolation: .linear)
            ]
        )
        let clip = AnimationClip(name: "\(name)_Idle", fps: fps, startFrame: 0, endFrame: 47, terminalKeyFrame: 48, tracks: [headTrack])

        var cmds: [DocumentCommand] = []
        for mat in createdMaterials {
            cmds.append(.createMaterial(material: mat))
        }
        cmds.append(.createSkeleton(skeleton: skeleton))
        cmds.append(.addObject(object: obj, mesh: finalMesh, meshName: "\(name)Mesh"))
        cmds.append(.createClip(clip: clip))

        let plan = ArticulatedCharacterPlan(
            meshObject: obj,
            mesh: finalMesh,
            skeleton: skeleton,
            binding: binding,
            materials: createdMaterials,
            clip: clip
        )
        return (.batch(commands: cmds, label: "Add Articulated Character (\(name))"), plan)
    }
}
