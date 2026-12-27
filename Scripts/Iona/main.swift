// Native camera and lighting fixture. All lengths are metres.
import Foundation
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
import simd

typealias V = SIMD3<Double>
let env = ProcessInfo.processInfo.environment
let dir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
if env["MOVIE"] != nil {
    let opened = try PackageReader().read(at: dir.appendingPathComponent("Iona.macpoly")).snapshot
    guard let cam = opened.renderSettings.activeCameraID, let id = opened.renderSettings.activeClipID,
        opened.objects[cam]?.name == "05   Arc", opened.clips[id]?.fps == 30,
        let device = MTLCreateSystemDefaultDevice()
    else { fatalError("Missing arc or Metal device") }
    let folder = URL(fileURLWithPath: CommandLine.arguments[2])
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let evaluator = SceneEvaluator()
    let tracer = try MetalPathTracer(device: device)
    let w = Int(env["WIDTH"] ?? "576")!
    let samples = Int(env["SAMPLES"] ?? "24")!
    for f in 0..<120 {
        let packet = evaluator.evaluate(snapshot: opened, frame: f, quality: .full, aspectRatio: 0.8)
        precondition(!packet.hasBlockingErrors && packet.activeCamera.objectID == cam)
        let film = try tracer.renderFrame(
            packet: packet, width: w, height: w * 5 / 4,
            settings: .init(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: true))
        try film.pngData.write(to: folder.appendingPathComponent(String(format: "%03d.png", f)))
        print(f, packet.diagnostics.map(\.code))
        fflush(stdout)
    }
    exit(0)
}
var recipe = try StudioCharacter.read(Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
recipe.wearsHair = false
let original = env["STOCK"] != nil
recipe.detail = .high
if !original {
    recipe.portraitStudy = true
    recipe[contour: true].cheek = 0.125
    recipe[contour: true].cheekDepth = 0.09
    recipe[contour: false].cheek = 0.08
    for (frame, lid, smile) in [
        (32, 0.0, 0.08), (36, 1, 0.12), (37, 1, 0.12), (42, 0, 0.17), (61, 0, 0.31), (80, 0, 0.49), (93, 0, 0.455),
        (119, 0, 0.08),
    ] {
        var p = recipe.baseFacePose
        p.lidL = lid
        p.lidR = lid
        p.smileL = smile
        p.smileR = max(0.06, smile * 0.885)
        p.browL = (smile - 0.06) * 0.38
        p.browR = (smile - 0.06) * 0.21
        try recipe.editFace(.add(p), frame: frame, last: 143)
    }
}
let saved = try recipe.encoded()
try saved.write(to: file("Iona.mpcharacter"))
let checked = try StudioCharacter.read(Data(contentsOf: file("Iona.mpcharacter")))
precondition(checked == recipe)
let made = try checked.make()
var scene = made.scene
let body = made.bodyID
let data = scene.objects[body]!.kind.meshData!
let id = data.meshID
let mesh = scene.meshes[id]!
let rig = scene.skeletons[made.skeletonID]!
let skull = try HumanBones(rig).head
let cid = made.clipID!
var clip = scene.clips[cid]!
let u = recipe.height * recipe.head
let origin = V(0, recipe.height - u, 0)

print("Actor", mesh.vertices.count, clip.fps, clip.endFrame)
func head(_ f: Int) throws -> simd_double4x4 {
    let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: cid, frame: f)
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
    return solved.jointWorldMatrices[skull]! * rig.restWorldMatrices()[skull]!.inverse
}
let zero = try head(0)
let target = zero.transformPoint(origin + V(0, 0.462, 0.078) * u)
func view(_ angle: Double, _ distance: Double = 0.70) -> Transform {
    let t = angle * .pi / 180
    let ray = zero.transformDirection(V(sin(t), 0.015, cos(t)))
    return CameraMath.cameraWorldTransform(
        eye: target + ray * distance, target: target, up: zero.transformDirection([0, 1, 0]))
}
@discardableResult func add(_ name: String, _ kind: ObjectKind, _ tr: Transform) -> ObjectID {
    let g = scene.rootCollectionID
    let obj = SceneObject(name: name, collectionID: g, transform: tr, kind: kind)
    scene.objects[obj.id] = obj
    scene.objectOrder.append(obj.id)
    scene.collections[g]!.objectIDs.append(obj.id)
    return obj.id
}
func camera(_ name: String, _ angle: Double) -> ObjectID {
    add(
        name, .camera(.init(projection: .perspective(focalLengthMM: 85), nearClip: 0.01, farClip: 100)),
        view(angle))
}
let front = camera("01   Face", 0)
let turn = camera("02   Three quarter", 38)
let side = camera("03   Profile", 90)
func lamp(_ name: String, _ position: V, _ size: SIMD2<Double>, _ color: V, _ power: Double) {
    let point = target + zero.transformDirection(position)
    add(
        name, .light(.init(kind: .area(width: size.x, height: size.y), color: color, intensity: power)),
        CameraMath.cameraWorldTransform(eye: point, target: target))
}
lamp("Catch", [-0.21, 0.25, 0.67], [0.055, 0.047], [0.92, 0.98, 1], 0.55)
lamp("Window", [0.43, 0.41, 0.64], [0.42, 0.65], [1.0, 0.94, 0.90], 3.98)
lamp("Bounce", [-0.48, 0.12, 0.43], [0.58, 0.64], [0.79, 0.88, 1], 1.24)
lamp("Edge", [-0.31, 0.33, -0.38], [0.23, 0.52], [1, 0.84, 0.72], 5.3)
scene.environment = .init(backgroundColor: [0.017, 0.023, 0.036], ambientIntensity: 0.16)
scene.realisticSurfaces = true
scene.renderSettings.activeClipID = cid
scene.renderSettings.activeCameraID = turn
scene.renderSettings.width = 800
scene.renderSettings.height = 1000
scene.renderSettings.samplesPerPixel = 4
func portraitCamera(_ f: Int, _ angle: Double, _ radius: Double, _ center: Double) throws -> Transform {
    let axis = try head(f)
    let point = axis.transformPoint(origin + V(0, center, 0.318) * u)
    let a = angle * .pi / 180
    return CameraMath.cameraWorldTransform(
        eye: point + axis.transformDirection([sin(a) * radius, -0.009, cos(a) * radius]),
        target: point, up: zero.transformDirection([0, 1, 0]))
}
let detail = add(
    "04   Eyes", .camera(.init(projection: .perspective(focalLengthMM: 85), nearClip: 0.01, farClip: 100)),
    try portraitCamera(0, -23, 0.354, 0.391))
let crop = add(
    "06   Study", .camera(.init(projection: .perspective(focalLengthMM: 85), nearClip: 0.01, farClip: 100)),
    try portraitCamera(0, -19, 0.302, 0.39))
let orbit = camera("05   Arc", -38)
var angles = [Transform]()
for f in 0...119 {
    let t = Double(f) / 119
    let a = -42 + 85 * t * t * (3 - 2 * t)
    angles.append(try portraitCamera(f, a, 0.404 - 0.069 * pow(sin(.pi * t), 2), 0.395))
}
scene.objects[orbit]!.transform = angles[0]
let translate = angles.enumerated().map {
    Keyframe(tick: TimeClock.frameToTicks(frame: $0.offset, fps: clip.fps), value: .vec3($0.element.translation))
}
let rotate = angles.enumerated().map {
    Keyframe(tick: TimeClock.frameToTicks(frame: $0.offset, fps: clip.fps), value: .quat($0.element.rotation))
}
clip.tracks.append(AnimationTrack(target: .objectTranslation(orbit), keyframes: translate))
clip.tracks.append(AnimationTrack(target: .objectRotation(orbit), keyframes: rotate))
scene.clips[cid] = clip
scene.renderSettings.activeCameraID = orbit
let url = file("Iona.macpoly")
_ = try PackageWriter().write(snapshot: scene, to: url)
let readback = try PackageReader().read(at: url)
let restored = readback.snapshot
precondition(restored.clips[cid] == clip && restored.renderSettings.activeCameraID == orbit)
precondition(restored.meshes[id]?.vertexCount == mesh.vertexCount)
let srcHash = scene.semanticHash()
let savedHash = restored.semanticHash()
precondition(srcHash == savedHash)
print(
    "Reopened", srcHash == savedHash, "vertices", mesh.vertexCount, "joints", rig.joints.count, "materials",
    data.materialSlots.count)
fflush(stdout)
scene = restored
let center = zero.transformPoint(origin + V(0, 0.462, 0.078) * u)
let half = V(0.117, 0.14625, 0.124)
let viewport = try StudioSoftwarePreview.draw(
    scene, frame: 0, azimuth: 0, region: BoundingBox3d(min: center - half, max: center + half), width: 768,
    height: 960)
let destination = CGImageDestinationCreateWithURL(file("Viewport.png") as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(destination, viewport, nil)
precondition(CGImageDestinationFinalize(destination))
let eval = SceneEvaluator()
guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
let tracer = try MetalPathTracer(device: device)
let w = Int(env["WIDTH"] ?? "352")!
let h = w * 5 / 4
let samples = Int(env["SAMPLES"] ?? "12")!
func shot(_ snapshot: DocumentSnapshot, _ camera: ObjectID, _ f: Int, _ name: String) throws {
    let t = Date()
    var d = snapshot
    d.renderSettings.activeCameraID = camera
    let packet = eval.evaluate(snapshot: d, frame: f, quality: .full, aspectRatio: 0.8)
    guard !packet.hasBlockingErrors, packet.activeCamera.objectID == camera else {
        fatalError("\(packet.diagnostics)")
    }
    let image = try tracer.renderFrame(
        packet: packet, width: w, height: h,
        settings: .init(samplesPerPixel: samples, maxBounces: 3, enableDenoiser: true))
    try image.pngData.write(to: file("\(name).png"))
    print(name, Date().timeIntervalSince(t), packet.diagnostics.map(\.code))
    fflush(stdout)
}
for (i, c) in [front, turn, side, detail].enumerated() {
    try shot(scene, c, 0, ["Front", "Turn", "Side", "Detail"][i])
}
if !original {
    try shot(scene, crop, 0, "Study")
    for f in [36, 78] { try shot(scene, orbit, f, "Moment-\(f)") }
}
var clay = scene
for k in data.materialSlots.compactMap({ $0 }) {
    let m = clay.materials[k]!
    if m.baseColorFactor.w > 0 {
        clay.materials[k] = MaterialResource(
            id: k, name: m.name, baseColorFactor: [0.41, 0.36, 0.32, 1], roughnessFactor: 0.74)
    }
}
for (i, c) in [front, turn, side].enumerated() {
    try shot(clay, c, 0, ["ClayFront", "ClayTurn", "ClaySide"][i])
}
