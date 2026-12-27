import Foundation
import PolyCore
import PolyEvaluation
import simd

/// A skin deforms the coarse body before subdivision. glTF and FBX would
/// need weights on the new points and would apply the operations backwards.
/// For short takes with fixed topology, sample the surface into morphs instead.
enum SmoothMotion {
    static let loss = "Subdivided characters use one animated shape per pose. The motion plays at the clip rate, but the original editable bones and facial controls are omitted."

    /// Skip only stages that leave the render cage untouched. A real modifier
    /// before subdivision still rules out this bake.
    private static func startsWithSubdivision(_ modifiers: [ModifierSpec]) -> Bool {
        for modifier in modifiers where modifier.enabled && modifier.hiddenIn?.contains(.finalRender) != true {
            guard modifier.reach == nil, case let .subdivide(levels, _, _, _) = modifier.kind else { return false }
            if levels != 0 { return levels > 0 }
        }
        return false
    }

    static func prepare(_ source: DocumentSnapshot, ids: Set<ObjectID>) throws -> (scene: DocumentSnapshot, names: [String]) {
        guard source.clips.count == 1, var clip = source.clips.values.first else { return (source, []) }
        let end = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)
        let (span, overflow) = end.subtractingReportingOverflow(clip.startFrame)
        guard !overflow, span > 0, end < Int.max else { return (source, []) }
        var scene = source, names = [String](), remaining = 2_000_000
        let evaluator = SceneEvaluator()
        for id in source.objectOrder where ids.contains(id) && source.effectiveRenderVisible(objectID: id) {
            guard let object = source.objects[id], var body = object.kind.meshData,
                  let skin = body.skinBinding, let skeleton = source.skeletons[skin.skeletonID],
                  let original = source.meshes[body.meshID], body.geometryGraph == nil,
                  startsWithSubdivision(body.modifiers),
                  skin.weightReport(mesh: original, skeleton: skeleton).isValid else { continue }
            guard span <= 120 else {
                throw ExchangeError.invalidInput("For ‘\(object.name)’, export up to 121 frames of smoothed motion, a single pose, or use USD.")
            }
            func surface(_ frame: Int) throws -> MeshHandle {
                try Task.checkCancellation()
                let packet = evaluator.evaluate(snapshot: source, clipID: clip.id, frame: frame, quality: .full)
                let instances = packet.instances.filter { $0.objectID == id }
                guard !packet.hasBlockingErrors, instances.count == 1, let item = instances.first,
                      let mesh = packet.meshes[item.contentKey]?.meshHandle else {
                    throw ExchangeError.invalidInput("Could not smooth ‘\(object.name)’ at frame \(frame).")
                }
                return mesh
            }
            let base = try surface(clip.startFrame)
            guard base.vertexCount <= remaining / span else {
                throw ExchangeError.invalidInput("Smoothed poses exceed two million point samples. Shorten the clip, reduce subdivision, or use USD.")
            }
            remaining -= base.vertexCount * span
            body.shapeKeys = []
            body.faceControls = []
            body.blinking = nil
            clip.tracks.removeAll {
                if case .shapeKeyWeight(let owner, _) = $0.target { return owner == id }
                return false
            }
            let rest = withExtendedLifetime(base) { base.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) } }
            for frame in (clip.startFrame + 1)...end {
                let mesh = try surface(frame)
                defer { withExtendedLifetime(mesh) {} }
                guard mesh.vertexCount == rest.count, mesh.faceCount == base.faceCount,
                      mesh.faces.elementsEqual(base.faces, by: { $0.cornerCount == $1.cornerCount && $0.materialSlot == $1.materialSlot }),
                      mesh.corners.elementsEqual(base.corners, by: { $0.vertexID == $1.vertexID }),
                      mesh.vertices.elementsEqual(rest, by: { $0.id == $1.0 }) else {
                    throw ExchangeError.invalidInput("‘\(object.name)’ changes topology at frame \(frame). Export a single pose or use Alembic.")
                }
                var offsets = [UInt64: SIMD3<Double>]()
                for (i, vertex) in mesh.vertices.enumerated() {
                    let point = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                    if point != rest[i].1 { offsets[vertex.id] = point - rest[i].1 }
                }
                guard !offsets.isEmpty else { continue }
                let shape = ShapeKey(name: "Pose \(frame)", vertexDeltas: offsets)
                body.shapeKeys.append(shape)
                let keys = (frame - 1...min(end, frame + 1)).map { time in
                    Keyframe(tick: clip.tick(atFrame: time), value: .scalar(frame == time ? 1 : 0), interpolation: .linear)
                }
                clip.tracks.append(.init(target: .shapeKeyWeight(id, shape.id), keyframes: keys))
            }
            body.skinBinding = nil
            body.modifiers = []
            body.vertexGroups = []
            body.meshID = MeshID()
            scene.meshes[body.meshID] = base.clone(withNewID: body.meshID)
            scene.objects[id]?.kind = .mesh(body)
            names.append(object.name)
        }
        scene.clips[clip.id] = clip
        return (scene, names)
    }
}
