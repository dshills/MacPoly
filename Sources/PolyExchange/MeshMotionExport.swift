import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Solved cloth, soft bodies and motion caches in exchange files. Rigid bodies need nothing here: their result is ordinary keys.
enum MeshMotionExport {
    /// Objects whose motion plays with `clip` and still fits their mesh, in scene order.
    static func moving(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>? = nil, clipID: ClipID?) -> [ObjectID] {
        guard !snapshot.meshMotions.isEmpty || !snapshot.meshCaches.isEmpty else { return [] }
        return snapshot.objectOrder.filter { id in
            guard ids?.contains(id) ?? true, let motion = snapshot.pointMotion(for: id, clipID: clipID)?.motion,
                  let data = snapshot.objects[id]?.kind.meshData, let mesh = snapshot.meshes[data.meshID],
                  // Sculpted levels replace the base mesh, so the scene shows no motion either.
                  snapshot.sculpts[data.meshID] == nil else { return false }
            return motion.matches(mesh)
        }
    }

    /// Names the motion that a file without point animation leaves behind. `frame` is set when one pose is written.
    static func appendLoss(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>? = nil, format: String, frame: Int? = nil, to losses: inout [ExchangeLossItem]) {
        let names = names(moving(snapshot, ids: ids, clipID: snapshot.physics?.result?.clipID), snapshot)
        guard !names.isEmpty else { return }
        losses.append(.init(code: .animation, message: frame.map { "The motion of cloth, soft bodies and motion caches is reduced to frame \($0)." }
            ?? "\(format) cannot carry the motion of cloth, soft bodies and motion caches. These objects keep their authored shape. Use USD or Alembic for the motion, or export one frame.",
            affectedEntities: names))
    }

    static func names(_ ids: [ObjectID], _ snapshot: DocumentSnapshot) -> [String] { ids.compactMap { snapshot.objects[$0]?.name }.sorted() }

    /// The scene at one frame with the solved points as its authored points, and without their motion, so nothing plays it twice.
    /// Other objects keep theirs, because geometry nodes and modifiers may read them.
    static func posed(_ snapshot: DocumentSnapshot, _ ids: [ObjectID], clip: AnimationClip, frame: Int) throws -> DocumentSnapshot {
        guard !ids.isEmpty else { return snapshot }
        var scene = snapshot
        let seconds = TimeClock.ticksToSeconds(clip.tick(atFrame: frame))
        for id in ids {
            guard let played = snapshot.pointMotion(for: id, clipID: clip.id), var data = scene.objects[id]?.kind.meshData, let mesh = snapshot.meshes[data.meshID] else { continue }
            let shared = snapshot.objects.values.contains { $0.id != id && $0.kind.meshData?.meshID == data.meshID }
            let base = shared ? mesh.clone(withNewID: MeshID()) : mesh
            scene.meshes[base.meshID] = try base.rebuildingWithPositions(played.motion.positions(at: played.place(at: seconds))).get()
            data.meshID = base.meshID
            if played.cache != nil {
                data.skinBinding = nil
                data.shapeKeys = []
                scene.meshCaches[id] = nil
            }
            scene.objects[id]?.kind = .mesh(data)
            scene.meshMotions[id] = nil
        }
        return scene
    }

    /// Text for USD time samples of one mesh.
    struct Samples {
        var points = [String](), normals = [String]()
    }

    struct Tracks {
        var samples = [ObjectID: Samples]()
        /// Too large, drawn only as placements, or with a changing number of points.
        var frozen = [ObjectID]()
        var diagnostics = [DiagnosticItem]()
    }

    /// Mesh corners times frames. The text of each takes about 60 bytes.
    @TaskLocal static var maximumPoints = 12_000_000

    /// Evaluates every frame of the motion with modifiers, skins and shape keys. `first` holds the geometry of the first frame.
    /// Text is only made for `writing`. Preflight needs just the frozen objects.
    /// Those in `everyFrame` move for another reason than solved points and are sampled over the whole clip.
    static func sample(_ snapshot: DocumentSnapshot, _ ids: [ObjectID], everyFrame: Set<ObjectID> = [], clip: AnimationClip, first: RenderPacket, evaluator: SceneEvaluator,
                       limit: Int = maximumPoints, writing: Bool) throws -> Tracks {
        var tracks = Tracks()
        guard !ids.isEmpty else { return tracks }
        func geometry(_ packet: RenderPacket) -> [ObjectID: DisplayMeshHandle] {
            Dictionary(packet.instances.compactMap { item in packet.meshes[item.contentKey].map { (item.objectID, $0.displayMesh) } },
                       uniquingKeysWith: { first, _ in first })
        }
        let rest = geometry(first), last = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)
        var ranges = [ObjectID: ClosedRange<Int>](), points = 0
        for id in ids {
            guard let mesh = rest[id], !mesh.vertices.isEmpty else { tracks.frozen.append(id); continue }
            let isWhole = everyFrame.contains(id), played = isWhole ? nil : snapshot.pointMotion(for: id, clipID: clip.id)
            guard isWhole || played != nil else { tracks.frozen.append(id); continue }
            func frame(_ seconds: Double, _ rule: FloatingPointRoundingRule) -> Int {
                let ticks = max(-1e6, min(1e6, seconds)) * Double(TimeClock.ticksPerSecond)
                return Int(clip.frame(atTick: Int64(ticks.rounded())).rounded(rule))
            }
            let span = played?.span ?? 0...0, loops = isWhole || played?.cache?.repeats == true
            let start = loops ? clip.startFrame : min(last, max(clip.startFrame, frame(span.lowerBound, .down)))
            let end = loops ? last : max(start, min(last, frame(span.upperBound, .up)))
            let (size, overflow) = (end - start + 1).multipliedReportingOverflow(by: mesh.vertices.count)
            guard !overflow, size <= limit - points else { tracks.frozen.append(id); continue }
            points += size
            ranges[id] = start...end
        }
        guard let start = ranges.values.map(\.lowerBound).min(), let end = ranges.values.map(\.upperBound).max() else { return tracks }
        for frame in start...end where ranges.values.contains(where: { $0.contains(frame) }) {
            try Task.checkCancellation()
            let packet = evaluator.evaluate(snapshot: try posed(snapshot, ids.filter { !everyFrame.contains($0) }, clip: clip, frame: frame), clipID: clip.id, frame: frame, quality: .full)
            if packet.hasBlockingErrors {
                tracks.diagnostics = packet.diagnostics.filter { $0.severity == .error }
                return tracks
            }
            let now = geometry(packet)
            for id in ids where ranges[id]?.contains(frame) == true {
                // The first frame's triangles serve all frames, so the corners must stay the same ones.
                guard let old = rest[id], let mesh = now[id], old.vertices.count == mesh.vertices.count,
                      zip(old.vertices, mesh.vertices).allSatisfy({ $0.vertexID == $1.vertexID && $0.faceID == $1.faceID }) else {
                    ranges[id] = nil
                    tracks.samples[id] = nil
                    tracks.frozen.append(id)
                    continue
                }
                guard writing else { continue }
                // The buffer belongs to the display mesh, which outlives these synchronous workers.
                nonisolated(unsafe) let corners = mesh.vertices
                tracks.samples[id, default: Samples()].points.append("\(frame): [" + USDText.list(count: corners.count) { i, text in
                    text.tuple(corners[i].position.x, corners[i].position.y, corners[i].position.z)
                } + "]")
                tracks.samples[id, default: Samples()].normals.append("\(frame): [" + USDText.list(count: corners.count) { i, text in
                    text.tuple(corners[i].normal.x, corners[i].normal.y, corners[i].normal.z)
                } + "]")
            }
        }
        return tracks
    }
}
