// Compile like workflow_mira.swift. Pass the workflow run directory and a fresh output directory.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

@main enum FrameMira {
    typealias V = SIMD3<Double>
    struct Failure: Error { let reason: String }
    static func main() throws {
        guard CommandLine.arguments.count == 3 else { throw Failure(reason: "Expected source and destination directories") }
        let input = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let source = try PackageReader().read(at: input.appendingPathComponent("Source.macpoly")).snapshot
        guard let clip = source.clips.values.first(where: { $0.name == "Mira Wave" }),
              clip.fps == 30, clip.startFrame == 0, (clip.terminalKeyFrame ?? clip.endFrame) == 80,
              let rig = source.skeletons.values.first else { throw Failure(reason: "Expected public Mira Wave") }
        // A three-quarter angle makes the turn in depth visible against the backdrop.
        let target = V(-0.18, 1.55, 0.075)
        let camera = SceneObject(name: "Wrist detail", collectionID: source.rootCollectionID,
            transform: CameraMath.cameraWorldTransform(eye: target + V(1.45, 0.08, 1.8), target: target),
            kind: .camera(CameraData(projection: .orthographic(width: 0.98))))
        func light(_ name: String, _ offset: V, _ color: V, _ power: Double) -> SceneObject {
            SceneObject(name: name, collectionID: source.rootCollectionID,
                transform: CameraMath.cameraWorldTransform(eye: target + offset, target: target),
                kind: .light(LightData(kind: .directional, color: color, intensity: power)))
        }
        let setup = [camera, light("Key", [0.5, 0.85, 1], [1, 0.91, 0.82], 2.8),
                     light("Fill", [-1, 0.15, 0.5], [0.69, 0.82, 1], 0.9),
                     light("Rim", [-0.3, 0.65, -1], [0.74, 0.9, 1], 1.6)]
        let projection = CameraMath.orthographic(width: 0.98, aspectRatio: 16.0 / 9, near: 0.01, far: 100)
        var points = [[String: Double]]()
        for name in ["Source.macpoly", "Edited.macpoly"] {
            let original = try PackageReader().read(at: input.appendingPathComponent(name)).snapshot
            guard original.rootCollectionID == source.rootCollectionID, original.clips[clip.id]?.name == clip.name,
                  original.skeletons[rig.id] != nil, original.renderSettings.activeCameraID == nil else {
                throw Failure(reason: "Mismatched pair")
            }
            var scene = original
            for item in setup {
                scene.objects[item.id] = item
                scene.objectOrder.append(item.id)
                scene.collections[item.collectionID]?.objectIDs.append(item.id)
            }
            scene.renderSettings = .init(width: 1600, height: 900, activeCameraID: camera.id, activeClipID: clip.id)
            scene.environment.choose(.studio)
            scene.environment.backgroundColor = [0.055, 0.09, 0.14]
            let url = output.appendingPathComponent(name)
            _ = try PackageWriter().write(snapshot: scene, to: url)
            var saved = try PackageReader().read(at: url).snapshot
            guard saved.semanticHash() == scene.semanticHash(), saved.renderSettings.activeClipID == clip.id,
                  saved.renderSettings.activeCameraID == camera.id else { throw Failure(reason: "Framing changed") }
            let pose = AnimationEvaluator.evaluate(snapshot: saved, clipID: clip.id, tick: clip.tick(atFrame: 40))
            let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: saved, pose: pose)
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: saved.rigCurves)
            guard solved.failure == nil, let view = worlds[camera.id]?.inverse else { throw Failure(reason: "Pose") }
            var xs = [String: Double]()
            for joint in rig.joints where ["Hand.R", "Forearm.R", "Fingertips.R", "Index 3.R", "Thumb 3.R", "Head"].contains(joint.name) {
                guard let world = solved.jointWorldMatrices[joint.id] else { throw Failure(reason: "Missing joint") }
                let p = projection * view * world.columns.3
                guard abs(p.x) < 0.95, abs(p.y) < 0.95, (0...1).contains(p.z) else { throw Failure(reason: joint.name) }
                xs[joint.name] = (1 + p.x) * 800
                print(name, joint.name, "pixels", (1 + p.x) * 800, (1 - p.y) * 450)
            }
            points.append(xs)
            for item in setup { saved.objects.removeValue(forKey: item.id) }
            saved.objectOrder = original.objectOrder
            saved.collections = original.collections
            saved.renderSettings = original.renderSettings
            saved.environment = original.environment
            guard saved.semanticHash() == original.semanticHash() else { throw Failure(reason: "Character changed") }
        }
        guard points[0].count == 6, points[1].count == 6,
              abs(points[0]["Fingertips.R"]! - points[1]["Fingertips.R"]!) > 4 else { throw Failure(reason: "No projected edit") }
        print("Wave", clip.id, "camera", camera.id, "frame 40")
    }
}
