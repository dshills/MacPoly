// Small analytic Q19 fixture. See docs/PARITY_RIGGING.md for independent playback.
import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import simd

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var doc = DocumentSnapshot.makeEmpty(name: "Forearm")
doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
let mesh = MeshHandle.cube(size: [0.25,2,0.25])
let goal = SceneObject(name: "Goal", collectionID: doc.rootCollectionID,
                       transform: Transform(translation: [-1,1,0]), kind: .empty)
var rig = SkeletonResource.makeTwoBoneRig()
rig.ikConstraints = [IKConstraint(endEffectorJointID: rig.joints[2].id, targetObjectID: goal.id,
                                   poleTargetPosition: [0,0,-2])]
let world = Transform(translation: [0,1,0])
let binding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: world.matrix, skeleton: rig)
let shape = ShapeKey(name: "Bend", vertexDeltas: [mesh.vertices[0].id: [0.12,0,0]])
let obj = SceneObject(name: "Sleeve", collectionID: doc.rootCollectionID, transform: world,
    kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [nil], skinBinding: binding, shapeKeys: [shape])))
let end = TimeClock.frameToTicks(frame: 24, fps: 24)
let clip = AnimationClip(name: "Reach", fps: 24, startFrame: 0, endFrame: 24, tracks: [
    AnimationTrack(target: .objectTranslation(goal.id), keyframes: [
        .init(tick: 0, value: .vec3([-1,1,0])), .init(tick: end, value: .vec3([1,1,0]))]),
    AnimationTrack(target: .shapeKeyWeight(obj.id, shape.id), keyframes: [
        .init(tick: 0, value: .scalar(0)), .init(tick: end, value: .scalar(1))])
])
doc.objects = [obj.id: obj, goal.id: goal]
doc.objectOrder = [obj.id,goal.id]
let rootID = doc.rootCollectionID
doc.collections[rootID]?.objectIDs = [obj.id,goal.id]
doc.meshes[mesh.meshID] = mesh
doc.meshNames[mesh.meshID] = "Sleeve"
doc.skeletons[rig.id] = rig
doc.clips[clip.id] = clip
doc.renderSettings.activeClipID = clip.id

struct Sample: Encodable {
    let frame: Int
    let heads: [String: SIMD3<Double>]
    let weights: [String: Double]
    let surface: [SIMD3<Double>]
}
var samples = [Sample]()
for frame in 0...24 {
    let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: clip.id, frame: frame).pose
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
    guard solved.failure == nil else { throw PolyCoreError.invalidOperation("IK failed.") }
    let heads = Dictionary(uniqueKeysWithValues: solved.bones.map { ($0.name, $0.headWorld) })
    let deformed = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: world.matrix, shapeKeys: [shape],
        skinBinding: binding, evaluatedSkeleton: solved, pose: pose, skeleton: rig)
    let surface = deformed.vertices.map { world.matrix.transformPoint([$0.position.x,$0.position.y,$0.position.z]) }
    samples.append(.init(frame: frame, heads: heads, weights: [shape.name: pose.shapeKeyWeights[shape.id] ?? 0],
                         surface: surface))
}
let report = try GLBExporter.exportGLB(snapshot: doc, to: output.appendingPathComponent("Reach.glb"),
                                      options: GLBExportOptions(approvedLosses: [.animation]))
guard report.requiredLossCodes == [.animation] else { throw PolyCoreError.invalidOperation("Missing action loss.") }
try JSONEncoder().encode(samples).write(to: output.appendingPathComponent("Reach.json"))
