import PolyCore

extension MCPToolRegistry {
    static let copyVarietySchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "material_vary_copies", description: "Make objects and scattered pieces that share a material each look a little different, so that a brick wall or a wooden floor does not look stamped. Every copy keeps its look when it moves or is saved. set starts from the present values, or from a gentle setting, and changes only what you pass. remove makes all copies alike again. inspect reports the values. A wall that is one single mesh counts as one copy.",
                inputSchema: S.object(properties: [
                    "materials": S.array(items: S.string("Material name or UUID."), description: "The materials to change or look at."),
                    "action": S.string("Operation", enumValues: ["set", "remove", "inspect"]),
                    "tone": S.number("How far copies differ in brightness, and a little in warmth, 0 to 1. 0.35 is gentle."),
                    "shine": S.number("How far copies differ in roughness, 0 to 1. 0.35 is gentle."),
                    "shift": S.boolean("Show another part of the pictures or of the pattern on each copy. Needs an opaque material with pictures that repeat.")
                ], required: ["materials", "action"]))
        ]
    }()

    func handleCopyVariety(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_COPY_VARIETY", message: message) }
        let snapshot = await host.readSnapshot()
        guard let names = args["materials"]?.arrayValue, !names.isEmpty else { throw invalid("Name at least one material.") }
        var materials = [MaterialResource]()
        for name in names {
            guard let name = name.stringValue else { throw invalid("Materials are names or UUIDs.") }
            let material = try resolveMaterial(name, in: snapshot)
            if !materials.contains(where: { $0.id == material.id }) { materials.append(material) }
        }
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, (0...1).contains(value) else { throw invalid("Provide a number from 0 to 1 for \(key).") }
            return value
        }
        let action = try requireString("action", in: args), label: String
        switch action {
        case "inspect": return Self.copyVarietyReport(materials)
        case "remove":
            for index in materials.indices { materials[index].copyVariety = nil }
            label = "Make Copies Alike"
        case "set":
            let tone = try number("tone"), shine = try number("shine")
            if let raw = args["shift"], raw.boolValue == nil { throw invalid("Provide true or false for shift.") }
            let shift = args["shift"]?.boolValue
            for index in materials.indices {
                if shift == true, !materials[index].canShiftCopies {
                    throw invalid("The pictures of ‘\(materials[index].name)’ cannot move. shift needs an opaque material whose pictures repeat and share one UV map.")
                }
                var variety = materials[index].copyVariety ?? .gentle
                variety.tone = tone ?? variety.tone
                variety.shine = shine ?? variety.shine
                variety.shift = shift ?? variety.shift
                materials[index].copyVariety = variety
            }
            label = "Vary the Copies"
        default: throw MCPToolError(code: "INVALID_ACTION", message: "Use set, remove or inspect.")
        }
        _ = try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision)]
            + materials.map { .updateMaterial(material: $0) }, label: label), label: label)
        return Self.copyVarietyReport(materials)
    }

    private static func copyVarietyReport(_ materials: [MaterialResource]) -> MCPToolCallResult {
        .json(.object(["materials": .array(materials.map { material in
            var result: [String: JSONValue] = ["material": .string(material.id.uuidString), "name": .string(material.name),
                                               "varied": .bool(material.copyVariety != nil), "canShift": .bool(material.canShiftCopies)]
            if let variety = material.copyVariety {
                result["tone"] = .double(variety.tone)
                result["shine"] = .double(variety.shine)
                result["shift"] = .bool(variety.shift)
            }
            return .object(result)
        })]))
    }
}
