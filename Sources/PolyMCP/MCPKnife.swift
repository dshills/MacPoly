import Foundation
import simd
import PolyCore

extension MCPToolRegistry {
    static let knifeSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let point = S.object(properties: [
            "vertexID": S.integer("Cut through this vertex."),
            "edgeID": S.integer("Cut through this edge, at 'fraction'."),
            "fraction": S.number("Place on the edge from its first vertex (0) to its second (1). Default 0.5, the midpoint."),
            "faceID": S.integer("Cut to 'position' inside this face."),
            "position": S.vec3("Local-space point. Without an ID it is taken to the nearest vertex, edge or face within 1% of the mesh size.")
        ])
        return [MCPToolSchema(name: "mesh_cut",
            description: "Knife: cut a mesh along explicit points on vertices, edges or inside faces, across every face between them. Points on one face are joined there. Others are joined as seen from 'eye' or along 'direction', by default looking straight at the surface between them. A cut that ends inside a face is joined to its nearest reachable corner, and a loop inside a face gets two joining edges. One undo step. Nothing changes on failure.",
            inputSchema: S.object(properties: [
                "object": S.string("Mesh object name or UUID."),
                "points": S.array(items: point, description: "2 to \(KnifeSession.maximumPoints) points in order. Give each a vertexID, an edgeID, a faceID with position, or a position alone."),
                "closed": S.boolean("Join the last point to the first (default false). Needs three points."),
                "through": S.boolean("Also cut the hidden side (default false)."),
                "eye": S.vec3("Local-space position to cut from, with perspective."),
                "direction": S.vec3("Local-space direction of sight, without perspective. Use either eye or direction.")
            ], required: ["object", "points"]))]
    }()

    func handleMeshCut(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "CUT_INVALID_POINT", message: message) }
        guard let list = args["points"]?.arrayValue, (2...KnifeSession.maximumPoints).contains(list.count) else {
            throw invalid("Give 2 to \(KnifeSession.maximumPoints) points.")
        }
        func vector(_ value: JSONValue?, _ name: String) throws -> SIMD3<Double>? {
            guard let value else { return nil }
            guard let v = value.vec3Value, v.isFinite else { throw invalid("\(name) must be three finite numbers.") }
            return v
        }
        let points = try list.enumerated().map { i, value -> KnifePoint in
            guard let fields = value.objectValue else { throw invalid("Point \(i + 1) must be an object.") }
            guard ["vertexID", "edgeID", "faceID"].count(where: { fields[$0] != nil }) <= 1 else { throw invalid("Point \(i + 1) needs one ID, not several.") }
            func id(_ key: String) throws -> UInt64? {
                guard let raw = fields[key] else { return nil }
                guard let id = raw.uint64Value else { throw invalid("Point \(i + 1) has an invalid \(key).") }
                return id
            }
            if let vertex = try id("vertexID") { return .vertex(vertex) }
            if let edge = try id("edgeID") {
                guard let raw = fields["fraction"] else { return .edge(edge, fraction: 0.5) }
                guard let t = raw.doubleValue, (0...1).contains(t) else { throw invalid("Point \(i + 1) needs a fraction from 0 to 1.") }
                return .edge(edge, fraction: t)
            }
            guard let place = try vector(fields["position"], "The position of point \(i + 1)") else {
                throw invalid("Point \(i + 1) needs a vertexID, an edgeID or a position.")
            }
            if let face = try id("faceID") { return .face(face, place) }
            guard let near = try mesh.knifePoint(near: place) else { throw invalid("Point \(i + 1) is not on the mesh.") }
            return near
        }
        let eye = try vector(args["eye"], "eye"), direction = try vector(args["direction"], "direction")
        guard eye == nil || direction == nil else { throw invalid("Give either eye or direction.") }
        if let direction, simd_length(direction) < 1e-12 { throw invalid("direction cannot be zero.") }
        func flag(_ key: String) throws -> Bool {
            guard let value = args[key] else { return false }
            guard case .bool(let flag) = value else { throw invalid("\(key) must be true or false.") }
            return flag
        }
        let segments = try mesh.knifePath(points, closed: flag("closed"),
            eye: eye.map(KnifeEye.position) ?? direction.map(KnifeEye.direction), through: flag("through"))
        let selection = SelectionState(mode: .edit, domain: .edge, selectedObjectIDs: [object.id], activeObjectID: object.id)
        let output = try MeshEditOperation.cutPath(object.id, segments).prepare(label: "Knife", snapshot: snapshot, selection: selection)
        guard case .batch(let commands, _) = output.command, case .replaceMesh(_, let edited, _, _)? = commands.first else {
            throw MCPToolError(message: "The cut did not produce a mesh.")
        }
        guard await host.readSnapshot().meshes[meshID] == mesh else {
            throw MCPToolError(code: "MESH_CHANGED", message: "The mesh changed while the cut was prepared. Inspect it and try again.")
        }
        // Leave the person's own selection alone.
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: edited, label: "Knife"), label: "Knife")
        return .json(.object([
            "objectID": .string(object.id.uuidString),
            "cutEdgeIDs": .array(output.selection.components(for: object.id).edges.sorted().map { .int(Int64($0)) }),
            "vertexCount": .int(Int64(edited.vertexCount)),
            "edgeCount": .int(Int64(edited.edgeCount)),
            "faceCount": .int(Int64(edited.faceCount))
        ]))
    }
}
