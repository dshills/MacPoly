import Foundation
import CoreGraphics
import ImageIO
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var recipe = StudioCharacter(.kai)
recipe.name = "Morgan"
recipe.height = 1.76
recipe.top = [0.04, 0.31, 0.37]
recipe.motion = .jump
recipe.fittings.outerwear = .shirt
recipe.fittings.ease = 0.16
recipe.fittings.sleeves = 0.25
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
let values = try JSONEncoder().encode(rows)
try values.write(to: output.appendingPathComponent("samples.json"))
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
        let image = try StudioSoftwarePreview.draw(scene, frame: i, azimuth: 56, region: crop, width: 400, height: 500)
        guard let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else { fatalError() }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { fatalError() }
    }
    if CommandLine.arguments.contains("--peak") { break }
}
