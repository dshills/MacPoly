import PolyCore

/// Parts whose faces look inward, which stay dark in final pictures and vanish in games.
extension MCPToolRegistry {
    static let insideOutSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "mesh_turn_right_side_out",
            description: "Turn parts that are inside out, closed or open only at a small end, so that lamps light them in final pictures and games draw them. Only those parts change, together with the object's detail levels, "
                + "and the shape stays the same. Open surfaces such as cloth and leaves, the inner walls of hollow shapes, and rooms around the camera are left alone. One undo step.",
            inputSchema: S.object(properties: [
                "objects": S.array(items: S.string("Object name or UUID."), description: "Mesh objects to look at. Without it, all of them.")
            ]))]
    }()

    static func insideOutNotes(for ids: [ObjectID], in scene: DocumentSnapshot) -> [String] {
        InsideOutCheck.findings(for: ids, in: scene).map { "\($0.message) mesh_turn_right_side_out with objects [\"\($0.name)\"] cures it." }
    }

    func handleTurnRightSideOut(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot()
        let named = try args["objects"]?.arrayValue?.map { name -> ObjectID in
            guard let name = name.stringValue else { throw MCPToolError(code: "INVALID_OBJECTS", message: "'objects' must be a list of names.") }
            return try resolveMeshObject(name, in: scene).0.id
        }
        var ids: [ObjectID] = []
        for id in named ?? InsideOutCheck.findings(for: scene.objectOrder, in: scene).map(\.objectID) {
            for id in [id] + InsideOutCheck.levels(of: id, in: scene) where !ids.contains(id) { ids.append(id) }
        }
        let found = ids.filter { id in scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }?.insideOutParts.isEmpty == false }
        guard let command = try InsideOutCheck.command(for: found, in: scene) else {
            return .json(.object(["changed": .bool(false), "turned": .array([]), "note": .string("Nothing is inside out here.")]))
        }
        _ = try await host.applyCommand(command, label: nil)
        return .json(.object(["changed": .bool(true), "turned": .array(found.compactMap { id in
            guard let object = scene.objects[id], let mesh = object.kind.meshData.flatMap({ scene.meshes[$0.meshID] }) else { return nil }
            return .object(["object": .string(object.name), "id": .string(id.uuidString), "parts": .int(Int64(mesh.insideOutParts.count))])
        })]))
    }
}
