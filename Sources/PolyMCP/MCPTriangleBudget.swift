import PolyCore
import PolyEvaluation

/// A mesh with a chosen number of triangles that still looks and bends like itself.
extension MCPToolRegistry {
    static let triangleBudgetSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "mesh_budget",
                description: "Bring a mesh down to a number of triangles, such as 800 for a game. Keeps outline, UV maps, materials, bone weights and shape keys. Says the smallest count when it cannot.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "triangles": S.integer("Triangles to end with. The result has this many or up to a few fewer."),
                    "protect": S.array(items: S.string("A vertex group or bone."), description: "Parts that keep more detail, such as head and hands. A bone brings the bones below it. mask uses the sculpt mask."),
                    "protection": S.number("From 0 to 1 (default 0.8). 1 leaves the protected parts exactly as they are."),
                    "symmetric": S.boolean("Keep left and right alike when they are (default true)."),
                    "onlyTell": S.boolean("Answer with the counts and change nothing (default false).")
                ], required: ["object", "triangles"]))
        ]
    }()

    func handleTriangleBudget(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func wrong(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }
        let snapshot = await host.readSnapshot()
        let object = try resolveObject(try requireString("object", in: args), in: snapshot)
        guard let triangles = args["triangles"]?.intValue.flatMap({ Int(exactly: $0) }) else { throw wrong("'triangles' must be a whole number.") }
        var names = [String]()
        if let given = args["protect"] {
            guard let list = given.arrayValue ?? given.stringValue.map({ [.string($0)] }) else { throw wrong("'protect' must be a list of names.") }
            names = list.compactMap(\.stringValue)
            guard names.count == list.count else { throw wrong("'protect' must be a list of names.") }
        }
        if let given = args["protection"], given.doubleValue == nil { throw wrong("'protection' must be a number from 0 to 1.") }
        for key in ["symmetric", "onlyTell"] { if let given = args[key], given.boolValue == nil { throw wrong("'\(key)' must be true or false.") } }
        do {
            let budget = TriangleBudget(triangles: triangles, protected: try snapshot.budgetParts(named: names, on: object.id),
                                        protection: args["protection"]?.doubleValue ?? 0.8, symmetric: args["symmetric"]?.boolValue ?? true)
            let made = try snapshot.triangleBudget(budget, for: object.id, poses: snapshot.budgetPoses(for: object.id))
            let isTelling = args["onlyTell"]?.boolValue ?? false
            if !isTelling {
                try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), made.command], label: "Triangle Budget"), label: "Triangle Budget")
            }
            return .json(.object([
                "objectID": .string(object.id.uuidString), "objectName": .string(object.name), "changed": .bool(!isTelling),
                "trianglesBefore": .int(Int64(made.before)), "triangles": .int(Int64(made.after)), "vertexCount": .int(Int64(made.mesh.vertexCount)),
                "symmetricAcross": made.mirroredAcross.map { .string($0.rawValue) } ?? .null, "notes": .array(made.notes.map(JSONValue.string))
            ]))
        } catch let error as TriangleBudget.Refusal {
            throw MCPToolError(code: "BUDGET_TOO_SMALL", message: error.message + " Nothing was changed.", suggestedAction: "Ask for \(error.smallest) triangles or more.")
        } catch let error as PolyCoreError { throw MCPToolError(code: "BUDGET_REFUSED", message: error.localizedDescription + " Nothing was changed.") }
    }
}
