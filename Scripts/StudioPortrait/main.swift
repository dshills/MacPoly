import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import ImageIO
import simd

typealias V = SIMD3<Double>

func headPoint(_ scene: DocumentSnapshot, rig: SkeletonResource, clip: AnimationClip,
               frame: Int, recipe: StudioCharacter) throws -> V {
    let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: clip.id, frame: frame)
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
    let joint = try HumanBones(rig).head
    guard let current = solved.jointWorldMatrices[joint], let rest = rig.restWorldMatrices()[joint] else {
        throw PolyCoreError.invalidOperation("Missing head joint.")
    }
    return (current * rest.inverse).transformPoint([0, recipe.height * (1 - 0.53 * recipe.head), 0])
}

func capture(_ image: CGImage, to file: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil) else {
        throw PolyCoreError.invalidOperation("Cannot create the review image.")
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw PolyCoreError.invalidOperation("PNG write failed.") }
}

let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let input = URL(fileURLWithPath: CommandLine.arguments[2])
let draft = try StudioCharacter.read(Data(contentsOf: input))
let url = out.appending(path: "Performer.mpcharacter")
try draft.encoded().write(to: url, options: .withoutOverwriting)
let reopened = try StudioCharacter.read(Data(contentsOf: url))
precondition(reopened == draft)
var model = StudioCharacter.Preview()
let source = try model.prepare(reopened, animated: true)
let paired = CommandLine.arguments.contains("--paired")
let enhance = paired || CommandLine.arguments.contains("--portrait")
let scene = enhance && draft.portraitMaterials != true ? try source.portraitScene() : source.scene
guard let id = source.clipID, let clip = scene.clips[id],
      let rig = scene.skeletons[source.skeletonID], rig.bodyDynamics?.count == (draft.upperBodyDynamics != nil ? (draft.breastDynamics == nil ? 10 : 12) : draft.lowerBodyDynamics == nil ? 2 : 4),
      scene.objects.values.contains(where: { $0.garment?.kind == .shirt }),
      let keys = scene.objects[source.bodyID]?.kind.meshData?.shapeKeys,
      let wink = keys.first(where: { $0.name == "eyeBlinkLeft" }),
      let other = keys.first(where: { $0.name == "eyeBlinkRight" }) else {
    throw PolyCoreError.invalidOperation("Expected a dressed Studio performer with the expected motion helpers.")
}
let frames = clip.startFrame...clip.endFrame
let weights = frames.map { AnimationEvaluator.evaluate(snapshot: scene, clipID: id, frame: $0).shapeKeyWeights }
let index = weights.indices.max { (weights[$0][wink.id] ?? 0) < (weights[$1][wink.id] ?? 0) }!
let peak = frames.lowerBound + index
print(clip.name, frames, clip.fps, "fps, strongest left blink", peak,
      weights[index][wink.id] ?? 0, weights[index][other.id] ?? 0, "joints", rig.joints.count)
try String(clip.fps).write(to: out.appending(path: "fps"), atomically: true, encoding: .utf8)
let center = try headPoint(scene, rig: rig, clip: clip, frame: peak, recipe: draft)
let half = V(0.20, 0.25, 0.12)
let portrait = try StudioSoftwarePreview.draw(scene, frame: peak, azimuth: 0,
    region: BoundingBox3d(min: center - half, max: center + half), width: 576, height: 720)
try capture(portrait, to: out.appending(path: "Face.png"))
fflush(nil)
for f in frames {
    let p = try headPoint(scene, rig: rig, clip: clip, frame: f, recipe: draft)
    let aim = paired ? V(0, draft.height * 0.702, 0) : V(p.x, p.y * 0.70 + 0.22, p.z)
    let radius = paired ? draft.height * V(0.48, 0.60, 0.65) : V(0.43, 0.555, 0.24)
    let image = try StudioSoftwarePreview.draw(scene, frame: f, azimuth: -6,
        region: BoundingBox3d(min: aim - radius, max: aim + radius), width: 448, height: 560)
    try capture(image, to: out.appending(path: String(format: "frame-%03d.png", f - frames.lowerBound)))
    if paired {
        let close = V(0.135, 0.16875, 0.17)
        let detail = try StudioSoftwarePreview.draw(scene, frame: f, azimuth: -6,
            region: BoundingBox3d(min: p - close, max: p + close), width: 448, height: 560)
        try capture(detail, to: out.appending(path: String(format: "head-%03d.png", f - frames.lowerBound)))
    }
}
