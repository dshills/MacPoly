import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import simd

/// Authors rigs, skins, shape keys and constraints, then prints evaluated
/// world-space results. Blender and the reimported files print the same shape.
@main enum CharacterProbe {
    typealias M = simd_double4x4

    static func skeleton(_ name: String, _ bones: [(String,Int?,Transform,Double)]) -> SkeletonResource {
        var rig = SkeletonResource(name:name)
        for (title,parent,rest,length) in bones {
            rig.joints.append(.init(name:title,parentJointID:parent.map { rig.joints[$0].id },restLocalTransform:rest,boneLength:length))
        }
        rig.recomputeInverseBindMatrices()
        return rig
    }

    static func tube(_ height: Double, _ rings: Int) throws -> MeshHandle {
        var p = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32]()
        for r in 0...rings {
            for k in 0..<4 {
                let a = Double(k)*Double.pi/2+0.3
                p.append([0.12*cos(a),height*Double(r)/Double(rings),0.12*sin(a)])
            }
        }
        for r in 0..<rings {
            for k in 0..<4 {
                let a = UInt32(r*4+k), b = UInt32(r*4+(k+1)%4)
                counts.append(4)
                indices += [a,a+4,b+4,b]
            }
        }
        return try MeshHandle.buildFromRaw(positions:p,faceCornerCounts:counts,faceVertexIndices:indices).get().mesh
    }

    static func smooth(_ mesh: MeshHandle, _ rig: SkeletonResource, world: M, dual: Bool) -> MeshSkinBinding {
        .computeAutomaticWeights(mesh:mesh,meshWorldMatrix:world,skeleton:rig,useDualQuaternion:dual)
    }

    static func author() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name:"Character")
        let root = doc.rootCollectionID
        func add(_ object: SceneObject) -> ObjectID {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[root]?.objectIDs.append(object.id)
            return object.id
        }
        func q(_ x: Double, _ y: Double, _ z: Double) -> Quatd { .fromEulerXYZDegrees([x,y,z]) }
        func empty(_ name: String, _ t: Transform, _ constraints: [ObjectConstraint] = [], parent: ObjectID? = nil,
                   kind: ObjectKind = .empty) -> ObjectID {
            add(.init(name:name,collectionID:root,parentID:parent,transform:t,kind:kind,constraints:constraints))
        }

        // Rotated rests, a connected bone, an awkward name and collections.
        var hero = skeleton("Hero",[
            ("Hips",nil,.init(translation:[0.1,0.2,-0.3],rotation:q(12,-20,8)),0.6),
            ("Spine",0,.init(translation:[0,0.6,0],rotation:q(-9,35,4)),0.5),
            ("Arm \"L\"\\1",1,.init(translation:[0.2,0.45,0.05],rotation:q(10,5,-80)),0.4),
            ("Hand",2,.init(translation:[0,0.42,0],rotation:q(0,40,-6)),0.2)])
        let joints = hero.joints.map(\.id)
        hero.poseOverrides[joints[1]] = .init(translation:[0,0.6,0],rotation:q(-20,40,14))
        hero.poseOverrides[joints[3]] = .init(translation:[0.02,0.44,0.01],rotation:q(10,20,-26))
        var authoring = RigAuthoring(collections:[.init(name:"Torso",joints:[joints[0],joints[1]]),.init(name:"Arms",joints:[joints[2],joints[3]])],
                                     lockedJoints:[joints[0]])
        authoring.connectedJoints = [joints[1]]
        hero.rigAuthoring = authoring
        doc.skeletons[hero.id] = hero
        let body = try tube(1.4,8)
        doc.meshes[body.meshID] = body
        doc.meshNames[body.meshID] = "Body"
        let place = Transform(translation:[0.1,0.15,-0.28],rotation:q(3,12,-4),scale:[1.1,1,0.9])
        var skinned = MeshObjectData(meshID:body.meshID,skinBinding:smooth(body,hero,world:place.matrix,dual:false))
        let ids = body.vertices.map(\.id)
        let puff = ShapeKey(name:"Puff",weight:0.25,vertexDeltas:Dictionary(uniqueKeysWithValues:ids.enumerated().map {
            ($1,[0.05*sin(Double($0)),0.02,0.03*cos(Double($0)*2)]) }))
        let lean = ShapeKey(name:"Lean \"in\"",weight:0.4,vertexDeltas:[ids[5]:[0.2,0,-0.1],ids[20]:[0,0.1,0.3]])
        skinned.shapeKeys = [puff,lean]
        let bodyID = add(.init(name:"Body",collectionID:root,transform:place,kind:.mesh(skinned)))
        let sleeve = try tube(1.2,6)
        doc.meshes[sleeve.meshID] = sleeve
        doc.meshNames[sleeve.meshID] = "Sleeve"
        _ = add(.init(name:"Sleeve",collectionID:root,transform:.init(translation:place.translation,rotation:place.rotation),kind:.mesh(.init(meshID:sleeve.meshID,
            modifiers:[.init(name:"Smooth",kind:.subdivide(levels:1,viewportLevels:1,preserveBoundaries:true,pinBoundaryCorners:false))],
            skinBinding:smooth(sleeve,hero,world:Transform(translation:place.translation,rotation:place.rotation).matrix,dual:true)))))

        // Solver results, with a goal that moves.
        var leg = SkeletonResource.makeTwoBoneRig(origin:[2,1.4,0],upperLength:0.7,lowerLength:0.6)
        leg.name = "Leg"
        let goal = empty("Goal",.init(translation:[2.2,0.4,0.3]))
        leg.ikConstraints = [.init(name:"Foot",endEffectorJointID:leg.joints[2].id,chainLength:2,targetObjectID:goal,
                                   poleTargetPosition:[2,0.8,2],weight:1)]
        doc.skeletons[leg.id] = leg
        let shin = try tube(1.3,6)
        doc.meshes[shin.meshID] = shin
        doc.meshNames[shin.meshID] = "Shin"
        let under = Transform(translation:[2,0.1,0])
        _ = add(.init(name:"Shin",collectionID:root,transform:under,kind:.mesh(.init(meshID:shin.meshID,
            skinBinding:smooth(shin,leg,world:under.matrix,dual:false)))))

        // Constant bone targets in every space and channel.
        var chain = [(String,Int?,Transform,Double)]()
        for i in 0..<6 {
            let head: SIMD3<Double> = i == 0 ? [-2,0,0] : [0.05,0.3,0]
            chain.append(("Pin \(i)",i == 0 ? nil : i-1,Transform(translation:head,rotation:q(Double(i)*7,15,-10)),0.3))
        }
        var pins = skeleton("Pins",chain)
        pins.rigAuthoring = RigAuthoring(constraints:[
            .init(jointID:pins.joints[0].id,channel:.location,space:.world,target:.init(translation:[-2.4,0.3,0.2]),influence:0.5),
            .init(jointID:pins.joints[1].id,channel:.rotation,space:.local,target:.init(rotation:q(30,-20,15)),influence:0.7),
            .init(jointID:pins.joints[2].id,channel:.transform,space:.parent,target:.init(translation:[0.1,0.35,0.1],rotation:q(5,60,20)),influence:1),
            .init(jointID:pins.joints[3].id,channel:.rotation,space:.world,target:.init(rotation:q(-40,10,70)),influence:0.6),
            .init(jointID:pins.joints[4].id,channel:.transform,space:.world,target:.init(translation:[-2,2,0.5],rotation:q(80,0,10)),influence:0.4),
            .init(jointID:pins.joints[5].id,channel:.scale,space:.local,target:.init(scale:[1.3,0.8,1.1]),influence:0.5)])
        doc.skeletons[pins.id] = pins
        let strip = try tube(1.8,9)
        doc.meshes[strip.meshID] = strip
        doc.meshNames[strip.meshID] = "Strip"
        let aside = Transform(translation:[-2,0,0])
        _ = add(.init(name:"Strip",collectionID:root,transform:aside,kind:.mesh(.init(meshID:strip.meshID,
            skinBinding:smooth(strip,pins,world:aside.matrix,dual:false)))))

        // A centimeter rig: the bind matrices carry the scale.
        var small = skeleton("Small",[("Base",nil,.init(translation:[4,0,0],rotation:q(0,30,0),scale:SIMD3(repeating:0.01)),50),
                                      ("Top",0,.init(translation:[0,50,0],rotation:q(10,0,25)),40)])
        small.poseOverrides[small.joints[1].id] = .init(translation:[0,55,3],rotation:q(40,0,25))
        doc.skeletons[small.id] = small
        let post = try tube(0.9,5)
        doc.meshes[post.meshID] = post
        doc.meshNames[post.meshID] = "Post"
        let there = Transform(translation:[4,0,0])
        _ = add(.init(name:"Post",collectionID:root,transform:there,kind:.mesh(.init(meshID:post.meshID,
            skinBinding:smooth(post,small,world:there.matrix,dual:false)))))

        // Every object constraint, on objects and on cameras.
        let lead = empty("Lead",.init(translation:[0,2,-3],rotation:q(20,30,40),scale:[1.2,0.8,1.5]))
        let base = empty("Base",.init(translation:[1,0,-3],rotation:q(0,25,10)))
        let start = Transform(translation:[0.5,1,-2],rotation:q(15,-35,25),scale:[1,1.4,0.7])
        for (i,axis) in TrackAimAxis.allCases.enumerated() where axis != .posY {
            _ = empty("Aim \(axis.rawValue)",.init(translation:[Double(i),0.3,-5],rotation:q(5,5,5)),
                      [.init(name:"Aim",influence:i == 0 ? 0.6 : 1,kind:.trackTo(targetObjectID:lead,trackAxis:axis,upAxis:.y))])
        }
        _ = empty("Lens",.init(translation:[1,3,2],rotation:q(0,10,0)),
                  [.init(name:"Aim",kind:.trackTo(targetObjectID:lead,trackAxis:.negZ,upAxis:.y))],kind:.camera(CameraData()))
        _ = empty("Lamp",.init(translation:[-1,3,2],rotation:q(0,10,0)),
                  [.init(name:"Aim",kind:.trackTo(targetObjectID:lead,trackAxis:.posX,upAxis:.y))],kind:.light(LightData(kind:.point)))
        _ = empty("Place",start,[.init(name:"Place",influence:0.75,kind:.copyLocation(targetObjectID:lead,useX:true,useY:true,useZ:false,offset:.zero))])
        _ = empty("Turn",start,[.init(name:"Turn",influence:0.4,kind:.copyRotation(targetObjectID:lead,useX:true,useY:true,useZ:true))])
        _ = empty("Twist",start,[.init(name:"Twist",kind:.copyRotation(targetObjectID:lead,useX:false,useY:true,useZ:false))],parent:base)
        _ = empty("Size",start,[.init(name:"Size",influence:0.5,kind:.copyScale(targetObjectID:lead,useX:true,useY:false,useZ:true))])
        _ = empty("Box",start,[.init(name:"Box",kind:.limitLocation(min:[-0.2,0.2,-1.5],max:[0.3,0.9,4]))])
        _ = empty("Hinge",start,[.init(name:"Hinge",influence:0.8,kind:.limitRotation(minDegrees:[-10,-20,-5],maxDegrees:[10,20,15]))])
        let bind = try ChildOfInverse(targetWorld:Transform(translation:[0.3,1,-2],rotation:q(10,0,0)).matrix)
        let child = empty("Child",start,[.init(name:"Child",influence:0.5,kind:.childOf(targetObjectID:lead,inverse:bind)),
                                 .init(name:"Spare",enabled:false,kind:.copyLocation(targetObjectID:base,useX:true,useY:true,useZ:true,offset:.zero))])
        _ = empty("Orbit",start,[.init(name:"Orbit",kind:.orbitAround(targetObjectID:lead,radius:1.5,speedDegreesPerSecond:90,axis:.y,phaseDegrees:20))])

        // Eased joints and shapes stay editable. The leg and orbit are sampled.
        var clip = AnimationClip(name:"Wave",fps:24,startFrame:0,endFrame:24)
        func key(_ frame: Int, _ v: KeyframeValue, _ mode: InterpolationMode = .linear, _ a: [Double]? = nil, _ b: [Double]? = nil) -> Keyframe {
            .init(tick:clip.tick(atFrame:frame),value:v,interpolation:mode,inTangent:a,outTangent:b)
        }
        clip.tracks = [
            .init(target:.jointRotation(hero.id,joints[1]),keyframes:[key(0,.quat(q(-9,35,4))),key(10,.quat(q(40,20,30))),key(24,.quat(q(-30,60,-10)))]),
            .init(target:.jointRotation(hero.id,joints[2]),keyframes:[key(0,.quat(q(10,5,-80)),.step),key(8,.quat(q(60,5,-20))),key(24,.quat(q(0,-40,-120)))]),
            .init(target:.jointTranslation(hero.id,joints[2]),keyframes:[key(0,.vec3([0.2,0.45,0.05]),.cubicHermite,nil,[0.5,-0.2,0.1]),
                                                                       key(24,.vec3([0.1,0.6,-0.1]),.linear,[0.1,0.3,-0.4],nil)]),
            .init(target:.shapeKeyWeight(bodyID,puff.id),keyframes:[key(0,.scalar(0),.cubicHermite,nil,[0.4]),key(24,.scalar(1),.linear,[0.1],nil)]),
            .init(target:.objectTranslation(goal),keyframes:[key(0,.vec3([2.2,0.4,0.3])),key(24,.vec3([1.7,0.6,0.5]))]),
            .init(target:.objectTranslation(lead),keyframes:[key(0,.vec3([0,2,-3])),key(24,.vec3([2,1,-4]))]),
            .init(target:.objectRotation(lead),keyframes:[key(0,.quat(q(20,30,40))),key(24,.quat(q(-30,70,10)))])]
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        if let place = doc.objects[child]?.constraints.first {
            doc.propertyAnimation = PropertyAnimation(curves:[.init(clipID:clip.id,target:.init(child.rawValue,.constraintInfluence,element:place.id),
                keys:[key(0,.scalar(0.1)),key(20,.scalar(0.9))])])
        }
        var idle = AnimationClip(name:"Idle",fps:24,startFrame:0,endFrame:12)
        idle.tracks = [.init(target:.jointRotation(hero.id,joints[3]),keyframes:[key(0,.quat(q(0,40,-6))),key(12,.quat(q(20,0,30)))])]
        doc.clips[idle.id] = idle
        return doc
    }

    static func numbers(_ m: M) -> [Double] { (0..<16).map { m[$0/4][$0%4] } }

    static func describe(_ doc: DocumentSnapshot) throws -> [String:Any] {
        let clip = doc.renderSettings.activeClipID.flatMap { doc.clips[$0] }
        var frames = [String:Any]()
        for time in [0.0,5,8,13.5,17,24] {
            let tick = TimeClock.secondsToTicks(time/Double(clip?.fps ?? 24))
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot:doc,clipID:clip?.id,tick:tick)
            guard !result.hasErrors else { throw ExchangeError.invalidInput(result.diagnostics.map(\.message).joined()) }
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:doc,pose:result.pose)
            var objects = [String:Any](), vertices = [String:Any](), bones = [String:Any](), shapes = [String:Any]()
            var solved = [SkeletonID:EvaluatedSkeleton]()
            for rig in doc.skeletons.values {
                let pose = SkinningEvaluator.evaluateSkeleton(rig,pose:result.pose,objectWorldMatrices:worlds)
                if let failure = pose.failure { throw ExchangeError.invalidInput(failure.message) }
                solved[rig.id] = pose
                bones[rig.name] = Dictionary(uniqueKeysWithValues:rig.joints.map { joint -> (String,[Double]) in
                    var m = pose.jointWorldMatrices[joint.id] ?? matrix_identity_double4x4
                    // A bind scale moves into the pose, so only directions and
                    // heads compare. Deformed vertices cover the scale.
                    for i in 0..<3 { m[i] = simd_normalize(m[i]) }
                    return (joint.name,numbers(m))
                })
            }
            for object in doc.objects.values {
                guard let world = worlds[object.id] else { continue }
                objects[object.name] = numbers(world)
                guard let data = object.kind.meshData, let mesh = doc.meshes[data.meshID] else { continue }
                let rig = data.skinBinding.flatMap { doc.skeletons[$0.skeletonID] }
                let deformed = SkinningEvaluator.deformMesh(baseMesh:mesh,meshWorldMatrix:world,shapeKeys:data.shapeKeys,
                    skinBinding:data.skinBinding,evaluatedSkeleton:rig.flatMap { solved[$0.id] },pose:result.pose,skeleton:rig)
                vertices[object.name] = deformed.vertices.flatMap { v -> [Double] in
                    let p = world.transformPoint([v.position.x,v.position.y,v.position.z])
                    return [p.x,p.y,p.z]
                }
                for key in data.shapeKeys { shapes[object.name+"/"+key.name] = result.pose.shapeKeyWeights[key.id] ?? key.weight }
            }
            frames[String(time)] = ["objects":objects,"vertices":vertices,"bones":bones,"shapes":shapes]
        }
        var weights = [String:Any](), rest = [String:Any](), constraints = [String:Any](), groups = [String:Any]()
        for object in doc.objects.values {
            if !object.constraints.isEmpty { constraints[object.name] = object.constraints.map { "\($0.name)|\($0.enabled)|\($0.kind.displayName)" } }
            guard let data = object.kind.meshData, let skin = data.skinBinding, let rig = doc.skeletons[skin.skeletonID],
                  let mesh = doc.meshes[data.meshID] else { continue }
            weights[object.name] = mesh.vertices.map { v -> [String:Double] in
                var out = [String:Double]()
                if let item = skin.vertexWeights[v.id] {
                    for k in 0..<4 where item.weights[k] > 0 { out[rig.joints[Int(item.jointIndices[k])].name,default:0] += Double(item.weights[k]) }
                }
                return out
            }
        }
        for rig in doc.skeletons.values {
            let worlds = rig.restWorldMatrices()
            rest[rig.name] = Dictionary(uniqueKeysWithValues:rig.joints.map { joint -> (String,[Double]) in
                var m = worlds[joint.id] ?? matrix_identity_double4x4
                for i in 0..<3 { m[i] = simd_normalize(m[i]) }
                return (joint.name,numbers(m))
            })
            groups[rig.name] = (rig.rigAuthoring?.collections ?? []).map { group in
                [group.name]+group.joints.compactMap { id in rig.joints.first { $0.id == id }?.name }.sorted()
            }
        }
        return ["frames":frames,"weights":weights,"rest":rest,"constraints":constraints,"collections":groups,
                "clips":doc.clips.values.map(\.name).sorted(),"counts":["skeletons":doc.skeletons.count,"objects":doc.objects.count]]
    }

    static func main() throws {
        let args = CommandLine.arguments
        let url = URL(fileURLWithPath:args[2])
        let doc: DocumentSnapshot
        if args[1] == "author" {
            doc = try author()
            let report = try BlendSave.write(snapshot:doc,to:url,acceptLosses:true)
            for loss in report.losses { FileHandle.standardError.write(Data(("LOSS "+loss+"\n").utf8)) }
        } else {
            doc = try BlendProject(from:url).convert(acceptLosses:true)
            if args.count > 3 { _ = try BlendSave.write(snapshot:doc,to:URL(fileURLWithPath:args[3]),acceptLosses:true) }
        }
        print(String(decoding:try JSONSerialization.data(withJSONObject:describe(doc),options:.sortedKeys),as:UTF8.self))
    }
}
