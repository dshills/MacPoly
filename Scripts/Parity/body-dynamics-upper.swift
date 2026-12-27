// Matched upper-body software renders. Use render-anatomy-review.sh --upper.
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
guard !args.contains("--export"), args.contains("--run") else {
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
recipe.fittings.sleeves = args.contains("--short") ? 0.20 : 0.72
recipe.outfit = .fitted
recipe.bottom = [0.17,0.24,0.38]
let reach = args.contains("--reach")
let run = args.contains("--run")
recipe.motion = run ? .run : .idle
if reach {
    // Deliberately asymmetric. The spine and the arm use ordinary Studio keys.
    for (n,turn,lift,swing) in [(0,0,0,0),(16,-24,32,26),(34,25,-15,32),(48,12,-10,14),(72,0,0,0)] {
        var spine = StudioCharacter.PoseCue(), arm = StudioCharacter.PoseCue()
        spine[.turn] = Double(turn)
        arm[.lift] = Double(lift)
        arm[.swing] = Double(swing)
        arm[.elbow] = Double(swing)
        try recipe.editPose(.add(spine),region:.spine,frame:n,last:72)
        try recipe.editPose(.add(arm),region:.leftArm,frame:n,last:72)
    }
}
let made = try recipe.make()
let source = made.scene, body = made.bodyID
let id = made.clipID!, clip = source.clips[id]!
let idle = Set(source.clips.keys.filter { !run || $0 != id })
let shirt = source.objectOrder.first { source.objects[$0]?.garment?.kind == .shirt }!
let base = source.skeletons[made.skeletonID]!
let human = try HumanBones(base)
if args.contains("--combined") { recipe.lowerBodyDynamics = .init() }
let labels = run || reach ? ["Off","Contact","Free","Left arm pinned"] : ["Off","Follow","Hold","Inertia only"]
var scenes = [DocumentSnapshot]()
for (k,label) in labels.enumerated() {
    var draft = recipe
    var profile = UpperBodyDynamics()
    profile.enabled = k != 0
    profile.armContact = label != "Free"
    if label == "Hold" { profile.breathing = .hold }
    if label == "Inertia only" { profile.breathing = .off }
    if label == "Left arm pinned" {
        profile.upperArms.mask = [.init(side:.left,x:0,y:0,radius:2,value:0)]
    }
    draft.upperBodyDynamics = profile
    let setup = try draft.dynamicsSetup(in:source,body:body)
    precondition(setup?.protected.isEmpty != false)
    let doc = try setup?.animated(source.clips.keys.sorted(), idle:idle) ?? source
    scenes.append(doc)
    let encoded = try draft.encoded()
    let read = try StudioCharacter.read(encoded)
    precondition(read == draft)
    try encoded.write(to:out.appendingPathComponent(label+".mpcharacter"))
    if k == 1 && args.contains("--export") {
        let url = out.appendingPathComponent("Study.macpoly")
        _ = try PackageWriter().write(snapshot:doc,to:url)
        let saved = try PackageReader().read(at:url).snapshot
        precondition(saved.semanticHash() == doc.semanticHash())
        let exported = try StudioDelivery.export(saved,bodyID:body)
        try exported.data.write(to:out.appendingPathComponent("Study.glb"))
        print(exported.report)
    }
}
#if VOLUME_STUDY
try volumeStudy(reference: scenes[0], moving: scenes[1], bodyID: made.bodyID, rigID: made.skeletonID,
                output: out, study: .run)
#else
let reference = scenes[1], first = reference.skeletons[base.id]!.joints.count - 6
let objects = [body, shirt]
let regions = objects.map { obj -> [Int] in
    let data = reference.objects[obj]!.kind.meshData!
    let weights = data.skinBinding!.vertexWeights
    let mesh = reference.meshes[data.meshID]!
    defer { withExtendedLifetime(mesh) {} }
    return mesh.vertices.map { vertex in
        let value = weights[vertex.id]!
        precondition(abs(value.shares.map(\.share).reduce(0,+) - 1) < 1e-5)
        return value.shares.first(where: { Int($0.bone) >= first }).map { Int($0.bone) - first } ?? 6
    }
}
typealias Face = (Int,Int,Int)
let patches = objects.enumerated().map { j,obj -> [Face] in
    let mesh = reference.meshes[reference.objects[obj]!.kind.meshData!.meshID]!
    defer { withExtendedLifetime(mesh) {} }
    let index = Dictionary(uniqueKeysWithValues:mesh.vertices.enumerated().map { ($1.id,$0) })
    var faces = [Face]()
    for face in mesh.faces {
        let a = Int(face.cornerStart)
        let points = (a..<a+Int(face.cornerCount)).map { index[mesh.corners[$0].vertexID]! }
        guard points.contains(where: { regions[j][$0] != 6 }) else { continue }
        for i in 2..<points.count { faces.append((points[0],points[i-1],points[i])) }
    }
    return faces
}
func normal(_ p:[V],_ f:Face) -> V { simd_cross(p[f.1]-p[f.0],p[f.2]-p[f.0]) }
print(recipe.name,recipe.detail,"body, top counts in helper order and fixed",regions.map { indices in
    (0...6).map { i in indices.filter { $0 == i }.count }
})
var records = "frame,case,abdomenMM,waistMM,armLMM,armRMM,topMM,fixedMM,flips,inside,new,worstNewMM,distant,abdomenL,abdomenR,waistL,waistR,armL,armR\n"
let frames = Array(clip.startFrame...clip.endFrame)
let selected = args.contains("--sample") ? frames.filter { $0.isMultiple(of:6) || $0 == clip.endFrame } : frames
for frame in selected {
    var baseline = [Double](), original = [[V]](), referencePose = [[V]]()
    for (k,scene) in scenes.enumerated() {
        let rig = scene.skeletons[base.id]!
        let pose = AnimationEvaluator.evaluate(snapshot:scene,clipID:id,frame:frame)
        let m = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:scene,pose:pose)
        let solved = SkinningEvaluator.evaluateSkeleton(rig,pose:pose,objectWorldMatrices:m,curves:scene.rigCurves)
        let meshes = objects.map { SceneEvaluator.posedMesh($0,snapshot:scene,pose:pose,quality:.full,
                                             matrices:m,skeletons:[rig.id:solved])! }
        defer { withExtendedLifetime(meshes) {} }
        var peak = [Double](repeating:0,count:6)
        var flips = 0
        for (j,obj) in objects.enumerated() {
            let points = meshes[j].vertices.map { m[obj]!.transformPoint(V(pgVec3d:$0.position)) }
            if k == 0 { original.append(points) }
            if k == 1 { referencePose.append(points) }
            flips += patches[j].filter { simd_dot(normal(points,$0),normal(original[j],$0)) < 0 }.count
            for i in points.indices {
                let d = simd_distance(points[i],original[j][i])*1000
                let region = regions[j][i]
                let slot = region == 6 ? 5 : j == 1 ? 4 : region < 4 ? region/2 : region-2
                peak[slot] = max(peak[slot],d)
                if labels[k] == "Left arm pinned" {
                    let expected = region == 4 ? original[j][i] : referencePose[j][i]
                    precondition(simd_distance(points[i],expected) < 1e-6)
                }
            }
        }
        let surface = try meshes[0].makeSurfaceIndex(targetToSource:m[body]!,documentID:scene.documentID).get()
        var inside = 0, added = 0, distant = 0, worst = 0.0
        for (i,v) in meshes[1].vertices.enumerated() {
            let point = m[shirt]!.transformPoint(V(pgVec3d:v.position))
            let hit = surface.nearest(to:point)!
            let gap = hit.distance * (simd_dot(point-hit.point,hit.normal) < 0 ? -1000 : 1000)
            if k == 0 { baseline.append(gap) }
            if gap < -0.01 {
                inside += 1
                if baseline[i] >= -0.01 {
                    if baseline[i] - gap > peak[0...3].max()! + peak[4] + 0.01 { distant += 1 }
                    else { added += 1; worst = min(worst,gap) }
                }
            }
        }
        let joints = solved.jointWorldMatrices
        var helper = [Double](repeating:0,count:6)
        for (i,bone) in rig.joints.dropFirst(first).enumerated() {
            let origin = joints[bone.parentJointID!]!.transformPoint(bone.restLocalTransform.translation)
            helper[i] = simd_distance(origin,joints[bone.id]!.transformPoint(.zero))*1000
        }
        records += "\(frame),\(labels[k])," + peak.map { String($0) }.joined(separator:",")
        records += ",\(flips),\(inside),\(added),\(worst),\(distant)," + helper.map { String($0) }.joined(separator:",") + "\n"
        precondition(peak[5] < 0.1 && flips == 0)
        if args.contains("--measure-only") { continue }
        let center = joints[human.hips]!.transformPoint(.zero) + V(0,0.32,0)
        let half = V(0.53,0.63,0.48)
        let image = try StudioSoftwarePreview.draw(scene,frame:frame,azimuth:reach ? 24 : run ? 52 : 62,
                         region:BoundingBox3d(min:center-half,max:center+half),width:424,height:504)
        let url = out.appendingPathComponent("\(k)-\(frame).png")
        let dest = CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(dest,image,nil)
        precondition(CGImageDestinationFinalize(dest))
    }
    try records.write(to:out.appendingPathComponent("surface.csv"),atomically:true,encoding:.utf8)
}
print(recipe.name,clip.name,selected.count,"frames",labels)
#endif
