import Foundation
import CoreGraphics
import ImageIO
import PolyCore
@testable import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var recipe = StudioCharacter(.kai)
recipe.name = "Morgan"
recipe.height = 1.76
recipe.top = [0.04, 0.31, 0.37]
let args = CommandLine.arguments
recipe.motion = args.contains("--walk") ? .walk : (args.contains("--run") ? .run : .jump)
let angle: Double = args.contains("--profile") ? 90 : (args.contains("--front") ? 0 : 56)
recipe.fittings.outerwear = .shirt
recipe.fittings.ease = 0.16
recipe.fittings.sleeves = 0.25
if args.contains("--export") {
    var draft = recipe
    draft.breastDynamics = .init()
    draft.breastDynamics?.shape.projection = 0.6
    let made = try draft.make()
    let project = output.appendingPathComponent("Morgan.macpoly")
    try draft.encoded().write(to: output.appendingPathComponent("Morgan.mpcharacter"))
    _ = try PackageWriter().write(snapshot: made.scene, to: project)
    let saved = try PackageReader().read(at: project).snapshot
    precondition(saved.semanticHash() == made.scene.semanticHash())
    let delivery = try StudioDelivery.export(saved, bodyID: made.bodyID)
    print(delivery.report)
    try delivery.data.write(to: output.appendingPathComponent("Morgan.glb"))
}
let source = try recipe.make()
let clipID = source.clipID!
let clip = source.scene.clips[clipID]!
let original = source.scene.skeletons[source.skeletonID]!
let human = try HumanBones(original)
print("clip",clip.startFrame,clip.endFrame,clip.preciseFPS,original.joints.count)
var cases = [DocumentSnapshot]()
var rows = [[Double]]()
for support in [-1.0,0,0.65] {
    var settings = BreastDynamics()
    settings.enabled = support >= 0
    settings.shape.projection = 0.6
    settings.garmentSupport = max(0, support)
    let setup = try settings.prepare(recipe, in: source.scene, body: source.bodyID)
    let scene = try setup.animated([clipID])
    let rig = scene.skeletons[source.skeletonID]!
    print("support",support,"influences",setup.influenced.values.sorted(),"protected",setup.protected.values.sorted())
    let joint = rig.joints.last!
    var row = [Double]()
    for i in clip.startFrame...clip.endFrame {
        let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clipID, frame: i)
        row.append(support < 0 ? 0 : 1000 * ((pose.jointTranslations[joint.id] ?? .zero) - joint.restLocalTransform.translation).y)
    }
    print("y range",row.min()!,row.max()!)
    rows.append(row)
    cases.append(scene)
}
/// Measure both additions and removals at the same vertex and source time.
/// The reference includes pre-existing panel and trim contacts.
if args.contains("--contacts") {
    var reference = [Int: [UInt64: Double]]()
    let shirt = source.scene.objectOrder.first { source.scene.objects[$0]?.garment?.kind == .shirt }!
    for (k, scene) in cases.enumerated() {
        var inside = 0, added = 0, removed = 0
        var worst = 0.0
        for frame in clip.startFrame...clip.endFrame {
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clipID, frame: frame)
            let m = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let rig = scene.skeletons[source.skeletonID]!
            let skeleton = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: m)
            func bent(_ id: ObjectID) -> MeshHandle {
                SceneEvaluator.posedMesh(id, snapshot: scene, pose: pose, quality: .full,
                                         matrices: m, skeletons: [rig.id: skeleton])!
            }
            let body = bent(source.bodyID), layer = bent(shirt)
            defer { withExtendedLifetime((body, layer)) {} }
            let surface = try body.makeSurfaceIndex(targetToSource: m[source.bodyID]!, documentID: scene.documentID).get()
            for vertex in layer.vertices {
                let p = m[shirt]!.transformPoint(SIMD3<Double>(pgVec3d: vertex.position))
                let hit = surface.nearest(to: p)!
                let gap = hit.distance * (simd_dot(p - hit.point, hit.normal) < 0 ? -1000 : 1000)
                if gap < -0.01 { inside += 1 }
                if k == 0 {
                    reference[frame, default: [:]][vertex.id] = gap
                } else {
                    let previous = reference[frame]![vertex.id]!
                    if previous >= -0.01 && gap < -0.01 {
                        added += 1
                        worst = min(worst, gap)
                        print("new contact", k, "frame", frame, "vertex", vertex.id,
                              "gap mm", previous, "to", gap)
                    }
                    if previous < -0.01 && gap >= -0.01 { removed += 1 }
                }
            }
        }
        print("case", k, "inside", inside, "added", added, "removed", removed, "worst addition mm", worst)
    }
}
let values = try JSONEncoder().encode(rows)
try values.write(to: output.appendingPathComponent("samples.json"))
let title = recipe.motion == .jump ? "Jump and landing" : recipe.motion.title + " cycle"
try title.write(to: output.appendingPathComponent("title.txt"), atomically: true, encoding: .utf8)
let peak = rows[1].indices.max { abs(rows[1][$0]) < abs(rows[1][$1]) }!
let order = [peak] + rows[1].indices.filter { $0 != peak }
for i in order {
    let pose = AnimationEvaluator.evaluate(snapshot: source.scene, clipID: clipID, frame: i)
    let objects = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: source.scene, pose: pose)
    let rig = SkinningEvaluator.evaluateSkeleton(original, pose: pose, objectWorldMatrices: objects)
    let center = rig.jointWorldMatrices[human.chest]!.transformPoint(.zero) + SIMD3<Double>(0,0.14,0.02)
    let half = SIMD3<Double>(0.41,0.52,0.18)
    let crop = BoundingBox3d(min: center - half, max: center + half)
    for (k, scene) in cases.enumerated() {
        let file = output.appendingPathComponent(String(format: "%d-%03d.png", k, i))
        if FileManager.default.fileExists(atPath: file.path) { continue }
        let image = try StudioSoftwarePreview.draw(scene, frame: i, azimuth: angle, region: crop, width: 400, height: 500)
        guard let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { fatalError() }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { fatalError() }
    }
    if CommandLine.arguments.contains("--peak") { break }
}
