// Matched lower-body software renders. Use render-anatomy-review.sh --lower.
import Foundation
import CoreGraphics
import ImageIO
import PolyCore
@testable import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

typealias V = SIMD3<Double>
let args = CommandLine.arguments
#if VOLUME_STUDY
guard !args.contains("--export"), args.contains("--seat") else {
    throw PolyCoreError.invalidOperation("Use the volume replay command. Post-skin corrections cannot be exported.")
}
#endif
let out = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
var recipe = StudioCharacter(args.contains("--theo") ? .theo : .kai)
recipe.name = args.contains("--theo") ? "Robin" : "Morgan"
recipe.detail = args.contains("--high") ? .high : .medium
recipe.top = [0.045, 0.31, 0.36]
recipe.motion = .idle
recipe.fittings.outerwear = args.contains("--blouse") ? .blouse : .shirt
recipe.fittings.ease = 0.16
recipe.fittings.sleeves = 0.25
recipe.outfit = args.contains("--skirt") ? .layered : .fitted
recipe.bottom = [0.17, 0.24, 0.38]
let study = args.contains("--seat")
recipe.motion = args.contains("--walk") ? .walk : args.contains("--jump") ? .jump : .run
if study {
    recipe.motion = .idle
    recipe.posture = .init()
    recipe.posture?.leftArm = 24
    recipe.posture?.rightArm = 24
}
let made = try recipe.make(animated: !study)
var source = made.scene
let body = made.bodyID
let human = try HumanBones(source.skeletons[made.skeletonID]!)
if study {
    // This clip authors limb rotations explicitly. Freeze the generated
    // standing pose before removing its stationary hand and foot goals.
    var skeleton = source.skeletons[made.skeletonID]!
    let placed = SkinningEvaluator.evaluateSkeleton(skeleton, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot:source,pose:EvaluatedPose())).jointWorldMatrices
    for joint in skeleton.joints {
        let parent = joint.parentJointID.flatMap { placed[$0] } ?? matrix_identity_double4x4
        skeleton.poseOverrides[joint.id] = try Transform.decompose(matrix: parent.inverse * placed[joint.id]!)
    }
    skeleton.ikConstraints.removeAll()
    let base = skeleton
    source.skeletons[base.id] = base
    let neutral = SkinningEvaluator.evaluateSkeleton(base).jointWorldMatrices
    func axis(_ world: V, parentOf id: JointID) -> V {
        guard let parent = base.joints.first(where: { $0.id == id })?.parentJointID else { return world }
        return simd_normalize(neutral[parent]!.inverse.transformDirection(world))
    }
    let root = human.hips
    func local(_ id: JointID) -> Transform {
        base.poseOverrides[id] ?? base.joints.first { $0.id == id }!.restLocalTransform
    }
    func ramp(_ i: Int, _ first: Int, _ last: Int) -> Double {
        let x = min(1,max(0, Double(i-first) / Double(last-first)))
        return x*x*(3-2*x)
    }
    var clip = AnimationClip(name: "Lift · sit · stand", fps: 30, endFrame: 60)
    let frames = Array(0...clip.endFrame)
    @MainActor func channel(_ target: TrackTarget, _ read: (Int) -> KeyframeValue) -> AnimationTrack {
        AnimationTrack(target: target, keyframes: frames.map {
            Keyframe(tick: clip.tick(atFrame: $0), value: read($0), interpolation: .linear)
        })
    }
    // Solve root motion analytically for a symmetric sit. Counter-rotate
    // each shin to preserve the planted foot. First lift just the left leg.
    let x = V(1,0,0)
    let femur = neutral[human.left.shin]!.transformPoint(.zero) - neutral[human.left.thigh]!.transformPoint(.zero)
    func angle(_ i: Int) -> Double { -86 * (ramp(i,20,34) - ramp(i,43,57)) }
    let movement = channel(.jointTranslation(base.id,root)) { i in
        let delta = femur - simd_quatd(angle: angle(i) * .pi / 180, axis: x).act(femur)
        return .vec3(local(root).translation + delta)
    }
    clip.tracks = [movement]
    for side in [human.left, human.right] {
        let lift = side.thigh == human.left.thigh ? -54.0 : 0.0
        for joint in [side.thigh, side.shin] {
            let track = channel(.jointRotation(base.id,joint)) { i in
                let a = angle(i) + lift * (ramp(i,0,8) - ramp(i,9,17))
                let turn = Quatd(axis: axis(x,parentOf:joint),angleDegrees:joint == side.thigh ? a : -a)
                return .quat(turn * local(joint).rotation)
            }
            clip.tracks.append(track)
        }
    }
    source.clips[clip.id] = clip
    source.renderSettings.activeClipID = clip.id
}
let id = source.renderSettings.activeClipID!, clip = source.clips[id]!
let base = source.skeletons[made.skeletonID]!
let labels = study ? ["Off","Free","Seat"] : ["Off","Free","Left pinned","Mirrored"]
var scenes = [source]
for k in 1..<labels.count {
    var draft = recipe
    var settings = LowerBodyDynamics()
    if study && k == 2 {
        settings.seatHeight = 0.45
    } else if k > 1 {
        let stamp = AnatomyMask.Stamp(side:k == 2 ? .left : .both,x:0,y:0,radius:2,value:0)
        settings.glutes.mask = [stamp]
        settings.thighs.mask = [stamp]
    }
    draft.lowerBodyDynamics = settings
    let setup = try draft.dynamicsSetup(in:source, body:body)!
    precondition(setup.protected.isEmpty)
    let doc = try setup.animated(source.clips.keys.sorted())
    scenes.append(doc)
    let encoded = try draft.encoded()
    let read = try StudioCharacter.read(encoded)
    precondition(read == draft)
    try encoded.write(to:out.appendingPathComponent(labels[k] + ".mpcharacter"))
    if k == (study ? 2 : 1) && args.contains("--export") {
        let url = out.appendingPathComponent("Study.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let saved = try PackageReader().read(at:url).snapshot
        precondition(saved.semanticHash() == doc.semanticHash())
        let result = try StudioDelivery.export(saved, bodyID: body)
        print(result.report)
        try result.data.write(to: out.appendingPathComponent("Study.glb"))
    }
}
#if VOLUME_STUDY
try volumeStudy(reference: scenes[0], moving: scenes[2], bodyID: made.bodyID, rigID: made.skeletonID,
                output: out, study: .seat)
#else
let data = scenes[1].objects[made.bodyID]!.kind.meshData!
let mesh = scenes[1].meshes[data.meshID]!
let weights = data.skinBinding!.vertexWeights
let mobile = mesh.vertices.map { vertex -> Bool in
    guard let v = weights[vertex.id] else { return false }
    return v.shares.contains { $0.bone >= UInt16(base.joints.count) }
}
let index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id,$0) })
var faces = [(Int,Int,Int)]()
for face in mesh.faces {
    let start = Int(face.cornerStart)
    let indices = (start..<start+Int(face.cornerCount)).map { index[mesh.corners[$0].vertexID]! }
    guard indices.contains(where:{ mobile[$0] }) else { continue }
    for j in 2..<indices.count { faces.append((indices[0],indices[j-1],indices[j])) }
}
let rim = Set(faces.flatMap { [$0.0,$0.1,$0.2] }.filter { !mobile[$0] })
print(recipe.name,recipe.detail,"mobile",mobile.filter{$0}.count,"triangles",faces.count,"fixed rim",rim.count)
@MainActor func volume(_ p: [V]) -> Double {
    // The patches share a fixed rim. Subtracting the two oriented surface
    // integrals cancels the same cap, without inventing an anatomical volume.
    faces.reduce(0.0) { $0 + simd_dot(p[$1.0],simd_cross(p[$1.1],p[$1.2])) } * 1e6 / 6
}
func normal(_ p: [V], _ f: (Int,Int,Int)) -> V { simd_cross(p[f.1]-p[f.0],p[f.2]-p[f.0]) }
let garments = source.objectOrder.filter { obj in
    source.objects[obj]?.ruffle != nil || source.objects[obj]?.garment?.kind == .shirt
}
let belt = Set(mesh.faces.flatMap { face -> [Int] in
    let slot = Int(face.materialSlot)
    guard data.materialSlots.indices.contains(slot), let id = data.materialSlots[slot],
          source.materials[id]?.name.hasSuffix(" Belt") == true else { return [] }
    let a = Int(face.cornerStart)
    return (a..<a+Int(face.cornerCount)).map { index[mesh.corners[$0].vertexID]! }
})
print("Belt points",belt.count,"garments",garments.count)
let left = mesh.vertices.map { V(pgVec3d:$0.position).x > 0 }
var records = "frame,case,leftMM,rightMM,fixedMM,beltMM,clothMM,volumeML,flips,inside,new,worstNewMM,gluteL,gluteR,thighL,thighR,distantSignChanges\n"
let frames = Array(clip.startFrame...clip.endFrame)
let selected = args.contains("--sample") ? frames.filter { $0.isMultiple(of: 6) || $0 == clip.endFrame } : frames
for frame in selected {
    var original = [V](), free = [V](), clothing = [[V]](), baseline = [[Double]]()
    for (k,scene) in scenes.enumerated() {
        let rig = scene.skeletons[base.id]!
        let pose = AnimationEvaluator.evaluate(snapshot:scene,clipID:id,frame:frame)
        let m = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:scene,pose:pose)
        let solved = SkinningEvaluator.evaluateSkeleton(rig,pose:pose,objectWorldMatrices:m,curves:scene.rigCurves)
        let meshes = ([body] + garments).map { SceneEvaluator.posedMesh($0,snapshot:scene,pose:pose,quality:.full,
                                         matrices:m,skeletons:[rig.id:solved])! }
        defer { withExtendedLifetime(meshes) {} }
        let p = meshes[0].vertices.map { m[body]!.transformPoint(V(pgVec3d:$0.position)) }
        if k == 0 { original = p }
        if k == 1 { free = p }
        var peak = [Double](repeating:0,count:5)
        for i in p.indices {
            let distance = simd_distance(p[i],original[i])*1000
            let slot = mobile[i] ? (left[i] ? 0 : 1) : 2
            peak[slot] = max(peak[slot],distance)
            if belt.contains(i) { peak[3] = max(peak[3],distance) }
            if !study && k > 1 {
                let expected = k == 2 && !left[i] ? free[i] : original[i]
                precondition(simd_distance(p[i],expected) < 1e-6)
            }
        }
        let flips = faces.filter { simd_dot(normal(p,$0),normal(original,$0)) < 0 }.count
        let delta = volume(p) - volume(original)
        var inside = 0, added = 0, worst = 0.0, distant = 0
        let surface = try meshes[0].makeSurfaceIndex(targetToSource:m[body]!,documentID:scene.documentID).get()
        for (j,obj) in garments.enumerated() {
            let points = meshes[j+1].vertices.map { m[obj]!.transformPoint(V(pgVec3d:$0.position)) }
            if k == 0 { clothing.append(points); baseline.append([]) }
            for (i,point) in points.enumerated() {
                peak[4] = max(peak[4],simd_distance(point,clothing[j][i])*1000)
                let hit = surface.nearest(to:point)!
                let gap = hit.distance * (simd_dot(point-hit.point,hit.normal) < 0 ? -1000 : 1000)
                if k == 0 { baseline[j].append(gap) }
                if gap < -0.01 {
                    inside += 1
                    if baseline[j][i] >= -0.01 {
                        // A sign change between two remote closest normals
                        // is not a crossing. Count separately when even the
                        // combined normal distances exceed all surface travel.
                        if baseline[j][i] - gap > max(peak[0],peak[1]) + 0.01 {
                            distant += 1
                        } else {
                            added += 1
                            worst = min(worst,gap)
                        }
                    }
                }
            }
        }
        let joints = solved.jointWorldMatrices
        var helper = [Double](repeating:0,count:4)
        for (i,bone) in rig.joints.dropFirst(base.joints.count).enumerated() {
            let center = joints[bone.parentJointID!]!.transformPoint(bone.restLocalTransform.translation)
            helper[i] = simd_distance(center,joints[bone.id]!.transformPoint(.zero)) * 1000
        }
        records += "\(frame),\(labels[k])," + peak.map { String($0) }.joined(separator:",")
        records += ",\(delta),\(flips),\(inside),\(added),\(worst)," + helper.map { String($0) }.joined(separator:",") + ",\(distant)\n"
        precondition(flips == 0 && peak[2...4].allSatisfy { $0 < 0.1 })
        if args.contains("--measure-only") { continue }
        var center = joints[human.hips]!.transformPoint(.zero)
        if study { center = V(0,recipe.height * 0.49,-0.15) }
        let half = V(0.57,recipe.height * 0.54,0.42)
        let image = try StudioSoftwarePreview.draw(scene,frame:frame,azimuth:study ? 84 : 118,
                         region:BoundingBox3d(min:center-half,max:center+half),width:390,height:552)
        let url = out.appendingPathComponent("\(k)-\(frame).png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(dest,image,nil)
        precondition(CGImageDestinationFinalize(dest))
    }
    try records.write(to:out.appendingPathComponent("surface.csv"),atomically:true,encoding:.utf8)
}
print(recipe.name,clip.name,selected.count,"frames",labels)
#endif
