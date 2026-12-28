import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

// Add the exact stills and the forward camera pass without resampling the
// character. The review movie uses every second frame and reverses for its loop.
typealias V = SIMD3<Double>
let center = V(0, 1.565, 0)
func eye(_ angle: Double) -> V {
    center + V(-sin(angle), 0.11, cos(angle)) * 0.784
}
func orbit(_ frame: Int) -> Double {
    -0.29 + 1.72 * (0.5 - 0.5 * cos(Double(frame - 24) / 44 * .pi))
}
func pose(_ angle: Double) -> Transform {
    CameraMath.cameraWorldTransform(eye: eye(angle), target: center, up: V(0, 1, 0))
}

func run() throws {
    let args = CommandLine.arguments
    guard args.count == 3, !FileManager.default.fileExists(atPath: args[2]) else {
        throw PolyCoreError.invalidOperation("Pass a strand project and a new output path.")
    }
    let output = URL(fileURLWithPath: args[2])
    let input = try PackageReader().read(at: URL(fileURLWithPath: args[1])).snapshot
    guard let clipID = input.renderSettings.activeClipID, var take = input.clips[clipID],
        take.startFrame <= 24, take.endFrame >= 68,
        let host = input.objects.values.first(where: { $0.name == "01   Strand hair" }),
        input.grooms[host.id] != nil, !input.objects.values.contains(where: { $0.name == "09   Strand orbit" })
    else { throw PolyCoreError.invalidOperation("Expected an animated strand study without the review cameras.") }
    var scene = input
    let camera = CameraData(projection: .perspective(focalLengthMM: 86), nearClip: 0.01, farClip: 100)
    func add(_ name: String, _ angle: Double) -> ObjectID {
        let group = scene.rootCollectionID
        let object = SceneObject(name: name, collectionID: group, transform: pose(angle), kind: .camera(camera))
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[group]!.objectIDs.append(object.id)
        return object.id
    }
    let front = add("07   Strand front", 0)
    let side = add("08   Strand profile", 1.295)
    let turn = add("09   Strand orbit", orbit(24))
    let frames = 24...68
    let positions = frames.map {
        Keyframe(tick: TimeClock.frameToTicks(frame: $0, fps: take.fps), value: .vec3(pose(orbit($0)).translation))
    }
    let rotations = frames.map {
        Keyframe(tick: TimeClock.frameToTicks(frame: $0, fps: take.fps), value: .quat(pose(orbit($0)).rotation))
    }
    take.tracks.append(AnimationTrack(target: .objectTranslation(turn), keyframes: positions))
    take.tracks.append(AnimationTrack(target: .objectRotation(turn), keyframes: rotations))
    scene.clips[clipID] = take
    scene.renderSettings.activeCameraID = front
    scene.renderSettings.width = 864
    scene.renderSettings.height = 1080
    _ = try PackageWriter().write(snapshot: scene, to: output)
    let saved = try PackageReader().read(at: output).snapshot
    guard saved.semanticHash() == scene.semanticHash(), saved.grooms == input.grooms,
        saved.propertyAnimation == input.propertyAnimation,
        input.objects.allSatisfy({ saved.objects[$0.key] == $0.value }),
        let actor = input.objects.values.first(where: { $0.name == "Iona" }),
        StudioCranialDepth(in: saved, person: actor.id) != nil
    else { throw PolyCoreError.invalidOperation("The portrait changed during camera save.") }
    var worst = 0.0
    func check(_ transform: Transform, _ a: Double) {
        let view = CameraOverride.lookAt(eye: eye(a), target: center)
        let error = transform.matrix.inverse - view.viewMatrix
        for i in 0..<4 { worst = max(worst, simd_length(error[i])) }
    }
    check(saved.objects[front]!.transform, 0)
    check(saved.objects[side]!.transform, 1.295)
    for f in frames {
        let result = AnimationEvaluator().evaluate(snapshot: saved, clipID: clipID, frame: f)
        guard let tr = result.objectTransforms[turn] else {
            throw PolyCoreError.invalidOperation("Camera motion missing.")
        }
        check(tr, orbit(f))
    }
    guard worst < 1e-9 else { throw PolyCoreError.invalidOperation("Camera drift \(worst)") }
    print("PASS", output.lastPathComponent, take.name, take.fps, "fps. 2 stills and 45 camera poses, worst matrix error", worst)
    print("Reopened",saved.semanticHash())
}
do { try run() } catch {
    print("FAIL", error)
    exit(1)
}
