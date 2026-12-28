import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

let chin = V(0, 1.4792, 0)
let views = [
    "11   Gaze front", "12   Gaze three-quarter", "13   Gaze profile", "14   Gaze arc", "15   Gaze detail",
]
func fail(_ reason: String) -> PolyCoreError { .invalidOperation(reason) }

func frameCameras(_ s: inout DocumentSnapshot) throws {
    guard let id = s.objects.values.first(where: { $0.name == "Iona" })?.id,
        let data = s.objects[id]?.kind.meshData, let bind = data.skinBinding,
        let rig = s.skeletons[bind.skeletonID], let tid = s.renderSettings.activeClipID,
        var take = s.clips[tid], take.name == "Light • Studio", take.fps == 30,
        !s.objects.values.contains(where: { views.contains($0.name) })
    else { throw fail("Expected Iona with studio lighting.") }
    let skull = try HumanBones(rig).head
    let pose = AnimationEvaluator.evaluate(snapshot: s, clipID: tid, frame: 24)
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: s, pose: pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
    let axis = solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
    func camera(_ degrees: Double, _ detail: Bool = false) -> Transform {
        let t = degrees * .pi / 180
        let target = axis.transformPoint(chin + (detail ? V(0, 0.121, 0.085) : V(0, 0.111, 0.046)))
        let offset = V(sin(t), 0.012, cos(t)) * (detail ? 0.286 : 0.614)
        return CameraMath.cameraWorldTransform(
            eye: target + axis.transformDirection(offset), target: target,
            up: axis.transformDirection([0, 1, 0]))
    }
    let group = s.rootCollectionID
    func add(_ i: Int, _ t: Transform) -> ObjectID {
        let o = SceneObject(
            name: views[i], collectionID: group, transform: t,
            kind: .camera(.init(projection: .perspective(focalLengthMM: 94), nearClip: 0.01, farClip: 100)))
        s.objects[o.id] = o
        s.objectOrder.append(o.id)
        s.collections[group]!.objectIDs.append(o.id)
        return o.id
    }
    let front = add(0, camera(0))
    _ = add(1, camera(42))
    _ = add(2, camera(90))
    let arc = add(3, camera(0))
    _ = add(4, camera(0, true))
    var p = [Keyframe]()
    var r = [Keyframe]()
    for f in 24...82 {
        let angle = 45 - 45 * cos(.pi * Double(f - 24) / 58)
        let t = camera(angle)
        let tick = TimeClock.frameToTicks(frame: f, fps: take.fps)
        p.append(.init(tick: tick, value: .vec3(t.translation)))
        r.append(.init(tick: tick, value: .quat(t.rotation)))
    }
    take.tracks.append(AnimationTrack(target: .objectTranslation(arc), keyframes: p))
    take.tracks.append(AnimationTrack(target: .objectRotation(arc), keyframes: r))
    s.clips[tid] = take
    s.renderSettings.activeCameraID = front
    s.renderSettings.width = 768
    s.renderSettings.height = 960
}
