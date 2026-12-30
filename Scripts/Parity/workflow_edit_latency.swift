// CPU timings only. No window, viewport drawing, Quick Render or GPU work.
import Foundation
import PolyCore
import PolyGeometry
import PolyStorage
import PolyEvaluation
import simd
#if !LIBRARY_ONLY
@testable import MacPoly
#endif

@main @MainActor
struct EditLatency {
    struct Failure: Error { let reason: String }
    static func check(_ ok: Bool, _ reason: String) throws {
        if !ok { throw Failure(reason: reason) }
    }
    static func now() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }

    static func main() {
        do { try run() } catch { print("FAIL", error); exit(1) }
    }

    static func run() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1",
              CommandLine.arguments.count == 3 else { exit(2) }
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        func load(_ name: String) throws -> DocumentSnapshot {
            var doc = try PackageReader().read(at: root.appendingPathComponent(name + ".macpoly")).snapshot
            doc.renderSettings.width = 768
            doc.renderSettings.height = 432
            doc.renderSettings.realistic = .init(samplesPerPixel: 4, maxBounces: 4, enableDenoiser: true)
            return doc
        }
        let a = try load("Source"), b = try load("Edited")
        guard let wave = b.clips.values.first(where: { $0.name == "Mira Wave" }),
              let rig = b.skeletons.values.first, let hand = rig.joints.first(where: { $0.name == "Hand.R" }),
              let tip = rig.joints.first(where: { $0.name == "Fingertips.R" }),
              let track = wave.tracks.first(where: { $0.target == .jointRotation(rig.id, hand.id) }),
              a.documentID == b.documentID, a.renderSettings.activeClipID == wave.id else { throw Failure(reason: "Wrong pair") }
        let command = DocumentCommand.setMotionKeys(clipID: wave.id, tracks: [track])
        let before = a.semanticHash(), after = b.semanticHash()
        let tick = wave.tick(atFrame: 40)
        let expected = try [a, b].map { scene in
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: wave.id, tick: tick)
            let world = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)
            let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: world, curves: scene.rigCurves)
            guard let t = solved.jointWorldMatrices[tip.id] else { throw Failure(reason: "Missing tip") }
            return t.transformPoint(.zero)
        }
        let delta = simd_distance(expected[0], expected[1]) * 1000
        try check(delta > 1 && before != after, "Control failed")
        var rows = [[String: Any]]()
        func record(_ group: String, _ i: Int, _ start: Double, _ packet: RenderPacket? = nil, edited: Bool = false) throws {
            let dt = now() - start
            var row: [String: Any] = ["group": group, "sample": i, "wallMS": dt]
            if group.hasPrefix("editor.") && packet == nil { throw Failure(reason: "Missing editor packet") }
            if let p = packet {
                let s = p.stats
                guard p.evaluatedTick == tick, !p.hasBlockingErrors, let m = p.skeletons.first?.jointWorldMatrices[tip.id] else {
                    throw Failure(reason: "Wrong packet in " + group)
                }
                try check(simd_distance(expected[edited ? 1 : 0], m.transformPoint(.zero)) < 1e-6, "Stale pose")
                row["solveMS"] = s.lastEvaluationMilliseconds
                row["deformed"] = s.deformationEvaluations
                row["deformationHits"] = s.deformationCacheHits
                row["meshHits"] = s.meshCacheHits
                row["displayHits"] = s.displayCacheHits
                row["displayBuilds"] = s.displayTriangulations
                row["queueWaitMS"] = s.queueWaitMilliseconds
                row["triangles"] = s.visibleTriangleCount
                row["serial"] = p.packetSerial
            }
            rows.append(row)
        }
        for i in 0..<5 {
            let history = TransactionHistory(initialSnapshot: a)
            _ = history.enableReports()
            var t = now()
            try check(history.commit(command: command).isCommitted, "Commit")
            try record("history.commit", i, t)
            t = now()
            _ = try history.undo().get()
            try record("history.undo", i, t)
            t = now()
            _ = try history.redo().get()
            try record("history.redo", i, t)
            try check(history.currentSnapshot.semanticHash() == after, "History result")
        }
        #if !LIBRARY_ONLY
        let editor = DocumentEditorState(initialSnapshot: a)
        defer { editor.closeEvaluation() }
        editor.currentFrame = 40
        for i in 0..<5 {
            var t = now()
            try check(editor.commit(command), "Editor rejected edit")
            try record("editor.commit", i, t, editor.currentPacket, edited: true)
            try check(editor.snapshot.semanticHash() == after, "Editor commit")
            t = now()
            editor.performUndo()
            try record("editor.undo", i, t, editor.currentPacket)
            try check(editor.snapshot.semanticHash() == before, "Editor undo")
            t = now()
            editor.performRedo()
            try record("editor.redo", i, t, editor.currentPacket, edited: true)
            try check(editor.snapshot.semanticHash() == after, "Editor redo")
            t = now()
            editor.reevaluateScene()
            try record("editor.same", i, t, editor.currentPacket, edited: true)
            editor.performUndo()
        }
        #endif
        // A cold pair gives the reference deformation for each object. Check
        // solved joints and output geometry independently of the cache counters.
        let packets = [a, b].map {
            SceneEvaluator(particles: .nearest).evaluate(snapshot: $0, clipID: wave.id, frame: 40, quality: .viewport)
        }
        func meshHash(_ packet: RenderPacket, _ id: ObjectID) throws -> String {
            guard let key = packet.instances.first(where: { $0.objectID == id })?.contentKey,
                  let mesh = packet.meshes[key] else { throw Failure(reason: "Missing instance") }
            return mesh.meshHandle.contentHashHex
        }
        let skins = a.objects.values.filter { $0.kind.meshData?.skinBinding != nil }.sorted { $0.name < $1.name }
        try check(skins.map(\.name) == ["Mira", "Mira Hair", "Mira Pleated Skirt"], "Unexpected skin set")
        var influences = [[String: Any]]()
        for object in skins {
            guard let data = object.kind.meshData, let binding = data.skinBinding, let base = a.meshes[data.meshID],
                  let location = packets[0].instances.first(where: { $0.objectID == object.id })?.worldMatrix
            else { throw Failure(reason: "Skin") }
            let split = base.corners.filter { $0.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue) != 0 }.count
            for i in 0..<5 {
                let p = packets[i % 2]
                let start = now()
                let deformed = SkinningEvaluator.deformMesh(baseMesh: base, meshWorldMatrix: location,
                    shapeKeys: data.shapeKeys, skinBinding: binding, evaluatedSkeleton: p.skeletons.first,
                    pose: p.evaluatedPose, skeleton: rig)
                try record("skin." + object.name, i, start)
                try check(deformed.vertexCount > 0, "Empty deformed mesh")
            }
            let refs = Set(binding.vertexWeights.values.flatMap { $0.shares.map { Int($0.bone) } })
            let changed = try refs.sorted().compactMap { i -> String? in
                guard rig.joints.indices.contains(i) else { throw Failure(reason: "Bone index") }
                let joint = rig.joints[i]
                guard let p = packets[0].skeletons.first?.jointWorldMatrices[joint.id],
                      let q = packets[1].skeletons.first?.jointWorldMatrices[joint.id] else { throw Failure(reason: joint.name) }
                return simd_equal(p, q) ? nil : joint.name
            }
            let equal = try meshHash(packets[0], object.id) == meshHash(packets[1], object.id)
            print(object.name, "weights", binding.vertexWeights.count, "bones", refs.count,
                  "changed bones", changed.count, "same mesh", equal, "split normals", split)
            influences.append(["skin": object.name, "weightRows": binding.vertexWeights.count, "bones": refs.count,
                               "changedBones": changed, "sameEvaluatedMesh": equal, "splitNormals": split])
        }
        // Ablations below remove skin bindings in memory. They are diagnostics,
        // never valid production frames or proposed replacements for a full solve.
        for mode in ["alternating", "identical", "staticSkin", "onlyBody", "hairAndSkirt", "onlyHair", "onlySkirt"] {
            let evaluator = SceneEvaluator(particles: .nearest)
            let docs = [a, b].map { scene in
                var copy = scene
                for object in scene.objects.values {
                    guard var data = object.kind.meshData, data.skinBinding != nil else { continue }
                    if mode == "staticSkin" || (mode == "onlyBody" && object.name != "Mira") ||
                        (mode == "hairAndSkirt" && object.name == "Mira") ||
                        (mode == "onlyHair" && object.name != "Mira Hair") ||
                        (mode == "onlySkirt" && object.name != "Mira Pleated Skirt") {
                        data.skinBinding = nil
                        copy.objects[object.id]?.kind = .mesh(data)
                    }
                }
                return copy
            }
            for i in 0...7 {
                let index = mode == "identical" ? 0 : i % 2
                let start = now()
                let packet = evaluator.evaluate(snapshot: docs[index], clipID: wave.id, frame: 40, quality: .viewport)
                if i > 0 { try record("solve." + mode, i, start, packet, edited: index == 1) }
                if mode == "alternating" && i > 5 {
                    for object in skins {
                        try check(try meshHash(packet, object.id) == meshHash(packets[index], object.id), "Stale deformation")
                    }
                }
            }
            evaluator.clearCaches()
        }
        #if LIBRARY_ONLY
        let mode = "libraries"
        #else
        let mode = "debugEditor"
        #endif
        let data: [String: Any] = ["mode": mode, "tipDeltaMM": delta, "rows": rows, "influences": influences]
        try JSONSerialization.data(withJSONObject: data, options: [.sortedKeys, .prettyPrinted])
            .write(to: URL(fileURLWithPath: CommandLine.arguments[2]), options: .withoutOverwriting)
        for key in Set(rows.map { $0["group"] as! String }).sorted() {
            let set = rows.filter { $0["group"] as? String == key }
            let med = { (label: String) -> Double in
                let values = set.compactMap { $0[label] as? Double }.sorted()
                return values.isEmpty ? 0 : values[values.count / 2]
            }
            let stats = set.first?["solveMS"] == nil ? "" : String(format: ", solve %.3f ms", med("solveMS"))
            print(key, String(format: "%.3f ms", med("wallMS")) + stats)
        }
    }
}
