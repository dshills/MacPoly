import Foundation
import PolyCore
import PolyEvaluation
import simd

// Times what an artist waits for on a dense skinned body: one brush dab, one step of a
// pose drag with the scene evaluation that follows it, and the weights by shape.
// Presentation by the window system is not included.
func milliseconds(_ clock: clockid_t, _ action: () throws -> Void) rethrows -> Double {
    let start = clock_gettime_nsec_np(clock)
    try action()
    return Double(clock_gettime_nsec_np(clock) - start) / 1e6
}

func report(_ name: String, _ values: [Double]) {
    let sorted = values.sorted()
    print(name, String(format: "median %.2f ms, p95 %.2f ms, worst %.2f ms, %d samples", sorted[sorted.count / 2],
                       sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))], sorted.last!, sorted.count))
}

/// A star-shaped body: a tall ellipsoid with two arms and two legs drawn out of it.
func body() throws -> MeshHandle {
    let ball = MeshHandle.uvSphere(radius: 1, segments: 448, rings: 224)
    let limbs: [(SIMD3<Double>, Double, Double)] = [([0.85, 0.35, 0], 0.55, 0.16), ([-0.85, 0.35, 0], 0.55, 0.16), ([0.25, -1, 0], 0.75, 0.2), ([-0.25, -1, 0], 0.75, 0.2)]
    let moved = ball.vertices.map { vertex -> SIMD3<Double> in
        let p = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z), way = simd_normalize(p)
        var length = 1.0
        for (axis, reach, width) in limbs { length += reach * exp(-simd_distance_squared(way, simd_normalize(axis)) / (width * width)) }
        return SIMD3(p.x * 0.45, p.y * 0.55, p.z * 0.25) * length + [0, 0.95, 0]
    }
    return try ball.rebuildingWithPositions(moved).get()
}

@MainActor func run() async throws {
    var document = DocumentSnapshot.makeDefault(name: "Rigging")
    let id = document.objectOrder.first { document.objects[$0]?.kind.meshData != nil }!, mesh = try body()
    var data = document.objects[id]!.kind.meshData!
    data.meshID = mesh.meshID
    document.meshes[mesh.meshID] = mesh
    document.objects[id]!.kind = .mesh(data)
    document.objects[id]!.transform = .identity
    let world = document.worldMatrix(objectID: id)
    print("Mesh", mesh.vertexCount, "vertices")

    let markers = try HumanRigMarkers(mesh: mesh, world: world)
    let rig = try markers.skeleton(name: "Body")
    var solved: ShapeWeights!
    let wall = try milliseconds(CLOCK_UPTIME_RAW) { solved = try HeatWeights.solve(mesh: mesh, meshWorldMatrix: world, skeleton: rig) }
    print(String(format: "Weights by shape %.0f ms, %d bones, %d unsolved", wall, rig.joints.count, solved.unsolvedVertexIDs.count))

    let clock = CLOCK_THREAD_CPUTIME_ID
    let stroke = try WeightStroke(binding: solved.binding, mesh: mesh, world: world, skeleton: rig)
    let size = simd_length(BoundingBox3d(points: stroke.nodePositions).extents), chest = rig.joints.firstIndex { $0.name == "Chest" }!
    for share in [0.05, 0.15] {
        for mode in WeightPaintBrushMode.allCases {
            var dabs = [Double]()
            for i in 0..<200 {
                let center = stroke.nodePositions[(i * 397) % stroke.nodeCount]
                dabs.append(milliseconds(clock) { stroke.dab(at: center, joint: chest, brush: .init(radius: size * share, strength: 0.5, mode: mode, mirrored: true)) })
            }
            report("Dab, \(mode.rawValue), mirrored, brush \(Int(share * 100))% of the body:", dabs)
        }
    }

    data.skinBinding = solved.binding
    document.objects[id]!.kind = .mesh(data)
    document.skeletons[rig.id] = rig
    for prepared in [false, true] {
        // The same body without anything kept from before, as after opening a scene.
        var fresh = document
        fresh.meshes[mesh.meshID] = mesh.clone()
        let evaluator = SceneEvaluator()
        let pose = evaluator.evaluate(snapshot: fresh, frame: 0).evaluatedPose
        if prepared {
            let scene = fresh, start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            await Task.detached { SceneEvaluator.prepareBending(scene, skeletonID: rig.id) }.value
            print(String(format: "Preparing away from the main thread %.0f ms", Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6))
        }
        let drag = try PoseDrag(skeleton: rig, bones: [rig.joints[chest].id], pose: pose, objects: [:])
        let history = TransactionHistory(initialSnapshot: fresh)
        _ = history.beginPreview(label: "Pose")
        _ = try history.updatePreview(command: fresh.poseCommand(drag.change(.rotate(Quatd(axis: [0, 0, 1], angleDegrees: 5))), skeletonID: rig.id, current: drag.start, label: "Pose")).get()
        report("First step, \(prepared ? "prepared" : "not prepared"), elapsed:", [milliseconds(CLOCK_UPTIME_RAW) { _ = evaluator.evaluate(snapshot: history.effectiveSnapshot, frame: 0) }])
    }
    let history = TransactionHistory(initialSnapshot: document), evaluator = SceneEvaluator()
    let packet = evaluator.evaluate(snapshot: document, frame: 0)
    for name in ["Chest", "Hand.L"] {
        let bone = rig.joints.first { $0.name == name }!.id
        let drag = try PoseDrag(skeleton: rig, bones: [bone], pose: packet.evaluatedPose, objects: packet.worldMatrices)
        _ = history.beginPreview(label: "Pose")
        var pose = [Double](), scene = [Double](), waited = [Double]()
        for i in 1...60 {
            let motion: PoseDrag.Motion = name == "Chest" ? .rotate(Quatd(axis: [0, 0, 1], angleDegrees: Double(i) * 0.5)) : .move([0, Double(i) * 0.004, 0])
            pose.append(try milliseconds(clock) {
                _ = try history.updatePreview(command: document.poseCommand(drag.change(motion), skeletonID: rig.id, current: drag.start, label: "Pose")).get()
            })
            let snapshot = history.effectiveSnapshot
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            scene.append(milliseconds(clock) { _ = evaluator.evaluate(snapshot: snapshot, frame: 0) })
            waited.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6)
        }
        // As the app does it: solved in the background, and all that the main thread does for one step is counted.
        let session = ScenePreviewSession(evaluator: evaluator)
        var followed = [Double](), late = [Double]()
        for i in 1...120 {
            let part = Double(i % 60) + 1.5
            let motion: PoseDrag.Motion = name == "Chest" ? .rotate(Quatd(axis: [0, 0, 1], angleDegrees: part * 0.5)) : .move([0, part * 0.004, 0])
            let start = clock_gettime_nsec_np(clock)
            _ = try history.updatePreview(command: document.poseCommand(drag.change(motion), skeletonID: rig.id, current: drag.start, label: "Pose")).get()
            var step = history.effectiveSnapshot
            step.revision = UInt64(1000 + i)
            let sent = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            session.follow(snapshot: step, frame: 0) { _ in late.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - sent) / 1e6) }
            try await Task.sleep(for: .milliseconds(8))
            followed.append(Double(clock_gettime_nsec_np(clock) - start) / 1e6)
        }
        session.cancel()
        let last = history.effectiveSnapshot, released = milliseconds(CLOCK_UPTIME_RAW) { _ = evaluator.evaluate(snapshot: last, frame: 0) }
        history.cancelPreview()
        report("Drag \(name), followed step, all main thread CPU:", followed)
        report("Drag \(name), from pointer to a new pose on the canvas:", late)
        report("Drag \(name), exact pose at release, elapsed:", [released])
        report("Drag \(name), pose and preview:", pose)
        report("Drag \(name), scene evaluation, main thread CPU:", scene)
        report("Drag \(name), scene evaluation, elapsed:", waited)
    }
}
try await run()
