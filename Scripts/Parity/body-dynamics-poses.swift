// A matched, scripted pose study. Build against testable Debug modules.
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
guard !args.contains("--export") else {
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
recipe.posture = .init()
recipe.posture?.leftArm = 24
recipe.posture?.rightArm = 24
let made = try recipe.make(animated: false)
var source = made.scene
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
let human = try HumanBones(base)
let neutral = SkinningEvaluator.evaluateSkeleton(base).jointWorldMatrices
func axis(_ world: V, parentOf id: JointID) -> V {
    guard let parent = base.joints.first(where: { $0.id == id })?.parentJointID else { return world }
    return simd_normalize(neutral[parent]!.inverse.transformDirection(world))
}
let trunk = human.spine ?? human.chest
let root = human.hips
func local(_ id: JointID) -> Transform {
    base.poseOverrides[id] ?? base.joints.first { $0.id == id }!.restLocalTransform
}
func ramp(_ i: Int, _ first: Int, _ last: Int) -> Double {
    let x = min(1,max(0, Double(i-first) / Double(last-first)))
    return x*x*(3-2*x)
}
var clip = AnimationClip(name: "Motion study", fps: 30, endFrame: 105)
let frames = Array(0...clip.endFrame)
@MainActor func channel(_ target: TrackTarget, _ read: (Int) -> KeyframeValue) -> AnimationTrack {
    AnimationTrack(target: target, keyframes: frames.map {
        Keyframe(tick: clip.tick(atFrame: $0), value: read($0), interpolation: .linear)
    })
}
let x = V(1,0,0), y = V(0,1,0), z = V(0,0,1)
let movement = channel(.jointTranslation(base.id,root)) { i in
    let travel = 0.018 * Double(min(12, max(0, i - 3)))
    return .vec3(local(root).translation + [0, -0.35 * (ramp(i,56,71) - ramp(i,77,92)), travel])
}
let seat = channel(.jointRotation(base.id,root)) { i in
    let recline = -48 * (ramp(i,56,71) - ramp(i,77,92))
    return .quat(Quatd(axis:axis(x,parentOf:root),angleDegrees:recline) * local(root).rotation)
}
let bend = channel(.jointRotation(base.id,trunk)) { i in
    let lean = 42 * (ramp(i,22,37) - ramp(i,45,59))
    let yaw = -32 * (ramp(i,14,28) - ramp(i,34,47))
    let recline = -6 * (ramp(i,56,71) - ramp(i,77,92))
    let pitch = Quatd(axis:axis(x,parentOf:trunk),angleDegrees: lean + recline)
    return .quat(Quatd(axis:axis(y,parentOf:trunk),angleDegrees:yaw) * pitch * local(trunk).rotation)
}
let arm = channel(.jointRotation(base.id,human.left.upperArm)) { i in
    let lift = 72 * (ramp(i,4,14) - ramp(i,20,32))
    return .quat(Quatd(axis:axis(z,parentOf:human.left.upperArm),angleDegrees:lift) * local(human.left.upperArm).rotation)
}
clip.tracks = [movement,seat,bend,arm]
for side in [human.left, human.right] {
    let thigh = channel(.jointRotation(base.id,side.thigh)) { i in
        let angle = -34 * (ramp(i,56,71) - ramp(i,77,92))
        return .quat(Quatd(axis:axis(x,parentOf:side.thigh),angleDegrees:angle) * local(side.thigh).rotation)
    }
    let shin = channel(.jointRotation(base.id,side.shin)) { i in
        let angle = 78 * (ramp(i,56,71) - ramp(i,77,92))
        return .quat(Quatd(axis:axis(x,parentOf:side.shin),angleDegrees:angle) * local(side.shin).rotation)
    }
    let forearm = channel(.jointRotation(base.id,side.forearm)) { i in
        let angle = -50 * (ramp(i,56,71) - ramp(i,77,92))
        return .quat(Quatd(axis:axis(x,parentOf:side.forearm),angleDegrees:angle) * local(side.forearm).rotation)
    }
    clip.tracks += [thigh,shin,forearm]
}
source.clips[clip.id] = clip
source.renderSettings.activeClipID = clip.id
let garment = source.objectOrder.first { source.objects[$0]?.garment?.kind == .shirt }!
let cuts = args.contains("--quick") ? [-1.0,0] : [-1.0,0,0.5,1]
var scenes = [DocumentSnapshot]()
for support in cuts {
    var opt = BreastDynamics()
    opt.enabled = support >= 0
    opt.garmentSupport = max(0,support)
    opt.shape.projection = 0.60
    if args.contains("--unlinked") { opt.right = opt.left; opt.right?.support = 0.8 }
    let setup = try opt.prepare(recipe, in: source, body: made.bodyID)
    let doc = try setup.animated([clip.id])
    precondition(setup.protected.isEmpty)
    let rig = doc.skeletons[base.id]!
    precondition(Array(rig.joints.prefix(base.joints.count)) == base.joints)
    for id in [made.bodyID, garment] {
        let skin = doc.objects[id]!.kind.meshData!.skinBinding!
        precondition(skin.vertexWeights.values.allSatisfy { pull in
            abs(pull.shares.reduce(Float(0)) { $0 + $1.share } - 1) < 0.00001
        })
    }
    scenes.append(doc)
    if support == 0 {
        recipe.breastDynamics = opt
        try recipe.encoded().write(to: out.appendingPathComponent("Study.mpcharacter"))
        if args.contains("--export") {
            let url = out.appendingPathComponent("Study.macpoly")
            _ = try PackageWriter().write(snapshot: doc, to: url)
            let saved = try PackageReader().read(at:url).snapshot
            precondition(saved.semanticHash() == doc.semanticHash())
            let result = try StudioDelivery.export(saved, bodyID: made.bodyID)
            print(result.report)
            try result.data.write(to: out.appendingPathComponent("Study.glb"))
        }
    }
}
#if PRESSURE_STUDY
for (k, support) in cuts.enumerated() where support >= 0 {
    let folder = out.appendingPathComponent(String(Int(support * 100)))
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try volumeStudy(reference: scenes[0], moving: scenes[k], bodyID: made.bodyID, rigID: made.skeletonID,
                    output: folder, study: .lean, support: support)
}
#elseif VOLUME_STUDY
try volumeStudy(reference: scenes[0], moving: scenes[1], bodyID: made.bodyID, rigID: made.skeletonID,
                output: out, study: .lean)
#else
let data = scenes[1].objects[made.bodyID]!.kind.meshData!
let mesh = scenes[1].meshes[data.meshID]!
let weights = data.skinBinding!.vertexWeights
let mobile = mesh.vertices.map { vertex -> Bool in
    guard let v = weights[vertex.id] else { return false }
    return v.total(of: UInt16(base.joints.count)) + v.total(of: UInt16(base.joints.count+1)) > 0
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
var records = "frame,support,leftYmm,rightYmm,rightZmm,volumeDeltaML,rimMM,inversions,inside,added,cleared,worstNewMM\n"
let selected = args.contains("--sample") ? [0,12,15,26,38,48,62,73,80,105] : frames
for i in selected {
    var original = [V](), baseline = [UInt64:Double]()
    for (k, scene) in scenes.enumerated() {
        let rig = scene.skeletons[base.id]!
        let pose = AnimationEvaluator.evaluate(snapshot:scene,clipID:clip.id,frame:i)
        let m = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:scene,pose:pose)
        let skeleton = SkinningEvaluator.evaluateSkeleton(rig,pose:pose,objectWorldMatrices:m)
        func bent(_ id:ObjectID) -> MeshHandle {
            SceneEvaluator.posedMesh(id,snapshot:scene,pose:pose,quality:.full,matrices:m,skeletons:[base.id:skeleton])!
        }
        let body = bent(made.bodyID)
        defer { withExtendedLifetime(body) {} }
        let p = body.vertices.map { m[made.bodyID]!.transformPoint(V(pgVec3d:$0.position)) }
        if k == 0 { original = p }
        let change = volume(p) - volume(original)
        let distance = rim.map { simd_distance(original[$0],p[$0])*1000 }.max()!
        let inverted = faces.filter { simd_dot(normal(original,$0),normal(p,$0)) < 0 }.count
        var inside = 0, new = 0, removed = 0, worst = 0.0
        if args.contains("--contacts") {
            let shirt = bent(garment)
            defer { withExtendedLifetime(shirt) {} }
            let surface = try body.makeSurfaceIndex(targetToSource:m[made.bodyID]!,documentID:scene.documentID).get()
            for v in shirt.vertices {
                let point = m[garment]!.transformPoint(V(pgVec3d:v.position))
                let hit = surface.nearest(to:point)!
                let gap = hit.distance * (simd_dot(point-hit.point,hit.normal) < 0 ? -1000 : 1000)
                if gap < -0.01 { inside += 1 }
                if k == 0 { baseline[v.id] = gap }
                else if baseline[v.id]! >= -0.01 && gap < -0.01 { new += 1; worst = min(worst,gap) }
                else if baseline[v.id]! < -0.01 && gap >= -0.01 { removed += 1 }
            }
        }
        func travel(_ side: Int) -> V {
            if k == 0 { return .zero }
            let joint = rig.joints[base.joints.count+side]
            return (pose.jointTranslations[joint.id]! - joint.restLocalTransform.translation) * 1000
        }
        let l = travel(0), r = travel(1)
        records += "\(i),\(cuts[k]),\(l.y),\(r.y),\(r.z),\(change),\(distance),\(inverted),\(inside),\(new),\(removed),\(worst)\n"
        if args.contains("--render") && k < 2 {
            let azimuth: Double = args.contains("--front") ? 0 : args.contains("--profile") ? 90 : 56
            let center = skeleton.jointWorldMatrices[human.chest]!.transformPoint(.zero) + V(0,0.075,0)
            let half = V(0.53,0.59,0.48)
            let image = try StudioSoftwarePreview.draw(scene,frame:i,azimuth:azimuth,region:BoundingBox3d(min:center-half,max:center+half),width:432,height:480)
            let url = out.appendingPathComponent(String(format:"%d-%03d.png",k,i))
            let dest = CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil)!
            CGImageDestinationAddImage(dest,image,nil)
            precondition(CGImageDestinationFinalize(dest))
        }
    }
}
try records.write(to:out.appendingPathComponent("motion.csv"),atomically:true,encoding:.utf8)
#endif
