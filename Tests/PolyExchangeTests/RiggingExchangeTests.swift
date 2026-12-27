import XCTest
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyExchange

final class RiggingExchangeTests: XCTestCase {

    // MARK: - V1.5 Track A: Full Rigged Arm + Morph Target GLB Round-Trip Gate (< 1 mm)

    func testRiggedArmCylinderWithElbowSwingAndFlexShapeKeyRoundTrip() throws {
        // 1. Build a 5-ring closed arm cylinder spanning Y in [0, 2] with radius 0.2m
        let armMesh = try makeMultiRingArmCylinder(radius: 0.2, height: 2.0, segments: 12, rings: 5)

        // 2. Create 2-bone arm rig (Upper: 0->1, Lower: 1->2, End: 2)
        let skeleton = SkeletonResource.makeTwoBoneRig(
            name: "ArmRig",
            origin: .zero,
            upperLength: 1.0,
            lowerLength: 1.0
        )
        let lowerJointID = skeleton.joints[1].id

        // 3. Compute automatic smooth skin weights binding the arm mesh to ArmRig
        let skinBinding = MeshSkinBinding.computeAutomaticWeights(
            mesh: armMesh,
            meshWorldMatrix: matrix_identity_double4x4,
            skeleton: skeleton
        )
        XCTAssertEqual(skinBinding.vertexWeights.count, armMesh.vertexCount)

        // 4. Author a "Flex" bicep shape key (bulges vertices near Y = 0.5 radially outward)
        var flexDeltas: [UInt64: SIMD3<Double>] = [:]
        let verts = armMesh.vertices
        for i in 0..<verts.count {
            let v = verts[i]
            let p = SIMD3<Double>(v.position.x, v.position.y, v.position.z)
            let distFromBicep = abs(p.y - 0.5)
            let radial = SIMD3<Double>(p.x, 0.0, p.z)
            let rLen = simd_length(radial)
            if distFromBicep < 0.6 && rLen > 1e-4 {
                let falloff = 1.0 - (distFromBicep / 0.6)
                let delta = (radial / rLen) * (0.08 * falloff)
                flexDeltas[v.id] = delta
            }
        }
        XCTAssertFalse(flexDeltas.isEmpty)
        let flexKey = ShapeKey(name: "Flex", weight: 0.25, vertexDeltas: flexDeltas)

        // 5. Assemble DocumentSnapshot
        var doc = DocumentSnapshot.makeEmpty(name: "RiggedArm")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)
        doc.meshes[armMesh.meshID] = armMesh
        doc.meshNames[armMesh.meshID] = "ArmMesh"
        doc.skeletons[skeleton.id] = skeleton

        let armObj = SceneObject(
            name: "Arm",
            collectionID: doc.rootCollectionID,
            transform: .identity,
            kind: .mesh(MeshObjectData(
                meshID: armMesh.meshID,
                materialSlots: [nil],
                modifiers: [],
                skinBinding: skinBinding,
                shapeKeys: [flexKey]
            ))
        )
        doc.objects[armObj.id] = armObj
        doc.objectOrder = [armObj.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [armObj.id]

        // 6. Add animated elbow swing clip (0° -> 90° -> 0° over 24 frames at 24 fps) + Flex weight curve
        let t0 = TimeClock.frameToTicks(frame: 0, fps: 24)
        let t12 = TimeClock.frameToTicks(frame: 12, fps: 24)
        let t24 = TimeClock.frameToTicks(frame: 24, fps: 24)

        let q0 = Quatd.identity
        let q90 = Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: 90.0).ensuredSignContinuity(relativeTo: q0)
        let qBack = Quatd.identity.ensuredSignContinuity(relativeTo: q90)

        let elbowTrack = AnimationTrack(
            target: .jointRotation(skeleton.id, lowerJointID),
            keyframes: [
                Keyframe(tick: t0, value: .quat(q0), interpolation: .linear),
                Keyframe(tick: t12, value: .quat(q90), interpolation: .linear),
                Keyframe(tick: t24, value: .quat(qBack), interpolation: .linear)
            ]
        )
        let flexTrack = AnimationTrack(
            target: .shapeKeyWeight(armObj.id, flexKey.id),
            keyframes: [
                Keyframe(tick: t0, value: .scalar(0.0), interpolation: .linear),
                Keyframe(tick: t12, value: .scalar(1.0), interpolation: .linear),
                Keyframe(tick: t24, value: .scalar(0.0), interpolation: .linear)
            ]
        )
        let clip = AnimationClip(
            name: "ElbowSwing",
            fps: 24,
            startFrame: 0,
            endFrame: 23,
            terminalKeyFrame: 24,
            tracks: [elbowTrack, flexTrack]
        )
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id

        // 7. Export to GLB
        let (glbData, report) = try GLBExporter.exportGLB(snapshot: doc)
        XCTAssertFalse(report.isBlocked)
        XCTAssertTrue(report.requiredLossCodes.isEmpty)

        // 8. Independently validate raw glTF 2.0 binary structure
        let raw = try RawGLBInspector.parse(glbData)

        // Skins array & inverseBindMatrices
        let skins = try XCTUnwrap(raw.json["skins"] as? [[String: Any]])
        XCTAssertEqual(skins.count, 1)
        let skin = skins[0]
        XCTAssertEqual(skin["name"] as? String, "ArmRig")
        let jointIndices = try XCTUnwrap(skin["joints"] as? [Int])
        XCTAssertEqual(jointIndices.count, 3)
        let ibmAccIdx = try XCTUnwrap(skin["inverseBindMatrices"] as? Int)
        let ibms = try raw.readMat4Float(accessorIndex: ibmAccIdx)
        XCTAssertEqual(ibms.count, skeleton.joints.count)

        // Node references skin and joint hierarchy preserves names + children
        let nodes = try XCTUnwrap(raw.json["nodes"] as? [[String: Any]])
        let armNode = try XCTUnwrap(nodes.first { ($0["name"] as? String) == "Arm" })
        XCTAssertEqual(armNode["skin"] as? Int, 0)
        XCTAssertEqual(nodes[jointIndices[0]]["name"] as? String, "Upper")
        XCTAssertEqual(nodes[jointIndices[1]]["name"] as? String, "Lower")
        XCTAssertEqual(nodes[jointIndices[2]]["name"] as? String, "End")
        XCTAssertEqual(nodes[jointIndices[0]]["children"] as? [Int], [jointIndices[1]])
        XCTAssertEqual(nodes[jointIndices[1]]["children"] as? [Int], [jointIndices[2]])

        // Primitive attributes: JOINTS_0 (UNSIGNED_SHORT VEC4), WEIGHTS_0 (FLOAT VEC4, sum == 1.0), targets[0].POSITION min/max
        let gltfMeshes = try XCTUnwrap(raw.json["meshes"] as? [[String: Any]])
        XCTAssertEqual(gltfMeshes.count, 1)
        let meshWeights = try XCTUnwrap(gltfMeshes[0]["weights"] as? [Double])
        XCTAssertEqual(meshWeights.count, 1)
        XCTAssertEqual(meshWeights[0], 0.25, accuracy: 1e-6)

        let prim = try XCTUnwrap((gltfMeshes[0]["primitives"] as? [[String: Any]])?.first)
        let attrs = try XCTUnwrap(prim["attributes"] as? [String: Int])
        let jointsAccIdx = try XCTUnwrap(attrs["JOINTS_0"])
        let weightsAccIdx = try XCTUnwrap(attrs["WEIGHTS_0"])
        let rawJoints = try raw.readVec4UInt16(accessorIndex: jointsAccIdx)
        let rawWeights = try raw.readVec4Float(accessorIndex: weightsAccIdx)
        XCTAssertEqual(rawJoints.count, rawWeights.count)
        XCTAssertGreaterThan(rawJoints.count, 0)
        for i in 0..<rawJoints.count {
            let j = rawJoints[i]
            let w = rawWeights[i]
            XCTAssertLessThan(Int(j.x), 3)
            XCTAssertLessThan(Int(j.y), 3)
            XCTAssertLessThan(Int(j.z), 3)
            XCTAssertLessThan(Int(j.w), 3)
            let sum = w.x + w.y + w.z + w.w
            XCTAssertEqual(sum, 1.0, accuracy: 1e-5, "WEIGHTS_0 sum must equal 1.0 at vertex \(i)")
        }

        let targets = try XCTUnwrap(prim["targets"] as? [[String: Int]])
        XCTAssertEqual(targets.count, 1)
        let deltaAccIdx = try XCTUnwrap(targets[0]["POSITION"])
        let accs = try XCTUnwrap(raw.json["accessors"] as? [[String: Any]])
        let deltaAcc = accs[deltaAccIdx]
        let deltaMin = try XCTUnwrap(deltaAcc["min"] as? [Double])
        let deltaMax = try XCTUnwrap(deltaAcc["max"] as? [Double])
        let deltaVecs = try raw.readVec3Float(accessorIndex: deltaAccIdx)
        XCTAssertEqual(deltaVecs.count, rawJoints.count)
        for d in deltaVecs {
            XCTAssertGreaterThanOrEqual(Double(d.x), deltaMin[0] - 1e-6)
            XCTAssertLessThanOrEqual(Double(d.x), deltaMax[0] + 1e-6)
            XCTAssertGreaterThanOrEqual(Double(d.y), deltaMin[1] - 1e-6)
            XCTAssertLessThanOrEqual(Double(d.y), deltaMax[1] + 1e-6)
            XCTAssertGreaterThanOrEqual(Double(d.z), deltaMin[2] - 1e-6)
            XCTAssertLessThanOrEqual(Double(d.z), deltaMax[2] + 1e-6)
        }
        // Verify non-zero bicep deltas exist in bounds
        XCTAssertGreaterThan(deltaMax[0], 0.05)

        // Animation channels: joint rotation on Lower + weights on Arm
        let anims = try XCTUnwrap(raw.json["animations"] as? [[String: Any]])
        XCTAssertEqual(anims.count, 1)
        let channels = try XCTUnwrap(anims[0]["channels"] as? [[String: Any]])
        XCTAssertEqual(channels.count, 2)
        let hasLowerRot = channels.contains { ch in
            guard let t = ch["target"] as? [String: Any] else { return false }
            return (t["node"] as? Int) == jointIndices[1] && (t["path"] as? String) == "rotation"
        }
        let hasArmWeights = channels.contains { ch in
            guard let t = ch["target"] as? [String: Any] else { return false }
            return (t["node"] as? Int) == 0 && (t["path"] as? String) == "weights"
        }
        XCTAssertTrue(hasLowerRot, "Expected rotation animation channel targeting Lower joint node")
        XCTAssertTrue(hasArmWeights, "Expected weights animation channel targeting Arm mesh node")

        // 9. Re-import GLB with default options (allowSkinsAndMorphs == true)
        let imported = try GLBImporter.importGLB(data: glbData, name: "RiggedArmReimport")
        XCTAssertFalse(imported.isPartialPreview)
        XCTAssertFalse(imported.snapshot.isReadOnly)

        // Verify skeleton joint count, names, parent links, and inverseBindMatrices within 1e-5
        XCTAssertEqual(imported.snapshot.skeletons.count, 1)
        let reSkel = try XCTUnwrap(imported.snapshot.skeletons.values.first)
        XCTAssertEqual(reSkel.name, "ArmRig")
        XCTAssertEqual(reSkel.joints.count, skeleton.joints.count)
        for i in 0..<skeleton.joints.count {
            let origJ = skeleton.joints[i]
            let reJ = reSkel.joints[i]
            XCTAssertEqual(reJ.name, origJ.name)

            let origParentIdx = origJ.parentJointID.flatMap { pid in skeleton.joints.firstIndex { $0.id == pid } }
            let reParentIdx = reJ.parentJointID.flatMap { pid in reSkel.joints.firstIndex { $0.id == pid } }
            XCTAssertEqual(reParentIdx, origParentIdx, "Parent link mismatch on joint '\(origJ.name)'")

            assertMatricesClose(reJ.inverseBindMatrix, origJ.inverseBindMatrix, accuracy: 1e-5)
        }

        // Verify mesh object, skin binding, and shape key round-trip
        let reArmObj = try XCTUnwrap(imported.snapshot.objects.values.first { $0.name == "Arm" })
        let reMeshData = try XCTUnwrap(reArmObj.kind.meshData)
        let reSkinBinding = try XCTUnwrap(reMeshData.skinBinding)
        XCTAssertEqual(reSkinBinding.skeletonID, reSkel.id)
        XCTAssertFalse(reSkinBinding.vertexWeights.isEmpty)

        XCTAssertEqual(reMeshData.shapeKeys.count, 1)
        let reFlex = reMeshData.shapeKeys[0]
        XCTAssertEqual(reFlex.name, "Flex")
        XCTAssertEqual(reFlex.weight, 0.25, accuracy: 1e-5)
        XCTAssertFalse(reFlex.vertexDeltas.isEmpty)

        let reClip = try XCTUnwrap(imported.snapshot.clips.values.first)
        XCTAssertEqual(reClip.name, "ElbowSwing")
        XCTAssertEqual(reClip.fps, 24)
        XCTAssertEqual(reClip.endFrame, 23)
        XCTAssertEqual(reClip.terminalKeyFrame, 24)

        // 10. Compare deformed vertices & joint endpoints at frames 0, 6, 12, 18, 24 within < 1 mm!
        let testFrames = [0, 6, 12, 18, 24]
        for frame in testFrames {
            let origEval = try evaluateSkinnedAndMorphed(snapshot: doc, objectID: armObj.id, clipID: clip.id, frame: frame)
            let reEval = try evaluateSkinnedAndMorphed(snapshot: imported.snapshot, objectID: reArmObj.id, clipID: reClip.id, frame: frame)

            XCTAssertEqual(reEval.jointPositions.count, origEval.jointPositions.count)
            for j in 0..<origEval.jointPositions.count {
                let err = simd_length(reEval.jointPositions[j] - origEval.jointPositions[j])
                XCTAssertLessThan(err, 0.0001, "Joint[\(j)] endpoint error \(err)m at frame \(frame) exceeded 0.1 mm!")
            }

            // At frame 12 (90° elbow bend around +Z), End joint must be at (-1, 1, 0)
            if frame == 12 {
                let endPos = reEval.jointPositions[2]
                XCTAssertLessThan(simd_length(endPos - SIMD3<Double>(-1.0, 1.0, 0.0)), 0.0001)
            }

            XCTAssertEqual(reEval.triangleVertexPositions.count, origEval.triangleVertexPositions.count)
            var maxVertErr = 0.0
            for k in 0..<origEval.triangleVertexPositions.count {
                let err = simd_length(reEval.triangleVertexPositions[k] - origEval.triangleVertexPositions[k])
                if err > maxVertErr { maxVertErr = err }
            }
            XCTAssertLessThan(maxVertErr, 0.001, "Deformed mesh max vertex error \(maxVertErr)m at frame \(frame) exceeded 1 mm gate!")

            // Also verify via PolyEvaluation SceneEvaluator end-to-end RenderPacket evaluation
            // (bidirectional Hausdorff distance between deformed vertex sets < 1 mm, invariant to quad diagonal choice)
            let evaluator = SceneEvaluator()
            let origPacket = evaluator.evaluate(snapshot: doc, clipID: clip.id, frame: frame, quality: .full)
            let rePacket = evaluator.evaluate(snapshot: imported.snapshot, clipID: reClip.id, frame: frame, quality: .full)
            let origInst = try XCTUnwrap(origPacket.instances.first { $0.objectID == armObj.id })
            let reInst = try XCTUnwrap(rePacket.instances.first { $0.objectID == reArmObj.id })
            let origMH = try XCTUnwrap(origPacket.meshes[origInst.contentKey]?.meshHandle)
            let reMH = try XCTUnwrap(rePacket.meshes[reInst.contentKey]?.meshHandle)
            let origPts = (0..<origMH.vertexCount).map {
                let p = origMH.vertices[$0].position
                return SIMD3<Double>(p.x, p.y, p.z)
            }
            let rePts = (0..<reMH.vertexCount).map {
                let p = reMH.vertices[$0].position
                return SIMD3<Double>(p.x, p.y, p.z)
            }
            var hausdorffErr = 0.0
            for p in origPts {
                let minDist = rePts.reduce(Double.greatestFiniteMagnitude) { min($0, simd_length(p - $1)) }
                if minDist > hausdorffErr { hausdorffErr = minDist }
            }
            for p in rePts {
                let minDist = origPts.reduce(Double.greatestFiniteMagnitude) { min($0, simd_length(p - $1)) }
                if minDist > hausdorffErr { hausdorffErr = minDist }
            }
            XCTAssertLessThan(hausdorffErr, 0.001, "SceneEvaluator RenderPacket deformed Hausdorff error \(hausdorffErr)m at frame \(frame) exceeded 1 mm gate!")
        }

        // 11. Verify double round-trip (re-export -> re-import) keeps 1 object, 1 skeleton, 3 joints, 1 shape key
        let (glbData2, _) = try GLBExporter.exportGLB(
            snapshot: imported.snapshot,
            options: GLBExportOptions(approvedLosses: [.lighting])
        )
        let reimported2 = try GLBImporter.importGLB(data: glbData2, name: "RiggedArmRoundTrip2")
        XCTAssertEqual(reimported2.snapshot.objects.count, 1)
        XCTAssertEqual(reimported2.snapshot.skeletons.count, 1)
        XCTAssertEqual(reimported2.snapshot.skeletons.values.first?.joints.count, 3)
        let reArmObj2 = try XCTUnwrap(reimported2.snapshot.objects.values.first)
        XCTAssertEqual(reArmObj2.kind.meshData?.shapeKeys.count, 1)
        XCTAssertEqual(reArmObj2.kind.meshData?.shapeKeys.first?.name, "Flex")
    }

    // MARK: - Unrigged Scene Regression: Zero Skins / Targets / Weights Emitted

    func testUnriggedSceneEmitsZeroSkinsAndMorphTargets() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "StaticBox")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)
        let meshID = MeshID()
        doc.meshes[meshID] = MeshHandle.cube(id: meshID)
        let obj = SceneObject(
            name: "Box",
            collectionID: doc.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID))
        )
        doc.objects[obj.id] = obj
        doc.objectOrder = [obj.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [obj.id]

        let (glbData, _) = try GLBExporter.exportGLB(snapshot: doc)
        let raw = try RawGLBInspector.parse(glbData)
        XCTAssertNil(raw.json["skins"])
        let nodes = try XCTUnwrap(raw.json["nodes"] as? [[String: Any]])
        XCTAssertEqual(nodes.count, 1)
        XCTAssertNil(nodes[0]["skin"])
        let meshes = try XCTUnwrap(raw.json["meshes"] as? [[String: Any]])
        XCTAssertNil(meshes[0]["weights"])
        let prim = try XCTUnwrap((meshes[0]["primitives"] as? [[String: Any]])?.first)
        XCTAssertNil(prim["targets"])
        let attrs = try XCTUnwrap(prim["attributes"] as? [String: Int])
        XCTAssertNil(attrs["JOINTS_0"])
        XCTAssertNil(attrs["WEIGHTS_0"])
    }

    // MARK: - External glTF Format Variants (UNSIGNED_BYTE Joints/Weights, Joint Translation, Strict Rejection)

    func testImportUnsignedByteJointsNormalizedWeightsAndJointTranslation() throws {
        // Hand-craft a minimal valid GLB using UNSIGNED_BYTE JOINTS_0, normalized UNSIGNED_BYTE WEIGHTS_0,
        // and a joint translation animation channel.
        var bin = Data()
        // 0: 3 vertex positions (36B)
        appendFloats([0, 0, 0,  1, 0, 0,  0, 1, 0], to: &bin)
        // 1: 3 indices UInt16 (6B + 2 pad -> 8B at offset 36)
        let idxOff = bin.count
        appendUInt16s([0, 1, 2, 0], to: &bin)
        // 2: JOINTS_0 VEC4 UNSIGNED_BYTE (12B at offset 44)
        let jointsOff = bin.count
        bin.append(contentsOf: [0, 0, 0, 0,  0, 1, 0, 0,  1, 0, 0, 0])
        // 3: WEIGHTS_0 VEC4 UNSIGNED_BYTE normalized (12B at offset 56)
        let weightsOff = bin.count
        bin.append(contentsOf: [255, 0, 0, 0,  128, 127, 0, 0,  255, 0, 0, 0])
        // 4: inverseBindMatrices 2x MAT4 FLOAT (128B at offset 68)
        let ibmOff = bin.count
        appendFloats([
            1, 0, 0, 0,  0, 1, 0, 0,  0, 0, 1, 0,  0, 0, 0, 1,
            1, 0, 0, 0,  0, 1, 0, 0,  0, 0, 1, 0,  0, -1, 0, 1
        ], to: &bin)
        // 5: animation times [0.0, 1.0] (8B at offset 196)
        let timeOff = bin.count
        appendFloats([0.0, 1.0], to: &bin)
        // 6: joint translation [0,1,0] -> [0,2,0] (24B at offset 204)
        let transOff = bin.count
        appendFloats([0, 1, 0,  0, 2, 0], to: &bin)

        let jsonObj: [String: Any] = [
            "asset": ["version": "2.0"],
            "scene": 0,
            "scenes": [["nodes": [0, 1]]],
            "nodes": [
                ["name": "TriMesh", "mesh": 0, "skin": 0],
                ["name": "RootBone", "children": [2]],
                ["name": "TipBone", "translation": [0.0, 1.0, 0.0]]
            ],
            "skins": [[
                "name": "ByteRig",
                "joints": [1, 2],
                "inverseBindMatrices": 4
            ]],
            "meshes": [[
                "name": "Tri",
                "primitives": [[
                    "mode": 4,
                    "attributes": ["POSITION": 0, "JOINTS_0": 2, "WEIGHTS_0": 3],
                    "indices": 1
                ]]
            ]],
            "animations": [[
                "name": "Stretch",
                "samplers": [["input": 5, "interpolation": "LINEAR", "output": 6]],
                "channels": [["sampler": 0, "target": ["node": 2, "path": "translation"]]]
            ]],
            "buffers": [["byteLength": bin.count]],
            "bufferViews": [
                ["buffer": 0, "byteOffset": 0, "byteLength": 36],
                ["buffer": 0, "byteOffset": idxOff, "byteLength": 8],
                ["buffer": 0, "byteOffset": jointsOff, "byteLength": 12],
                ["buffer": 0, "byteOffset": weightsOff, "byteLength": 12],
                ["buffer": 0, "byteOffset": ibmOff, "byteLength": 128],
                ["buffer": 0, "byteOffset": timeOff, "byteLength": 8],
                ["buffer": 0, "byteOffset": transOff, "byteLength": 24]
            ],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"],
                ["bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"],
                ["bufferView": 2, "componentType": 5121, "count": 3, "type": "VEC4"],
                ["bufferView": 3, "componentType": 5121, "normalized": true, "count": 3, "type": "VEC4"],
                ["bufferView": 4, "componentType": 5126, "count": 2, "type": "MAT4"],
                ["bufferView": 5, "componentType": 5126, "count": 2, "type": "SCALAR"],
                ["bufferView": 6, "componentType": 5126, "count": 2, "type": "VEC3"]
            ]
        ]

        let glb = try assembleGLB(jsonObj: jsonObj, bin: bin)

        // Default import succeeds and decodes UNSIGNED_BYTE joints/weights + jointTranslation track
        let res = try GLBImporter.importGLB(data: glb, name: "ByteRigTest")
        XCTAssertFalse(res.isPartialPreview)
        XCTAssertEqual(res.snapshot.objects.count, 1) // pure joint nodes live only in skeletons
        XCTAssertEqual(res.snapshot.skeletons.count, 1)
        let skel = try XCTUnwrap(res.snapshot.skeletons.values.first)
        XCTAssertEqual(skel.joints.map(\.name), ["RootBone", "TipBone"])
        XCTAssertEqual(skel.joints[1].parentJointID, skel.joints[0].id)

        let obj = try XCTUnwrap(res.snapshot.objects.values.first)
        let binding = try XCTUnwrap(obj.kind.meshData?.skinBinding)
        let mesh = try XCTUnwrap(res.snapshot.meshes[obj.kind.meshData!.meshID])
        let midInf = try XCTUnwrap(binding.vertexWeights[mesh.vertices[1].id])
        XCTAssertEqual(midInf.jointIndices.x, 0)
        XCTAssertEqual(midInf.jointIndices.y, 1)
        XCTAssertEqual(midInf.weights.x, 128.0 / 255.0, accuracy: 1e-4)
        XCTAssertEqual(midInf.weights.y, 127.0 / 255.0, accuracy: 1e-4)

        let clip = try XCTUnwrap(res.snapshot.clips.values.first)
        XCTAssertEqual(clip.tracks.count, 1)
        XCTAssertEqual(clip.tracks[0].target, .jointTranslation(skel.id, skel.joints[1].id))

        // Strict legacy mode rejects skins
        XCTAssertThrowsError(try GLBImporter.importGLB(
            data: glb,
            options: GLBImportOptions(allowSkinsAndMorphs: false)
        )) { err in
            if case ExchangeError.unsupportedFeature(let msg) = err {
                XCTAssertTrue(msg.lowercased().contains("skin"))
            } else {
                XCTFail("Expected ExchangeError.unsupportedFeature, got \(err)")
            }
        }
    }

    func testMultiShapeKeyPackedWeightsAnimationRoundTrip() throws {
        let cube = MeshHandle.cube(size: SIMD3<Double>(1, 1, 1))
        var deltasA: [UInt64: SIMD3<Double>] = [:]
        var deltasB: [UInt64: SIMD3<Double>] = [:]
        for i in 0..<cube.vertexCount {
            let v = cube.vertices[i]
            if v.position.y > 0 {
                deltasA[v.id] = SIMD3<Double>(0, 0.5, 0)
            }
            if v.position.x > 0 {
                deltasB[v.id] = SIMD3<Double>(0.25, 0, 0)
            }
        }
        let skA = ShapeKey(name: "Tall", weight: 0.1, vertexDeltas: deltasA)
        let skB = ShapeKey(name: "Wide", weight: 0.4, vertexDeltas: deltasB)

        var doc = DocumentSnapshot.makeEmpty(name: "MultiMorph")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0.0)
        doc.meshes[cube.meshID] = cube
        let obj = SceneObject(
            name: "MorphBox",
            collectionID: doc.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: cube.meshID, shapeKeys: [skA, skB]))
        )
        doc.objects[obj.id] = obj
        doc.objectOrder = [obj.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [obj.id]

        // Only animate skA ("Tall"); skB ("Wide") must hold its default 0.4 across all frames in packed glTF weights!
        let trackA = AnimationTrack(
            target: .shapeKeyWeight(obj.id, skA.id),
            keyframes: [
                Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: 24), value: .scalar(0.0), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 12, fps: 24), value: .scalar(1.0), interpolation: .linear)
            ]
        )
        let clip = AnimationClip(name: "Grow", fps: 24, startFrame: 0, endFrame: 11, terminalKeyFrame: 12, tracks: [trackA])
        doc.clips[clip.id] = clip

        let (glbData, _) = try GLBExporter.exportGLB(snapshot: doc)
        let raw = try RawGLBInspector.parse(glbData)
        let meshes = try XCTUnwrap(raw.json["meshes"] as? [[String: Any]])
        let weights = try XCTUnwrap(meshes[0]["weights"] as? [Double])
        XCTAssertEqual(weights.count, 2)
        XCTAssertEqual(weights[0], 0.1, accuracy: 1e-6)
        XCTAssertEqual(weights[1], 0.4, accuracy: 1e-6)

        // Verify packed output scalar count = 2 keys * 2 targets = 4
        let anims = try XCTUnwrap(raw.json["animations"] as? [[String: Any]])
        let sampler = try XCTUnwrap((anims[0]["samplers"] as? [[String: Any]])?.first)
        let outAccIdx = try XCTUnwrap(sampler["output"] as? Int)
        let accs = try XCTUnwrap(raw.json["accessors"] as? [[String: Any]])
        XCTAssertEqual(accs[outAccIdx]["count"] as? Int, 4)

        let imported = try GLBImporter.importGLB(data: glbData, name: "MultiMorphReimport")
        let reObj = try XCTUnwrap(imported.snapshot.objects.values.first)
        let reKeys = try XCTUnwrap(reObj.kind.meshData?.shapeKeys)
        XCTAssertEqual(reKeys.map(\.name), ["Tall", "Wide"])
        XCTAssertEqual(reKeys[0].weight, 0.1, accuracy: 1e-5)
        XCTAssertEqual(reKeys[1].weight, 0.4, accuracy: 1e-5)

        let reClip = try XCTUnwrap(imported.snapshot.clips.values.first)
        let poseMid = AnimationEvaluator.evaluate(snapshot: imported.snapshot, clipID: reClip.id, frame: 6)
        XCTAssertEqual(poseMid.shapeKeyWeights[reKeys[0].id] ?? -1, 0.5, accuracy: 1e-4)
        XCTAssertEqual(poseMid.shapeKeyWeights[reKeys[1].id] ?? -1, 0.4, accuracy: 1e-4)
    }

    // MARK: - Editable shape keys on subdivided meshes

    private func panel(_ modifiers: [ModifierSpec], mesh: MeshHandle = .plane(), lift: Double = 0, corner: Double? = nil) -> DocumentSnapshot {
        var keys = [ShapeKey(name: "Lift", weight: lift,
                             vertexDeltas: Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, [0, 1, 0]) }))]
        if let corner {
            keys.append(ShapeKey(name: "Corner", weight: corner, vertexDeltas: [mesh.vertices[0].id: [0, 0.5, 0]]))
        }
        var doc = DocumentSnapshot.makeEmpty(name: "Panel")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let object = SceneObject(name: "Panel", collectionID: doc.rootCollectionID, kind: .mesh(.init(
            meshID: mesh.meshID, materialSlots: [], modifiers: modifiers, shapeKeys: keys)))
        doc.meshes[mesh.meshID] = mesh
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return doc
    }

    private var subdivision: ModifierSpec {
        .init(kind: .subdivide(levels: 1, viewportLevels: 0, preserveBoundaries: true))
    }

    private func positions(_ doc: DocumentSnapshot, frame: Int = 0) throws -> [SIMD3<Float>] {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: doc.clips.keys.first, frame: frame, quality: .full)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
        let instance = try XCTUnwrap(packet.instances.first)
        XCTAssertFalse(instance.hasInvalidModifier)
        let display = try XCTUnwrap(packet.meshes[instance.contentKey]?.displayMesh)
        return withExtendedLifetime(display) {
            display.indices.map { i in
                let p = display.vertices[Int(i)].position
                return SIMD3(p.x, p.y, p.z)
            }
        }
    }

    private func rawPanel(_ bytes: Data) throws -> (base: [SIMD3<Float>], deltas: [[SIMD3<Float>]], weights: [Double]) {
        let file = try RawGLBInspector.parse(bytes)
        let mesh = try XCTUnwrap((file.json["meshes"] as? [[String: Any]])?.first)
        let primitive = try XCTUnwrap((mesh["primitives"] as? [[String: Any]])?.first)
        let attributes = try XCTUnwrap(primitive["attributes"] as? [String: Int])
        let base = try file.readVec3Float(accessorIndex: XCTUnwrap(attributes["POSITION"]))
        let targets = primitive["targets"] as? [[String: Int]] ?? []
        let deltas = try targets.map { try file.readVec3Float(accessorIndex: XCTUnwrap($0["POSITION"])) }
        return (base, deltas, mesh["weights"] as? [Double] ?? [])
    }

    func testGLBUniformLiftIncludesEverySubdividedCorner() throws {
        for modifiers in [[], [subdivision]] {
            for weight in [0.0, 0.5, 1.0] {
                let doc = panel(modifiers, lift: weight)
                let expected = try positions(doc)
                XCTAssertTrue(expected.allSatisfy { $0.y == Float(weight) })
                for frame: Int? in [nil, 0] {
                    let (bytes, report) = try exportGLB(snapshot: doc, options: .init(currentPoseFrame: frame))
                    XCTAssertTrue(report.losses.isEmpty)
                    let raw = try rawPanel(bytes)
                    XCTAssertEqual(raw.base.count, modifiers.isEmpty ? 4 : 16)
                    XCTAssertEqual(Set(raw.base).count, modifiers.isEmpty ? 4 : 9)
                    if frame == nil {
                        XCTAssertEqual(raw.weights, [weight])
                        XCTAssertTrue(raw.base.allSatisfy { $0.y == 0 })
                        let delta = try XCTUnwrap(raw.deltas.first)
                        XCTAssertEqual(delta, Array(repeating: [0, 1, 0], count: raw.base.count))
                    } else {
                        XCTAssertTrue(raw.deltas.isEmpty && raw.weights.isEmpty)
                        XCTAssertTrue(raw.base.allSatisfy { $0.y == Float(weight) })
                    }
                    let copy = try importGLB(data: bytes).snapshot
                    XCTAssertEqual(try positions(copy), expected)
                }
            }
        }
    }

    func testGLBSubdivisionUsesIndependentTargetsAndAnimatedWeights() throws {
        var doc = panel([subdivision], lift: 0.25, corner: 0.5)
        let id = try XCTUnwrap(doc.objectOrder.first)
        let data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let track = AnimationTrack(target: .shapeKeyWeight(id, data.shapeKeys[0].id), keyframes: [
            .init(tick: 0, value: .scalar(0), interpolation: .linear),
            .init(tick: TimeClock.frameToTicks(frame: 12, fps: 24), value: .scalar(1), interpolation: .linear)
        ])
        let clip = AnimationClip(name: "Lift", fps: 24, startFrame: 0, endFrame: 12, tracks: [track])
        doc.clips[clip.id] = clip
        let original = doc
        let bytes = try exportGLB(snapshot: doc).data
        XCTAssertEqual(doc, original)
        let raw = try rawPanel(bytes)
        XCTAssertEqual(raw.weights, [0.25, 0.5])
        guard raw.base.count == 16, raw.deltas.map(\.count) == [16, 16] else {
            return XCTFail("Expected the base and two targets with all 16 corners")
        }
        let copy = try importGLB(data: bytes).snapshot
        XCTAssertEqual(copy.objects.values.first?.kind.meshData?.shapeKeys.map(\.name), ["Lift", "Corner"])
        XCTAssertEqual(copy.clips.count, 1)
        for frame in [0, 6, 12] {
            let expected = try positions(doc, frame: frame)
            XCTAssertEqual(try positions(copy, frame: frame), expected)
            // Only Y changes. Each XZ address identifies one native point even at a duplicated corner.
            for (i, p) in raw.base.enumerated() {
                let q = try XCTUnwrap(expected.first { $0.x == p.x && $0.z == p.z })
                XCTAssertEqual(p + raw.deltas[0][i] * (Float(frame) / 12) + raw.deltas[1][i] * 0.5, q)
            }
        }
    }

    func testGLBSubdivisionMorphStacksAndVisibility() throws {
        let copies = ModifierSpec(kind: .array(count: 2, offset: [4, 0, 0], rotationDegrees: .zero, scale: .one))
        let mirror = ModifierSpec(kind: .mirror(axis: .y, weldCenter: false, weldTolerance: 0, bisect: false))
        let pinned = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true, pinBoundaryCorners: true))
        var hidden = subdivision, disabled = subdivision
        hidden.hiddenIn = .finalRender
        disabled.enabled = false
        for stack in [[copies, subdivision], [subdivision, mirror], [subdivision, pinned], [hidden], [disabled]] {
            let doc = panel(stack, lift: 0.5, corner: 0.25)
            let bytes = try exportGLB(snapshot: doc).data
            let copy = try importGLB(data: bytes).snapshot
            XCTAssertEqual(try positions(copy), try positions(doc))
            XCTAssertEqual(try rawPanel(bytes).weights, [0.5, 0.25])
        }
    }

    private func splitPlane(columns: UInt32 = 1) throws -> MeshHandle {
        let plane = MeshHandle.plane(segX: columns)
        let split = try plane.transformVertices(vertexIDs: [plane.vertices[0].id],
            transform: Transform(translation: [0, 0.25, 0]).matrix, pivot: .zero).get().mesh
        XCTAssertTrue(split.hasQuadSplits)
        return split
    }

    private func assertEditableExportBlocked(_ doc: DocumentSnapshot, code: String, reason: String) throws {
        let report = preflightGLBExport(snapshot: doc)
        let problem = try XCTUnwrap(report.errors.first { $0.code == code })
        XCTAssertTrue(problem.message.contains(reason), problem.message)
        XCTAssertTrue(problem.suggestedAction?.contains("Current Pose") == true)
        let options = GLBExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        XCTAssertThrowsError(try exportGLB(snapshot: doc, options: options)) { error in
            guard case ExchangeError.blocked(let blocked) = error else { return XCTFail("\(error)") }
            XCTAssertTrue(blocked.errors.contains { $0.code == code })
        }
    }

    func testGLBSplitCageKeepsRestFacesButRequiresFrozenExport() throws {
        let split = try splitPlane(), right = try splitPlane(columns: 2)
        let v = split.vertices, r = right.vertices
        let x = ShapeKey(name: "X", vertexDeltas: [v[3].id: [-1.25, 0, 0]])
        let z = ShapeKey(name: "Z", vertexDeltas: [v[3].id: [0, 0, -1.25]])
        let bend = ShapeKey(name: "Bend", vertexDeltas: [
            v[1].id: [-1, 0, 1.5], v[2].id: [0, 0, -2], v[3].id: [0.5, 0, -2]
        ])
        // A fold on the untouched quad must preserve the neighboring rest face.
        let near = ShapeKey(name: "Near", vertexDeltas: [r[2].id: [0, 0, 1.2]])
        let far = ShapeKey(name: "Far", vertexDeltas: [r[5].id: [0, 0, -1.2]])

        func check(_ mesh: MeshHandle, _ keys: [ShapeKey], _ weights: [[Double]]) throws {
            var doc = panel([subdivision], mesh: mesh)
            let id = try XCTUnwrap(doc.objectOrder.first)
            var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
            data.shapeKeys = keys
            for values in weights {
                for i in keys.indices { data.shapeKeys[i].weight = values[i] }
                doc.objects[id]?.kind = .mesh(data)
                let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: nil, frame: 0, quality: .full)
                let instance = try XCTUnwrap(packet.instances.first)
                let native = try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle)
                XCTAssertFalse(packet.hasBlockingErrors)
                let expected = PanelSubdivision(mesh, keys: keys, weights: values)
                try expected.check(native, "\(keys[0].name) \(values)")
                try assertEditableExportBlocked(doc, code: "GLB_SUBDIVIDED_SHAPE", reason: "split quads")
                let frozen = try exportGLB(snapshot: doc, options: .init(currentPoseFrame: 0)).data
                let raw = try rawPanel(frozen)
                XCTAssertTrue(raw.deltas.isEmpty)
                XCTAssertEqual(raw.base.count, expected.corners.count)
                // GLB packs each corner on its first use in a triangle.
                let display = try XCTUnwrap(packet.meshes[instance.contentKey]?.displayMesh)
                var seen = Set<UInt32>()
                let order = withExtendedLifetime(display) { display.indices.filter { seen.insert($0).inserted } }
                XCTAssertEqual(order.count, raw.base.count)
                for (actual, index) in zip(raw.base, order) {
                    guard expected.corners.indices.contains(Int(index)) else { return XCTFail("Unknown GLB corner") }
                    XCTAssertLessThan(simd_distance(actual, SIMD3<Float>(expected.corners[Int(index)])), 1e-6)
                }
                XCTAssertEqual(try positions(importGLB(data: frozen).snapshot), try positions(doc))
            }
        }
        try check(split, [x, z], [[0, 0], [1, 0], [0, 1], [1, 1]])
        try check(split, [bend], [[0], [1], [0.5]])
        try check(right, [near, far], [[0, 0], [1, 0], [0, 1], [1, 1]])
    }

    func testGLBSplitCageControlsRemainEditable() throws {
        let split = try splitPlane()
        let sub = subdivision
        let applied = try ModifierStackEvaluator.applyThrough(modifierID: sub.id, in: [sub], baseMesh: split).mesh
        XCTAssertFalse(applied.hasQuadSplits)
        var hidden = sub, disabled = sub
        hidden.hiddenIn = .finalRender
        disabled.enabled = false
        let zero = ModifierSpec(kind: .subdivide(levels: 0, viewportLevels: nil, preserveBoundaries: true))
        for (mesh, stack) in [(split, [hidden]), (split, [disabled]), (split, [zero]), (applied, []), (applied, [sub])] {
            let doc = panel(stack, mesh: mesh, lift: 0.5)
            let bytes = try exportGLB(snapshot: doc).data
            XCTAssertEqual(try rawPanel(bytes).weights, [0.5])
            XCTAssertEqual(try positions(importGLB(data: bytes).snapshot), try positions(doc))
        }
        var doc = panel([sub], mesh: split)
        let id = try XCTUnwrap(doc.objectOrder.first)
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        data.shapeKeys[0].vertexDeltas = [split.vertices[0].id: .zero]
        doc.objects[id]?.kind = .mesh(data)
        XCTAssertEqual(try rawPanel(exportGLB(snapshot: doc).data).weights, [0])
        data.shapeKeys = []
        doc.objects[id]?.kind = .mesh(data)
        XCTAssertEqual(try rawPanel(exportGLB(snapshot: doc).data).base.count, 16)
    }

    func testGLBPlayingCacheCannotBeDeformedAgainByKeysOrBones() throws {
        for skin in [false, true] {
            var doc = panel([], lift: 0.5)
            let id = try XCTUnwrap(doc.objectOrder.first)
            let mesh = try XCTUnwrap(doc.meshes.values.first)
            if skin {
                var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
                data.shapeKeys = []
                let rig = SkeletonResource.makeTwoBoneRig()
                doc.skeletons[rig.id] = rig
                data.skinBinding = .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
                doc.objects[id]?.kind = .mesh(data)
                let move = AnimationTrack(target: .jointTranslation(rig.id, rig.joints[0].id), keyframes: [
                    .init(tick: 0, value: .vec3(.zero)),
                    .init(tick: TimeClock.frameToTicks(frame: 1, fps: 24), value: .vec3([0, 0.5, 0]))
                ])
                let clip = AnimationClip(name: "Lift", fps: 24, startFrame: 0, endFrame: 1, tracks: [move])
                doc.clips[clip.id] = clip
                doc.renderSettings.activeClipID = clip.id
            }
            let raised = mesh.vertices.map { SIMD3($0.position.x, 3.0, $0.position.z) }
            let motion = try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: [raised, raised])
            doc.meshCaches[id] = MeshCache(motion: motion, name: "Raised")
            let expected = try positions(doc, frame: 1)
            XCTAssertTrue(expected.allSatisfy { $0.y == 3 })
            try assertEditableExportBlocked(doc, code: "GLB_CACHED_DEFORMATION", reason: "motion cache")
            let approved = Set(ExchangeLossCode.allCases)
            let frozen = try exportGLB(snapshot: doc, options: .init(currentPoseFrame: 1, approvedLosses: approved)).data
            XCTAssertTrue(try rawPanel(frozen).deltas.isEmpty)
            XCTAssertNil(try RawGLBInspector.parse(frozen).json["skins"])
            XCTAssertEqual(try positions(importGLB(data: frozen).snapshot), expected)

            doc.meshCaches[id]?.isPlaying = false
            let editable = try exportGLB(snapshot: doc, options: .init(approvedLosses: approved)).data
            let back = try positions(importGLB(data: editable).snapshot, frame: 1)
            XCTAssertTrue(back.allSatisfy { abs($0.y - 0.5) < 1e-5 })

            // A stale cache is ignored by playback and must not prevent editable export.
            let cube = MeshHandle.cube()
            let rest = cube.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            let stale = try MeshMotion(mesh: cube, fps: 24, startFrame: 0, frames: [rest, rest])
            doc.meshCaches[id] = MeshCache(motion: stale, name: "Wrong mesh")
            XCTAssertFalse(preflightGLBExport(snapshot: doc).isBlocked)
        }
    }

    func testGLBSubdivisionDoesNotSubtractACachedPoseFromEditableKeys() throws {
        var doc = panel([subdivision], lift: 0.5)
        let id = try XCTUnwrap(doc.objectOrder.first)
        let mesh = try XCTUnwrap(doc.meshes.values.first)
        let raised = mesh.vertices.map { SIMD3($0.position.x, 3.0, $0.position.z) }
        let motion = try MeshMotion(mesh: mesh, fps: 24, startFrame: 0, frames: [raised, raised])
        doc.meshCaches[id] = MeshCache(motion: motion, name: "Raised")
        let report = preflightGLBExport(snapshot: doc)
        XCTAssertTrue(report.errors.contains { $0.code == "GLB_CACHED_DEFORMATION" })
        let frozen = try exportGLB(snapshot: doc, options: .init(currentPoseFrame: 0, approvedLosses: [.animation])).data
        let raw = try rawPanel(frozen)
        XCTAssertTrue(raw.deltas.isEmpty)
        XCTAssertTrue(raw.base.allSatisfy { $0.y == 3 })
        XCTAssertEqual(try positions(importGLB(data: frozen).snapshot), try positions(doc))

        doc.meshCaches[id]?.isPlaying = false
        let editable = try exportGLB(snapshot: doc).data
        XCTAssertEqual(try positions(importGLB(data: editable).snapshot), try positions(doc))
    }

    func testGLBSubdivisionRefusesUnsafeMorphsWithoutChangingPoseMode() throws {
        let relative = ModifierSpec(kind: .array(count: 2, offset: [4, 0, 0], rotationDegrees: .zero, scale: .one,
                                                 relativeOffset: [0, 2, 0]))
        let mixed = panel([relative, subdivision], lift: 0.5, corner: 0.5)
        let refusal = preflightGLBExport(snapshot: mixed)
        XCTAssertTrue(refusal.isBlocked)
        let reason = try XCTUnwrap(refusal.errors.first { $0.code == "GLB_SUBDIVIDED_SHAPE" })
        XCTAssertTrue(reason.suggestedAction?.contains("Current Pose") == true)
        XCTAssertThrowsError(try exportGLB(snapshot: mixed, options: .init(approvedLosses: refusal.requiredLossCodes)))
        let frozen = try exportGLB(snapshot: mixed, options: .init(currentPoseFrame: 0)).data
        XCTAssertTrue(try rawPanel(frozen).deltas.isEmpty)
        XCTAssertEqual(try positions(importGLB(data: frozen).snapshot), try positions(mixed))

        var doc = panel([subdivision])
        let id = try XCTUnwrap(doc.objectOrder.first)
        let original = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(doc.meshes[original.meshID])
        var data = original
        // A stale cage ID can accidentally match a point generated by subdivision.
        let smooth = try mesh.applySubdivide(levels: 1, preserveBoundaries: true).get().mesh
        data.shapeKeys[0].vertexDeltas[smooth.vertices[mesh.vertexCount].id] = [0, 1, 0]
        doc.objects[id]?.kind = .mesh(data)
        XCTAssertTrue(preflightGLBExport(snapshot: doc).errors.contains { $0.code == "GLB_INVALID_SHAPE" })

        // The key collapses the entire panel at full strength. The rest mesh alone is valid.
        data.shapeKeys[0].vertexDeltas = Dictionary(uniqueKeysWithValues: mesh.vertices.map {
            ($0.id, SIMD3(-$0.position.x, -$0.position.y, -$0.position.z))
        })
        doc.objects[id]?.kind = .mesh(data)
        XCTAssertTrue(preflightGLBExport(snapshot: doc).errors.contains { $0.code == "GLB_SUBDIVIDED_SHAPE" })

        data = original
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        data.skinBinding = .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        doc.objects[id]?.kind = .mesh(data)
        XCTAssertTrue(preflightGLBExport(snapshot: doc).errors.contains { $0.code == "GLB_INVALID_SKIN" })
    }

    // MARK: - Helpers: Multi-Ring Arm Cylinder Builder

    private func makeMultiRingArmCylinder(
        radius: Double,
        height: Double,
        segments: Int,
        rings: Int
    ) throws -> MeshHandle {
        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []

        // Ring vertices from y = 0 to y = height
        for r in 0...rings {
            let y = height * Double(r) / Double(rings)
            for s in 0..<segments {
                let angle = 2.0 * Double.pi * Double(s) / Double(segments)
                positions.append(SIMD3<Double>(cos(angle) * radius, y, sin(angle) * radius))
            }
        }
        let bottomCenterIdx = UInt32(positions.count)
        positions.append(SIMD3<Double>(0, 0, 0))
        let topCenterIdx = UInt32(positions.count)
        positions.append(SIMD3<Double>(0, height, 0))

        // Side quads
        for r in 0..<rings {
            let row0 = r * segments
            let row1 = (r + 1) * segments
            for s in 0..<segments {
                let nextS = (s + 1) % segments
                let v00 = UInt32(row0 + s)
                let v01 = UInt32(row0 + nextS)
                let v11 = UInt32(row1 + nextS)
                let v10 = UInt32(row1 + s)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [v00, v10, v11, v01])
            }
        }

        // Bottom cap (outward -Y)
        for s in 0..<segments {
            let nextS = (s + 1) % segments
            faceCounts.append(3)
            faceIndices.append(contentsOf: [bottomCenterIdx, UInt32(s), UInt32(nextS)])
        }

        // Top cap (outward +Y)
        let topRow = rings * segments
        for s in 0..<segments {
            let nextS = (s + 1) % segments
            faceCounts.append(3)
            faceIndices.append(contentsOf: [topCenterIdx, UInt32(topRow + nextS), UInt32(topRow + s)])
        }

        let res = MeshHandle.buildFromRaw(
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices
        )
        switch res {
        case .success(let built):
            return built.mesh
        case .failure(let err):
            throw err
        }
    }

    // MARK: - Helpers: Independent Skinning + Morph Evaluator

    private struct DeformedEvalResult {
        let jointPositions: [SIMD3<Double>]
        let triangleVertexPositions: [SIMD3<Double>]
    }

    private func evaluateSkinnedAndMorphed(
        snapshot: DocumentSnapshot,
        objectID: ObjectID,
        clipID: ClipID,
        frame: Int
    ) throws -> DeformedEvalResult {
        let obj = try XCTUnwrap(snapshot.objects[objectID])
        let meshData = try XCTUnwrap(obj.kind.meshData)
        let mesh = try XCTUnwrap(snapshot.meshes[meshData.meshID])
        let skinBinding = try XCTUnwrap(meshData.skinBinding)
        let skel = try XCTUnwrap(snapshot.skeletons[skinBinding.skeletonID])
        let clip = try XCTUnwrap(snapshot.clips[clipID])
        let tick = TimeClock.frameToTicks(frame: frame, fps: clip.fps)

        // Evaluate joint local transforms at tick
        var localByJointID: [JointID: Transform] = [:]
        for j in skel.joints {
            localByJointID[j.id] = j.restLocalTransform
        }
        var shapeWeights: [Double] = meshData.shapeKeys.map(\.weight)

        for track in clip.tracks where !track.keyframes.isEmpty {
            switch track.target {
            case .jointTranslation(let sID, let jID) where sID == skel.id:
                let rest = localByJointID[jID]?.translation ?? .zero
                localByJointID[jID]?.translation = AnimationEvaluator.sampleVec3(track: track, at: tick, defaultValue: rest)
            case .jointRotation(let sID, let jID) where sID == skel.id:
                let rest = localByJointID[jID]?.rotation ?? .identity
                localByJointID[jID]?.rotation = AnimationEvaluator.sampleQuaternion(track: track, at: tick, defaultValue: rest)
            case .shapeKeyWeight(let oID, let skID) where oID == objectID:
                if let idx = meshData.shapeKeys.firstIndex(where: { $0.id == skID }) {
                    shapeWeights[idx] = AnimationEvaluator.sampleScalar(track: track, at: tick, defaultValue: shapeWeights[idx])
                }
            default:
                break
            }
        }

        // Compute joint world matrices & skin matrices
        var worldByJointID: [JointID: simd_double4x4] = [:]
        var jointPositions: [SIMD3<Double>] = []
        var skinMatrices: [simd_double4x4] = []
        for j in skel.joints {
            let parentWorld = j.parentJointID.flatMap { worldByJointID[$0] } ?? matrix_identity_double4x4
            let localMat = (localByJointID[j.id] ?? j.restLocalTransform).matrix
            let worldMat = parentWorld * localMat
            worldByJointID[j.id] = worldMat
            jointPositions.append(SIMD3<Double>(worldMat.columns.3.x, worldMat.columns.3.y, worldMat.columns.3.z))
            skinMatrices.append(worldMat * j.inverseBindMatrix)
        }

        // Triangulate display mesh and evaluate morphed + LBS-skinned vertex positions per triangle corner
        let dm: DisplayMeshHandle
        switch mesh.triangulateDisplay() {
        case .success(let pair): dm = pair.displayMesh
        case .failure(let err): throw err
        }

        let dVerts = dm.vertices
        let dIndices = dm.indices
        var triPositions: [SIMD3<Double>] = []
        triPositions.reserveCapacity(dIndices.count)

        for idx in dIndices {
            let dv = dVerts[Int(idx)]
            var p = SIMD3<Double>(Double(dv.position.x), Double(dv.position.y), Double(dv.position.z))
            for (k, sk) in meshData.shapeKeys.enumerated() {
                if let delta = sk.vertexDeltas[dv.vertexID] {
                    p += delta * shapeWeights[k]
                }
            }

            let inf = skinBinding.vertexWeights[dv.vertexID] ?? VertexSkinInfluence()
            let p4 = SIMD4<Double>(p.x, p.y, p.z, 1.0)
            var skinned = SIMD3<Double>.zero
            for c in 0..<4 {
                let w = Double(inf.weights[c])
                if w > 0.0 {
                    let m = skinMatrices[Int(inf.jointIndices[c])]
                    let tp = m * p4
                    skinned += SIMD3<Double>(tp.x, tp.y, tp.z) * w
                }
            }
            triPositions.append(skinned)
        }

        return DeformedEvalResult(jointPositions: jointPositions, triangleVertexPositions: triPositions)
    }

    private func assertMatricesClose(
        _ a: simd_double4x4,
        _ b: simd_double4x4,
        accuracy: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let aCols = [a.columns.0, a.columns.1, a.columns.2, a.columns.3]
        let bCols = [b.columns.0, b.columns.1, b.columns.2, b.columns.3]
        for c in 0..<4 {
            XCTAssertEqual(aCols[c].x, bCols[c].x, accuracy: accuracy, file: file, line: line)
            XCTAssertEqual(aCols[c].y, bCols[c].y, accuracy: accuracy, file: file, line: line)
            XCTAssertEqual(aCols[c].z, bCols[c].z, accuracy: accuracy, file: file, line: line)
            XCTAssertEqual(aCols[c].w, bCols[c].w, accuracy: accuracy, file: file, line: line)
        }
    }

    // MARK: - Independent Raw GLB Binary Inspector

    private struct RawGLBInspector {
        let json: [String: Any]
        let bin: Data

        static func parse(_ data: Data) throws -> RawGLBInspector {
            XCTAssertGreaterThanOrEqual(data.count, 20)
            XCTAssertEqual(data.count % 4, 0)
            let jsonLen = Int(readUInt32LE(data, at: 12))
            let jsonData = data.subdata(in: 20..<(20 + jsonLen))
            let nextOff = 20 + jsonLen
            var binData = Data()
            if nextOff < data.count {
                binData = data.subdata(in: (nextOff + 8)..<data.count)
            }
            let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
            return RawGLBInspector(json: json, bin: binData)
        }

        func readVec3Float(accessorIndex: Int) throws -> [SIMD3<Float>] {
            // Shapes that move few points are written as a list of those points.
            let accessor = try XCTUnwrap(json["accessors"] as? [[String: Any]])[accessorIndex]
            if accessor["bufferView"] == nil, let sparse = accessor["sparse"] as? [String: Any] {
                let views = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
                let ids = try XCTUnwrap(sparse["indices"] as? [String: Any]), values = try XCTUnwrap(sparse["values"] as? [String: Any])
                func start(_ part: [String: Any]) throws -> Int {
                    (views[try XCTUnwrap(part["bufferView"] as? Int)]["byteOffset"] as? Int ?? 0) + (part["byteOffset"] as? Int ?? 0)
                }
                let places = try start(ids), changes = try start(values)
                XCTAssertEqual(ids["componentType"] as? Int, 5123)
                var result = [SIMD3<Float>](repeating: .zero, count: try XCTUnwrap(accessor["count"] as? Int))
                for i in 0..<(try XCTUnwrap(sparse["count"] as? Int)) {
                    let at = bin.startIndex + places + i * 2, place = Int(bin[at]) | Int(bin[at + 1]) << 8
                    result[place] = SIMD3((0..<3).map { Float(bitPattern: readUInt32LE(bin, at: changes + i * 12 + $0 * 4)) })
                }
                return result
            }
            let (base, count, stride) = try layout(accessorIndex, expectedType: "VEC3", expectedComp: 5126, elemBytes: 12)
            return (0..<count).map { i in
                let p = base + i * stride
                return SIMD3<Float>(
                    Float(bitPattern: readUInt32LE(bin, at: p)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 4)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 8))
                )
            }
        }

        func readVec4Float(accessorIndex: Int) throws -> [SIMD4<Float>] {
            let (base, count, stride) = try layout(accessorIndex, expectedType: "VEC4", expectedComp: 5126, elemBytes: 16)
            return (0..<count).map { i in
                let p = base + i * stride
                return SIMD4<Float>(
                    Float(bitPattern: readUInt32LE(bin, at: p)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 4)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 8)),
                    Float(bitPattern: readUInt32LE(bin, at: p + 12))
                )
            }
        }

        func readVec4UInt16(accessorIndex: Int) throws -> [SIMD4<UInt16>] {
            let (base, count, stride) = try layout(accessorIndex, expectedType: "VEC4", expectedComp: 5123, elemBytes: 8)
            return (0..<count).map { i in
                let p = base + i * stride
                return SIMD4<UInt16>(
                    readUInt16LE(bin, at: p),
                    readUInt16LE(bin, at: p + 2),
                    readUInt16LE(bin, at: p + 4),
                    readUInt16LE(bin, at: p + 6)
                )
            }
        }

        func readMat4Float(accessorIndex: Int) throws -> [simd_float4x4] {
            let (base, count, stride) = try layout(accessorIndex, expectedType: "MAT4", expectedComp: 5126, elemBytes: 64)
            XCTAssertEqual(base % 4, 0, "MAT4 accessor must be 4-byte aligned")
            return (0..<count).map { i in
                let p = base + i * stride
                func f(_ k: Int) -> Float { Float(bitPattern: readUInt32LE(bin, at: p + k * 4)) }
                return simd_float4x4(columns: (
                    SIMD4<Float>(f(0), f(1), f(2), f(3)),
                    SIMD4<Float>(f(4), f(5), f(6), f(7)),
                    SIMD4<Float>(f(8), f(9), f(10), f(11)),
                    SIMD4<Float>(f(12), f(13), f(14), f(15))
                ))
            }
        }

        private func layout(_ idx: Int, expectedType: String, expectedComp: Int, elemBytes: Int) throws -> (Int, Int, Int) {
            let accs = try XCTUnwrap(json["accessors"] as? [[String: Any]])
            let bvs = try XCTUnwrap(json["bufferViews"] as? [[String: Any]])
            let acc = accs[idx]
            XCTAssertEqual(acc["type"] as? String, expectedType)
            XCTAssertEqual(acc["componentType"] as? Int, expectedComp)
            let bv = bvs[try XCTUnwrap(acc["bufferView"] as? Int)]
            let base = (bv["byteOffset"] as? Int ?? 0) + (acc["byteOffset"] as? Int ?? 0)
            let count = try XCTUnwrap(acc["count"] as? Int)
            let stride = (bv["byteStride"] as? Int) ?? elemBytes
            return (base, count, stride)
        }
    }

    private func assembleGLB(jsonObj: [String: Any], bin: Data) throws -> Data {
        var paddedJSON = try JSONSerialization.data(withJSONObject: jsonObj, options: [.sortedKeys])
        let jPad = (4 - (paddedJSON.count % 4)) % 4
        if jPad > 0 { paddedJSON.append(contentsOf: [UInt8](repeating: 0x20, count: jPad)) }

        var paddedBIN = bin
        let bPad = (4 - (paddedBIN.count % 4)) % 4
        if bPad > 0 { paddedBIN.append(contentsOf: [UInt8](repeating: 0x00, count: bPad)) }

        let total = 12 + 8 + paddedJSON.count + 8 + paddedBIN.count
        var out = Data(capacity: total)
        appendUInt32LE(0x46546C67, to: &out)
        appendUInt32LE(2, to: &out)
        appendUInt32LE(UInt32(total), to: &out)
        appendUInt32LE(UInt32(paddedJSON.count), to: &out)
        appendUInt32LE(0x4E4F534A, to: &out)
        out.append(paddedJSON)
        appendUInt32LE(UInt32(paddedBIN.count), to: &out)
        appendUInt32LE(0x004E4942, to: &out)
        out.append(paddedBIN)
        return out
    }

    private func appendFloats(_ values: [Float], to data: inout Data) {
        for v in values {
            var le = v.bitPattern.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
    }

    private func appendUInt16s(_ values: [UInt16], to data: inout Data) {
        for v in values {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}

private func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
    let base = data.startIndex + offset
    return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
}

private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    let base = data.startIndex + offset
    return UInt32(data[base])
        | (UInt32(data[base + 1]) << 8)
        | (UInt32(data[base + 2]) << 16)
        | (UInt32(data[base + 3]) << 24)
}
