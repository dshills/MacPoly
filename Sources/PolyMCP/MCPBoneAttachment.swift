import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Attaching objects to bones for agents. The app's buttons run the same operations.
extension MCPToolRegistry {
    static let boneAttachmentSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "object_attach_to_bone",
            description: "Attach an object to a character's bone (sword, hat), detach it, or pick it up and let it go at a frame. Its parent rests while a bone holds it. list shows bones and what they hold.",
            inputSchema: S.object(properties: [
                "action": S.string("attach holds it always, detach frees it for good, pick_up and let_go add keys at 'frame', list changes nothing. Each change is one undo step.", enumValues: ["attach", "detach", "pick_up", "let_go", "list"]),
                "object": S.string("Name or ID of the object to attach. Required except for list."),
                "character": S.string("Name or ID of the skinned character or its armature. Needed for attach and pick_up when more than one has such a bone. list: only this one."),
                "bone": S.string("attach and pick_up: name or ID of the bone, such as Hand.R."),
                "place": S.string("attach and pick_up: keep leaves the object where it is, bone puts its origin on the bone's head with its Y axis along the bone, hand lays its handle into the closed hand with the blade up, whatever pose shows. For hand, the object's origin should be the middle of its handle. Default keep.", enumValues: BoneAttachmentMotion.Place.allCases.map(\.rawValue)),
                "clip": S.string("Animation name or ID. Default the active one. pick_up and let_go create one if there is none, and add a layer called Props to one made of strips."),
                "frame": S.integer("pick_up and let_go: the frame it happens at. attach, detach and list: the pose to go by. Default 0.")
            ], required: ["action"]))]
    }()

    func handleBoneAttachment(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String, _ next: String) -> MCPToolError { MCPToolError(code: "BONE_ATTACHMENT", message: message, suggestedAction: next) }
        let known = Self.boneAttachmentSchemas[0].inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        if let stray = args.keys.sorted().first(where: { known[$0] == nil }) {
            throw fail("object_attach_to_bone has no setting '\(stray)'. Nothing was changed.", "Use \(known.keys.sorted().joined(separator: ", ")).")
        }
        func text(_ key: String) throws -> String? {
            guard let raw = args[key], !raw.isNull else { return nil }
            guard let value = raw.stringValue else { throw fail("'\(key)' is not text.", "Give '\(key)' as text.") }
            return value.isEmpty ? nil : value
        }
        let scene = await host.readSnapshot(), action = try requireString("action", in: args)
        guard ["attach", "detach", "pick_up", "let_go", "list"].contains(action) else {
            throw fail("There is no action '\(action)'.", "Use attach, detach, pick_up, let_go or list.")
        }
        var frame = 0
        if let raw = args["frame"], !raw.isNull {
            guard let value = raw.doubleValue.flatMap({ Int(exactly: $0) }) else { throw fail("'frame' is not a whole number.", "Give 'frame' as a whole number, such as 24.") }
            frame = value
        } else if action == "pick_up" || action == "let_go" { throw fail("\(action) needs a frame.", "Give 'frame', such as 24.") }
        let clip = try text("clip")
        let clipID = clip == nil && scene.clips.isEmpty ? nil : try resolveClip(clip, in: scene).id
        let moment = BoneAttachmentMotion.Moment(clipID: clipID, frame: frame)

        /// The rigs that the call means.
        func rigs() throws -> [(rig: SkeletonResource, character: ObjectID?)] {
            guard let name = try text("character") else {
                return scene.skeletons.keys.sorted().compactMap { id in scene.skeletons[id].map { ($0, scene.character(of: id)) } }
            }
            if let object = try? resolveObject(name, in: scene) {
                guard let id = object.kind.meshData?.skinBinding?.skeletonID, let rig = scene.skeletons[id] else {
                    throw fail("“\(object.name)” has no bones.", "Give a character with an armature. Use action list to see them.")
                }
                return [(rig, object.id)]
            }
            let rig = try resolveSkeleton(name, in: scene)
            return [(rig, scene.character(of: rig.id))]
        }

        if action == "list" {
            return .json(.object([
                "revision": .int(Int64(scene.revision)), "frame": .int(Int64(frame)),
                "characters": .array(try rigs().map { rig, character in
                    .object(["character": .string(character.flatMap { scene.objects[$0]?.name } ?? rig.name), "skeletonID": .string(rig.id.uuidString),
                             "bones": .array(rig.joints.map { .string($0.name) })])
                }),
                "attached": .array(try scene.objectOrder.filter { scene.objects[$0]?.isAttachedToBone == true }.map { try report($0, in: scene, at: moment) })
            ]))
        }

        let object = try resolveObject(requireString("object", in: args), in: scene)
        guard let place = try text("place").map(BoneAttachmentMotion.Place.init(rawValue:)) ?? .keep else { throw fail("There is no such place.", "Use keep, bone or hand.") }
        var used = scene, now = moment, setup: DocumentCommand?
        let change: BoneAttachmentChange
        do {
            switch action {
            case "attach", "pick_up":
                guard let name = try text("bone") else { throw fail("\(action) needs a bone.", "Give 'bone'. Use action list to see the bones.") }
                let all = try rigs()
                guard !all.isEmpty else { throw fail("This scene has no character with bones.", "Add one with rig_add_human or rig_create_skeleton first.") }
                let matching = all.filter { (try? resolveJoint(name, in: $0.rig)) != nil }
                guard matching.count < 2 else {
                    let names = matching.map { item in item.character.flatMap { scene.objects[$0]?.name } ?? item.rig.name }
                    throw fail("More than one character has a bone called '\(name)'.", "Give 'character': \(names.joined(separator: ", ")).")
                }
                let (rig, character) = matching.first ?? all[0], joint = try resolveJoint(name, in: rig)
                let link = BoneLink(skeletonID: rig.id, jointID: joint.id, characterID: character)
                if action == "pick_up" {
                    (used, now, setup) = try BoneAttachmentMotion.withAnimation(scene, moment)
                    change = try BoneAttachmentMotion.pickUp([object.id], with: link, place: place, in: used, at: now)
                } else { change = try BoneAttachmentMotion.attach([object.id], to: link, place: place, in: scene, at: moment) }
            case "detach": change = try BoneAttachmentMotion.detach([object.id], in: scene, at: moment)
            default:
                (used, now, setup) = try BoneAttachmentMotion.withAnimation(scene, moment)
                change = try BoneAttachmentMotion.letGo([object.id], in: used, at: now)
            }
        } catch let error as PolyCoreError { throw fail(error.localizedDescription, "Nothing was changed.") }
        let command = setup.map { DocumentCommand.batch(commands: [$0, .changeAttachments(change)], label: change.label) } ?? .changeAttachments(change)
        let after = try await host.applyCommand(command, label: nil).snapshot
        var result = try report(object.id, in: after, at: now).objectValue ?? [:]
        result["revision"] = .int(Int64(after.revision))
        result["frame"] = .int(Int64(now.frame))
        if let id = now.clipID, action == "pick_up" || action == "let_go" { result["clip"] = .string(after.clips[id]?.name ?? "") }
        result["notes"] = .array(change.notes.map { .string($0) })
        return .json(.object(result))
    }

    /// Which bone holds an object, and where that puts it.
    private func report(_ id: ObjectID, in scene: DocumentSnapshot, at moment: BoneAttachmentMotion.Moment) throws -> JSONValue {
        var result: [String: JSONValue] = ["object": .string(scene.objects[id]?.name ?? ""), "objectID": .string(id.uuidString), "bone": .null]
        if let world = try BoneAttachmentMotion.place(of: id, in: scene, at: moment) { result["position"] = .from(world.transformPoint(.zero)) }
        if let link = BoneAttachmentMotion.holder(of: id, in: scene, at: moment) {
            result["bone"] = .string(scene.boneName(link))
            result["character"] = .string(link.characterID.flatMap { scene.objects[$0]?.name } ?? scene.skeletons[link.skeletonID]?.name ?? "")
            if let parent = scene.objects[id]?.parentID.flatMap({ scene.objects[$0]?.name }) {
                result["parentRests"] = .string("The parent “\(parent)” does not move it while the bone holds it. It does again after let_go or detach.")
            }
        }
        return .object(result)
    }
}
