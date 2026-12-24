import PolyCore

extension MCPToolRegistry {
    static let shapeSchema: MCPToolSchema = {
        var properties: [String: JSONValue] = [
            "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
            "kind": MCPSchemaBuilder.string("Turns it into another basic shape, which starts from its usual settings.", enumValues: PrimitiveKind.basicShapes.map(\.name))
        ]
        for (name, kind) in PrimitiveKind.basicShapes { for item in kind.settings where properties[item.id] == nil {
            let users = PrimitiveKind.basicShapes.filter { $0.kind.settings.contains { $0.id == item.id } }.map(\.name).joined(separator: ", ")
            switch item.kind {
            case .length: properties[item.id] = MCPSchemaBuilder.number("\(item.title) in meters (\(users)).")
            case .count(let range): properties[item.id] = MCPSchemaBuilder.integer("\(item.title), \(range.lowerBound) to \(range.upperBound) (\(users)).")
            case .flag: properties[item.id] = MCPSchemaBuilder.boolean("\(item.title) (\(users)).")
            }
            _ = name
        } }
        return MCPToolSchema(name: "object_set_shape",
                             description: "Change the size, segments or kind of a basic shape after it was added. Use it until the surface itself is edited. Settings you leave out stay.",
                             inputSchema: MCPSchemaBuilder.object(properties: properties, required: ["object"]))
    }()

    func handleShape(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        // Some clients send null for a setting they leave out.
        let args = args.filter { !$0.value.isNull }
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }
        let snapshot = await host.readSnapshot(), current = await host.readSelection()
        guard let name = args["object"]?.stringValue else { throw invalid("Give 'object', the name or UUID of a mesh object.") }
        let (object, _, _) = try resolveMeshObject(name, in: snapshot)
        guard var kind = snapshot.shape(of: object.id) else {
            throw MCPToolError(code: "NOT_A_BASIC_SHAPE", message: "'\(object.name)' is no longer a basic shape, because its surface was edited.",
                               suggestedAction: "Use mesh_reshape to change it, or object_add_primitive to start a new shape.")
        }
        if let given = args["kind"] {
            guard let other = PrimitiveKind.basicShapes.first(where: { $0.name == given.stringValue }) else {
                throw invalid("'kind' must be one of \(PrimitiveKind.basicShapes.map(\.name).joined(separator: ", ")).")
            }
            if other.name != kind.shapeName { kind = other.kind }
        }
        var changes: [String: Double] = [:]
        for (key, given) in args where key != "object" && key != "kind" {
            guard let item = kind.settings.first(where: { $0.id == key }) else {
                throw invalid("A \(kind.shapeName) has no setting '\(key)'. It has \(kind.settings.map(\.id).joined(separator: ", ")).")
            }
            if item.kind == .flag {
                guard let flag = given.boolValue else { throw invalid("'\(key)' must be true or false.") }
                changes[key] = flag ? 1 : 0
            } else {
                guard let number = given.doubleValue else { throw invalid("'\(key)' must be a number.") }
                changes[key] = number
            }
        }
        guard !changes.isEmpty || args["kind"] != nil else { throw invalid("Give 'kind' or at least one of \(kind.settings.map(\.id).joined(separator: ", ")).") }
        let next = try kind.setting(changes)
        let (after, _, _) = try await host.applyCommand(snapshot.reshaping(object.id, to: next, selection: current), label: nil)
        let made = after.shape(of: object.id) ?? next
        var settings: [String: JSONValue] = [:]
        for item in made.settings {
            switch item.kind {
            case .length: settings[item.id] = .double(item.value)
            case .count: settings[item.id] = .int(Int64(item.value))
            case .flag: settings[item.id] = .bool(item.value != 0)
            }
        }
        return .json(.object(["objectID": .string(object.id.uuidString), "objectName": .string(object.name), "kind": .string(made.shapeName), "settings": .object(settings)]))
    }
}
