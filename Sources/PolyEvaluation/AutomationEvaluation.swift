import PolyCore
import PolyAutomation

public extension AutomationServices {
    /// Lets a client apply modifiers and match IK with the evaluator the editor uses, at the
    /// frame the MCP `modifier_apply_through` tool bakes.
    static func evaluated(images: [ImageID: ImageResource] = [:]) -> Self {
        var services = Self(bakeModifiers: { object, modifier, scene, maxTriangles in
            try ModifierStackEvaluator.applyThrough(modifierID: modifier, on: object, snapshot: scene,
                clipID: scene.renderSettings.activeClipID, frame: 0, maxTriangles: maxTriangles).mesh
        }, combineTextures: { ids, settings, scene in
            try TextureSetMaker.combine(ids, settings: settings, in: scene)
        }, bakeTextures: { pairs, settings, scene in
            try TextureSetMaker.bake(pairs, settings: settings, in: scene)
        }, matchIK: { rig, ik, weight, scene in
            try SkinningEvaluator.matchIK(rig, constraintID: ik, weight: weight,
                objectWorldMatrices: scene.objects.keys.reduce(into: [:]) { $0[$1] = scene.worldMatrix(objectID: $1) }, curves: scene.rigCurves)
        }, checkMotion: { rig, only, speed, scene in
            guard let armature = scene.skeletons[rig] else { return [] }
            let figure = try MotionCheck.Figure(rig, in: scene)
            return try MotionCheck.clips(of: armature, in: scene).filter { only == nil || $0.id == only }.map { clip in
                let check = try MotionCheck(clip, of: figure, in: scene, speed: speed, cancelled: { Task.isCancelled })
                var item: [String: Any] = ["clipID": clip.id.uuidString, "name": clip.name, "ok": check.findings.isEmpty, "loops": check.loops, "seconds": check.seconds, "travel": check.travel]
                item["speed"] = check.speed
                item["slide"] = check.slide
                item["flight"] = check.flight.map { ["firstFrame": $0.first, "lastFrame": $0.last, "seconds": $0.seconds, "rise": $0.rise, "gravity": $0.gravity] as [String: Any] }
                item["findings"] = check.findings.map { finding in
                    var entry: [String: Any] = ["problem": finding.problem.rawValue, "message": finding.message, "fix": finding.fix]
                    entry["frame"] = finding.frame
                    return entry
                }
                return item
            }
        }, transferMotion: { clip, source, target, options, scene in
            guard let move = scene.clips[clip], let armature = scene.skeletons[target] else { throw PolyCoreError.invalidOperation("Choose a clip and an armature.") }
            let motion = try SkeletonMotion(move, of: source, in: scene, frames: options.frames, loops: options.loops, cancelled: { Task.isCancelled })
            let made = try scene.bringMove(motion, to: target, corrections: options.corrections, settings: options.settings, name: options.name, replaces: options.replaces, cancelled: { Task.isCancelled })
            let result = made.clip.motion
            return (made.command, [
                "clipID": made.clip.clipID.uuidString, "name": made.clip.name, "frames": result.frames, "fps": result.fps, "loops": result.loops, "speed": made.speed, "feetPlanted": result.plantsFeet,
                "matches": armature.joints.compactMap { bone in made.match.sources[bone.id].map { ["boneID": bone.id.uuidString, "sourceBoneID": $0.uuidString] } },
                "findings": made.unexpected, "notes": made.notes
            ])
        }, shatter: { id, settings, scene in try Shatter.result(scene, object: id, settings: settings) }, images: images, settle: { BoneAttachmentMotion.releasing($0, in: $1, at: .first(of: $1)) },
              attachments: { try BoneAttachmentMotion.command(for: $0, in: $1) })
        services.poseHands = { try HandPosing.command(for: $0, in: $1) }
        services.swingHair = { try HairMotion.adding(to: $0, of: $1, in: $2) }
        services.settlePoses = { HairMotion.settled($0, in: $1) }
        services.footing = { try Shatter.footing(of: $0, in: $1) }
        services.budgetPoses = { $1.budgetPoses(for: $0) }
        services.reduceBones = { rig, request, scene in
            let made = try BoneReducer(rig, in: scene).reduce(request)
            var output: [String: Any] = ["before": made.before, "after": made.after, "points": made.points, "notes": made.notes, "summary": made.summary,
                                         "removed": made.gone.map { gone in
                ["boneID": gone.bone.uuidString, "name": gone.name, "heirs": gone.heirs.map { ["boneID": $0.bone.uuidString, "name": $0.name, "share": $0.share] as [String: Any] }] as [String: Any]
            }]
            output["shift"] = made.shift.map { ["most": $0.most, "usual": $0.usual, "clip": $0.clip, "frame": $0.frame, "object": $0.object] as [String: Any] }
            return (made.command, output)
        }
        services.removeLight = { ids, scene in try LightBaker.removal(ids, in: scene) }
        return services
    }
}
