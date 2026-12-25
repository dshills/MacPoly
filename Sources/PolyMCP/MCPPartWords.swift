import Foundation
import PolyCore

/// Mesh tools take a part in words, such as "top rim", instead of IDs that an agent would have to look up first.
extension MCPToolRegistry {
    static func partSetting(_ examples: String) -> JSONValue { MCPSchemaBuilder.string("Which part, in words, such as \(examples). mesh_select_faces explains the words.") }

    static let selectFacesSchema = MCPToolSchema(
        name: "mesh_select_faces",
        description: "Find a part of a mesh by what it is, tell its IDs and light it up for the person. The other mesh tools and build_steps take the same words in 'part'. " + PartWords.help,
        inputSchema: MCPSchemaBuilder.object(properties: [
            "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
            "part": MCPSchemaBuilder.string("The part in words."),
            "kind": MCPSchemaBuilder.string("What to select. By default what the words name.", enumValues: ["faces", "edges", "points"]),
            "direction": MCPSchemaBuilder.string("Instead of words, all faces that look this way.", enumValues: ["+X", "-X", "+Y", "-Y", "+Z", "-Z", "all"]),
            "angleToleranceDegrees": MCPSchemaBuilder.number("Max angle from target direction in degrees (default 35).")
        ], required: ["object"]))

    /// The same settings with the IDs that 'part' means.
    func withPart(_ args: [String: JSONValue], domains: [ComponentDomain]) async throws -> [String: JSONValue] {
        guard let given = args["part"], !given.isNull else { return args }
        guard let words = given.stringValue else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "'part' must be text, such as \"top rim\".") }
        if let other = (["vertexIDs", "edgeIDs", "faceIDs", "faceDirection"]).first(where: { args[$0].map { !$0.isNull } ?? false }) {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Give 'part' or '\(other)', not both.")
        }
        let part = try await findPart(words, of: try requireString("object", in: args), as: domains.count == 1 ? domains[0] : nil)
        guard domains.contains(part.domain) else {
            throw MCPToolError(code: "UNCLEAR_PART", message: "'\(words)' names \(PartWords.plural(part.domain)), and this needs \(domains.map(PartWords.plural).joined(separator: " or ")).",
                               suggestedAction: "Say it with the word, such as \"\(PartWords.plural(domains[0])) of top\".")
        }
        var args = args
        args["part"] = nil
        args[Self.idsKey(part.domain)] = .array(part.ids.map { .int(Int64($0)) })
        return args
    }

    func findPart(_ words: String, of name: String, as kind: ComponentDomain?) async throws -> PartWords.Part {
        let scene = await host.readSnapshot(), (object, _, mesh) = try resolveMeshObject(name, in: scene)
        do { return try PartWords(object, mesh: mesh, in: scene).find(words, as: kind) } catch let unclear as PartWords.Unclear {
            throw MCPToolError(code: "UNCLEAR_PART", message: unclear.message + " Nothing was changed.",
                               suggestedAction: unclear.candidates.isEmpty ? "Say the part in other words." : "Use one of these for 'part': \(unclear.candidates.joined(separator: ", ")).")
        }
    }

    func handleMeshSelectFaces(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let args = args.filter { !$0.value.isNull }
        let name = try requireString("object", in: args), (object, _, mesh) = try resolveMeshObject(name, in: await host.readSnapshot())
        let kinds: [String: ComponentDomain] = ["faces": .face, "edges": .edge, "points": .vertex]
        let kind = try args["kind"].map { given in
            guard let kind = given.stringValue.flatMap({ kinds[$0] }) else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "'kind' is faces, edges or points.") }
            return kind
        }
        guard (args["part"] == nil) != (args["direction"] == nil) else { throw MCPToolError(code: "MISSING_PARAM", message: "Give the part in words with 'part', or a 'direction'.") }
        let part: PartWords.Part
        if args["part"] != nil {
            part = try await findPart(try requireString("part", in: args), of: name, as: kind)
        } else {
            guard kind == nil || kind == .face else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "'direction' selects faces. Use 'part' for edges and points.") }
            part = .init(domain: .face, ids: try selectFacesByDirection(mesh: mesh, direction: try requireString("direction", in: args),
                                                                       angleToleranceDegrees: args["angleToleranceDegrees"]?.doubleValue ?? 35))
        }
        var selection = SelectionState(mode: .edit, domain: part.domain, selectedObjectIDs: [object.id], activeObjectID: object.id), chosen = MeshComponentSelection()
        chosen[part.domain] = Set(part.ids)
        chosen.active = part.ids.first
        selection.setComponents(chosen, for: object.id)
        await host.setSelection(selection)
        var reply: [String: JSONValue] = [
            "objectID": .string(object.id.uuidString), "kind": .string(PartWords.plural(part.domain)), "count": .int(Int64(part.ids.count)),
            Self.idsKey(part.domain): .array(part.ids.prefix(1000).map { .int(Int64($0)) })
        ]
        if let direction = args["direction"] { reply["direction"] = direction }
        if part.ids.count > 1000 { reply["note"] = .string("The first 1000 IDs are listed. All \(part.ids.count) are selected.") }
        return .json(.object(reply))
    }
}
