import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

private typealias V = SIMD3<Double>
private struct Failure: Error { let reason: String }
private func check(_ ok: Bool, _ reason: String) throws {
    if !ok { throw Failure(reason: reason) }
}

private struct Sample {
    let wrist: simd_double4x4
    let heads: [String: V]
}

private func sample(_ scene: DocumentSnapshot, frame: Int, deform: Bool = false) throws -> Sample {
    guard let clip = scene.clips.values.first(where: { $0.name == "Mira Wave" }),
          let rig = scene.skeletons.values.first,
          let hand = rig.joints.first(where: { $0.name == "Hand.R" }) else { throw Failure(reason: "Wave rig") }
    let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame))
    try check(!result.hasErrors, "Animation diagnostics")
    let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: result.pose)
    let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: result.pose, objectWorldMatrices: world, curves: scene.rigCurves)
    guard let wrist = solved.jointWorldMatrices[hand.id], solved.failure == nil else { throw Failure(reason: "Wrist solve") }
    if deform {
        var skins = 0
        for object in scene.objects.values {
            guard let data = object.kind.meshData, let skin = data.skinBinding, let mesh = scene.meshes[data.meshID],
                  let matrix = world[object.id] else { continue }
            let posed = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix, shapeKeys: data.shapeKeys,
                skinBinding: skin, evaluatedSkeleton: solved, pose: result.pose, skeleton: rig)
            try check(!posed.vertices.isEmpty, "Empty skin")
            skins += 1
        }
        try check(skins == 3, "Missing skin")
    }
    var heads = [String: V]()
    for joint in rig.joints {
        guard let m = solved.jointWorldMatrices[joint.id] else { throw Failure(reason: "Joint") }
        heads[joint.name] = m.transformPoint(.zero)
    }
    try check(heads.count == 57, "Joint identity")
    return Sample(wrist: wrist, heads: heads)
}

@main enum Workflow {
    static func main() {
        do { try run(URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)) }
        catch { print("FAIL", error); exit(1) }
    }

    private static func run(_ root: URL) throws {
        var stages = [[String: Any]]()
        func timed<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
            let start = ProcessInfo.processInfo.systemUptime
            let result = try work()
            let seconds = ProcessInfo.processInfo.systemUptime - start
            stages.append(["name": name, "seconds": seconds])
            print(name, seconds)
            return result
        }
        func file(_ name: String) -> URL { root.appendingPathComponent(name) }
        // Disposable public preset used by challenge_character.swift. Preparation
        // and reference export are excluded from the artist workflow.
        var figure = StudioCharacter(.mira)
        figure.height = 1.79
        figure.outfit = .pleated
        figure.motion = .wave
        figure.teeth = true
        figure.jaw = 0.35
        let graph = try figure.make()
        _ = try PackageWriter().write(snapshot: graph.scene, to: file("Source.macpoly"))
        let source = try timed("Open project") { try PackageReader().read(at: file("Source.macpoly")).snapshot }
        let original = source.semanticHash()
        guard original == graph.scene.semanticHash(), source.clips.count == 2,
              let wave = source.clips.values.first(where: { $0.name == "Mira Wave" }),
              wave.fps == 30, wave.startFrame == 0, (wave.terminalKeyFrame ?? wave.endFrame) == 80,
              let rig = source.skeletons.values.first, let hand = rig.joints.first(where: { $0.name == "Hand.R" }),
              let track = wave.tracks.first(where: { $0.target == .jointRotation(rig.id, hand.id) })
        else { throw Failure(reason: "Wrong public Mira project or motion") }
        let history = TransactionHistory(initialSnapshot: source)
        let edit = try timed("Turn wrist over nine Wave keys") {
            var keys = track
            for frame in 36...44 {
                let current = try sample(source, frame: frame)
                let axis = current.wrist.inverse * SIMD4<Double>(0, 1, 0, 0)
                guard let i = keys.keyframes.firstIndex(where: { $0.tick == wave.tick(atFrame: frame) }),
                      case .quat(let q) = keys.keyframes[i].value else { throw Failure(reason: "Missing wrist key") }
                let turn = Quatd(axis: [axis.x, axis.y, axis.z], angleDegrees: Double(20 - 4 * abs(frame - 40)))
                keys.keyframes[i].value = .quat(q * turn)
            }
            try check(history.commit(command: .setMotionKeys(clipID: wave.id, tracks: [keys])).isCommitted, "Edit refused")
            return keys
        }
        let edited = history.currentSnapshot.semanticHash()
        try check(edited != original && history.undoCount == 1, "Empty edit")
        guard case .failed(.keyframeCollision) = history.commit(command: .insertKeyframe(clipID: wave.id, target: edit.target,
            keyframe: edit.keyframes[0], replaceExisting: false)) else { throw Failure(reason: "Collision accepted") }
        try check(history.currentSnapshot.semanticHash() == edited && history.undoCount == 1, "Rejected edit mutated scene")
        _ = try timed("Undo wrist edit") { try history.undo().get() }
        try check(history.currentSnapshot.semanticHash() == original, "Undo")
        _ = try timed("Redo wrist edit") { try history.redo().get() }
        try check(history.currentSnapshot.semanticHash() == edited, "Redo")
        let order = [0, 40, 80, 36, 44, 20, 60, 37, 43, 38, 42, 39, 41]
        let sought = try timed("Seek 13 poses with skinning") {
            try order.map { try sample(history.currentSnapshot, frame: $0, deform: true) }
        }
        _ = try timed("Save edited project") {
            try PackageWriter().write(snapshot: history.currentSnapshot, to: file("Edited.macpoly"))
        }
        let saved = try timed("Reopen edited project") { try PackageReader().read(at: file("Edited.macpoly")).snapshot }
        try check(saved.semanticHash() == edited, "Reopen")
        let exported = try timed("Deliver GLB with native reimport audit") {
            let result = try StudioDelivery.export(saved, bodyID: graph.bodyID)
            try result.data.write(to: file("Edited.glb"), options: .withoutOverwriting)
            return result
        }
        let baseline = try StudioDelivery.export(source, bodyID: graph.bodyID)
        try baseline.data.write(to: file("Source.glb"), options: .withoutOverwriting)
        try check(try PackageReader().read(at: file("Source.macpoly")).snapshot.semanticHash() == original, "Original changed")
        var worst = 0.0, moved = 0.0
        var heads = [[String: [Double]]]()
        var fingers = Set<JointID>([hand.id])
        for _ in rig.joints {
            for joint in rig.joints where joint.parentJointID.map(fingers.contains) == true { fingers.insert(joint.id) }
        }
        for (f, sampleBeforeSave) in zip(order, sought) {
            let before = try sample(source, frame: f), after = try sample(saved, frame: f)
            try check(sampleBeforeSave.heads == after.heads, "Seek changed on reopen")
            let pivot = before.heads["Hand.R"]!
            let theta = Double(max(0, 20 - 4 * abs(f - 40))) * Double.pi / 180
            for joint in rig.joints {
                let a = before.heads[joint.name]!, b = after.heads[joint.name]!
                let r = a - pivot
                let spun = pivot + V(cos(theta)*r.x + sin(theta)*r.z, r.y, cos(theta)*r.z - sin(theta)*r.x)
                let expected = fingers.contains(joint.id) ? spun : a
                let error = simd_distance(expected, b) * 1000
                try check(error.isFinite && error <= 0.1, "Joint \(joint.name) error at \(f) = \(error) mm")
                worst = max(error, worst)
            }
            if f == 40 { moved = simd_distance(before.heads["Fingertips.R"]!, after.heads["Fingertips.R"]!) * 1000 }
            heads.append(after.heads.mapValues { [$0.x, $0.y, $0.z] })
        }
        try check(moved > 1, "Unedited control indistinguishable")
        let checks: [String: Any] = ["duplicateKeyRejected": true, "undoRedo": true, "sourcePreserved": true,
            "reopenSemanticHash": true, "peakFingertipChangeMM": moved, "maxAnalyticErrorMM": worst,
            "jointChecks": order.count * 57, "waveDurationSeconds": 80.0 / 30.0, "deliveryBytes": exported.data.count]
        let report: [String: Any] = ["project": "Mira Wave", "task": "Turn the right wrist up to 20 degrees, frame 40",
            "stages": stages, "checks": checks, "nativeDeliveryReport": exported.report,
            "limitations": ["Automated wall time excludes preparation, startup and correctness checks outside each named stage.",
                "The public preset is generated locally. Seeks solve the rig and deform three skins without drawing a viewport.",
                "Thirteen integer poses only. No subframe contact, UI latency or interactive artist time."]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: file("native.json"))
        try JSONSerialization.data(withJSONObject: ["frames": order, "heads": heads]).write(to: file("poses.json"))
    }
}
