// Render the same dressed Jump with motion off, original influence,
// a painted patch on the character's left, and the mirrored patch.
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
let out = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let high = args.contains("--high")
var draft = StudioCharacter(high ? .theo : .kai)
draft.name = high ? "Robin" : "Morgan"
draft.detail = high ? .high : .medium
draft.motion = .jump
draft.fittings.outerwear = high ? .blouse : .shirt
draft.top = [0.045,0.31,0.36]
draft.fittings.sleeves = 0.25
draft.fittings.ease = 0.16
let made = try draft.make()
let source = made.scene
let id = made.clipID!, clip = source.clips[id]!
let rig = source.skeletons[made.skeletonID]!
let bones = try HumanBones(rig)
let body = made.bodyID
let shirt = source.objectOrder.first { source.objects[$0]?.garment?.kind == .shirt }!
let first = UInt16(rig.joints.count)
var cases = [DocumentSnapshot]()
var maps = [[[Int]]]()
for k in 0...3 {
    var profile = BreastDynamics()
    profile.enabled = k != 0
    profile.shape.projection = 0.6
    if k > 1 {
        profile.mask = [.init(side: k == 2 ? .left : .both, x: 0, y: 0, radius: 0.9, value: 0)]
    }
    let field = try AnatomyMask.Field(profile.mask)
    var grid = [[Int]]()
    for row in 0..<48 {
        var line = [Int]()
        for col in 0..<96 {
            let left = col >= 48
            let x = (Double(col%48) - 23.5) / 24 * (left ? 1 : -1)
            let y = (23.5 - Double(row)) / 24
            let fraction = field.influence(left: left, x: x, y: y)
            line.append(x*x + y*y >= 1 ? -1 : k == 0 ? 0 : Int((255*fraction).rounded()))
        }
        grid.append(line)
    }
    maps.append(grid)
    let setup = try profile.prepare(draft, in: source, body: body)
    precondition(setup.protected.isEmpty)
    let scene = try setup.animated([id])
    cases.append(scene)
    if k == 2 || k == 3 {
        var recipe = draft
        recipe.breastDynamics = profile
        let encoded = try recipe.encoded()
        let read = try StudioCharacter.read(encoded)
        precondition(read == recipe)
        let name = k == 2 ? "Left" : "Mirror"
        try encoded.write(to: out.appendingPathComponent(name + ".mpcharacter"))
        if k == 2 && args.contains("--export") {
            let url = out.appendingPathComponent("Left.macpoly")
            _ = try PackageWriter().write(snapshot: scene, to: url)
            let saved = try PackageReader().read(at: url).snapshot
            precondition(scene.semanticHash() == saved.semanticHash())
            let delivered = try StudioDelivery.export(saved, bodyID: body)
            try delivered.data.write(to: out.appendingPathComponent("Left.glb"))
            print(delivered.report)
        }
    }
}
try JSONEncoder().encode(maps).write(to: out.appendingPathComponent("map.json"))
let objects = [body,shirt]
let reference = cases[1]
let sides = objects.map { obj -> [Int] in
    let data = reference.objects[obj]!.kind.meshData!
    let mesh = reference.meshes[data.meshID]!
    defer { withExtendedLifetime(mesh) {} }
    return mesh.vertices.map { v in
        guard let weights = data.skinBinding!.vertexWeights[v.id] else { return 2 }
        if weights.total(of:first)>0 { return 0 }
        if weights.total(of:first+1)>0 { return 1 }
        return 2
    }
}
// Restrict orientation checks to the patch and triangles touching its rim.
let baseData = reference.objects[body]!.kind.meshData!
let mesh = reference.meshes[baseData.meshID]!
let indices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
var faces = [(Int,Int,Int)]()
for face in mesh.faces {
    let a = Int(face.cornerStart)
    let points = (a..<a+Int(face.cornerCount)).map { indices[mesh.corners[$0].vertexID]! }
    guard points.contains(where: { sides[0][$0] != 2 }) else { continue }
    for j in 2..<points.count { faces.append((points[0],points[j-1],points[j])) }
}
func normal(_ p: [V], _ f: (Int,Int,Int)) -> V { simd_cross(p[f.1]-p[f.0],p[f.2]-p[f.0]) }
var records = "frame,case,skinL,skinR,topL,topR,fixed,inside,added,worstNewMM\n"
let frames = Array(clip.startFrame...clip.endFrame)
for frame in frames {
    var rest = [[V]](), before = [UInt64:Double]()
    var original = [Double]()
    for (k, scene) in cases.enumerated() {
        let sk = scene.skeletons[made.skeletonID]!
        let pose = AnimationEvaluator.evaluate(snapshot:scene,clipID:id,frame:frame)
        let m = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:scene,pose:pose)
        let solved = SkinningEvaluator.evaluateSkeleton(sk,pose:pose,objectWorldMatrices:m)
        let meshes = objects.map { SceneEvaluator.posedMesh($0,snapshot:scene,pose:pose,quality:.full,
                                           matrices:m,skeletons:[sk.id:solved])! }
        defer { withExtendedLifetime(meshes) {} }
        var peak = [Double](repeating:0,count:5)
        for (index,mesh) in meshes.enumerated() {
            let points = mesh.vertices.map { m[objects[index]]!.transformPoint(V(pgVec3d:$0.position)) }
            if k == 0 { rest.append(points) }
            if index == 0 {
                precondition(faces.allSatisfy { simd_dot(normal(points,$0), normal(rest[index],$0)) >= 0 })
            }
            for i in points.indices {
                let side = sides[index][i]
                let slot = side == 2 ? 4 : 2*index + side
                peak[slot] = max(peak[slot],simd_distance(points[i],rest[index][i])*1000)
            }
        }
        if k == 1 { original = peak }
        if k == 2 {
            precondition(abs(peak[1]-original[1]) < 1e-5 && abs(peak[3]-original[3]) < 1e-5)
        }
        precondition(peak[4] < 0.001)
        var inside = 0, added = 0, worst = 0.0
        let surface = try meshes[0].makeSurfaceIndex(targetToSource:m[body]!,documentID:scene.documentID).get()
        for v in meshes[1].vertices {
            let p = m[shirt]!.transformPoint(V(pgVec3d:v.position))
            let hit = surface.nearest(to:p)!
            let gap = hit.distance * (simd_dot(p-hit.point,hit.normal)<0 ? -1000:1000)
            if k == 0 { before[v.id] = gap }
            if gap < -0.01 {
                inside += 1
                if before[v.id]! >= -0.01 { added += 1; worst = min(worst,gap) }
            }
        }
        records += "\(frame),\(k)," + peak.map { String($0) }.joined(separator:",") + ",\(inside),\(added),\(worst)\n"
        if args.contains("--measure-only") { continue }
        let center = solved.jointWorldMatrices[bones.chest]!.transformPoint(.zero) + V(0,0.14,0.02)
        let half = V(0.42,0.55,0.48)
        let image = try StudioSoftwarePreview.draw(scene, frame:frame, azimuth:high ? 32 : 0,
                         region:BoundingBox3d(min:center-half,max:center+half),width:420,height:550)
        let file = out.appendingPathComponent("\(k)-\(frame).png")
        let dest = CGImageDestinationCreateWithURL(file as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(dest,image,nil)
        precondition(CGImageDestinationFinalize(dest))
    }
    try records.write(to:out.appendingPathComponent("surface.csv"),atomically:true,encoding:.utf8)
}
print(draft.name,frames.count,"frames, four responses, millimeters relative to motion off")
