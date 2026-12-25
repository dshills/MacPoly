import PolyCore

extension MCPToolRegistry {
    static let animeSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        var properties: [String: JSONValue] = [
            "materials": S.array(items: S.string("Material name or UUID."), description: "The materials to change or look at."),
            "figures": S.array(items: S.string("Object name or UUID."), description: "Draw whole characters in place of materials. Everything that is parented to them, moves with their bones or is attached to a bone comes along, and skin, eyes, hair, clothes, leather, wood and metal each get the preset that fits. Clear glass stays clear, and parts that are drawn already keep their settings."),
            "again": S.boolean("With figures and set: start afresh on parts that are drawn already."),
            "action": S.string("Operation", enumValues: ["set", "remove", "inspect"]),
            "preset": S.string("Start from the settings for this kind of surface. face is skin that stays calm, without a shadow from the nose. leather and wood start with lighter worn edges and darker creases, stone with flecks. flat shows the plain color without lines, for clouds, glow and painted highlights.", enumValues: AnimeLook.Preset.allCases.map(\.rawValue)),
            "tones": S.integer("1 shows the plain color, 2 adds a shadow tone, 3 adds a deeper accent."),
            "shine": S.string("Stepped shine: spot for leather and lacquer, band for hair, metal for brass and steel.", enumValues: AnimeLook.Shine.allCases.map(\.rawValue)),
        ]
        for setting in AnimeLook.settings {
            properties[setting.key] = S.number("\(setting.help) From \(setting.range.lowerBound) to \(setting.range.upperBound).")
        }
        for mark in AnimeLook.switches { properties[mark.key] = S.boolean(mark.help) }
        for tint in AnimeLook.tints { properties[tint.key] = S.array(items: S.number("0 to 1."), description: "\(tint.help) Linear red, green and blue, 0 to 1.") }
        return [
            MCPToolSchema(name: "material_anime", description: "Draw materials as in a hand-drawn film: clean tones with a shadow color of their own, stepped shine, rim light and ink lines, the same in the working view and in final pictures. set starts from the present look, or from preset, and changes only what you pass. remove goes back to realistic light. inspect reports the values. The base color and its pictures stay as they are. Lace and stitches of a ruffle are drawn along with its cloth when they have no look yet, and alsoDrawn names them. Pass figures instead of materials to draw a whole character in one step.",
                inputSchema: S.object(properties: properties, required: ["action"]))
        ]
    }()

    func handleAnimeLook(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ANIME_LOOK", message: message) }
        let snapshot = await host.readSnapshot()
        if args["figures"] != nil { return try await drawFigures(args, snapshot, invalid) }
        guard let names = args["materials"]?.arrayValue, !names.isEmpty else { throw invalid("Name at least one material, or a character in figures.") }
        var materials = [MaterialResource]()
        for name in names {
            guard let name = name.stringValue else { throw invalid("Materials are names or UUIDs.") }
            let material = try resolveMaterial(name, in: snapshot)
            if !materials.contains(where: { $0.id == material.id }) { materials.append(material) }
        }
        let action = try requireString("action", in: args)
        guard ["set", "remove", "inspect"].contains(action) else { throw MCPToolError(code: "INVALID_ACTION", message: "Use set, remove or inspect.") }
        var also = [MaterialResource]()
        if action != "inspect" {
            for index in materials.indices { materials[index].anime = action == "remove" ? nil : try look(args, from: materials[index].anime, invalid) }
            if action == "set" {
                let looks = Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0.anime) })
                also = snapshot.undrawnTrim(of: materials.map(\.id)).compactMap { trim, cloth in
                    guard var material = snapshot.materials[trim], let look = looks[cloth] else { return nil }
                    material.anime = look
                    return material
                }
            }
            let label = action == "remove" ? "Remove Anime Look" : "Set Anime Look"
            _ = try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision)]
                + (materials + also).map { .updateMaterial(material: $0) }, label: label), label: label)
        }
        var report: [String: JSONValue] = ["materials": .array(materials.map(Self.animeReport))]
        if !also.isEmpty { report["alsoDrawn"] = .array(also.map { .object(["material": .string($0.id.uuidString), "name": .string($0.name)]) }) }
        return .json(.object(report))
    }

    private func drawFigures(_ args: [String: JSONValue], _ scene: DocumentSnapshot, _ invalid: (String) -> MCPToolError) async throws -> MCPToolCallResult {
        let known: Set = ["figures", "action", "again"]
        if let other = args.keys.sorted().first(where: { !known.contains($0) }) { throw invalid("figures cannot be combined with \(other). Draw the character first, then change single materials.") }
        guard let names = args["figures"]?.arrayValue, !names.isEmpty else { throw invalid("Name at least one character.") }
        let chosen = try names.map { name in
            guard let name = name.stringValue else { throw invalid("Characters are names or UUIDs of objects.") }
            return try resolveObject(name, in: scene).id
        }
        if let again = args["again"], again.boolValue == nil { throw invalid("Provide true or false for again.") }
        let action = try requireString("action", in: args)
        guard ["set", "remove", "inspect"].contains(action) else { throw MCPToolError(code: "INVALID_ACTION", message: "Use set, remove or inspect.") }
        let figure = AnimeFigure(of: chosen, in: scene)
        let command = try scene.animeFigureCommand(figure, remove: action == "remove", again: args["again"]?.boolValue == true)
        var now = scene
        if action != "inspect", let command {
            let label = action == "remove" ? "Remove Anime Look from Character" : "Draw Whole Character"
            _ = try await host.applyCommand(.batch(commands: [.requireRevision(documentID: scene.documentID, revision: scene.revision), command], label: label), label: label)
            now = await host.readSnapshot()
        }
        return .json(.object([
            "objects": .array(figure.objects.compactMap { scene.objects[$0].map { .string($0.name) } }),
            "materials": .array(figure.parts.compactMap { part in
                now.materials[part.material].map { .object(["material": .string($0.id.uuidString), "name": .string($0.name), "fits": .string(part.preset.rawValue), "anime": .bool($0.anime != nil),
                                                            "kept": .bool(action == "set" && part.isDrawn && args["again"]?.boolValue != true), "usedElsewhere": .bool(figure.shared.contains($0.id))]) }
            }),
        ]))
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
        // Shadow colors that somebody chooses are used as they are.
        if args["ownHue"] == nil, args["shadowColor"] != nil || args["accentColor"] != nil { look.ownHue = 0 }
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
