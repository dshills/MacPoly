import PolyCore

extension MCPToolRegistry {
    static let animeSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        var properties: [String: JSONValue] = [
            "materials": S.array(items: S.string("Material name or UUID."), description: "The materials to change or look at."),
            "action": S.string("Operation", enumValues: ["set", "remove", "inspect"]),
            "preset": S.string("Start from the settings for this kind of surface. face is skin that stays calm, without a shadow from the nose. flat shows the plain color without lines, for clouds, glow and painted highlights.", enumValues: AnimeLook.Preset.allCases.map(\.rawValue)),
            "tones": S.integer("1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent."),
            "shine": S.string("Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel.", enumValues: AnimeLook.Shine.allCases.map(\.rawValue)),
        ]
        for setting in AnimeLook.settings {
            properties[setting.key] = S.number("\(setting.help) From \(setting.range.lowerBound) to \(setting.range.upperBound).")
        }
        for mark in AnimeLook.switches { properties[mark.key] = S.boolean(mark.help) }
        for tint in AnimeLook.tints { properties[tint.key] = S.array(items: S.number("0 to 1."), description: "\(tint.help) Linear red, green and blue, 0 to 1.") }
        return [
            MCPToolSchema(name: "material_anime", description: "Draw materials as in a hand-drawn film: clean tones with a shadow color of their own, stepped shine, rim light and ink lines, the same in the working view and in final pictures. set starts from the present look, or from preset, and changes only what you pass. remove goes back to realistic light. inspect reports the values. The base color and its pictures stay as they are.",
                inputSchema: S.object(properties: properties, required: ["materials", "action"]))
        ]
    }()

    func handleAnimeLook(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ANIME_LOOK", message: message) }
        let snapshot = await host.readSnapshot()
        guard let names = args["materials"]?.arrayValue, !names.isEmpty else { throw invalid("Name at least one material.") }
        var materials = [MaterialResource]()
        for name in names {
            guard let name = name.stringValue else { throw invalid("Materials are names or UUIDs.") }
            let material = try resolveMaterial(name, in: snapshot)
            if !materials.contains(where: { $0.id == material.id }) { materials.append(material) }
        }
        let action = try requireString("action", in: args)
        guard ["set", "remove", "inspect"].contains(action) else { throw MCPToolError(code: "INVALID_ACTION", message: "Use set, remove or inspect.") }
        if action != "inspect" {
            for index in materials.indices { materials[index].anime = action == "remove" ? nil : try look(args, from: materials[index].anime, invalid) }
            let label = action == "remove" ? "Remove Anime Look" : "Set Anime Look"
            _ = try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision)]
                + materials.map { .updateMaterial(material: $0) }, label: label), label: label)
        }
        return .json(.object(["materials": .array(materials.map(Self.animeReport))]))
    }

    private func look(_ args: [String: JSONValue], from old: AnimeLook?, _ invalid: (String) -> MCPToolError) throws -> AnimeLook {
        var look = old ?? AnimeLook(.cloth)
        if let raw = args["preset"] {
            guard let preset = raw.stringValue.flatMap(AnimeLook.Preset.init) else {
                throw invalid("Presets are \(AnimeLook.Preset.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            look = AnimeLook(preset)
        }
        if let raw = args["tones"] {
            guard let value = raw.doubleValue.flatMap(Int.init(exactly:)) else { throw invalid("Provide 1, 2 or 3 tones.") }
            look.tones = value
        }
        if let raw = args["shine"] {
            guard let shine = raw.stringValue.flatMap(AnimeLook.Shine.init) else {
                throw invalid("Shines are \(AnimeLook.Shine.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            look.shine = shine
        }
        for mark in AnimeLook.switches {
            guard let raw = args[mark.key] else { continue }
            guard let value = raw.boolValue else { throw invalid("Provide true or false for \(mark.key).") }
            look[keyPath: mark.path] = value
        }
        for setting in AnimeLook.settings {
            guard let raw = args[setting.key] else { continue }
            guard let value = raw.doubleValue else { throw invalid("Provide a number for \(setting.key).") }
            look[keyPath: setting.path] = value
        }
        for tint in AnimeLook.tints {
            guard let raw = args[tint.key] else { continue }
            guard let list = raw.arrayValue?.compactMap(\.doubleValue), list.count == 3 else { throw invalid("Provide three numbers for \(tint.key).") }
            look[keyPath: tint.path] = SIMD3(list[0], list[1], list[2])
        }
        do { try look.validate() } catch { throw invalid(error.localizedDescription) }
        return look
    }

    private static func animeReport(_ material: MaterialResource) -> JSONValue {
        var result: [String: JSONValue] = ["material": .string(material.id.uuidString), "name": .string(material.name), "anime": .bool(material.anime != nil)]
        if let look = material.anime {
            result["tones"] = .int(Int64(look.tones))
            result["shine"] = .string(look.shine.rawValue)
            for mark in AnimeLook.switches { result[mark.key] = .bool(look[keyPath: mark.path]) }
            for setting in AnimeLook.settings { result[setting.key] = .double(look[keyPath: setting.path]) }
            for tint in AnimeLook.tints { result[tint.key] = .array((0..<3).map { .double(look[keyPath: tint.path][$0]) }) }
        }
        return .object(result)
    }
}
