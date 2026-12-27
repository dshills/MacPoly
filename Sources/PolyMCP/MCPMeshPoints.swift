import Foundation
import PolyCore
import PolyEvaluation

/// Where the points of one mesh are.
extension MCPToolRegistry {
    static let meshPointSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(name: "mesh_points", description: "Read where the points of one mesh object are, such as one part of a character. Changes nothing. Vertex IDs are the ones other mesh tools use.",
            inputSchema: S.object(properties: [
                "object": S.string("Mesh name or UUID. Its children are not included."),
                "vertexIDs": S.array(items: .object(["type": .string("integer")]), description: "Only these. Default all."),
                "after": S.integer("Go on behind this vertex ID, for long lists."), "limit": S.integer("1 to 5000 points, default 500."),
                "frame": S.integer("Points as they show at this frame, with pose, shape keys and modifiers. Leave out for the mesh as you edit it."),
                "space": S.string("world (default), or object for its own coordinates.", enumValues: ["world", "object"])
            ], required: ["object"]))]
    }()

    func handleMeshPoints(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_POINTS", message: message) }
        if let schema = Self.meshPointSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") { throw MCPToolError(code: "INVALID_TYPE", message: problem) }
        let scene = await host.readSnapshot(), (object, _, base) = try resolveMeshObject(try requireString("object", in: args), in: scene)
        let limit = args["limit"]?.intValue ?? 500, after = args["after"]?.intValue ?? 0, space = args["space"]?.stringValue ?? "world"
        guard (1...5000).contains(limit), after >= 0 else { throw refused("limit goes from 1 to 5000, and after from 0.") }
        guard ["world", "object"].contains(space) else { throw refused("space is world or object.") }

        var mesh = base, place = scene.worldMatrix(objectID: object.id)
        if let frame = args["frame"]?.intValue {
            let packet = renderEngine.evaluator.evaluate(snapshot: scene, frame: frame, quality: .full)
            guard let shown = packet.instances.first(where: { $0.objectID == object.id }), let made = packet.meshes[shown.contentKey]?.meshHandle else {
                throw MCPToolError(code: "NOT_SHOWN", message: "‘\(object.name)’ is not shown at frame \(frame), so it has no points there.", suggestedAction: "Show it, or leave out frame.")
            }
            (mesh, place) = (made, shown.worldMatrix)
        }
        var places = [UInt64: SIMD3<Double>](minimumCapacity: mesh.vertexCount)
        for vertex in mesh.vertices { places[vertex.id] = SIMD3(pgVec3d: vertex.position) }
        let wanted = try args["vertexIDs"]?.arrayValue.map { ids in
            try Set(ids.map { value in
                guard let id = value.intValue.flatMap({ UInt64(exactly: $0) }), places[id] != nil else {
                    throw refused("‘\(object.name)’ has no vertex \(value.intValue.map(String.init) ?? "with this ID"). IDs start at 1, and it has \(mesh.vertexCount) points.")
                }
                return id
            })
        } ?? Set(places.keys)
        let left = wanted.filter { $0 > UInt64(after) }.sorted()
        func round(_ value: Double) -> JSONValue { .double((value * 1e6).rounded() / 1e6) }
        var reply: [String: JSONValue] = [
            "object": .string(object.name), "space": .string(space), "vertexCount": .int(Int64(mesh.vertexCount)), "matching": .int(Int64(left.count)),
            "points": .array(left.prefix(limit).map { id in
                let own = places[id]!, p = space == "world" ? place.transformPoint(own) : own
                return .object(["vertexID": .int(Int64(id)), "position": .array([round(p.x), round(p.y), round(p.z)])])
            })
        ]
        if let frame = args["frame"]?.intValue {
            reply["frame"] = .int(Int64(frame))
            // A modifier stack can replace points without changing the count. Check the whole mesh, even for a page.
            let countChanged = mesh.vertexCount != base.vertexCount
            if countChanged || base.vertices.contains(where: { places[$0.id] == nil }) {
                let change = countChanged ? "the number of points" : "which points are present"
                reply["note"] = .string("Modifiers changed \(change), so these IDs are not the ones of the mesh you edit.")
            }
        }
        if left.count > limit { reply["continueAfter"] = .int(Int64(left[limit - 1])) }
        return .json(.object(reply))
    }
}
