// Saltwind • an original coastal tracking shot, in meters and seconds.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

typealias V = SIMD3<Double>
let pi = Double.pi
let tau = pi * 2
let fps = 24
let end = 191
func sat(_ x: Double) -> Double { max(0, min(1, x)) }
func ease(_ x: Double) -> Double {
    let u = sat(x)
    return u * u * (3 - 2 * u)
}
func blend(_ a: V, _ b: V, _ t: Double) -> V { a + (b - a) * t }
var seed: UInt64 = 19746
func rand() -> Double {
    seed = 6_364_136_223_846_793_005 &* seed &+ 1_442_695_040_888_963_407
    return Double(seed >> 32) / 4_294_967_296
}
func file(_ s: String) -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(s)
}
var hero = StudioCharacter(.mira)
hero.name = "Iona"
hero.head = 0.14
hero.face = FaceShape(.natural, [.jaw: -0.18, .faceWidth: -0.15])
hero.outfit = .fitted
hero.fittings.boots = true
hero.fittings.outerwear = .shirt
hero.layers = nil
hero.length = 0.78
hero.hair = [0.069, 0.018, 0.011]
hero.top = [0.028, 0.131, 0.152]
hero.bottom = [0.027, 0.043, 0.058]
hero.shoes = [0.079, 0.036, 0.021]
hero.portraitMaterials = true
hero.smile = 0.06
hero.speed = 0.5
hero.motion = .idle
hero = try hero.applyingDynamicsPreset(.naturalV1)
for (f, turn, nod) in [(0, -4.0, 3.0), (45, -9, 5), (94, -24, -3), (143, -18, -1)] {
    var q = StudioCharacter.PoseCue()
    q[.turn] = turn
    q[.nod] = nod
    try hero.editPose(.add(q), region: .head, frame: f, last: 143)
}
try hero.encoded().write(to: file("Iona.mpcharacter"))
let made = try hero.make()
var doc = made.scene
let cid = made.clipID!
var clip = doc.clips[cid]!
let rig = doc.skeletons[made.skeletonID]!
let human = try HumanBones(rig)
let bind = rig.restWorldMatrices()
print("Studio", clip.startFrame, clip.endFrame, clip.fps, clip.tracks.count, human.forward)
let ratio = Double(end * clip.fps) / Double(fps * clip.endFrame)
for i in clip.tracks.indices {
    for j in clip.tracks[i].keyframes.indices {
        let t = clip.tracks[i].keyframes[j].tick
        clip.tracks[i].keyframes[j].tick = Int64((Double(t) * ratio).rounded())
    }
}
clip.name = "Saltwind"
clip.fps = fps
clip.endFrame = end
clip.terminalKeyFrame = nil
doc.clips[cid] = clip
func group(_ name: String) -> CollectionID {
    let g = CollectionNode(name: name, parentID: doc.rootCollectionID)
    doc.collections[g.id] = g
    doc.collections[doc.rootCollectionID]!.childCollectionIDs.append(g.id)
    return g.id
}
let unit = group("01   •   Camera & sunlight")
let silk = group("02   •   Wind studies")
let coast = group("03   •   Headland")
let sea = group("04   •   Tidal reach")
@discardableResult func item(_ name: String, _ g: CollectionID, _ kind: ObjectKind, _ t: Transform = .identity)
    -> ObjectID
{
    let o = SceneObject(id: ObjectID(), name: name, collectionID: g, transform: t, kind: kind)
    doc.objects[o.id] = o
    doc.objectOrder.append(o.id)
    doc.collections[g]!.objectIDs.append(o.id)
    return o.id
}
func material(_ name: String, _ color: V, _ rough: Double = 0.83, _ glow: V = .zero, _ metal: Double = 0)
    -> MaterialID
{
    let m = MaterialResource(
        name: name, baseColorFactor: SIMD4(color, 1), metallicFactor: metal, roughnessFactor: rough,
        emissiveFactor: glow, doubleSided: true)
    doc.materials[m.id] = m
    return m.id
}
struct Geo {
    var p = [V](), indices = [UInt32](), slots = [UInt32]()
    mutating func tri(_ a: Int, _ b: Int, _ c: Int, _ m: Int = 0) {
        indices += [UInt32(a), UInt32(b), UInt32(c)]
        slots.append(UInt32(m))
    }
    mutating func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ m: Int = 0) {
        tri(a, b, c, m)
        tri(a, c, d, m)
    }
    func add(_ name: String, _ g: CollectionID, _ mats: [MaterialID], _ frames: [[V]] = [], _ rate: Double = 12)
        throws
    {
        var mesh = try MeshHandle.buildFromRaw(
            positions: p, faceCornerCounts: Array(repeating: UInt32(3), count: slots.count),
            faceVertexIndices: indices, faceMaterialSlots: slots
        ).get().mesh
        if g == silk { mesh = try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), smooth: true).get().mesh }
        doc.meshes[mesh.meshID] = mesh
        let o = item(name, g, .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: mats)))
        if !frames.isEmpty {
            doc.meshCaches[o] = MeshCache(
                motion: try MeshMotion(mesh: mesh, fps: rate, startFrame: 0, frames: frames), name: name)
        }
    }
}
func camera(_ f: Int) -> Transform {
    let t = Double(f) / Double(end)
    let u = t * 0.29 + ease(t) * 0.71
    let angle = 0.96 - 1.09 * u
    let d = 2.45 + 5.15 * u
    let target = V(-sin(angle), 0, cos(angle)) * d * (0.053 + 0.077 * u) + V(0, 1.39 - 0.45 * u, 0)
    return CameraMath.cameraWorldTransform(
        eye: target + V(-cos(angle) * d, 0.112 + 0.23 * sin(pi * u) + 0.124 * u, -sin(angle) * d), target: target)
}
let cam = item(
    "Westward   /   40 mm", unit,
    .camera(CameraData(projection: .perspective(focalLengthMM: 40), nearClip: 0.04, farClip: 1000)), camera(0))
func tick(_ f: Int) -> Int64 { TimeClock.frameToTicks(frame: f, fps: fps) }
clip.tracks.append(
    AnimationTrack(
        target: .objectTranslation(cam),
        keyframes: (0...end).map { Keyframe(tick: tick($0), value: .vec3(camera($0).translation)) }))
clip.tracks.append(
    AnimationTrack(
        target: .objectRotation(cam),
        keyframes: (0...end).map { Keyframe(tick: tick($0), value: .quat(camera($0).rotation)) }))
doc.clips[cid] = clip
doc.renderSettings.activeCameraID = cam
doc.renderSettings.activeClipID = cid
doc.renderSettings.width = 1920
doc.renderSettings.height = 816
doc.renderSettings.samplesPerPixel = 4
func light(_ name: String, _ dir: V, _ c: V, _ power: Double, _ shade: Bool = false) {
    item(
        name, unit, .light(LightData(kind: .directional, color: c, intensity: power, castsShadows: shade)),
        CameraMath.cameraWorldTransform(eye: dir * 10, target: .zero))
}
light("Last light", [1, 0.141, 0.19], [1, 0.57, 0.32], 5.05, true)
light("Sky rim", [0.92, 0.85, 0.29], [1, 0.54, 0.21], 1.17)
light("Ocean bounce", [-0.41, 0.74, 0.4], [0.53, 0.67, 1], 1.22)
doc.environment = EnvironmentSettings(preset: .sunset, ambientIntensity: 0.52)
