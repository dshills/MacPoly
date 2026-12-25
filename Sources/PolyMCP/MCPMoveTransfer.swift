import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange

/// Any move on any skeleton in one call: from another armature of the project, or from a file with recorded motion.
extension MCPToolRegistry {
    static let moveTransferSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "move_transfer",
            description: "Bring a move from one armature to another, or from a motion file (BVH, FBX, GLB, USD) or a video of one person (MP4, MOV), in one call and one undo step. Works across other proportions, other bone names and another rest pose. "
                + "Planted feet stay planted, hands and head keep their direction, a two-handed grip holds, and the pace suits the new legs. "
                + "The reply lists which bone follows which, the speed in meters per second at which the game has to move the character, and what a motion check finds. "
                + "If a bone was matched wrongly, call again with 'matches' and 'replace'. Set 'dryRun' to see the matches without changing anything.",
            inputSchema: S.object(properties: [
                "to": S.string("Name or UUID of the armature that gets the move, or of the mesh that follows it."),
                "clip": S.string("Name or UUID of the move. Needed when the source has more than one."),
                "from": S.string("Name or UUID of the armature that has the move, or of its mesh. Can be left out when only one armature is moved by 'clip'."),
                "path": S.string("Motion file to use instead of 'from': .bvh, .fbx, .glb, .gltf, .usd, .usda, .usdc or .usdz. Its figure is not added to the project. Or a video: .mp4, .mov or .m4v of up to 60 seconds, with one person, the whole body in view and a camera that stands still. It is read on this Mac only, about as long as a few times its length. Video is a trial: look at the result."),
                "matches": S.array(items: S.object(properties: ["bone": S.string("Bone of the armature that gets the move."), "follows": S.string("Bone of the source that drives it. Leave out so that the bone stays still.")], required: ["bone"]),
                                   description: "Corrections. All other bones are matched by name and by the shape of the skeleton."),
                "tempo": S.string("natural lets short legs take quicker steps, as gravity has it. recorded keeps every moment at its time. Default natural.", enumValues: MotionTransferSettings.Tempo.allCases.map(\.rawValue)),
                "travel": S.string("keep leaves the way over the ground as in the source. onTheSpot is for games that move the character themselves. overGround really walks. Default keep.", enumValues: MotionTransferSettings.Travel.allCases.map(\.rawValue)),
                "facesForward": S.boolean("Turn the move so that it begins the way the character faces. Default true."),
                "plantFeet": S.boolean("Hold standing feet to the floor. Default true."),
                "startFrame": S.integer("First frame of the source to use, or first picture of a video, from 0. Default its first."), "endFrame": S.integer("Last frame of the source to use. Default its last."),
                "loops": S.boolean("Whether the move starts again. By default the clip or its poses tell."),
                "fps": S.integer("Frames per second of the new clip. Default as in the source, up to 60."),
                "name": S.string("Name of the new clip. Default the character and the move, such as 'Friend Walk'."),
                "replace": S.boolean("Make a clip anew that already has this name. Default false."),
                "dryRun": S.boolean("Only tell how the bones match and what the result would be. Default false.")
            ], required: ["to"]))]
    }()

    func handleMoveTransfer(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if let schema = Self.moveTransferSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let snapshot = await host.readSnapshot()
        do { return try await transfer(args, snapshot) } catch let error as PolyCoreError {
            throw MCPToolError(code: "TRANSFER_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        } catch let error as ExchangeError {
            throw MCPToolError(code: "FILE_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        } catch is CancellationError {
            throw MCPToolError(code: "CANCELLED", message: "The work was cancelled. Nothing was changed.")
        }
    }

    private func transfer(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let target = try figure(try requireString("to", in: args), in: snapshot)
        var settings = MotionTransferSettings(facesForward: args["facesForward"]?.boolValue ?? true, plantsFeet: args["plantFeet"]?.boolValue ?? true, fps: args["fps"]?.intValue.map { Int(clamping: $0) })
        if let text = args["tempo"]?.stringValue { settings.tempo = try Self.pick(MotionTransferSettings.Tempo.self, text, "tempo") }
        if let text = args["travel"]?.stringValue { settings.travel = try Self.pick(MotionTransferSettings.Travel.self, text, "travel") }

        let (motion, notes) = try await source(args, target, snapshot)
        var corrections = [JointID: JointID?]()
        for entry in args["matches"]?.arrayValue ?? [] {
            let bone = try Self.bone(entry["bone"]?.stringValue ?? "", of: target)
            corrections[bone] = .some(try entry["follows"]?.stringValue.map { try Self.bone($0, of: motion.skeleton) })
        }
        let made = try snapshot.bringMove(motion, to: target.id, corrections: corrections, settings: settings, name: args["name"]?.stringValue, replaces: args["replace"]?.boolValue ?? false,
                                          cancelled: { Task.isCancelled })
        let isDry = args["dryRun"]?.boolValue ?? false
        if !isDry { _ = try await applyRigging(made.command, from: snapshot, label: "Bring \(made.clip.name)") }

        func number(_ value: Double) -> JSONValue { .double((value * 1000).rounded() / 1000) }
        let names = Dictionary(motion.skeleton.joints.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }), result = made.clip.motion
        var reply: [String: JSONValue] = [
            "changed": .bool(!isDry), "skeleton": .string(target.name), "clip": .string(made.clip.name), "frames": .int(Int64(result.frames)), "fps": .int(Int64(result.fps)),
            "seconds": number(Double(result.frames) / Double(result.fps)), "loops": .bool(result.loops), "metersPerSecond": number(made.speed), "legScale": number(result.scale), "feetPlanted": .bool(result.plantsFeet),
            "matches": .array(target.joints.compactMap { bone in
                made.match.sources[bone.id].flatMap { names[$0] }.map { .object(["bone": .string(bone.name), "follows": .string($0)]) }
            }),
            "unmatched": .array(target.joints.filter { made.match.sources[$0.id] == nil }.map { .string($0.name) }),
            "ok": .bool(made.unexpected.isEmpty),
            "findings": .array(made.findings.map { finding in
                var entry: [String: JSONValue] = ["problem": .string(finding.problem.rawValue), "message": .string(finding.message), "fix": .string(finding.fix)]
                if let frame = finding.frame { entry["frame"] = .int(Int64(frame)) }
                return .object(entry)
            })
        ]
        if !isDry { reply["clipID"] = .string(made.clip.clipID.uuidString) }
        let said = notes + made.unexpected.prefix(made.unexpected.count - made.findings.count) + made.notes
        if !said.isEmpty { reply["notes"] = .array(said.map { .string($0) }) }
        reply["next"] = .string(isDry ? "Call again without dryRun to make the clip." : "Look at a few frames with render_frame.")
        return .json(.object(reply))
    }

    private func source(_ args: [String: JSONValue], _ target: SkeletonResource, _ snapshot: DocumentSnapshot) async throws -> (SkeletonMotion, [String]) {
        let wanted = args["clip"]?.stringValue, loops = args["loops"]?.boolValue
        func isWanted(_ clip: AnimationClip) -> Bool { wanted.map { $0.lowercased() == clip.name.lowercased() || $0.lowercased() == clip.id.uuidString.lowercased() } ?? true }
        func only(_ clips: [AnimationClip], _ place: String) throws -> AnimationClip {
            let found = clips.filter(isWanted)
            if found.count == 1 { return found[0] }
            let names = clips.map(\.name).joined(separator: ", ")
            if clips.isEmpty { throw MCPToolError(code: "NO_CLIPS", message: "No clip moves \(place).", suggestedAction: "Add moves with character_moves or rig_animate.") }
            throw MCPToolError(code: found.isEmpty ? "CLIP_NOT_FOUND" : "CHOOSE_A_CLIP", message: found.isEmpty ? "\(place) has no clip named '\(wanted ?? "")'." : "\(place) has more than one clip. Name one with 'clip'.", suggestedAction: "Clips: \(names).")
        }
        func range(_ clip: AnimationClip) throws -> ClosedRange<Int>? {
            guard args["startFrame"] != nil || args["endFrame"] != nil else { return nil }
            let from = args["startFrame"]?.intValue.map { Int(clamping: $0) } ?? clip.startFrame, to = args["endFrame"]?.intValue.map { Int(clamping: $0) } ?? clip.endFrame
            guard from <= to else { throw MCPToolError(code: "INVALID_SETTING", message: "startFrame has to come before endFrame. Nothing was changed.") }
            return from...to
        }
        if let path = args["path"]?.stringValue {
            guard args["from"] == nil else { throw MCPToolError(code: "INVALID_SETTING", message: "Give either 'from' or 'path'. Nothing was changed.") }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: url.path) else { throw MCPToolError(code: "FILE_NOT_FOUND", message: "No file at '\(url.path)'.") }
            if VideoFile.formats.contains(url.pathExtension.lowercased()) { return try await video(url, args) }
            let file = try MotionFile.read(url), clip = try only(file.clips, "'\(url.lastPathComponent)'")
            return (try file.motion(clip.id, frames: try range(clip), loops: loops, cancelled: { Task.isCancelled }), file.notes)
        }
        let rig: SkeletonResource
        if let from = args["from"]?.stringValue { rig = try figure(from, in: snapshot) } else {
            guard wanted != nil else { throw MCPToolError(code: "INVALID_SETTING", message: "Say which move to bring: 'clip', with 'from' or 'path'. Nothing was changed.") }
            let owners = snapshot.skeletons.values.filter { rig in rig.id != target.id && MotionCheck.clips(of: rig, in: snapshot).contains(where: isWanted) }
            guard owners.count == 1 else {
                throw MCPToolError(code: owners.isEmpty ? "CLIP_NOT_FOUND" : "CHOOSE_AN_ARMATURE", message: owners.isEmpty ? "No other armature has a clip named '\(wanted ?? "")'." : "More than one armature is moved by that clip. Name one with 'from'.",
                                   suggestedAction: "Armatures: \(snapshot.skeletons.values.map(\.name).sorted().joined(separator: ", ")).")
            }
            rig = owners[0]
        }
        guard rig.id != target.id else { throw MCPToolError(code: "INVALID_SETTING", message: "'from' and 'to' are the same armature. Nothing was changed.") }
        let clip = try only(MotionCheck.clips(of: rig, in: snapshot), "'\(rig.name)'")
        return (try SkeletonMotion(clip, of: rig.id, in: snapshot, frames: try range(clip), loops: loops, cancelled: { Task.isCancelled }), [])
    }

    private func video(_ url: URL, _ args: [String: JSONValue]) async throws -> (SkeletonMotion, [String]) {
        guard args["clip"] == nil else { throw MCPToolError(code: "INVALID_SETTING", message: "A video holds one move, so leave out 'clip'. Choose a part with startFrame and endFrame. Nothing was changed.") }
        var part: ClosedRange<Double>?
        let from = args["startFrame"]?.intValue.map { Int(clamping: $0) }, to = args["endFrame"]?.intValue.map { Int(clamping: $0) }
        if from != nil || to != nil {
            guard (from ?? 0) >= 0, (from ?? 0) < (to ?? .max) else { throw MCPToolError(code: "INVALID_SETTING", message: "startFrame has to come before endFrame. Nothing was changed.") }
            part = try await VideoFile.part(of: url, from: from, to: to)
        }
        do {
            let take = try await VideoFile.read(url, between: part, cancelled: { Task.isCancelled }), used = take.best
            var motion = try take.motion(cancelled: { Task.isCancelled }), notes = [String(format: "The person was found in %.0f %% of %d pictures. Seconds %.2f to %.2f of the video were used.", take.share * 100, take.pictures, used.lowerBound, used.upperBound)]
            if let loops = args["loops"]?.boolValue { motion.loops = loops }
            if take.others { notes.append("More than one person was seen. The move is of the one who was seen longest.") }
            if let advice = take.advice { notes.append(advice) }
            notes.append("Moves from video are a trial. Depth is estimated, and feet, hands and face are not seen.")
            return (motion, notes)
        } catch let error where !(error is CancellationError) {
            let words = VideoFile.words(for: error)
            throw MCPToolError(code: "FILE_REFUSED", message: ([words.title] + [words.detail].compactMap { $0 }).joined(separator: " ") + " Nothing was changed.")
        }
    }

    /// An armature by its own name, or by the name of a mesh that follows it.
    private func figure(_ name: String, in snapshot: DocumentSnapshot) throws -> SkeletonResource {
        let key = name.lowercased(), rigs = Set(snapshot.objects.values.filter { $0.id.uuidString.lowercased() == key || $0.name.lowercased() == key }.compactMap { $0.kind.meshData?.skinBinding?.skeletonID })
        if rigs.count == 1, let rig = snapshot.skeletons[rigs.first!], !snapshot.skeletons.values.contains(where: { $0.name.lowercased() == key }) { return rig }
        return try resolveSkeleton(name, in: snapshot)
    }

    private static func bone(_ name: String, of rig: SkeletonResource) throws -> JointID {
        let found = rig.joints.filter { $0.name == name || $0.id.uuidString.lowercased() == name.lowercased() }, loose = found.isEmpty ? rig.joints.filter { $0.name.lowercased() == name.lowercased() } : found
        guard loose.count == 1 else {
            throw MCPToolError(code: "BONE_NOT_FOUND", message: "\(loose.isEmpty ? "No bone" : "More than one bone") of '\(rig.name)' is named '\(name)'. Nothing was changed.", suggestedAction: "Bones: \(rig.joints.map(\.name).joined(separator: ", ")).")
        }
        return loose[0].id
    }

    private static func pick<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ text: String, _ setting: String) throws -> T where T.RawValue == String {
        guard let found = T.allCases.first(where: { $0.rawValue.lowercased() == text.lowercased() }) else {
            throw MCPToolError(code: "INVALID_SETTING", message: "'\(text)' is not a choice for \(setting). Use \(T.allCases.map(\.rawValue).joined(separator: ", ")). Nothing was changed.")
        }
        return found
    }
}
