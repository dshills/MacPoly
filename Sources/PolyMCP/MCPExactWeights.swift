import Foundation
import PolyCore

/// Weights of single points, read and set exactly.
extension MCPToolRegistry {
    static let exactWeightSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let ids = { (text: String) in S.array(items: .object(["type": .string("integer")]), description: text) }
        return [
            MCPToolSchema(name: "rig_get_weights", description: "Read which bones move each point of a mesh, and how much. Vertex IDs start at 1, as in the other mesh tools.",
                inputSchema: S.object(properties: [
                    "object": S.string("Bound mesh name or UUID."), "vertexIDs": ids("Only these. Default all."), "bone": S.string("Only points that this bone moves. Name or UUID."),
                    "after": S.integer("Go on behind this vertex ID, for long lists."), "limit": S.integer("1 to 5000 points, default 500.")
                ], required: ["object"])),
            MCPToolSchema(name: "rig_set_weights", description: "Set exact bone weights on points of a mesh, in one undo step. Other points keep theirs. To bind a mesh by hand, name the skeleton and cover all points.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh name or UUID."), "skeleton": S.string("Armature name or UUID. Default: the one the mesh follows."),
                    "weights": S.array(items: S.object(properties: [
                        "vertexIDs": ids("Points that get these weights. IDs start at 1. Leave out for all points."),
                        "bones": .object(["type": .string("object"), "additionalProperties": .object(["type": .string("number")]),
                                          "description": .string("One to eight bone names or UUIDs with their shares, such as {\"Hand.L\": 0.7, \"Forearm.L\": 0.3}. They are brought to a sum of 1. More than four suit faces, and a project with them needs MacPoly 1.17 or newer.")])
                    ], required: ["bones"]), description: "Groups of points. A later group wins.")
                ], required: ["object", "weights"]))
        ]
    }()

    func handleExactWeights(_ tool: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_WEIGHTS", message: message + (tool == "rig_set_weights" ? " Nothing was changed." : "")) }
        if let schema = Self.exactWeightSchemas.first(where: { $0.name == tool })?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let scene = await host.readSnapshot(), (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: scene), old = object.kind.meshData?.skinBinding
        let numbers = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        func points(_ value: JSONValue) throws -> [UInt64] {
            try (value.arrayValue ?? []).map {
                guard let raw = $0.intValue, let id = UInt64(exactly: raw), numbers[id] != nil else {
                    throw refused("‘\(object.name)’ has no vertex \($0.intValue.map(String.init) ?? "with this ID"). IDs start at 1, and it has \(mesh.vertexCount) points.")
                }
                return id
            }
        }
        switch tool {
        case "rig_get_weights":
            guard let binding = old, let rig = scene.skeletons[binding.skeletonID] else {
                throw MCPToolError(code: "NOT_BOUND", message: "‘\(object.name)’ is not bound to an armature.", suggestedAction: "Bind it with rig_shape_weights first.")
            }
            let limit = args["limit"]?.intValue ?? 500, after = args["after"]?.intValue ?? 0
            guard (1...5000).contains(limit), after >= 0 else { throw refused("limit goes from 1 to 5000, and after from 0.") }
            let bone = try args["bone"]?.stringValue.map { name in try resolveJoint(name, in: rig).id }, only = bone.flatMap { id in rig.joints.firstIndex { $0.id == id } }
            let candidates = try args["vertexIDs"].map { Array(Set(try points($0))) } ?? mesh.vertices.map(\.id)
            let wanted = candidates.filter { id in
                guard id > UInt64(after) else { return false }
                guard let only else { return true }
                return binding.vertexWeights[id]?.shares.contains { Int($0.bone) == only } ?? false
            }.sorted()
            let keys = Self.boneKeys(in: rig)
            var reply: [String: JSONValue] = [
                "object": .string(object.name), "skeleton": .string(rig.name), "matching": .int(Int64(wanted.count)),
                "points": .array(wanted.prefix(Int(limit)).map { id in
                    // Files can store a joint in several slots. Sum in Float as the binding does.
                    var totals = [UInt16: Float]()
                    for one in binding.vertexWeights[id]?.shares ?? [] { totals[one.bone, default: 0] += one.share }
                    var bones = [String: JSONValue]()
                    for (bone, share) in totals {
                        let index = Int(bone)
                        let key = keys.indices.contains(index) ? keys[index] : String(index)
                        bones[key] = .double(Double(share))
                    }
                    return .object(["vertexID": .int(Int64(id)), "bones": .object(bones)])
                })
            ]
            if wanted.count > Int(limit) { reply["continueAfter"] = .int(Int64(wanted[Int(limit) - 1])) }
            return .json(.object(reply))
        case "rig_set_weights":
            let rig: SkeletonResource
            if let name = args["skeleton"]?.stringValue { rig = try resolveSkeleton(name, in: scene) } else {
                guard let own = old.flatMap({ scene.skeletons[$0.skeletonID] }) else { throw refused("‘\(object.name)’ follows no armature yet. Name the skeleton.") }
                rig = own
            }
            var given = [Int: VertexSkinInfluence]()
            for group in args["weights"]?.arrayValue ?? [] {
                guard case .object(let fields) = group, case .object(let bones)? = fields["bones"], (1...VertexSkinInfluence.most).contains(bones.count) else { throw refused("A point follows one to eight bones.") }
                var numbered = SIMD8<UInt16>.zero, shares = SIMD8<Float>.zero
                for (j, (name, share)) in bones.sorted(by: { $0.key < $1.key }).enumerated() {
                    let bone = try resolveJoint(name, in: rig).id
                    guard let number = rig.joints.firstIndex(where: { $0.id == bone }).flatMap({ UInt16(exactly: $0) }), let share = share.doubleValue, share.isFinite, share >= 0 else { throw refused("The share of ‘\(name)’ must be 0 or more.") }
                    (numbered[j], shares[j]) = (number, Float(share))
                }
                let one = VertexSkinInfluence(exactly: numbered, weights: shares)
                for id in try fields["vertexIDs"].map(points) ?? mesh.vertices.map(\.id) { given[numbers[id]!] = one }
            }
            let order = given.keys.sorted()
            do {
                let made = try scene.exactWeightsCommand(order.map { given[$0]! }, points: order, on: object.id, rig: rig.id)
                if made.changed > 0 || old?.skeletonID != rig.id { _ = try await applyRigging(made.command, from: scene, label: made.command.undoLabel) }
                return .json(.object(["object": .string(object.name), "skeleton": .string(rig.name), "points": .int(Int64(order.count)), "changedVertexCount": .int(Int64(made.changed))]))
            } catch let error as PolyCoreError { throw refused(error.localizedDescription) }
        default: throw MCPToolError(code: "UNKNOWN_TOOL", message: "'\(tool)' does not work with weights.")
        }
    }

    /// resolveJoint checks IDs before names. Reserve every ID, even for bones absent from this page.
    private static func boneKeys(in rig: SkeletonResource) -> [String] {
        let ids = Set(rig.joints.map(\.id))
        var counts = [String: Int]()
        for joint in rig.joints { counts[joint.name, default: 0] += 1 }
        return rig.joints.map { joint in
            if counts[joint.name] != 1 { return joint.id.uuidString }
            if let id = JointID(uuidString: joint.name), ids.contains(id) { return joint.id.uuidString }
            return joint.name
        }
    }
}
