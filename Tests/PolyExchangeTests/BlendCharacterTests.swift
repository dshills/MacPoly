import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import PolyExchange
import XCTest
import simd

/// Scripts/Parity/blend_character.py compares the same data in Blender. These
/// tests cover the mapping rules, the reported losses and damaged files.
final class BlendCharacterTests: XCTestCase {
    func testRetopoCageAndWeightedShapesRemainEditableInBlend() throws {
        var (scene, _, id) = try rigged()
        var source = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[source.meshID])
        source.skinBinding?.vertexWeights[mesh.vertices[3].id] = .init()
        scene.objects[id]?.kind = .mesh(source)
        let edit = try SceneEvaluator(particles: .hidden).prepareQuadRemesh(
            objectID: id, in: scene, settings: .init(targetFaces: 180))
        let live = try DocumentReducer.apply(command: edit.command, to: scene, selection: .init()).get().snapshot
        let (plan, bytes) = try write(live)
        let copy = try read(bytes)
        XCTAssertNoThrow(try plan.verifyCharacters(source: live, reopened: copy))
        let cage = try XCTUnwrap(copy.objects.values.first { $0.name == "Skin Retopo" }?.kind.meshData)
        XCTAssertEqual(cage.skinBinding?.vertexWeights.count, edit.result.mesh.vertexCount)
        XCTAssertEqual(cage.skinBinding?.useDualQuaternion, true)
        XCTAssertEqual(cage.shapeKeys.map(\.name), ["Bulge"])
        XCTAssertGreaterThan(try XCTUnwrap(cage.shapeKeys.first).vertexDeltas.count, 1)
    }

    private func empty() -> DocumentSnapshot { .makeEmpty(name:"Cast") }

    @discardableResult
    private func add(_ doc: inout DocumentSnapshot, _ name: String, _ transform: Transform = .identity,
                     _ constraints: [ObjectConstraint] = [], kind: ObjectKind = .empty) -> ObjectID {
        let object = SceneObject(name:name,collectionID:doc.rootCollectionID,transform:transform,kind:kind,constraints:constraints)
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    private func write(_ doc: DocumentSnapshot, file: StaticString = #filePath, line: UInt = #line) throws -> (BlendSavePlan,Data) {
        let plan = BlendSavePlan(doc)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description,file:file,line:line)
        return (plan,try BlendWriter(plan:plan).encode())
    }

    private func read(_ bytes: Data) throws -> DocumentSnapshot {
        try BlendProject(source:URL(fileURLWithPath:"Cast.blend"),data:bytes).convert(acceptLosses:true)
    }

    private func rigged() throws -> (DocumentSnapshot,SkeletonResource,ObjectID) {
        var doc = empty()
        var rig = SkeletonResource.makeTwoBoneRig(origin:[0.2,0,0.1],upperLength:0.5,lowerLength:0.4)
        rig.name = "Arm"
        rig.rigAuthoring = RigAuthoring(collections:[.init(name:"All",joints:rig.joints.map(\.id))],lockedJoints:[rig.joints[1].id])
        rig.rigAuthoring?.connectedJoints = [rig.joints[1].id]
        rig.poseOverrides[rig.joints[1].id] = .init(translation:[0,0.5,0],rotation:.fromEulerXYZDegrees([20,10,50]))
        doc.skeletons[rig.id] = rig
        let mesh = MeshHandle.cube(size:[0.6,0.6,0.6])
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = "Skin"
        var weights = [UInt64:VertexSkinInfluence]()
        for (i,vertex) in mesh.vertices.enumerated() where i != 3 {
            weights[vertex.id] = .init(jointIndices:[0,1,2,0],weights:[0.5,0.3,Float(i % 2)*0.2,0])
        }
        let id = add(&doc,"Skin",kind:.mesh(.init(meshID:mesh.meshID,
            skinBinding:.init(skeletonID:rig.id,vertexWeights:weights,useDualQuaternion:true),
            shapeKeys:[.init(name:"Bulge",weight:0.3,vertexDeltas:[mesh.vertices[2].id:[0.1,0.2,-0.3]])])))
        return (doc,rig,id)
    }

    func testRigSkinPoseAndShapesReturn() throws {
        let (doc,rig,_) = try rigged()
        let (plan,bytes) = try write(doc)
        let copy = try read(bytes)
        XCTAssertNoThrow(try plan.verifyCharacters(source:doc,reopened:copy))
        XCTAssertEqual(copy.objects.count,1,"The armature host folds back into the skeleton.")
        let other = try XCTUnwrap(copy.skeletons.values.first)
        XCTAssertEqual(other.name,"Arm")
        XCTAssertEqual(other.joints.map(\.name),rig.joints.map(\.name))
        XCTAssertEqual(other.rigAuthoring?.connectedJoints,[other.joints[1].id])
        XCTAssertEqual(other.rigAuthoring?.collections.map(\.name),["All"])
        XCTAssertEqual(other.poseOverrides.count,1)
        let skin = try XCTUnwrap(copy.objects.values.first?.kind.meshData)
        XCTAssertEqual(skin.skinBinding?.vertexWeights.count,7,"An unweighted vertex stays unweighted.")
        XCTAssertEqual(skin.shapeKeys.map(\.name),["Bulge"])
        XCTAssertEqual(try XCTUnwrap(skin.shapeKeys.first).weight,0.3,accuracy:1e-6)
        XCTAssertEqual(skin.shapeKeys.first?.vertexDeltas.count,1)
        XCTAssertNoThrow(try write(copy))
    }

    /// A point keeps up to eight bones. MacPoly never writes more, so the test puts crowded points into the finished file.
    func testReviewSaysHowManyPointsLoseBones() throws {
        var (doc,rig,_) = try rigged()
        for i in 0..<8 { rig.joints.append(.init(name:"Extra \(i)",parentJointID:rig.joints[0].id,restLocalTransform:.init(translation:[0,0.1*Double(i+1),0]),boneLength:0.1)) }
        rig.recomputeInverseBindMatrices()
        doc.skeletons[rig.id] = rig
        let (_,bytes) = try write(doc)
        func review(_ data: Data) throws -> [String] {
            try BlendProject(source:URL(fileURLWithPath:"Cast.blend"),data:data).inventory.conversionLosses.filter { $0.contains("bones. The") }
        }
        XCTAssertEqual(try review(bytes),[],"Four bones at most: nothing is lost, so nothing is said.")

        let archive = try BlendArchive(bytes)
        let last = try XCTUnwrap(archive.blocks.last { archive.layouts[$0.schema].name == "MDeformWeight" })
        let points = try XCTUnwrap(archive.blocks.first { archive.layouts[$0.schema].name == "MDeformVert" })
        /// The file with these shares on its first point, for bone 0, 1, 2 and so on.
        func crowd(_ shares: [Float]) throws -> Data {
            let address = 9_000_000
            var entry = Data()
            for (bone,share) in shares.enumerated() {
                entry.append(try BlendSchema.current.record("MDeformWeight",["def_nr":.i(bone),"weight":.f(Double(share))]))
            }
            var crowded = bytes
            let point = try archive.record(points)
            let link = try point.field("dw")
            crowded.replaceSubrange(link..<link+8,with:withUnsafeBytes(of:UInt64(address).littleEndian) { Data($0) })
            crowded[try point.field("totweight")] = UInt8(shares.count)
            crowded.insert(contentsOf:try BlendSchema.current.block("DATA","MDeformWeight",address,entry,count:shares.count),at:last.start+last.length)
            return crowded
        }
        func strongest(_ doc: DocumentSnapshot, _ joints: SIMD4<UInt16>) throws -> VertexSkinInfluence {
            let skin = try XCTUnwrap(doc.objects.values.first { $0.name == "Skin" })
            return try XCTUnwrap(skin.kind.meshData?.skinBinding?.vertexWeights.values.first { $0.jointIndices == joints })
        }

        let six = try crowd([0.05,0.3,0.1,0.25,0.2,0.1])
        XCTAssertEqual(try review(six),[],"All six are kept.")
        let opened = try read(six), kept = try strongest(opened,[1,3,4,2])
        XCTAssertEqual(kept.shares.map(\.bone),[1,3,4,2,5,0])
        XCTAssertEqual(kept.weights.x,0.3,accuracy:1e-6)
        // Blender carries all of them, so they survive the way back.
        let (plan,again) = try write(opened), back = try read(again)
        XCTAssertNoThrow(try plan.verifyCharacters(source:opened,reopened:back))
        XCTAssertEqual(try strongest(back,[1,3,4,2]).shares.map(\.bone),[1,3,4,2,5,0])

        let ten = try crowd([0.05,0.3,0.1,0.2,0.11,0.05,0.04,0.06,0.07,0.02])
        XCTAssertEqual(try review(ten),["1 vertices of ‘Skin’ follow more than eight bones. The eight strongest are kept."])
        let trimmed = try strongest(try read(ten),[1,3,4,2])
        XCTAssertEqual(trimmed.shares.map(\.bone),[1,3,4,2,8,7,0,5])
        XCTAssertEqual(trimmed.weights.x,0.3/0.94,accuracy:1e-6)
    }

    /// Blender shows a bone when any of its collections shows. A group is hidden here only when Blender showed none of its bones.
    func testHiddenGroupsReturn() throws {
        var (doc,rig,_) = try rigged()
        let ids = rig.joints.map(\.id)
        rig.rigAuthoring?.collections = [.init(name:"Upper",joints:[ids[0]]),.init(name:"Both",joints:[ids[0],ids[1]],isHidden:true),
                                         .init(name:"Tip",joints:[ids[2]],color:.teal,isHidden:true)]
        doc.skeletons[rig.id] = rig
        let groups = try XCTUnwrap(try read(write(doc).1).skeletons.values.first?.rigAuthoring?.collections)
        XCTAssertEqual(groups.map(\.name),["Upper","Both","Tip"])
        XCTAssertEqual(groups.map(\.isHidden),[false,false,true],"Both holds a bone that Blender shows.")
        XCTAssertEqual(groups.map(\.joints.count),[1,2,1])
    }

    func testVerificationCatchesEveryLostPart() throws {
        let (doc,_,id) = try rigged()
        let (plan,bytes) = try write(doc)
        let copy = try read(bytes)
        func refuses(_ message: String, _ change: (inout DocumentSnapshot) throws -> Void) rethrows {
            var damaged = copy
            try change(&damaged)
            XCTAssertThrowsError(try plan.verifyCharacters(source:doc,reopened:damaged),message)
        }
        XCTAssertNotNil(doc.objects[id])
        let object = try XCTUnwrap(copy.objects.values.first), rig = try XCTUnwrap(copy.skeletons.values.first)
        func edit(_ d: inout DocumentSnapshot, _ body: (inout MeshObjectData) -> Void) {
            guard var data = object.kind.meshData else { return }
            body(&data)
            d.objects[object.id]?.kind = .mesh(data)
        }
        refuses("skin") { edit(&$0) { $0.skinBinding = nil } }
        refuses("weights") { edit(&$0) { $0.skinBinding?.vertexWeights.removeAll() } }
        refuses("shapes") { edit(&$0) { $0.shapeKeys.removeAll() } }
        refuses("deltas") { edit(&$0) { $0.shapeKeys[0].vertexDeltas.removeAll() } }
        refuses("weight") { edit(&$0) { $0.shapeKeys[0].weight = 0.9 } }
        refuses("pose") { $0.skeletons[rig.id]?.poseOverrides.removeAll() }
        refuses("far placement") { d in for id in d.objects.keys { d.objects[id]?.transform.translation += [0.01,0,0] } }
        refuses("mesh") { $0.objects[object.id]?.kind = .empty }
        refuses("vertices") { d in
            let other = MeshHandle.uvSphere()
            d.meshes[other.meshID] = other
            edit(&d) { $0.meshID = other.meshID }
        }
        refuses("rig") { $0.skeletons.removeAll() }
        refuses("placement") { $0.objects[object.id]?.transform.translation.x += 0.1 }
    }

    func testSolverRigKeepsItsConstraintAndNamesTheLoss() throws {
        var (doc,rig,_) = try rigged()
        rig.poseOverrides = [:]
        rig.rigAuthoring = nil
        rig.ikConstraints = [.init(name:"Reach",endEffectorJointID:rig.joints[2].id,chainLength:2,
                                   targetWorldPosition:[0.6,0.4,0.2],poleTargetPosition:[0.3,0.3,2],weight:0.8)]
        doc.skeletons[rig.id] = rig
        let (plan,bytes) = try write(doc)
        XCTAssertTrue(plan.report.losses.contains { $0.contains("IK Reach is saved switched off") })
        XCTAssertTrue(plan.report.losses.contains { $0.contains("IK Reach") && $0.contains("switch it on") })
        XCTAssertEqual(plan.report.objects,1,"Helper targets are not scene content.")
        let copy = try read(bytes)
        XCTAssertNoThrow(try plan.verifyCharacters(source:doc,reopened:copy))
        XCTAssertEqual(copy.objects.count,1)
        let goal = try XCTUnwrap(copy.skeletons.values.first?.ikConstraints.first)
        XCTAssertEqual(goal.name,"Reach")
        XCTAssertEqual(goal.chainLength,2)
        XCTAssertEqual(goal.weight,0)
        XCTAssertNil(goal.targetObjectID)
        XCTAssertLessThan(simd_distance(goal.targetWorldPosition,[0.6,0.4,0.2]),1e-6)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(goal.poleTargetPosition),[0.3,0.3,2]),1e-6)
        // A second trip must not collect helper objects.
        XCTAssertEqual(try read(write(copy).1).objects.count,1)
    }

    /// Blender aims the parent bone's tail. The studio robot's arm bones do not
    /// point along the arm, so the report must not suggest its solver.
    func testSolverAdviceDependsOnBoneDirection() throws {
        let base = empty()
        let robot = try CharacterRigBuilder.makeAtomicCommand(for:base,pose:.heroWave)
        let doc = try DocumentReducer.apply(command:robot.command,to:base,selection:.init()).get().snapshot
        let losses = BlendSavePlan(doc).report.losses
        XCTAssertTrue(losses.contains { $0.contains("RightHandWaveIK") && $0.contains("would miss the goal") },losses.description)
        XCTAssertFalse(losses.contains { $0.contains("switch it on") })
    }

    func testObjectConstraintsMapBothWays() throws {
        var doc = empty()
        let target = add(&doc,"Target",.init(translation:[1,2,3],rotation:.fromEulerXYZDegrees([10,20,30])))
        let inverse = try ChildOfInverse(targetWorld:Transform(translation:[0.5,0,1],rotation:.fromEulerXYZDegrees([0,40,0])).matrix)
        let kinds: [ObjectConstraintKind] = [
            .childOf(targetObjectID:target,inverse:inverse),.trackTo(targetObjectID:target,trackAxis:.negY,upAxis:.y),
            .copyLocation(targetObjectID:target,useX:true,useY:false,useZ:true,offset:.zero),
            .copyRotation(targetObjectID:target,useX:false,useY:true,useZ:false),
            .copyScale(targetObjectID:target,useX:true,useY:true,useZ:false),
            .limitLocation(min:[-1,-2,-3],max:nil),.limitRotation(minDegrees:[-10,-20,-30],maxDegrees:[40,50,60])]
        let owner = add(&doc,"Owner",.init(translation:[0,1,0]),kinds.enumerated().map {
            .init(name:"C\($0.offset)",enabled:$0.offset != 2,influence:0.5,kind:$0.element)
        })
        let (plan,bytes) = try write(doc)
        XCTAssertFalse(plan.report.losses.contains { $0.contains("Owner") },plan.report.losses.description)
        let copy = try read(bytes)
        XCTAssertNoThrow(try plan.verifyCharacters(source:doc,reopened:copy))
        let other = try XCTUnwrap(copy.objects.values.first { $0.name == "Owner" })
        XCTAssertEqual(other.constraints.map(\.enabled),doc.objects[owner]?.constraints.map(\.enabled))
        let link = try XCTUnwrap(copy.objects.values.first { $0.name == "Target" }?.id)
        guard case .trackTo(link,.negY,.y) = other.constraints[1].kind,
              case .copyLocation(link,true,false,true,.zero) = other.constraints[2].kind,
              case .copyRotation(link,false,true,false) = other.constraints[3].kind,
              case .copyScale(link,true,true,false) = other.constraints[4].kind,
              case .limitLocation(let low?,nil) = other.constraints[5].kind,
              case .limitRotation(let a?,let b?) = other.constraints[6].kind,
              case .childOf(link,let bind) = other.constraints[0].kind else {
            return XCTFail("\(other.constraints)")
        }
        XCTAssertLessThan(simd_distance(low,[-1,-2,-3]),1e-6)
        XCTAssertLessThan(simd_distance(a,[-10,-20,-30])+simd_distance(b,[40,50,60]),1e-4)
        for (x,y) in zip(bind.values,inverse.values) { XCTAssertEqual(x,y,accuracy:1e-6) }
    }

    func testConstraintsWithoutBlenderFormBecomeMotionOrPlacement() throws {
        var doc = empty()
        let target = add(&doc,"Target",.init(translation:[1,2,3]))
        add(&doc,"Offset",.identity,[.init(name:"Shift",kind:.copyLocation(targetObjectID:target,useX:true,useY:true,useZ:true,offset:[0,1,0]))])
        add(&doc,"Aim",.identity,[.init(name:"Aim",kind:.trackTo(targetObjectID:target,trackAxis:.posY,upAxis:.y))])
        add(&doc,"Lost",.identity,[.init(name:"Dangling",kind:.copyRotation(targetObjectID:ObjectID(),useX:true,useY:true,useZ:true))])
        let (plan,bytes) = try write(doc)
        for text in ["Object Offset: Copy Location constraint Shift","Object Aim: Track To constraint Aim","Object Lost: "] {
            XCTAssertTrue(plan.report.losses.contains { $0.hasPrefix(text) },text)
        }
        let copy = try read(bytes)
        let moved = try XCTUnwrap(copy.objects.values.first { $0.name == "Offset" })
        XCTAssertLessThan(simd_distance(moved.transform.translation,[1,3,3]),1e-6)
        XCTAssertTrue(copy.objects.values.allSatisfy(\.constraints.isEmpty))
    }

    func testSharedMeshesSplitBeforeTheyCarryWeightsOrShapes() throws {
        var (doc,_,id) = try rigged()
        let data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        add(&doc,"Plain",kind:.mesh(.init(meshID:data.meshID)))
        let (plan,bytes) = try write(doc)
        XCTAssertTrue(plan.report.losses.contains { $0.contains("Object Plain gets its own mesh copy") })
        let copy = try read(bytes)
        let plain = try XCTUnwrap(copy.objects.values.first { $0.name == "Plain" }?.kind.meshData)
        XCTAssertNil(plain.skinBinding)
        XCTAssertTrue(plain.shapeKeys.isEmpty)
        XCTAssertEqual(copy.meshes.count,2)
    }

    /// Blender repairs some back links while loading, which would hide a mistake.
    func testLinkedListsAgreeInBothDirections() throws {
        var (doc,rig,_) = try rigged()
        rig.ikConstraints = [.init(name:"Reach",endEffectorJointID:rig.joints[2].id,chainLength:2,targetWorldPosition:[0.6,0.4,0.2])]
        doc.skeletons[rig.id] = rig
        let goal = add(&doc,"Goal")
        add(&doc,"Owner",.identity,(0..<3).map { .init(name:"C\($0)",kind:.copyScale(targetObjectID:goal,useX:true,useY:true,useZ:true)) })
        let archive = try BlendArchive(write(doc).1)
        var links = 0
        for block in archive.blocks where archive.layouts[block.schema].fields["next"] != nil && archive.layouts[block.schema].fields["prev"] != nil {
            for i in 0..<block.count {
                let item = try archive.record(block,i), type = archive.layouts[block.schema].name
                let here = block.address+UInt64(i*archive.layouts[block.schema].size)
                for (key,back) in [("next","prev"),("prev","next")] where try item.pointer(key) != 0 {
                    let other = try archive.record(archive.target(item.pointer(key),scope:block.scope))
                    XCTAssertEqual(try other.pointer(back),here,"\(type).\(key)")
                    links += 1
                }
            }
        }
        XCTAssertGreaterThan(links,20)
    }

    func testDamagedCharacterBlocksAreRefused() throws {
        var (doc,rig,id) = try rigged()
        var clip = AnimationClip(name:"Bend",fps:24,startFrame:0,endFrame:10)
        clip.tracks = [.init(target:.jointRotation(rig.id,rig.joints[1].id),keyframes:[
            .init(tick:0,value:.quat(.identity)),.init(tick:clip.endTick,value:.quat(.fromEulerXYZDegrees([50,0,0])))])]
        let shape = try XCTUnwrap(doc.objects[id]?.kind.meshData?.shapeKeys.first?.id)
        clip.tracks.append(.init(target:.shapeKeyWeight(id,shape),keyframes:[
            .init(tick:0,value:.scalar(0)),.init(tick:clip.endTick,value:.scalar(1))]))
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        let (_,bytes) = try write(doc)
        let archive = try BlendArchive(bytes)
        XCTAssertNoThrow(try read(bytes))
        for (type,field,byte) in [("KeyBlock","totelem",200),("KeyBlock","relative",9),("KeyBlock","data",7),
                                  ("CustomDataLayer","data",3),("MDeformVert","totweight",99),("Bone","parent",7),
                                  ("bPose","chanbase",5),("bPoseChannel","quat",0)] {
            guard let block = archive.blocks.last(where: { archive.layouts[$0.schema].name == type }) else { XCTFail(type); continue }
            var bad = bytes
            let at = try archive.record(block).field(field)
            if field == "quat" { for i in 0..<16 { bad[at+i] = 0 } } else { bad[at] = UInt8(byte) }
            if type == "Bone" { XCTAssertNoThrow(try read(bad),"Parent links are redundant with the child lists.") } else {
                XCTAssertThrowsError(try read(bad),"\(type).\(field)")
            }
        }
    }
}

extension BlendCharacterTests {
    private func editableRig() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name:"Reach")
        var arm = SkeletonResource.makeTwoBoneRig()
        let goal = add(&doc,"Goal",Transform(translation:[0.2,1.4,0]))
        let pole = add(&doc,"Pole",Transform(translation:[0,0,2]))
        arm.ikConstraints = [.init(name:"Reach",endEffectorJointID:arm.joints[2].id,targetObjectID:goal,poleObjectID:pole)]
        doc.skeletons[arm.id] = arm
        func tick(_ f:Int) -> Int64 { TimeClock.frameToTicks(frame:f,fps:24) }
        func track(_ name:String, _ a:SIMD3<Double>, _ b:SIMD3<Double>) -> AnimationClip {
            .init(name:name,endFrame:24,tracks:[
                .init(target:.objectTranslation(goal),keyframes:[
                    .init(tick:0,value:.vec3(a),interpolation:.linear),
                    .init(tick:tick(24),value:.vec3(b),interpolation:.linear)])])
        }
        let rest = track("Walk",[0.2,1.4,0],[0.8,1.2,0.2])
        let reach = track("Wave",[0.9,0.85,0.1],[0.7,1.15,0])
        var layered = AnimationClip(name:"Layered",endFrame:48)
        layered.action = ActionSettings(layers:[
            ActionLayer(name:"Locomotion",strips:[ActionStrip(clip:rest,start:0,end:tick(48))]),
            ActionLayer(name:"Wave",strips:[
                ActionStrip(clip:reach,start:tick(6),end:tick(18),blendIn:tick(4),blendOut:tick(4)),
                ActionStrip(clip:reach,start:tick(24),end:tick(40),reversed:true,blendIn:tick(4),blendOut:tick(4))])])
        for c in [rest,reach,layered] { doc.clips[c.id] = c }
        doc.renderSettings.activeClipID = layered.id
        return doc
    }

    private enum PulseAction { case direct, strip, scalar, reboundScalar }

    private func pulse(_ action: PulseAction, offset: Double = 0) -> DocumentSnapshot {
        var doc = empty()
        let goal = add(&doc,"Goal",Transform(translation:[-offset,0,0]))
        if offset != 0 {
            let parent = add(&doc,"Parent",Transform(translation:[offset,0,0]))
            doc.objects[goal]?.parentID = parent
        }
        let scalar = action == .scalar || action == .reboundScalar
        let slot = action == .reboundScalar ? ActionSlot(source:add(&doc,"Original"),target:goal) : nil
        var pulse = AnimationClip(name:"Pulse",fps:24,startFrame:0,endFrame:48)
        let keys: [Keyframe] = [0,12,24,36,48].map { frame in
            let x: Double = (frame.isMultiple(of:24) ? 0 : 3) - offset
            return .init(tick:pulse.tick(atFrame:frame),value:scalar ? .scalar(x) : .vec3([x,0,0]),interpolation:.linear)
        }
        if scalar {
            doc.propertyAnimation = .init(curves:[.init(clipID:pulse.id,target:.init((slot?.source ?? goal).rawValue,.locationX),keys:keys)])
        } else {
            pulse.tracks = [.init(target:.objectTranslation(goal),keyframes:keys)]
        }
        doc.clips[pulse.id] = pulse
        doc.renderSettings.activeClipID = pulse.id
        if action != .direct {
            var clip = AnimationClip(name:"Layered",fps:24,startFrame:0,endFrame:48)
            clip.action = .init(layers:[.init(name:"Layer",strips:[.init(clip:pulse,slot:slot)])])
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
        }
        return doc
    }

    func testKeepPosesPreservesPulseBetweenRestFrames() throws {
        for action in [PulseAction.direct,.strip,.scalar,.reboundScalar] {
            let source = pulse(action)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            XCTAssertFalse(BlendSave.preflight(snapshot:source,editableMotion:false).isBlocked)
            try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:false)
            let project = try BlendProject(from:url)
            let copy = try project.convert(acceptLosses:true)
            for doc in [source,copy] {
                let goal = try XCTUnwrap(doc.objects.values.first { $0.name == "Goal" })
                let clip = try XCTUnwrap(doc.clips[try XCTUnwrap(doc.renderSettings.activeClipID)])
                XCTAssertEqual([clip.startFrame,clip.endFrame,clip.fps],[0,48,24])
                for frame in 0...48 {
                    let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:doc,clipID:clip.id,frame:frame)
                    XCTAssertFalse(result.hasErrors)
                    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:doc,pose:result.pose)
                    let expected = Double(12 - abs(12 - frame % 24)) / 4
                    XCTAssertEqual(try XCTUnwrap(worlds[goal.id])[3].x,expected,accuracy:1e-6,"\(action) at frame \(frame)")
                }
            }
            let layered = action != .direct
            let count = layered ? 49 : 5
            XCTAssertEqual(copy.propertyAnimation?.curves.map(\.keys.count),[count,count,count])
            if layered {
                // The original action and its five keys per channel stay on disk.
                let sourceKeys = action == .strip ? 15 : 5
                XCTAssertEqual(project.inventory.structures["bAction"],2)
                XCTAssertEqual(project.inventory.structures["BezTriple"],3 * count + sourceKeys)
                // Timing and the three rest frames still match if all motion disappears.
                var frozen = copy
                frozen.propertyAnimation = nil
                XCTAssertThrowsError(try BlendSavePlan(source).verifyCharacters(source:source,reopened:frozen)) {
                    XCTAssertTrue($0.localizedDescription.contains("Placement of Goal at frame 1"))
                }
            }
        }
    }

    func testKeepPosesRejectsInaccuratePulseBeforePublishing() throws {
        // A 0.25 m step is lost at this local float precision even though the
        // parent cancels the offset and the world position stays near zero.
        let doc = pulse(.strip,offset:8_388_608)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
        defer { try? FileManager.default.removeItem(at:url) }
        XCTAssertFalse(BlendSave.preflight(snapshot:doc,editableMotion:false).isBlocked)
        XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)) {
            XCTAssertTrue($0.localizedDescription.contains("Placement of Goal at frame 1"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
    }

    private func stripData(scalar: Bool) -> DocumentSnapshot {
        var doc = empty()
        let mesh = MeshHandle.cube()
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = "Cube"
        let shape = ShapeKey(name:"Rise",weight:0.125,vertexDeltas:[mesh.vertices[0].id:[0,0.1,0]])
        let face = add(&doc,"Face",kind:.mesh(.init(meshID:mesh.meshID,shapeKeys:[shape])))
        var lamp = LightData(kind:.point,intensity:4)
        lamp.shaping.exposureStops = 2
        let glow = add(&doc,"Glow",kind:.light(lamp))
        var camera = CameraData(projection:.perspective(focalLengthMM:32))
        camera.optics = .init(sensorWidthMM:24)
        let lens = add(&doc,"Lens",kind:.camera(camera))
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        let root = rig.joints[0].id
        var pulse = AnimationClip(name:"Pulse",fps:24,startFrame:0,endFrame:48)
        func keys(_ value: (Double) -> KeyframeValue) -> [Keyframe] {
            [0,12,24,36,48].map { frame in
                .init(tick:pulse.tick(atFrame:frame),value:value(frame.isMultiple(of:24) ? 0 : 1),interpolation:.linear)
            }
        }
        let weights = keys { .scalar(0.25 + 0.5 * $0) }
        // With exposure this ramps from 100 to 500. Rounding each
        // intermediate key to float would miss the 1e-5 check below.
        let power = keys { .scalar(25 + 100 * $0) }
        let zoom = keys { .scalar(24 + 24 * $0) }
        if scalar {
            doc.propertyAnimation = .init(curves:[
                .init(clipID:pulse.id,target:.init(face.rawValue,.shapeWeight,element:shape.id.rawValue),keys:weights),
                .init(clipID:pulse.id,target:.init(glow.rawValue,.lightIntensity),keys:power),
                .init(clipID:pulse.id,target:.init(lens.rawValue,.cameraFocalLength),keys:zoom),
                .init(clipID:pulse.id,target:.init(rig.id.rawValue,.jointX,element:root.rawValue),keys:keys { .scalar(0.25 + $0) })])
        } else {
            pulse.tracks = [
                .init(target:.shapeKeyWeight(face,shape.id),keyframes:weights),
                .init(target:.lightIntensity(glow),keyframes:power),
                .init(target:.cameraFocalLength(lens),keyframes:zoom),
                .init(target:.jointTranslation(rig.id,root),keyframes:keys { .vec3([0.25 + $0,0,0]) }),
                .init(target:.jointRotation(rig.id,root),keyframes:keys { .quat(.fromEulerXYZDegrees([0,0,30 * $0])) }),
                .init(target:.jointScale(rig.id,root),keyframes:keys { .vec3(.init(repeating:1 + 0.25 * $0)) })]
        }
        let active = AnimationClip(name:"Layered",endFrame:48,action:.init(layers:[
            .init(name:"Layer",strips:[.init(clip:pulse)])]))
        doc.clips = [pulse.id:pulse,active.id:active]
        doc.renderSettings.activeClipID = active.id
        return doc
    }

    func testKeepPosesSamplesStripDataAndJointChannels() throws {
        for scalar in [false,true] {
            let source = stripData(scalar:scalar)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            XCTAssertTrue(BlendSave.preflight(snapshot:source,editableMotion:true).isBlocked)
            XCTAssertThrowsError(try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:true))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
            try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:false)
            defer { try? FileManager.default.removeItem(at:url) }
            let copy = try BlendProject(from:url).convert(acceptLosses:true)
            let glow = try XCTUnwrap(copy.objects.values.first { $0.name == "Glow" })
            let lens = try XCTUnwrap(copy.objects.values.first { $0.name == "Lens" })
            let shape = try XCTUnwrap(copy.objects.values.first { $0.name == "Face" }?.kind.meshData?.shapeKeys.first)
            let rig = try XCTUnwrap(copy.skeletons.values.first)
            let root = rig.joints[0]
            XCTAssertEqual(glow.kind.lightData?.intensity,16)
            XCTAssertEqual(lens.kind.cameraData?.projection,.perspective(focalLengthMM:48))
            XCTAssertEqual(shape.weight,0.125,accuracy:1e-6)
            XCTAssertEqual((rig.poseOverrides[root.id] ?? root.restLocalTransform).translation.x,0,accuracy:1e-6)
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            for frame in 0...48 {
                let t = Double(12 - abs(12 - frame % 24)) / 12
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:copy,clipID:active,frame:frame)
                XCTAssertFalse(result.hasErrors)
                let pose = result.pose
                XCTAssertEqual(try XCTUnwrap(pose.lightIntensities[glow.id]),100 + 400 * t,accuracy:1e-5)
                XCTAssertEqual(try XCTUnwrap(pose.cameraFocalLengths[lens.id]),36 + 36 * t,accuracy:1e-5)
                XCTAssertEqual(try XCTUnwrap(pose.shapeKeyWeights[shape.id]),0.25 + 0.5 * t,accuracy:1e-6)
                XCTAssertEqual(try XCTUnwrap(pose.jointTranslations[root.id]).x,0.25 + t,accuracy:1e-6)
                if !scalar {
                    let q = Quatd.fromEulerXYZDegrees([0,0,30 * t])
                    XCTAssertLessThan(try XCTUnwrap(pose.jointRotations[root.id]).angularDistanceRadians(to:q),1e-5)
                    XCTAssertEqual(try XCTUnwrap(pose.jointScales[root.id]).x,1 + 0.25 * t,accuracy:1e-6)
                }
            }
            for channel in [AnimatedChannel.lightIntensity,.cameraFocalLength] {
                var altered = copy
                let lane = try XCTUnwrap(altered.propertyAnimation?.curves.firstIndex { $0.target.channel == channel })
                let ticks = [0,12,24,36,48].map { TimeClock.frameToTicks(frame:$0,fps:24) }
                let keys = try XCTUnwrap(altered.propertyAnimation?.curves[lane].keys)
                XCTAssertEqual(keys.map(\.tick),ticks)
                // Changing the first peak now changes interpolation from frame 1.
                let peak = try XCTUnwrap(keys.firstIndex { $0.tick == ticks[1] })
                altered.propertyAnimation?.curves[lane].keys[peak].value = .scalar(1)
                let detail = channel == .lightIntensity ? "Light power of Glow" : "Focal length of Lens"
                XCTAssertThrowsError(try BlendSavePlan(source).verifyCharacters(source:source,reopened:altered)) {
                    XCTAssertTrue($0.localizedDescription.contains("\(detail) at frame 1 changed"),$0.localizedDescription)
                }
            }
        }
    }

    func testKeepPosesKeysStripOffsetsWithoutChangingSpareActionDefaults() throws {
        for constant in [false,true] {
            var doc = stripData(scalar:false)
            let pulse = try XCTUnwrap(doc.clips.values.first { $0.name == "Pulse" })
            let glow = try XCTUnwrap(doc.objects.values.first { $0.name == "Glow" })
            // Start at the peak, then either hold it or play down to the next trough.
            var strip = ActionStrip(clip:pulse,start:pulse.tick(atFrame:8),end:pulse.tick(atFrame:32))
            strip.sourceStart = pulse.tick(atFrame:12)
            strip.sourceEnd = pulse.tick(atFrame:constant ? 12 : 24)
            let stack = AnimationClip(name:"Stack",startFrame:8,endFrame:32,action:.init(layers:[
                .init(name:"Offset",strips:[strip])]))
            let spare = AnimationClip(name:"Spare",startFrame:8,endFrame:32)
            doc.clips = [pulse.id:pulse,stack.id:stack,spare.id:spare]
            doc.renderSettings.activeClipID = stack.id
            doc.propertyAnimation = .init(curves:[.init(clipID:spare.id,target:.init(glow.id.rawValue,.locationX),keys:[
                .init(tick:spare.startTick,value:.scalar(0)),.init(tick:spare.endTick,value:.scalar(1))])])

            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
            let project = try BlendProject(from:url)
            let copy = try project.convert(acceptLosses:true)
            // The spare action keys only location. All other values come from the stored defaults.
            let spareKeys = project.inventory.controls.filter { $0.path.hasPrefix("ACSpare ") }
            XCTAssertEqual(Set(spareKeys.map(\.path)),["ACSpare Glow/location[0]@8.0","ACSpare Glow/location[0]@32.0"])
            let lamp = try XCTUnwrap(copy.objects.values.first { $0.name == "Glow" })
            let lens = try XCTUnwrap(copy.objects.values.first { $0.name == "Lens" })
            let shape = try XCTUnwrap(copy.objects.values.first { $0.name == "Face" }?.kind.meshData?.shapeKeys.first)
            let rig = try XCTUnwrap(copy.skeletons.values.first)
            let root = rig.joints[0]
            // Native import folds constant scale curves into pose overrides.
            // Read the unanimated channel from disk before checking playback.
            let archive = project.archive
            let block = try XCTUnwrap(archive.blocks.first { archive.layouts[$0.schema].name == "bPose" })
            let channels = try archive.record(block).list("chanbase",expected:"bPoseChannel")
            let stored = try XCTUnwrap(channels.first { try $0.1.string("name") == root.name }).1.poseBasis()
            XCTAssertEqual(lamp.kind.lightData?.intensity,16)
            XCTAssertEqual(lens.kind.cameraData?.projection,.perspective(focalLengthMM:48))
            XCTAssertEqual(shape.weight,0.125,accuracy:1e-6)
            XCTAssertEqual(stored.translation.x,0,accuracy:1e-6)
            XCTAssertLessThan(stored.rotation.angularDistanceRadians(to:.identity),1e-6)
            XCTAssertEqual(stored.scale.x,1,accuracy:1e-6)

            let active = try XCTUnwrap(copy.clips[try XCTUnwrap(copy.renderSettings.activeClipID)])
            XCTAssertEqual([active.startFrame,active.endFrame,active.fps],[8,32,24])
            for frame in 8...32 {
                let t = constant ? 1 : Double(32-frame)/24
                let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:active.id,frame:frame)
                XCTAssertEqual(try XCTUnwrap(pose.lightIntensities[lamp.id]),100 + 400*t,accuracy:1e-5)
                XCTAssertEqual(try XCTUnwrap(pose.cameraFocalLengths[lens.id]),36 + 36*t,accuracy:1e-5)
                XCTAssertEqual(try XCTUnwrap(pose.shapeKeyWeights[shape.id]),0.25 + 0.5*t,accuracy:1e-6)
                XCTAssertEqual(try XCTUnwrap(pose.jointTranslations[root.id]).x,0.25 + t,accuracy:1e-6)
                let scale = pose.jointScales[root.id] ?? (rig.poseOverrides[root.id] ?? root.restLocalTransform).scale
                XCTAssertEqual(scale.x,1 + 0.25*t,accuracy:1e-6)
                let q = Quatd.fromEulerXYZDegrees([0,0,30*t])
                XCTAssertLessThan(try XCTUnwrap(pose.jointRotations[root.id]).angularDistanceRadians(to:q),1e-5)
            }
        }
    }

    func testKeepPosesRequiresTimingForPropertyOnlyLightStrip() throws {
        var source = stripData(scalar:true)
        source.propertyAnimation?.curves.removeAll { $0.target.channel != .lightIntensity }
        XCTAssertTrue(source.clips.values.allSatisfy { $0.tracks.isEmpty })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
        defer { try? FileManager.default.removeItem(at:url) }
        try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:false)
        var copy = try BlendProject(from:url).convert(acceptLosses:true)
        let active = try XCTUnwrap(copy.renderSettings.activeClipID)
        let glow = try XCTUnwrap(copy.objects.values.first { $0.name == "Glow" })
        for frame in 0...48 {
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:copy,clipID:active,frame:frame)
            let t = Double(12 - abs(12 - frame % 24)) / 12
            XCTAssertEqual(try XCTUnwrap(result.pose.lightIntensities[glow.id]),100 + 400 * t,accuracy:1e-5)
        }
        let plan = BlendSavePlan(source)
        copy.clips[active]?.fps = 25
        XCTAssertThrowsError(try plan.verifyCharacters(source:source,reopened:copy)) {
            XCTAssertTrue($0.localizedDescription.contains("Animation timing"))
        }
        copy.clips = [:]
        copy.renderSettings.activeClipID = nil
        XCTAssertThrowsError(try plan.verifyCharacters(source:source,reopened:copy)) {
            XCTAssertTrue($0.localizedDescription.contains("Animation timing"))
        }
    }

    func testKeepPosesOnlyKeysContributingLightAndLensChannels() throws {
        enum Mode { case direct, propertyOnly, mixed, raw }
        for mode in [Mode.direct,.propertyOnly,.mixed,.raw] {
            var doc = empty()
            let light = add(&doc,"Glow",kind:.light(.init(kind:.point,intensity:100)))
            let lens = add(&doc,"Lens",kind:.camera(.init(projection:.perspective(focalLengthMM:35))))
            let other = add(&doc,"Spare",kind:.light(.init(kind:.point,intensity:40)))
            let camera = add(&doc,"Other",kind:.camera(.init(projection:.perspective(focalLengthMM:25))))
            var pulse = AnimationClip(name:"Pulse",endFrame:24)
            func keys(_ base: Double, _ delta: Double) -> [Keyframe] {
                [0,6,12,24].map { frame in
                    .init(tick:pulse.tick(atFrame:frame),value:.scalar(base + (frame == 6 ? delta : 0)),interpolation:.linear)
                }
            }
            let spare = AnimationClip(name:"Unused",endFrame:24,tracks:[
                .init(target:.cameraFocalLength(camera),keyframes:keys(25,50))])
            doc.propertyAnimation = .init(curves:[
                .init(clipID:spare.id,target:.init(other.rawValue,.lightIntensity),keys:keys(40,80))])
            if mode == .raw {
                pulse.tracks = [.init(target:.lightIntensity(light),keyframes:keys(100,400))]
            } else {
                doc.propertyAnimation?.curves.append(.init(clipID:pulse.id,target:.init(light.rawValue,.lightIntensity),keys:keys(100,400)))
            }
            if mode == .mixed { pulse.tracks = [.init(target:.cameraFocalLength(lens),keyframes:keys(35,50))] }
            doc.clips = [pulse.id:pulse,spare.id:spare]
            doc.renderSettings.activeClipID = pulse.id
            if mode != .direct {
                let clip = AnimationClip(name:"Layered",endFrame:24,action:.init(layers:[
                    .init(name:"Pulse",strips:[.init(clip:pulse,blendIn:pulse.tick(atFrame:1))]),
                    .init(name:"Unused",strips:[.init(clip:spare,muted:true),.init(clip:spare,influence:0),
                        .init(clip:spare,start:spare.tick(atFrame:36),end:spare.tick(atFrame:60))])]))
                doc.clips[clip.id] = clip
                doc.renderSettings.activeClipID = clip.id
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
            let project = try BlendProject(from:url)
            let copy = try project.convert(acceptLosses:true)
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            let glow = try XCTUnwrap(copy.objects.values.first { $0.name == "Glow" })
            let savedLens = try XCTUnwrap(copy.objects.values.first { $0.name == "Lens" })
            var expected = [AnimatedPath(glow.id.rawValue,.lightIntensity)]
            if mode == .mixed { expected.append(.init(savedLens.id.rawValue,.cameraFocalLength)) }
            let curves = try XCTUnwrap(copy.propertyAnimation?.curves)
            XCTAssertEqual(curves.count,expected.count)
            XCTAssertEqual(Set(curves.map(\.target)),Set(expected))
            // The two unused source actions stay on disk, unbound to the active scene.
            XCTAssertEqual(project.inventory.structures["bAction"],2 + expected.count * (mode == .direct ? 1 : 2))
            for frame in 0...24 {
                let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:copy,clipID:active,frame:frame)
                XCTAssertFalse(result.hasErrors)
                let t = max(0,1 - Double(abs(frame - 6)) / 6)
                XCTAssertEqual(try XCTUnwrap(result.pose.lightIntensities[glow.id]),100 + 400 * t,accuracy:1e-5)
                XCTAssertEqual(try XCTUnwrap(result.pose.cameraFocalLengths[savedLens.id]),35 + (mode == .mixed ? 50 * t : 0),accuracy:1e-5)
            }
        }
    }

    func testKeepPosesBakesCustomStripDriversInActiveAndSpareActions() throws {
        enum Mode { case direct, strip, chained, rebound, spare, both }
        for mode in [Mode.direct,.strip,.chained,.rebound,.spare,.both] {
            var doc = empty()
            let subject = add(&doc,"Subject")
            let dial = CustomProperty(objectID:subject,key:"dial",value:0)
            let pulse = AnimationClip(name:"Pulse",endFrame:24)
            var settings = PropertyAnimation(drivers:[
                .init(target:.init(subject.rawValue,.locationX),expression:"d * 1.5",variables:["d":dial.path])],
                custom:[dial])
            if mode == .both {
                let lamp = add(&doc,"Lamp",kind:.light(.init(kind:.point,intensity:100)))
                settings.drivers.append(.init(target:.init(lamp.rawValue,.lightIntensity),
                    expression:"100 + d * 200",variables:["d":dial.path]))
            }
            var input = dial
            var slot: ActionSlot?
            if mode == .rebound {
                let other = add(&doc,"Original")
                input = .init(objectID:other,key:"dial",value:0)
                settings.custom.append(input)
                slot = .init(source:other,target:subject)
            }
            if mode == .chained {
                let source = CustomProperty(objectID:subject,key:"source",value:0)
                settings.custom.append(source)
                settings.drivers.append(.init(target:dial.path,expression:"s",variables:["s":source.path]))
                input = source
            }
            settings.curves.append(.init(clipID:pulse.id,target:input.path,keys:[
                .init(tick:0,value:.scalar(0),interpolation:.linear),.init(tick:pulse.endTick,value:.scalar(2))]))
            doc.clips[pulse.id] = pulse
            doc.renderSettings.activeClipID = pulse.id
            if mode != .direct {
                let stack = AnimationClip(name:"Stack",endFrame:24,action:.init(layers:[
                    .init(name:"Layer",strips:[.init(clip:pulse,slot:slot)])]))
                doc.clips[stack.id] = stack
                doc.renderSettings.activeClipID = stack.id
            }
            if mode == .spare {
                let plain = AnimationClip(name:"Plain",endFrame:24)
                settings.curves.append(.init(clipID:plain.id,target:.init(subject.rawValue,.locationY),keys:[
                    .init(tick:0,value:.scalar(0)),.init(tick:plain.endTick,value:.scalar(1))]))
                doc.clips[plain.id] = plain
                doc.renderSettings.activeClipID = plain.id
            }
            doc.propertyAnimation = settings
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
            XCTAssertFalse(report.isBlocked,report.errors.description)
            let key = try XCTUnwrap(input.path.key)
            XCTAssertTrue(report.losses.contains { $0.contains("custom") && $0.contains(key) })
            if mode != .direct {
                XCTAssertTrue(report.losses.contains { $0.contains("Stack") && $0.contains("Subject")
                    && $0.contains(key) && $0.contains("sampled") })
            }
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
            try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
            let project = try BlendProject(from:url)
            let copy = try project.convert(acceptLosses:true)
            let saved = try XCTUnwrap(copy.objects.values.first { $0.name == "Subject" })
            let lamp = copy.objects.values.first { $0.name == "Lamp" }
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            let keys = Dictionary(uniqueKeysWithValues:project.inventory.controls.map { ($0.path,$0.value) })
            for frame in 0...24 {
                let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:active,frame:frame)
                let x = Double(frame)/8
                if mode == .both {
                    let id = try XCTUnwrap(lamp?.id)
                    XCTAssertEqual(try XCTUnwrap(pose.lightIntensities[id]),100 + Double(frame)*400/24,accuracy:1e-5)
                }
                XCTAssertEqual(try XCTUnwrap(pose.objectTransforms[saved.id]).translation.x,mode == .spare ? 0 : x,accuracy:1e-6)
                if mode == .spare {
                    XCTAssertEqual(try XCTUnwrap(keys["ACStack Subject/location[0]@\(frame).0"]),x,accuracy:1e-6)
                }
            }
        }
    }

    private func paintStrip() -> (DocumentSnapshot,ObjectID,AnimatedPath,AnimationClip,AnimationClip) {
        var doc = empty()
        let mesh = MeshHandle.cube()
        doc.meshes[mesh.meshID] = mesh
        doc.meshNames[mesh.meshID] = "Cube"
        let paint = MaterialResource(name:"Paint",baseColorFactor:[0.5,0.5,0.5,1],metallicFactor:0,roughnessFactor:0.9)
        doc.materials[paint.id] = paint
        let subject = add(&doc,"Subject",kind:.mesh(.init(meshID:mesh.meshID,materialSlots:[paint.id])))
        let pulse = AnimationClip(name:"Pulse",endFrame:24)
        let stack = AnimationClip(name:"Stack",endFrame:24,action:.init(layers:[
            .init(name:"Layer",strips:[.init(clip:pulse)])]))
        doc.clips = [pulse.id:pulse,stack.id:stack]
        doc.renderSettings.activeClipID = stack.id
        let roughness = AnimatedPath(paint.id.rawValue,.roughness)
        return (doc,subject,roughness,pulse,stack)
    }

    func testKeepPosesChecksChainedDriverResultsInActiveAndSpareClips() throws {
        enum Mode { case cancel, changing, spare, muted, mutedOffset }
        let (source,subject,roughness,pulse,stack) = paintStrip()
        let dial = CustomProperty(objectID:subject,key:"dial",value:0)
        let mix = CustomProperty(objectID:subject,key:"mix",value:0)
        for input in [dial.path,AnimatedPath(subject.rawValue,.locationX)] {
            for mode in [Mode.cancel,.changing,.spare,.muted,.mutedOffset] {
                var doc = source
                let lamp = add(&doc,"Lamp",kind:.light(.init(kind:.point,intensity:100)))
                doc.clips[stack.id]?.action?.layers[0].muted = mode == .muted || mode == .mutedOffset
                let keys = [Keyframe(tick:0,value:.scalar(0),interpolation:.linear),.init(tick:pulse.endTick,value:.scalar(2))]
                doc.propertyAnimation = .init(curves:[.init(clipID:pulse.id,target:input,keys:keys)],drivers:[
                    .init(target:mix.path,expression:mode == .mutedOffset ? "x * 0.5 + 0.1" : "x * 0.5",variables:["x":input]),
                    .init(target:.init(lamp.rawValue,.lightIntensity),expression:"100 + m * 200",variables:["m":mix.path]),
                    .init(target:roughness,expression:mode == .cancel ? "0.9 - (m - m)" : "0.9 - m * 0.5",
                          variables:["m":mix.path])],custom:[dial,mix])
                if mode == .spare {
                    let plain = AnimationClip(name:"Plain",endFrame:24)
                    doc.clips[plain.id] = plain
                    doc.renderSettings.activeClipID = plain.id
                    doc.propertyAnimation?.curves.append(.init(clipID:plain.id,target:.init(subject.rawValue,.locationY),keys:keys))
                }
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
                defer { try? FileManager.default.removeItem(at:url) }
                let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
                if mode == .changing || mode == .mutedOffset {
                    let first = mode == .changing ? 1 : 0
                    XCTAssertTrue(report.errors.contains { $0.contains("Paint") && $0.contains("roughness")
                        && $0.contains("Stack") && $0.contains("frame \(first)") })
                    XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)) {
                        XCTAssertEqual($0.localizedDescription,"Unsupported feature: " + report.errors.joined(separator:" "))
                        XCTAssertFalse($0.localizedDescription.contains("Unsupported feature: Unsupported feature:"))
                    }
                    XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
                    continue
                }
                XCTAssertFalse(report.isBlocked,report.errors.description)
                XCTAssertTrue(report.losses.contains { $0.contains("Paint") && $0.contains("roughness") })
                XCTAssertEqual(report.losses.contains { $0.contains("Stack") && $0.contains("roughness") },mode != .muted)
                XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false))
                XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
                try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
                let project = try BlendProject(from:url)
                let copy = try project.convert(acceptLosses:true)
                let id = try XCTUnwrap(copy.objects.values.first { $0.name == "Lamp" }?.id)
                let material = try XCTUnwrap(copy.materials.values.first { $0.name == "Paint" })
                XCTAssertEqual(material.roughnessFactor,0.9,accuracy:1e-6)
                for frame in 0...24 {
                    let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:copy.renderSettings.activeClipID,frame:frame)
                    let power = mode == .cancel ? 100 + Double(frame)*200/24 : 100
                    XCTAssertEqual(try XCTUnwrap(pose.lightIntensities[id]),power,accuracy:1e-5)
                }
                if mode == .spare {
                    let stored = project.inventory.controls.filter { $0.path.hasPrefix("ACStack Lamp/energy") }
                    XCTAssertEqual(stored.map(\.value),[100,300])
                }
            }
        }
    }

    func testKeepPosesComparesRoughnessAtFilePrecision() throws {
        let (source,subject,roughness,pulse,stack) = paintStrip()
        let x = AnimatedPath(subject.rawValue,.locationX)
        for driven in [false,true] {
            var doc = source
            var animation = PropertyAnimation(curves:[.init(clipID:pulse.id,target:x,keys:[
                .init(tick:0,value:.scalar(0),interpolation:.linear),.init(tick:pulse.endTick,value:.scalar(2))])])
            if driven {
                animation.drivers.append(.init(target:roughness,expression:"0.9 + x * 0.1 - x * 0.1",variables:["x":x]))
            } else {
                animation.curves.append(.init(clipID:pulse.id,target:roughness,keys:[0,7,24].map {
                    .init(tick:pulse.tick(atFrame:$0),value:.scalar(0.9),interpolation:.cubicHermite)
                }))
            }
            doc.propertyAnimation = animation
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
            let report = try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
            XCTAssertTrue(report.losses.contains { $0.contains("Stack") && $0.contains("Paint") && $0.contains("roughness") })
            let copy = try BlendProject(from:url).convert(acceptLosses:true)
            let saved = try XCTUnwrap(copy.objects.values.first { $0.name == "Subject" })
            let material = try XCTUnwrap(copy.materials.values.first { $0.name == "Paint" })
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            for frame in 0...24 {
                let original = AnimationEvaluator.evaluate(snapshot:doc,clipID:stack.id,frame:frame)
                let value = try XCTUnwrap(original.propertyValues[roughness])
                let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:active,frame:frame)
                XCTAssertEqual(material.roughnessFactor,Double(Float(value)))
                XCTAssertEqual(try XCTUnwrap(pose.objectTransforms[saved.id]).translation.x,Double(frame)/12,accuracy:1e-6)
            }
        }
    }

    func testKeepPosesAcceptsOnlyMatchingStoredMaterialFactors() throws {
        let (source,subject,roughness,pulse,stack) = paintStrip()
        let paint = MaterialID(rawValue:roughness.owner)
        let channels: [AnimatedChannel] = [.metallic,.opacity,.baseRed,.baseGreen,.baseBlue,
                                           .emissionRed,.emissionGreen,.emissionBlue]
        for channel in channels {
            var doc = source
            let path = AnimatedPath(roughness.owner,channel)
            var material = try XCTUnwrap(doc.materials[paint])
            material.alphaMode = .blend
            switch channel {
            case .metallic: material.metallicFactor = 0.9
            case .emissionRed, .emissionGreen, .emissionBlue: material.emissiveFactor[channel.component] = 0.9
            default: material.baseColorFactor[channel.component] = 0.9
            }
            doc.materials[paint] = material
            doc.propertyAnimation = .init(curves:[
                .init(clipID:pulse.id,target:.init(subject.rawValue,.locationX),keys:[
                    .init(tick:0,value:.scalar(0),interpolation:.linear),.init(tick:pulse.endTick,value:.scalar(2))]),
                .init(clipID:pulse.id,target:path,keys:[0,7,24].map {
                    .init(tick:pulse.tick(atFrame:$0),value:.scalar(0.9),interpolation:.cubicHermite)
                })])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
            let report = try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
            XCTAssertTrue(report.losses.contains { $0.contains("Stack") && $0.contains("Paint")
                && $0.contains(channel.rawValue) && $0.contains("32-bit") })
            let copy = try BlendProject(from:url).convert(acceptLosses:true)
            let saved = try XCTUnwrap(copy.materials.values.first { $0.name == "Paint" })
            let stored = try AnimatedPath(saved.id.rawValue,channel).defaultValue(in:copy,custom:[])
            let object = try XCTUnwrap(copy.objects.values.first { $0.name == "Subject" })
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            for frame in 0...24 {
                let before = AnimationEvaluator.evaluate(snapshot:doc,clipID:stack.id,frame:frame)
                let after = AnimationEvaluator.evaluate(snapshot:copy,clipID:active,frame:frame)
                XCTAssertEqual(stored,Double(Float(try XCTUnwrap(before.propertyValues[path]))))
                XCTAssertEqual(try XCTUnwrap(after.objectTransforms[object.id]).translation.x,Double(frame)/12,accuracy:1e-6)
            }
            for adjacent in [Float(0.9).nextDown,Float(0.9).nextUp] {
                doc.propertyAnimation?.curves[1].keys = [0,23,24].map {
                    .init(tick:pulse.tick(atFrame:$0),value:.scalar($0 == 23 ? Double(adjacent) : 0.9),interpolation:.step)
                }
                let blocked = BlendSave.preflight(snapshot:doc,editableMotion:false)
                XCTAssertTrue(blocked.errors.contains { $0.contains(channel.rawValue) && $0.contains("frame 23") })
                let rejected = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".blend")
                defer { try? FileManager.default.removeItem(at:rejected) }
                XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:rejected,acceptLosses:true,editableMotion:false))
                XCTAssertFalse(FileManager.default.fileExists(atPath:rejected.path))
            }
        }
    }

    func testKeepPosesRejectsMaskAndEmissionChangesWithinOneFloat() throws {
        let (source,_,roughness,pulse,_) = paintStrip()
        let paint = MaterialID(rawValue:roughness.owner)
        let lower = Double(Float(0.9))
        XCTAssertLessThan(lower,0.9)
        XCTAssertNotEqual(Float(lower/3),Float(0.9/3))
        for channel in [AnimatedChannel.opacity,.emissionRed] {
            var doc = source
            doc.materials[paint]?.baseColorFactor.w = 0.9
            doc.materials[paint]?.alphaMode = .mask(cutoff:0.9)
            doc.materials[paint]?.emissiveFactor = [0.9,3,0]
            let path = AnimatedPath(roughness.owner,channel)
            doc.propertyAnimation = .init(curves:[.init(clipID:pulse.id,target:path,keys:[0,23,24].map {
                .init(tick:pulse.tick(atFrame:$0),value:.scalar($0 == 23 ? lower : 0.9),interpolation:.step)
            })])
            let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
            XCTAssertTrue(report.errors.contains { $0.contains(channel.rawValue) && $0.contains("frame 23") })
        }
    }

    func testKeepPosesChecksEquivalentLensAndZeroShiftAcrossStripGaps() throws {
        for channel in [AnimatedChannel.cameraSensorWidth,.cameraShiftX,.cameraShiftY] {
            var doc = empty()
            let sensor = channel == .cameraSensorWidth
            var camera = CameraData(projection:.perspective(focalLengthMM:36))
            camera.optics.set(sensor ? 18 : 0.2,for:channel)
            let shot = add(&doc,"Shot",kind:.camera(camera))
            doc.renderSettings.activeCameraID = shot
            let pulse = AnimationClip(name:"Pulse",endFrame:24)
            let stack = AnimationClip(name:"Stack",endFrame:24,action:.init(layers:[
                .init(name:"Layer",strips:[.init(clip:pulse)])]))
            doc.clips = [pulse.id:pulse,stack.id:stack]
            doc.renderSettings.activeClipID = stack.id
            let path = AnimatedPath(shot.rawValue,channel)
            doc.propertyAnimation = .init(curves:[
                .init(clipID:pulse.id,target:path,keys:[0,24].map {
                    .init(tick:pulse.tick(atFrame:$0),value:.scalar(sensor ? 18 : 0),interpolation:.step)
                }),
                .init(clipID:pulse.id,target:.init(shot.rawValue,.cameraFocalLength),keys:[
                    .init(tick:0,value:.scalar(36),interpolation:.linear),.init(tick:pulse.endTick,value:.scalar(48))])])
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
            let report = try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
            XCTAssertTrue(report.losses.contains { $0.contains("Stack") && $0.contains(channel.rawValue)
                && $0.contains(sensor ? "36 mm" : "zero shift") })
            let copy = try BlendProject(from:url).convert(acceptLosses:true)
            let saved = try XCTUnwrap(copy.objects.values.first { $0.name == "Shot" })
            let optics = try XCTUnwrap(saved.kind.cameraData?.optics)
            XCTAssertEqual(optics.sensorWidthMM,36)
            XCTAssertEqual(optics.shiftX,0)
            XCTAssertEqual(optics.shiftY,0)
            let active = try XCTUnwrap(copy.renderSettings.activeClipID)
            for frame in 0...24 {
                let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:active,frame:frame)
                let expected = (36 + Double(frame)/2) * (sensor ? 2 : 1)
                XCTAssertEqual(try XCTUnwrap(pose.cameraFocalLengths[saved.id]),expected,accuracy:1e-6)
            }
            let published = try Data(contentsOf:url)
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false))
            XCTAssertEqual(try Data(contentsOf:url),published)
            if sensor {
                doc.propertyAnimation?.curves[0].keys[1].value = .scalar(36)
            } else {
                // The last frame falls back to the authored nonzero shift.
                doc.clips[stack.id]?.action?.layers[0].strips[0].end = pulse.tick(atFrame:23)
            }
            let blocked = BlendSave.preflight(snapshot:doc,editableMotion:false)
            XCTAssertTrue(blocked.errors.contains { $0.contains(channel.rawValue) && $0.contains("frame 24") })
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false))
            XCTAssertEqual(try Data(contentsOf:url),published)
        }
    }

    func testKeepPosesReportsUnusedDialAndUnchangedRoughnessButRefusesActiveChanges() throws {
        let (source,subject,roughness,pulse,stack) = paintStrip()
        var doc = source
        let dial = CustomProperty(objectID:subject,key:"dial",value:0)
        func key(_ frame: Int, _ value: Double) -> Keyframe {
            .init(tick:pulse.tick(atFrame:frame),value:.scalar(value),interpolation:.step)
        }
        doc.propertyAnimation = .init(curves:[
            .init(clipID:pulse.id,target:dial.path,keys:[key(0,0),key(24,2)]),
            .init(clipID:pulse.id,target:roughness,keys:[key(0,0.9),key(24,0.9)])],custom:[dial])
        let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
        XCTAssertFalse(report.isBlocked,report.errors.description)
        XCTAssertTrue(report.losses.contains { $0.contains("Stack") && $0.contains("Subject") && $0.contains("dial") })
        XCTAssertTrue(report.losses.contains { $0.contains("Stack") && $0.contains("Paint") && $0.contains("roughness") })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
        defer { try? FileManager.default.removeItem(at:url) }
        XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false))
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
        let copy = try BlendProject(from:url).convert(acceptLosses:true)
        let material = try XCTUnwrap(copy.materials.values.first { $0.name == "Paint" })
        XCTAssertEqual(material.roughnessFactor,0.9,accuracy:1e-6)
        XCTAssertTrue(copy.clips.isEmpty)
        // The compact camera record cannot store nonzero shift even at rest.
        var camera = CameraData(projection:.perspective(focalLengthMM:35))
        camera.optics.shiftX = 0.2
        let shot = add(&doc,"Shot",kind:.camera(camera))
        for (path,keys,first) in [(roughness,[key(0,0.2),key(24,0.2)],0),
                                  (roughness,[key(0,0.9),key(23,0.1),key(24,0.9)],23),
                                  (roughness,[key(0,0.9),key(23,Double(Float(0.9).nextUp)),key(24,0.9)],23),
                                  (AnimatedPath(shot.rawValue,.cameraShiftX),[key(0,0.2),key(24,0.2)],0)] {
            doc.propertyAnimation?.curves[1] = .init(clipID:pulse.id,target:path,keys:keys)
            let blocked = BlendSave.preflight(snapshot:doc,editableMotion:false)
            XCTAssertTrue(blocked.errors.contains { $0.contains(path.channel.rawValue) && $0.contains("frame \(first)") })
            let rejected = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:rejected) }
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:rejected,acceptLosses:true,editableMotion:false))
            XCTAssertFalse(FileManager.default.fileExists(atPath:rejected.path))
        }
    }

    func testKeepPosesNamesOmittedSpareShiftAndRetainsSparePower() throws {
        var doc = empty()
        let subject = add(&doc,"Subject")
        let lamp = add(&doc,"Lamp",kind:.light(.init(kind:.point,intensity:100)))
        let shot = add(&doc,"Shot",kind:.camera(.init(projection:.perspective(focalLengthMM:35))))
        let pulse = AnimationClip(name:"Pulse",endFrame:24)
        let stack = AnimationClip(name:"Stack",endFrame:24,action:.init(layers:[
            .init(name:"Layer",strips:[.init(clip:pulse)])]))
        let plain = AnimationClip(name:"Plain",endFrame:24)
        doc.clips = [pulse.id:pulse,stack.id:stack,plain.id:plain]
        doc.renderSettings.activeClipID = plain.id
        func keys(_ a: Double, _ b: Double) -> [Keyframe] {
            [.init(tick:0,value:.scalar(a),interpolation:.linear),.init(tick:pulse.endTick,value:.scalar(b))]
        }
        doc.propertyAnimation = .init(curves:[
            .init(clipID:plain.id,target:.init(subject.rawValue,.locationX),keys:keys(0,2)),
            .init(clipID:pulse.id,target:.init(lamp.rawValue,.lightIntensity),keys:keys(100,500)),
            .init(clipID:pulse.id,target:.init(shot.rawValue,.cameraShiftX),keys:keys(0,0.4))])
        let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
        XCTAssertFalse(report.isBlocked,report.errors.description)
        XCTAssertTrue(report.losses.contains { $0.contains("Stack") && $0.contains("Shot") && $0.contains("cameraShiftX") })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
        defer { try? FileManager.default.removeItem(at:url) }
        XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false))
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
        let project = try BlendProject(from:url)
        let stored = project.inventory.controls.filter { $0.path.hasPrefix("ACStack ") }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues:stored.map { ($0.path,$0.value) }),
                       ["ACStack Lamp/energy[0]@0.0":100,"ACStack Lamp/energy[0]@24.0":500])
        let copy = try project.convert(acceptLosses:true)
        let id = try XCTUnwrap(copy.objects.values.first { $0.name == "Subject" }?.id)
        let light = try XCTUnwrap(copy.objects.values.first { $0.name == "Lamp" }?.id)
        let active = try XCTUnwrap(copy.renderSettings.activeClipID)
        for frame in 0...24 {
            let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:active,frame:frame)
            XCTAssertEqual(try XCTUnwrap(pose.objectTransforms[id]).translation.x,Double(frame)/12,accuracy:1e-6)
            XCTAssertEqual(pose.lightIntensities[light],100)
        }
    }

    func testKeepPosesRefusesUnrepresentableDriverOutputFromSpareStrips() throws {
        for raw in [false,true] {
            var doc = empty()
            let light = add(&doc,"Glow",kind:.light(.init(kind:.point,intensity:100)))
            let camera = add(&doc,"Shot",kind:.camera(.init(projection:.perspective(focalLengthMM:35))))
            let control = add(&doc,"Control")
            let dial = CustomProperty(objectID:control,key:"amount",value:0)
            let location = AnimatedPath(control.rawValue,.locationX)
            var pulse = AnimationClip(name:"Pulse",endFrame:24)
            var settings = PropertyAnimation(drivers:[
                .init(target:.init(light.rawValue,.lightRed),expression:"x",variables:["x":location]),
                .init(target:.init(camera.rawValue,.cameraShiftX),expression:"x / 2",variables:["x":location])])
            if raw {
                pulse.tracks = [.init(target:.objectTranslation(control),keyframes:[
                    .init(tick:0,value:.vec3(.zero)),.init(tick:pulse.endTick,value:.vec3([1,0,0]))])]
            } else {
                settings.custom = [dial]
                settings.curves = [.init(clipID:pulse.id,target:dial.path,keys:[
                    .init(tick:0,value:.scalar(0)),.init(tick:pulse.endTick,value:.scalar(1))])]
                settings.drivers.append(.init(target:location,expression:"d",variables:["d":dial.path]))
            }
            let stack = AnimationClip(name:"Stack",endFrame:24,action:.init(layers:[
                .init(name:"Layer",strips:[.init(clip:pulse)])]))
            let plain = AnimationClip(name:"Plain",endFrame:24)
            doc.clips = [pulse.id:pulse,stack.id:stack,plain.id:plain]
            doc.renderSettings.activeClipID = plain.id
            doc.propertyAnimation = settings
            let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
            XCTAssertTrue(report.errors.contains { $0.contains("Stack") && $0.contains("Glow") && $0.contains("lightRed") })
            XCTAssertTrue(report.errors.contains { $0.contains("Stack") && $0.contains("Shot") && $0.contains("cameraShiftX") })
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        }
    }

    func testKeepPosesRefusesUnsupportedStripPropertyBeforePublishing() throws {
        var doc = empty()
        let light = add(&doc,"Glow",kind:.light(.init(kind:.point,intensity:100)))
        let pulse = AnimationClip(name:"Pulse",endFrame:48)
        let clip = AnimationClip(name:"Layered",endFrame:48,action:.init(layers:[
            .init(name:"Color",strips:[.init(clip:pulse)])]))
        doc.clips = [pulse.id:pulse,clip.id:clip]
        doc.renderSettings.activeClipID = clip.id
        doc.propertyAnimation = .init(curves:[.init(clipID:pulse.id,target:.init(light.rawValue,.lightRed),keys:[
            .init(tick:0,value:.scalar(1)),.init(tick:pulse.tick(atFrame:12),value:.scalar(0.25)),
            .init(tick:pulse.endTick,value:.scalar(1))])])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
        defer { try? FileManager.default.removeItem(at:url) }
        let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
        XCTAssertTrue(report.errors.contains { $0.contains("lightRed") && $0.contains("Layered") && $0.contains("Glow") })
        XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false))
        XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))

        doc.clips[clip.id]?.action?.layers[0].muted = true
        XCTAssertFalse(BlendSave.preflight(snapshot:doc,editableMotion:false).isBlocked)
        doc.clips[clip.id] = nil
        doc.renderSettings.activeClipID = pulse.id
        XCTAssertFalse(BlendSave.preflight(snapshot:doc,editableMotion:false).isBlocked)
    }

    func testKeepPosesSamplesConstraintInfluenceInReferencedAction() throws {
        var source = empty()
        let target = add(&source,"Parent",.init(translation:[1,0,0]))
        let carry = ObjectConstraint(name:"Carry",influence:0.25,kind:.childOf(targetObjectID:target))
        let goal = add(&source,"Goal",.identity,[carry])
        let motion = AnimationClip(name:"Carry",endFrame:24)
        let start = motion.tick(atFrame:6), end = motion.tick(atFrame:42)
        let clip = AnimationClip(name:"Layered",endFrame:48,action:.init(layers:[
            .init(name:"Layer",strips:[.init(clip:motion,start:start,end:end)])]))
        source.clips = [motion.id:motion,clip.id:clip]
        source.renderSettings.activeClipID = clip.id
        let path = AnimatedPath(goal.rawValue,.constraintInfluence,element:carry.id)
        source.propertyAnimation = .init(curves:[.init(clipID:motion.id,target:path,keys:[
            .init(tick:0,value:.scalar(0)),.init(tick:motion.endTick,value:.scalar(1))])])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
        try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:false)
        defer { try? FileManager.default.removeItem(at:url) }
        let copy = try BlendProject(from:url).convert(acceptLosses:true)
        let saved = try XCTUnwrap(copy.objects.values.first { $0.name == "Goal" })
        XCTAssertEqual(saved.constraints.map(\.name),["Carry"])
        for frame in 0...48 {
            let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:copy.renderSettings.activeClipID,frame:frame)
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:copy,pose:pose)
            let expected = (6...42).contains(frame) ? Double(frame - 6) / 36 : carry.influence
            XCTAssertEqual(try XCTUnwrap(worlds[saved.id])[3].x,expected,accuracy:1e-6)
        }
    }

    private func childOfPulse(slot: Bool = false, move: Bool = false, spare: Bool = false,
                              disabled: Bool = false, direct: Bool = false) -> DocumentSnapshot {
        var doc = empty()
        let hook = add(&doc,"Hook",.init(translation:[3,0,0]))
        let carry = ObjectConstraint(name:"Carry",enabled:!disabled,influence:0,kind:.childOf(targetObjectID:hook))
        let item = add(&doc,"Item",.identity,[carry])
        let owner = slot ? add(&doc,"Original",.identity,[carry]) : item
        let pulse = AnimationClip(name:"Pulse",endFrame:48)
        let keys: [Keyframe] = [0,12,24,36,48].map { frame in
            .init(tick:pulse.tick(atFrame:frame),value:.scalar(frame.isMultiple(of:24) ? 0 : 1),interpolation:.linear)
        }
        doc.propertyAnimation = .init(curves:[
            .init(clipID:pulse.id,target:.init(owner.rawValue,.constraintInfluence,element:carry.id),keys:keys)])
        if move {
            doc.propertyAnimation?.curves.append(.init(clipID:pulse.id,target:.init(owner.rawValue,.locationY),keys:keys))
        }
        doc.clips[pulse.id] = pulse
        doc.renderSettings.activeClipID = pulse.id
        if direct { return doc }
        let strip = ActionStrip(clip:pulse,slot:slot ? .init(source:owner,target:item) : nil)
        let layered = AnimationClip(name:"Layered",endFrame:48,action:.init(layers:[.init(name:"Layer",strips:[strip])]))
        doc.clips[layered.id] = layered
        doc.renderSettings.activeClipID = layered.id
        if spare {
            let rest = AnimationClip(name:"Rest",endFrame:48)
            doc.propertyAnimation?.curves.append(.init(clipID:rest.id,target:.init(hook.rawValue,.locationY),keys:[
                .init(tick:0,value:.scalar(0)),.init(tick:rest.endTick,value:.scalar(1))]))
            doc.clips[rest.id] = rest
            doc.renderSettings.activeClipID = rest.id
        }
        return doc
    }

    func testKeepPosesPreservesActiveAndSpareChildOfInfluence() throws {
        func check(_ doc: DocumentSnapshot, spare: Bool, move: Bool, disabled: Bool = false, direct: Bool = false) throws {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:false)
            let project = try BlendProject(from:url)
            let copy = try project.convert(acceptLosses:true)
            let item = try XCTUnwrap(copy.objects.values.first { $0.name == "Item" })
            let carry = try XCTUnwrap(item.constraints.first)
            XCTAssertEqual(carry.name,"Carry")
            XCTAssertEqual(carry.enabled,!disabled)
            XCTAssertEqual(carry.influence,0)
            // Only the active clip is imported. Check the actual keys of the
            // unassigned action as well, independently of the source action.
            let action = spare ? "ACLayered Item" : "ACItem"
            let prefix = action + "/constraints[\"Carry\"].influence[0]@"
            let controls = Dictionary(uniqueKeysWithValues:project.inventory.controls.map { ($0.path,$0.value) })
            XCTAssertEqual(controls.keys.filter { $0.hasPrefix(prefix) }.count,direct ? 5 : 49)
            for frame in 0...48 {
                let t = Double(12 - abs(12 - frame % 24)) / 12
                if !direct || frame.isMultiple(of:12) {
                    XCTAssertEqual(try XCTUnwrap(controls[prefix + "\(frame).0"]),t,accuracy:1e-6)
                }
                if move {
                    XCTAssertEqual(try XCTUnwrap(controls[action + "/location[2]@\(frame).0"]),t,accuracy:1e-6)
                }
                let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:copy.renderSettings.activeClipID,frame:frame)
                let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:copy,pose:pose)
                let position = try XCTUnwrap(worlds[item.id])[3]
                XCTAssertEqual(position.x,spare || disabled ? 0 : 3*t,accuracy:1e-6)
                XCTAssertEqual(position.y,!spare && move ? t : 0,accuracy:1e-6)
            }
        }
        for slot in [false,true] {
            for move in [false,true] {
                for spare in [false,true] {
                    try check(childOfPulse(slot:slot,move:move,spare:spare),spare:spare,move:move)
                }
            }
        }
        try check(childOfPulse(direct:true),spare:false,move:false,direct:true)
        try check(childOfPulse(disabled:true),spare:false,move:false,disabled:true)
        try check(childOfPulse(slot:true,spare:true,disabled:true),spare:true,move:false,disabled:true)
    }

    func testKeepPosesReportsSubframeLossForEmptyStripActions() throws {
        for spare in [false,true] {
            var doc = childOfPulse(spare:spare)
            let pulse = try XCTUnwrap(doc.clips.values.first { $0.name == "Pulse" })
            let start = pulse.tick(atFrame:10), end = pulse.tick(atFrame:11)
            doc.propertyAnimation?.curves[0].keys = [
                .init(tick:start,value:.scalar(0)),.init(tick:(start+end)/2,value:.scalar(1)),.init(tick:end,value:.scalar(0))]
            let layered = try XCTUnwrap(doc.clips.values.first { $0.name == "Layered" })
            let pose = AnimationEvaluator.evaluate(snapshot:doc,clipID:layered.id,tick:(start+end)/2)
            let item = try XCTUnwrap(doc.objects.values.first { $0.name == "Item" })
            XCTAssertEqual(try AnimationEvaluator.evaluatedWorldMatrices(snapshot:doc,pose:pose)[item.id]?[3].x,3)
            let report = BlendSave.preflight(snapshot:doc,editableMotion:false)
            XCTAssertTrue(report.losses.contains { $0.contains("Layered") && $0.contains("subframe") && $0.contains("No action") })
            XCTAssertFalse(report.losses.contains { $0.contains("Layered is saved as separate") })
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:false,editableMotion:false)) {
                XCTAssertTrue($0.localizedDescription.contains("subframe"))
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        }
    }

    private enum GoalAction { case layered, locomotion, forward, direct, walk }

    func testKeepPosesFollowsStripOnlyGoalWithAndWithoutIK() throws {
        for action in [GoalAction.locomotion,.forward,.layered,.direct] {
            for weight: Double? in [nil,1,0.375] {
                XCTAssertNoThrow(try checkGoal(action,weight:weight),"\(action), weight \(String(describing:weight))")
            }
        }
        try checkGoal(.locomotion,weight:1,live:true)
        try checkGoal(.layered,weight:1,live:true)
    }

    func testKeepPosesFollowsLayeredIKGoal() throws {
        for skins in 1...2 {
            XCTAssertNoThrow(try checkGoal(.layered,weight:0.375,skins:skins),"\(skins) skins")
        }
        try checkGoal(.walk,weight:0.375)
    }

    func testStripControlKeepsItsRestTransformForSpareActions() throws {
        enum Mode { case constant, moving, noIK, direct, editable }
        for mode in [Mode.constant,.moving,.noIK,.direct,.editable] {
            var source = try editableRig()
            let rig = try XCTUnwrap(source.skeletons.keys.first)
            let goal = try XCTUnwrap(source.skeletons[rig]?.ikConstraints.first?.targetObjectID)
            if mode == .noIK { source.skeletons[rig]?.ikConstraints = [] }
            let parent = add(&source,"Parent")
            source.objects[goal]?.parentID = parent
            source.objects[goal]?.constraints = [.init(name:"Cap",kind:.limitLocation(min:nil,max:[0.2,10,10]))]
            func movement(_ name: String, _ id: ObjectID, _ a: SIMD3<Double>, _ b: SIMD3<Double>) -> AnimationClip {
                .init(name:name,fps:24,startFrame:0,endFrame:48,tracks:[
                    .init(target:.objectTranslation(id),keyframes:[
                        .init(tick:0,value:.vec3(a),interpolation:.linear),
                        .init(tick:TimeClock.frameToTicks(frame:48,fps:24),value:.vec3(b),interpolation:.linear)])])
            }
            let lift = movement("Lift",goal,[0.9,1.4,0],[mode == .moving ? 0.3 : 0.9,1.4,0])
            let spare = movement("Spare",parent,.zero,[-1,0,0])
            source.clips = [lift.id:lift,spare.id:spare]
            source.renderSettings.activeClipID = lift.id
            if mode != .direct {
                var active = AnimationClip(name:"Layered",fps:24,startFrame:0,endFrame:48)
                active.action = .init(layers:[.init(name:"Layer",strips:[.init(clip:lift)])])
                source.clips[active.id] = active
                source.renderSettings.activeClipID = active.id
            }

            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
            defer { try? FileManager.default.removeItem(at:url) }
            try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:mode == .editable)
            let project = try BlendProject(from:url)
            var copy = try project.convert(acceptLosses:true)
            let saved = try XCTUnwrap(copy.objects.values.first { $0.name == "Goal" })
            XCTAssertEqual(saved.transform.translation.x,0.2,accuracy:1e-6,"\(mode)")
            XCTAssertEqual(saved.constraints.map(\.name),["Cap"])
            let active = try XCTUnwrap(copy.clips[try XCTUnwrap(copy.renderSettings.activeClipID)])
            XCTAssertEqual(active.action?.layers.isEmpty == false,mode == .editable)
            if mode != .editable {
                let keys = project.inventory.controls.filter { $0.path.hasPrefix("ACGoal/location[0]@") }
                XCTAssertEqual(keys.count,mode == .direct ? 2 : 49,"\(mode)")
            }

            // The native reader imports only the active action. Rebind the spare
            // parent's actual on-disk keys to the reopened hierarchy.
            let savedParent = try XCTUnwrap(saved.parentID)
            func parentKey(_ frame: Int) throws -> SIMD3<Double> {
                let key = try XCTUnwrap(project.inventory.controls.first { $0.path == "ACSpare Parent/location[0]@\(frame).0" })
                return [key.value,0,0]
            }
            let rebound = try movement("Spare",savedParent,parentKey(0),parentKey(48))
            copy.clips[rebound.id] = rebound
            for frame in 0...48 {
                let pose = AnimationEvaluator.evaluate(snapshot:copy,clipID:active.id,frame:frame)
                let local = try XCTUnwrap(pose.objectTransforms[saved.id])
                let expected = mode == .moving ? 0.9 - 0.6 * Double(frame) / 48 : 0.9
                XCTAssertEqual(local.translation.x,expected,accuracy:1e-6,"\(mode) at \(frame)")
                let activeWorld = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:copy,pose:pose)
                XCTAssertEqual(try XCTUnwrap(activeWorld[saved.id])[3].x,0.2,accuracy:1e-6)
                let other = AnimationEvaluator.evaluate(snapshot:copy,clipID:rebound.id,frame:frame)
                let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:copy,pose:other)
                XCTAssertEqual(try XCTUnwrap(world[saved.id])[3].x,0.2 - Double(frame)/48,accuracy:1e-6,"\(mode) at \(frame)")
            }
        }
    }

    func testKeepPosesRetainsLayeredGoalConstraintAndSourceKeys() throws {
        var source = try editableRig()
        let reach = try XCTUnwrap(source.skeletons.values.first?.ikConstraints.first)
        let goal = try XCTUnwrap(reach.targetObjectID), pole = try XCTUnwrap(reach.poleObjectID)
        source.objects[goal]?.name = "手 🎯"
        source.objects[goal]?.constraints = [.init(name:"Décalage",influence:0.25,
            kind:.copyLocation(targetObjectID:pole,useX:true,useY:false,useZ:false,offset:.zero))]
        let (plan,bytes) = try write(source)
        let copy = try read(bytes)
        try plan.verifyCharacters(source:source,reopened:copy)
        let saved = try XCTUnwrap(copy.objects.values.first { $0.name == "手 🎯" })
        XCTAssertEqual(saved.constraints.map(\.name),["Décalage"])
        let sources = try XCTUnwrap(plan.projection?.motions).dropFirst()
        XCTAssertEqual(Set(sources.map { $0.clip.name }),["Walk","Wave"])
        for motion in sources {
            let curves = try XCTUnwrap(motion.channels[.object(goal)])
            XCTAssertEqual(curves.map(\.keys.count),[2,2,2],motion.clip.name)
        }
    }

    func testKeepPosesStillBakesKeyedGoalConstraintInfluence() throws {
        var source = try editableRig()
        let reach = try XCTUnwrap(source.skeletons.values.first?.ikConstraints.first)
        let goal = try XCTUnwrap(reach.targetObjectID), pole = try XCTUnwrap(reach.poleObjectID)
        let carry = ObjectConstraint(kind:.childOf(targetObjectID:pole))
        source.objects[goal]?.constraints = [carry]
        var walk = try XCTUnwrap(source.clips.values.first { $0.name == "Walk" })
        walk.action = walk.layered()
        source.clips = [walk.id:walk]
        source.renderSettings.activeClipID = walk.id
        let path = AnimatedPath(goal.rawValue,.constraintInfluence,element:carry.id)
        source.propertyAnimation = .init(curves:[.init(clipID:walk.id,target:path,keys:[
            .init(tick:0,value:.scalar(0.1)),.init(tick:walk.endTick,value:.scalar(0.65))])])
        let (plan,bytes) = try write(source)
        try plan.verifyCharacters(source:source,reopened:read(bytes))
    }

    private func checkGoal(_ action: GoalAction, weight: Double?, skins: Int = 0, live: Bool = false) throws {
        var source = try editableRig()
        let id = try XCTUnwrap(source.skeletons.keys.first)
        let goal = try XCTUnwrap(source.skeletons[id]?.ikConstraints.first?.targetObjectID)
        if let weight { source.skeletons[id]?.ikConstraints[0].weight = weight }
        else { source.skeletons[id]?.ikConstraints.removeAll() }
        let rig = try XCTUnwrap(source.skeletons[id])
        let active = try XCTUnwrap(source.renderSettings.activeClipID)
        switch action {
        case .layered: break
        case .locomotion: source.clips[active]?.action?.layers.removeLast()
        case .forward: source.clips[active]?.action?.layers[1].strips.removeLast()
        case .direct:
            source.clips[active]?.action = nil
            source.clips[active]?.tracks = [.init(target:.objectTranslation(goal),keyframes:[
                .init(tick:0,value:.vec3([0.2,1.4,0]),interpolation:.linear),
                .init(tick:TimeClock.frameToTicks(frame:48,fps:24),value:.vec3([0.8,1.2,0.2]),interpolation:.linear)])]
        case .walk:
            let walk = try XCTUnwrap(source.clips.values.first { $0.name == "Walk" })
            source.clips = [walk.id:walk]
            source.renderSettings.activeClipID = walk.id
        }
        for name in ["Élan","腕"].prefix(skins) {
            let mesh = MeshHandle.cube()
            source.meshes[mesh.meshID] = mesh
            source.meshNames[mesh.meshID] = name
            let binding = MeshSkinBinding.computeAutomaticWeights(mesh:mesh,meshWorldMatrix:matrix_identity_double4x4,skeleton:rig)
            add(&source,name,kind:.mesh(.init(meshID:mesh.meshID,skinBinding:binding)))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let url = directory.appendingPathComponent("Reach.blend")
        if let weight, weight < 1 {
            XCTAssertTrue(try refusal(source).contains("Reach does not have full influence"))
            XCTAssertThrowsError(try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:true))
            XCTAssertFalse(FileManager.default.fileExists(atPath:url.path))
        }
        let report = BlendSave.preflight(snapshot:source,editableMotion:live)
        XCTAssertFalse(report.isBlocked,report.errors.description)
        try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:live)
        XCTAssertEqual(source.skeletons[id]?.ikConstraints,rig.ikConstraints)
        let copy = try BlendProject(from:url).convert(acceptLosses:true)
        XCTAssertEqual(Set(copy.objects.values.map(\.name)),Set(source.objects.values.map(\.name)))
        XCTAssertEqual(copy.objects.values.compactMap { $0.kind.meshData?.skinBinding }.count,skins)
        let clip = try XCTUnwrap(copy.clips[try XCTUnwrap(copy.renderSettings.activeClipID)])
        XCTAssertEqual(clip.startFrame,0)
        XCTAssertEqual(clip.endFrame,action == .walk ? 24 : 48)
        XCTAssertEqual(clip.fps,24)
        XCTAssertEqual(clip.action?.layers.isEmpty == false,live)
        let target = try XCTUnwrap(copy.objects.values.first { $0.name == "Goal" }?.id)
        let other = try XCTUnwrap(copy.skeletons.values.first)
        if weight != nil {
            let saved = try XCTUnwrap(other.ikConstraints.first)
            XCTAssertEqual(saved.name,"Reach")
            XCTAssertEqual(saved.weight,live ? 1 : 0)
            XCTAssertEqual(saved.targetObjectID,target)
        } else {
            XCTAssertTrue(other.ikConstraints.isEmpty)
        }
        if !live {
            let curves = try XCTUnwrap(copy.propertyAnimation?.curves).filter { $0.target.owner == target.rawValue }
            let expected = action == .direct || action == .walk ? 2 : 49
            XCTAssertEqual(curves.map(\.keys.count),[expected,expected,expected])
        }
        if action == .locomotion, weight == nil {
            // A real placement change must still fail verification at the midpoint.
            let plan = BlendSavePlan(source)
            let lane = try XCTUnwrap(copy.propertyAnimation?.curves.firstIndex {
                $0.target == AnimatedPath(target.rawValue,.locationX)
            })
            let key = try XCTUnwrap(copy.propertyAnimation?.curves[lane].keys.firstIndex { $0.tick == clip.tick(atFrame:24) })
            var altered = copy
            altered.propertyAnimation?.curves[lane].keys[key].value = .scalar(0.5001)
            XCTAssertNoThrow(try plan.verifyCharacters(source:source,reopened:altered))
            altered.propertyAnimation?.curves[lane].keys[key].value = .scalar(0.5003)
            XCTAssertThrowsError(try plan.verifyCharacters(source:source,reopened:altered)) {
                XCTAssertTrue($0.localizedDescription.contains("Placement of Goal at frame 24"))
            }
        }

        func positions(_ doc: DocumentSnapshot, _ arm: SkeletonResource, _ goal: ObjectID, _ frame: Int) throws -> (goal: SIMD4<Double>, tip: SIMD4<Double>) {
            let tip = try XCTUnwrap(arm.joints.first { $0.name == "End" })
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:doc,clipID:doc.renderSettings.activeClipID,frame:frame)
            XCTAssertFalse(result.hasErrors)
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:doc,pose:result.pose)
            let solved = SkinningEvaluator.evaluateSkeleton(arm,pose:result.pose,objectWorldMatrices:worlds)
            XCTAssertNil(solved.failure)
            return (try XCTUnwrap(worlds[goal])[3],try XCTUnwrap(solved.jointWorldMatrices[tip.id])[3])
        }
        for frame in 0...clip.endFrame {
            let before = try positions(source,rig,goal,frame), after = try positions(copy,other,target,frame)
            XCTAssertLessThan(simd_distance(before.goal,after.goal),1e-6,"Goal at frame \(frame)")
            XCTAssertLessThan(simd_distance(before.tip,after.tip),2e-4,"End at frame \(frame)")
        }
    }

    /// The hands' children follow both legs in the native skin palette. Blender's
    /// IK solver expects each hand's subtree immediately after the hand instead.
    func testLiveIKChannelsFollowBranchingArmature() throws {
        var doc = empty()
        let id = ObjectID()
        let hero = try doc.characterCommand(.init(.hero),name:"Hero",objectID:id,moves:.init(moves:[.walk]))
        doc = try DocumentReducer.apply(command:hero.command,to:doc,selection:.init()).get().snapshot
        let rig = try XCTUnwrap(doc.skeletons[hero.skeletonID])
        let body = try HumanBones(rig)
        var walk = try XCTUnwrap(doc.clips[hero.moves[0].clipID])
        // Let keyed goals alone drive the legs. Editable IK needs a world-space
        // rig, and the automatic blink would require sampling.
        for side in [body.left,body.right] {
            for joint in [side.thigh,side.shin] {
                walk.tracks.removeAll { $0.target == .jointRotation(rig.id,joint) }
            }
        }
        doc.clips[walk.id] = walk
        doc.renderSettings.activeClipID = walk.id
        doc.skeletons[rig.id]?.carrier = nil
        var mesh = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        mesh.shapeKeys = []
        mesh.faceControls = []
        mesh.blinking = nil
        doc.objects[id]?.kind = .mesh(mesh)

        let plan = BlendSavePlan(doc,editableMotion:true)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        let bytes = try BlendWriter(plan:plan).encode()
        let copy = try read(bytes)
        try plan.verifyCharacters(source:doc,reopened:copy)
        let other = try XCTUnwrap(copy.skeletons.values.first)
        XCTAssertEqual(other.ikConstraints.filter { $0.weight == 1 }.count,4)
        let traversal = other.joints.map(\.name)
        XCTAssertNotEqual(traversal,rig.joints.map(\.name))

        // Inspect the file itself. The importer resolves channels by name and
        // Blender can repair links on load, hiding a broken channel list.
        let archive = try BlendArchive(bytes)
        let block = try XCTUnwrap(archive.blocks.first { archive.layouts[$0.schema].name == "bPose" })
        let pose = try archive.record(block)
        let channels = try pose.list("chanbase",expected:"bPoseChannel")
        XCTAssertEqual(try channels.map { try $0.1.string("name") },traversal)
        XCTAssertEqual(try pose.nested("chanbase").pointer("last"),channels.last?.0)
        let byName = Dictionary(uniqueKeysWithValues:rig.joints.map { ($0.name,$0) })
        var addresses = [JointID:UInt64]()
        for (i,entry) in channels.enumerated() {
            let bone = try XCTUnwrap(byName[entry.1.string("name")])
            XCTAssertEqual(try entry.1.pointer("prev"),i == 0 ? 0 : channels[i-1].0)
            let parent = try bone.parentJointID.map { try XCTUnwrap(addresses[$0]) } ?? 0
            XCTAssertEqual(try entry.1.pointer("parent"),parent)
            addresses[bone.id] = entry.0
        }
        if let path = ProcessInfo.processInfo.environment["MACPOLY_EDITABLE_MOTION"] {
            try bytes.write(to:URL(fileURLWithPath:path).appendingPathComponent("Walk.blend"),options:.withoutOverwriting)
        }
    }

    /// The optional Blender check uses the very same scene as the native test.
    func testLiveIKWithEditableLayeredAction() throws {
        let source = try editableRig()
        let path = ProcessInfo.processInfo.environment["MACPOLY_EDITABLE_MOTION"]
        let directory = path.map { URL(fileURLWithPath:$0) } ??
            FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { if path == nil { try? FileManager.default.removeItem(at:directory) } }
        let url = directory.appendingPathComponent("Rig.blend")
        let edited = directory.appendingPathComponent("Edited.blend")
        let fromBlender = path != nil && FileManager.default.fileExists(atPath:edited.path)
        if !fromBlender {
            let report = try BlendSave.write(snapshot:source,to:url,acceptLosses:true,editableMotion:true)
            XCTAssertTrue(report.losses.contains { $0.contains("IK Reach is live") })
        }
        let imported = try BlendProject(from:fromBlender ? edited : url).convert(acceptLosses:true)
        let saved = directory.appendingPathComponent(fromBlender ? "Edited.macpoly" : "Rig.macpoly")
        try PackageWriter().publishImport(imported,to:saved)
        let copy = try PackageReader().read(at:saved).snapshot
        let active = try XCTUnwrap(copy.renderSettings.activeClipID)
        let clip = try XCTUnwrap(copy.clips[active]), layers = try XCTUnwrap(clip.action?.layers)
        XCTAssertEqual(layers.map(\.strips.count),[1,2])
        XCTAssertEqual(copy.clips.count,3)
        let wave = try XCTUnwrap(layers.last?.strips.first), reverse = try XCTUnwrap(layers.last?.strips.last)
        XCTAssertEqual(wave.clipID,reverse.clipID)
        XCTAssertTrue(reverse.reversed)
        XCTAssertEqual(wave.blendIn,clip.tick(atFrame:4))
        XCTAssertEqual(wave.blendOut,clip.tick(atFrame:4))
        XCTAssertEqual(clip.frame(atTick:wave.end),fromBlender ? 20.4 : 18,accuracy:0.0001)
        let rig = try XCTUnwrap(copy.skeletons.values.first), goal = try XCTUnwrap(rig.ikConstraints.first)
        XCTAssertEqual(goal.weight,1)
        XCTAssertEqual(goal.name,"Reach")
        let target = try XCTUnwrap(goal.targetObjectID)
        XCTAssertEqual(copy.objects[target]?.name,"Goal")
        XCTAssertEqual(copy.objects[try XCTUnwrap(goal.poleObjectID)]?.name,"Pole")
        var samples = [[Double]]()
        for frame in 0...48 {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot:copy,clipID:active,frame:frame).pose
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:copy,pose:pose)
            let solved = SkinningEvaluator.evaluateSkeleton(rig,pose:pose,objectWorldMatrices:worlds)
            let p = try XCTUnwrap(solved.jointWorldMatrices[goal.endEffectorJointID]).columns.3
            let q = try XCTUnwrap(worlds[target]).columns.3
            XCTAssertLessThan(simd_distance(p,q),1e-6)
            samples.append([q.x,q.y,q.z,p.x,p.y,p.z])
        }
        XCTAssertEqual(samples[12][0],fromBlender ? 0.6708333 : 0.8,accuracy:1e-5)
        if path != nil {
            let file = directory.appendingPathComponent(fromBlender ? "after.json" : "before.json")
            try JSONEncoder().encode(samples).write(to:file,options:.withoutOverwriting)
        }
        // Repeating the trip must preserve editable timing and action sharing.
        let again = BlendSavePlan(copy,editableMotion:true)
        XCTAssertFalse(again.report.isBlocked,again.report.errors.description)
        let reread = try read(BlendWriter(plan:again).encode())
        try again.verifyCharacters(source:copy,reopened:reread)
    }

    func testEditableIKRefusesIncompatibleControlsAndStripTiming() throws {
        var source = try editableRig()
        let rig = try XCTUnwrap(source.skeletons.keys.first), clip = try XCTUnwrap(source.renderSettings.activeClipID)
        source.skeletons[rig]?.ikConstraints[0].weight = 0.5
        XCTAssertTrue(BlendSave.preflight(snapshot:source,editableMotion:true).isBlocked)
        source.skeletons[rig]?.ikConstraints[0].weight = 1
        source.clips[clip]?.action?.layers[1].strips[1].start = 0
        XCTAssertTrue(BlendSave.preflight(snapshot:source,editableMotion:true).isBlocked)
    }

    /// Straight from the character command: carried by its mesh, blinking, and with twist bones on both forearms.
    private func untouchedHero(_ detail: CharacterBody.Detail) throws -> (DocumentSnapshot,SkeletonID) {
        let doc = empty()
        let hero = try doc.characterCommand(CharacterBody(.hero,detail:detail),name:"Hero",moves:.init(moves:[.walk]))
        return (try DocumentReducer.apply(command:hero.command,to:doc,selection:.init()).get().snapshot,hero.skeletonID)
    }

    private func refusal(_ doc: DocumentSnapshot, line: UInt = #line) throws -> String {
        let errors = BlendSave.preflight(snapshot:doc,editableMotion:true).errors
        XCTAssertEqual(errors.count,1,line:line)
        let text = try XCTUnwrap(errors.first,line:line)
        XCTAssertTrue(text.contains("Choose Keep Poses"),text,line:line)
        for word in ["Remove","remove","Bake","Invalid input","Unsupported feature"] { XCTAssertFalse(text.contains(word),text,line:line) }
        return text
    }

    func testLiveIKRefusalNamesTheCharacterAndItsCause() throws {
        for detail in [CharacterBody.Detail.lowPoly,.medium] {
            var (doc,id) = try untouchedHero(detail)
            let carried = try refusal(doc)
            XCTAssertTrue(carried.hasPrefix("Hero cannot be saved with live IK: its bones are attached to the object Hero"),carried)
            XCTAssertEqual(carried.contains("Forearm Twist.L and Forearm Twist.R"),detail == .medium,carried)
            doc.skeletons[id]?.carrier = nil
            guard detail == .medium else {
                XCTAssertFalse(BlendSave.preflight(snapshot:doc,editableMotion:true).isBlocked)
                continue
            }
            XCTAssertEqual(try refusal(doc),"Hero cannot be saved with live IK: active bone constraints on Forearm Twist.L and Forearm Twist.R "
                + "(Share the Hand's Roll and Stay Along the Arm). Choose Keep Poses to save the finished motion instead. The rig in MacPoly stays as it is.")
        }

        let source = try editableRig(), id = try XCTUnwrap(source.skeletons.keys.first)
        func check(_ expected: String, line: UInt = #line, _ change: (inout SkeletonResource) -> Void) throws {
            var doc = source
            change(&doc.skeletons[id]!)
            let text = try refusal(doc,line:line)
            XCTAssertTrue(text.contains(expected),text,line:line)
        }
        try check("Reach does not have full influence") { $0.ikConstraints[0].weight = 0.5 }
        try check("Reach also controls the foot tilt") { $0.ikConstraints[0].flatTurn = .identity }
        try check("Reach refers to a missing goal or pole object") { $0.ikConstraints[0].targetObjectID = ObjectID() }
        try check("Reach does not use a two-bone chain") { $0.ikConstraints[0].chainLength = 1 }
        // Without a mesh the armature has the only name there is.
        try check("\(source.skeletons[id]!.name) cannot be saved with live IK") { $0.ikConstraints[0].weight = 0.5 }
    }

    func testLiveIKRefusalNamesSampledMotion() throws {
        var (doc,id) = try untouchedHero(.lowPoly)
        doc.skeletons[id]?.carrier = nil
        let key = try XCTUnwrap(doc.clips.keys.first), bone = try XCTUnwrap(doc.skeletons[id]?.joints.first)
        var cycled = doc
        for i in try XCTUnwrap(doc.clips[key]).tracks.indices { cycled.clips[key]?.tracks[i].extrapolation = .cycle }
        let looping = try refusal(cycled)
        XCTAssertTrue(looping.contains("its motion in the clip Hero Walk has to be sampled (cycled or empty tracks)"),looping)
        XCTAssertFalse(looping.contains("driver") || looping.contains("bone constraints"),looping)

        var driven = doc
        driven.propertyAnimation = PropertyAnimation(drivers:[.init(target:.init(id.rawValue,.jointY,element:bone.id.rawValue),expression:"0.9+0.02*sin(time)")])
        let driver = try refusal(driven)
        XCTAssertTrue(driver.contains("live IK: drivers on \(bone.name)."),driver)
    }

    func testUntouchedMediumCharacterSavesItsPoses() throws {
        let (doc,id) = try untouchedHero(.medium)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        let url = directory.appendingPathComponent("Hero.blend")
        XCTAssertThrowsError(try BlendSave.write(snapshot:doc,to:url,acceptLosses:true,editableMotion:true)) {
            XCTAssertTrue($0.localizedDescription.contains("Choose Keep Poses"),$0.localizedDescription)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:directory.path),[])

        // Writing compares every bone of the reopened file with this rig, constraints and carrier included.
        XCTAssertEqual(doc.skeletons[id]?.relations.filter(\.isActive).count,4)
        XCTAssertNotNil(doc.skeletons[id]?.carrier)
        let report = try BlendSave.write(snapshot:doc,to:url,acceptLosses:true)
        XCTAssertTrue(report.losses.contains { $0.contains("on bone Forearm Twist.L is not saved. Its result is part of the sampled motion.") })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:directory.path),["Hero.blend"])
        let copy = try XCTUnwrap(BlendProject(from:url).convert(acceptLosses:true).skeletons.values.first)
        XCTAssertEqual(copy.joints.count,doc.skeletons[id]?.joints.count)
        XCTAssertFalse(copy.ikConstraints.contains { $0.weight > 0 })
    }

    func testEditableArmatureStripsShareTheirAction() throws {
        var doc = empty()
        add(&doc,"Marker")
        let rig = SkeletonResource.makeTwoBoneRig()
        doc.skeletons[rig.id] = rig
        let end = TimeClock.frameToTicks(frame:12,fps:24)
        let motion = AnimationClip(name:"Step",endFrame:12,tracks:[
            .init(target:.jointTranslation(rig.id,rig.joints[0].id),keyframes:[
                .init(tick:0,value:.vec3(.zero)),.init(tick:end,value:.vec3([1,0,0]))])])
        let sequence = AnimationClip(name:"Two steps",endFrame:24,action:.init(layers:[
            .init(name:"Steps",strips:[ActionStrip(clip:motion,start:0,end:end),
                                       ActionStrip(clip:motion,start:end,end:2*end,reversed:true)])]))
        doc.clips = [motion.id:motion,sequence.id:sequence]
        doc.renderSettings.activeClipID = sequence.id
        let plan = BlendSavePlan(doc,editableMotion:true)
        XCTAssertFalse(plan.report.isBlocked,plan.report.errors.description)
        let copy = try read(BlendWriter(plan:plan).encode())
        try plan.verifyCharacters(source:doc,reopened:copy)
        let active = try XCTUnwrap(copy.renderSettings.activeClipID)
        let strips = try XCTUnwrap(copy.clips[active]?.action?.layers.first?.strips)
        XCTAssertEqual(strips.count,2)
        XCTAssertEqual(strips.first?.clipID,strips.last?.clipID)
        XCTAssertEqual(copy.clips.count,2)
    }
}
