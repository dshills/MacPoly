import Foundation
import PolyCore
import PolyEvaluation

/// Bones taken away for a game.
extension MCPToolRegistry {
    static let fewerBonesSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let names = { (text: String) in S.array(items: S.string("Name, UUID, or a pattern such as \"Skirt *\"."), description: text) }
        return [
            MCPToolSchema(name: "rig_reduce_bones", description: "Take bones away for a game, in one undo step. What they pulled on goes to the bones that move most alike, and every clip keeps its look. The answer says how far the surface moves at most, in mm. Bones that a goal, a grip or an attached object needs are refused, with the reason. Call it without remove and limits to list the groups of bones.",
                inputSchema: S.object(properties: [
                    "skeleton": S.string("Armature name or UUID."),
                    "remove": names("Exactly these bones go."),
                    "limits": S.array(items: S.object(properties: [
                        "bones": names("A chain or group of bones."), "atMost": S.integer("How many of them may stay, from 0.")
                    ], required: ["bones", "atMost"]), description: "MacPoly picks the bones that show the least until each group is small enough."),
                    "preview": S.boolean("Only say what would happen. Default false.")
                ], required: ["skeleton"]))
        ]
    }()

    func handleFewerBones(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if let problem = Self.mistyped(.object(args), Self.fewerBonesSchemas[0].inputSchema, "arguments") { throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.") }
        let scene = await host.readSnapshot(), rig = try resolveSkeleton(try requireString("skeleton", in: args), in: scene)
        func bones(_ value: JSONValue?) throws -> Set<JointID> {
            var found = Set<JointID>()
            for name in (value?.arrayValue ?? []).compactMap(\.stringValue) {
                guard name.contains("*") else { found.insert(try resolveJoint(name, in: rig).id); continue }
                let pattern = "^" + name.components(separatedBy: "*").map(NSRegularExpression.escapedPattern).joined(separator: ".*") + "$"
                let fits = rig.joints.filter { $0.name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
                guard !fits.isEmpty else { throw MCPToolError(code: "NOT_FOUND", message: "No bone of ‘\(rig.name)’ fits ‘\(name)’. Nothing was changed.") }
                found.formUnion(fits.map(\.id))
            }
            return found
        }
        var request = BoneReduction(remove: try bones(args["remove"]))
        for limit in args["limits"]?.arrayValue ?? [] {
            guard let most = limit["atMost"]?.intValue, (0...100_000).contains(most) else { throw MCPToolError(code: "INVALID_LIMIT", message: "atMost says how many bones may stay, from 0. Nothing was changed.") }
            request.limits.append(.init(try bones(limit["bones"]), atMost: Int(most)))
        }
        if request.remove.isEmpty, request.limits.isEmpty {
            let used = scene.bonesInUse(by: rig), body = rig.bodyBones
            return .json(.object(["skeleton": .string(rig.name), "bones": .int(Int64(rig.joints.count)), "groups": .array(rig.boneFamilies.map { family in
                .object(["name": .string(family.name), "bones": .array(rig.joints.filter { family.bones.contains($0.id) }.map { .string($0.name) }),
                         "needed": .int(Int64(family.bones.filter { used[$0] != nil || body.contains($0) }.count))])
            })]))
        }
        let made: ReducedBones, asked = request
        do {
            // A big figure takes a while, so other calls go on meanwhile.
            let work = Task.detached { try BoneReducer(rig.id, in: scene, cancelled: { Task.isCancelled }).reduce(asked) }
            made = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch let error as PolyCoreError { throw MCPToolError(code: "BONES_NEEDED", message: error.localizedDescription + " Nothing was changed.") }
        let preview = args["preview"]?.boolValue ?? false
        if !preview { _ = try await applyRigging(made.command, from: scene, label: made.command.undoLabel) }
        var reply: [String: JSONValue] = [
            "skeleton": .string(rig.name), "changed": .bool(!preview), "before": .int(Int64(made.before)), "after": .int(Int64(made.after)), "changedVertexCount": .int(Int64(made.points)), "summary": .string(made.summary),
            "removed": .array(made.gone.map { gone in
                .object(["name": .string(gone.name), "id": .string(gone.bone.uuidString), "weightsWentTo": .array(gone.heirs.prefix(4).map { .string($0.name) })])
            })
        ]
        if !made.notes.isEmpty { reply["notes"] = .array(made.notes.map { .string($0) }) }
        if let shift = made.shift {
            func millimeters(_ x: Double) -> JSONValue { .double((x * 1e6).rounded() / 1e3) }
            reply["surfaceMoves"] = .object(["mostMM": millimeters(shift.most), "usualMM": millimeters(shift.usual), "clip": .string(shift.clip), "frame": .int(Int64(shift.frame)), "object": .string(shift.object)])
        }
        return .json(.object(reply))
    }
}
