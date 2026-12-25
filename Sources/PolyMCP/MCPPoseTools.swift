import Foundation
import PolyCore
import PolyEvaluation

/// Relaxing, pushing and carrying a pose, and key sets, for agents. The app's panels run the same code.
extension MCPToolRegistry {
    static let poseToolSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func names(_ text: String) -> JSONValue { S.array(items: S.string("Name or ID."), description: text) }
        return [
            MCPToolSchema(
                name: "rig_pose_shape",
                description: "Relax a keyed pose toward the keys around it, push it to exaggerate it, or carry it forward to later keys. One undo step.",
                inputSchema: S.object(properties: [
                    "action": S.string("relax settles the pose, push makes it stronger, carry gives later keys the pose of this frame.", enumValues: ["relax", "push", "carry"]),
                    "skeleton": S.string("Armature name or ID."),
                    "bones": names("Bones to work on. Default all."),
                    "clip": S.string("Animation name or ID. Default the active one."),
                    "frame": S.integer("Frame of the pose."),
                    "amount": S.number("relax and push: 0 changes nothing. 1 is the blend of the keys around it, or as far beyond the pose. Default 0.5."),
                    "to": S.string("carry: which later keys change. Default next_key.", enumValues: ["next_key", "all_later", "frame"]),
                    "lastFrame": S.integer("carry to frame: the last frame whose keys change."),
                    "preview": S.boolean("Say how many keys would change and change nothing. Default false.")
                ], required: ["action", "skeleton", "frame"])),
            MCPToolSchema(
                name: "key_set",
                description: "Key a chosen set of values at once, such as position only, a whole pose or a face, and keep own sets in the project. One undo step.",
                inputSchema: S.object(properties: [
                    "action": S.string("list shows the sets. key records one at a frame. save keeps an own set. remove deletes one.", enumValues: ["list", "key", "save", "remove"]),
                    "set": S.string("\(KeyChoice.readyMade.compactMap(\.word).joined(separator: ", ")), or the name of an own set. save: what the new set holds. Default selection."),
                    "name": S.string("save: the name of the own set. A set of that name is replaced."),
                    "objects": names("Objects that the set is about."),
                    "skeleton": S.string("Armature name or ID, to work on bones instead of objects."),
                    "bones": names("Bones of the armature. Default all."),
                    "clip": S.string("Animation name or ID. Default the active one."),
                    "frame": S.integer("key: the frame.")
                ], required: ["action"]))
        ]
    }()

    private func poseToolError(_ message: String, _ next: String? = nil) -> MCPToolError { MCPToolError(code: "POSE_TOOLS", message: message, suggestedAction: next) }

    /// The bones that are named, or all but those of hair and cloth that swing by themselves.
    private func chosenBones(_ args: [String: JSONValue], in rig: SkeletonResource, of scene: DocumentSnapshot, clip: ClipID?) throws -> Set<JointID> {
        guard let raw = args["bones"], !raw.isNull else { return Set(rig.joints.map(\.id)).subtracting(scene.swingingBones(of: rig.id, clipID: clip)) }
        let names = raw.arrayValue?.compactMap(\.stringValue) ?? []
        guard !names.isEmpty else { throw poseToolError("'bones' is empty.", "Name the bones, or leave 'bones' out for all of them.") }
        return try Set(names.map { try resolveJoint($0, in: rig).id })
    }

    private func frame(_ key: String, _ args: [String: JSONValue], in clip: AnimationClip) throws -> Int64 {
        guard let frame = args[key]?.intValue, (-10_000_000...10_000_000).contains(frame) else { throw poseToolError("'\(key)' is missing or out of range.", "Give '\(key)' as a whole number, such as 24.") }
        return clip.tick(atFrame: Int(frame))
    }

    func handlePoseShape(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot(), action = try requireString("action", in: args)
        guard ["relax", "push", "carry"].contains(action) else { throw poseToolError("There is no action '\(action)'.", "Use relax, push or carry.") }
        let rig = try resolveSkeleton(try requireString("skeleton", in: args), in: scene), clip = try resolveClip(args["clip"]?.stringValue, in: scene)
        let tick = try frame("frame", args, in: clip), targets = Set(scene.poseTargets(of: rig, bones: try chosenBones(args, in: rig, of: scene, clip: clip.id)))
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: tick).pose, current = scene.keyValues(of: targets, in: pose)
        let preview = args["preview"]?.boolValue ?? false
        var reply: [String: JSONValue] = ["skeletonID": .string(rig.id.uuidString), "clip": .string(clip.name)]
        let command: DocumentCommand
        do {
            if action == "carry" {
                let reach: DocumentSnapshot.PoseReach
                switch args["to"]?.stringValue ?? "next_key" {
                case "next_key": reach = .nextKey
                case "all_later": reach = .allLater
                case "frame": reach = .through(tick: try frame("lastFrame", args, in: clip))
                default: throw poseToolError("'to' is not known.", "Use next_key, all_later or frame.")
                }
                if args["to"]?.stringValue != "frame", args["lastFrame"]?.isNull == false { throw poseToolError("'lastFrame' needs 'to' as frame.", "Nothing was changed.") }
                let carry = try scene.poseCarry(clipID: clip.id, tick: tick, targets: targets, reach: reach, current: current)
                command = carry.command
                reply["keys"] = .int(Int64(carry.keys))
                reply["poses"] = .int(Int64(carry.poses))
            } else {
                let amount = args["amount"]?.doubleValue ?? 0.5
                guard (0...1).contains(amount) else { throw poseToolError("'amount' is out of range.", "Give 0 to 1.") }
                command = try scene.poseShapingCommand(clipID: clip.id, tick: tick, targets: targets, amount: action == "relax" ? -amount : amount, current: current)
                if case .batch(let keys, _) = command { reply["keys"] = .int(Int64(keys.count)) }
            }
        } catch is PoseUnchanged {
            reply["changed"] = .bool(false)
            reply["note"] = .string("This leaves the pose as it is, so nothing had to change.")
            return .json(.object(reply))
        } catch let error as PolyCoreError { throw poseToolError(error.localizedDescription, "Nothing was changed. animation_curves lists the keys there are.") }
        reply["changed"] = .bool(!preview)
        reply["revision"] = .int(Int64(preview ? scene.revision : try await applyRigging(command, from: scene, label: command.undoLabel).revision))
        return .json(.object(reply))
    }

    func handleKeySet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot(), action = try requireString("action", in: args)
        func own(_ name: String) throws -> KeySet {
            guard let set = scene.keySets.first(where: { $0.id.uuidString == name || $0.name.lowercased() == name.lowercased() }) else {
                throw poseToolError("There is no key set named '\(name)'.", "key_set with action list shows them.")
            }
            return set
        }
        func answer(_ after: DocumentSnapshot, _ more: [String: JSONValue] = [:]) -> MCPToolCallResult {
            let ready = KeyChoice.readyMade.map { JSONValue.object(["set": .string($0.word ?? ""), "records": .string($0.explanation)]) }
            let mine = after.keySets.map { JSONValue.object(["set": .string($0.name), "values": .int(Int64($0.targets.count))]) }
            return .json(.object(["revision": .int(Int64(after.revision)), "sets": .array(ready), "ownSets": .array(mine)].merging(more) { $1 }))
        }
        func save(_ command: DocumentCommand) async throws -> DocumentSnapshot { try await applyRigging(command, from: scene, label: command.undoLabel) }
        do {
            switch action {
            case "list": return answer(scene)
            case "remove": return answer(try await save(scene.keySetCommand(removing: own(try requireString("set", in: args)).id)))
            case "key", "save":
                let word = args["set"]?.stringValue ?? "selection"
                let choice = try KeyChoice.readyMade.first { $0.word == word.lowercased() || $0.title?.lowercased() == word.lowercased() } ?? .own(own(word).id)
                var selection = KeySelection()
                if let list = args["objects"], !list.isNull {
                    for name in (list.arrayValue ?? []).compactMap(\.stringValue) {
                        let id = try resolveObject(name, in: scene).id
                        if !selection.objects.contains(id) { selection.objects.append(id) }
                    }
                }
                if let name = args["skeleton"]?.stringValue {
                    guard selection.objects.isEmpty else { throw poseToolError("Both 'objects' and 'skeleton' are given.", "Give one of them. Nothing was changed.") }
                    let rig = try resolveSkeleton(name, in: scene)
                    selection.rig = rig.id
                    selection.bones = try chosenBones(args, in: rig, of: scene, clip: scene.clips.isEmpty ? nil : try resolveClip(args["clip"]?.stringValue, in: scene).id)
                } else if args["bones"]?.isNull == false { throw poseToolError("'bones' needs 'skeleton'.", "Name the armature as well.") }
                if action == "save" {
                    let name = try requireString("name", in: args), old = scene.keySets.first { $0.name.lowercased() == name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    let clip = scene.clips.isEmpty ? nil : try resolveClip(args["clip"]?.stringValue, in: scene).id
                    return answer(try await save(scene.keySetCommand(saving: scene.keySet(named: name, from: choice, selection: selection, clipID: clip, replacing: old?.id))))
                }
                let clip = try resolveClip(args["clip"]?.stringValue, in: scene), tick = try frame("frame", args, in: clip)
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: tick).pose
                let keyed = try scene.keyCommand(for: choice, selection: selection, clipID: clip.id, tick: tick, pose: pose)
                let after = try await save(keyed.command)
                return .json(.object(["revision": .int(Int64(after.revision)), "set": .string(scene.name(of: choice)), "clip": .string(clip.name), "keys": .int(Int64(keyed.targets.count))]))
            default: throw poseToolError("There is no action '\(action)'.", "Use list, key, save or remove.")
            }
        } catch let error as PolyCoreError { throw poseToolError(error.localizedDescription, "Nothing was changed.") }
    }
}
