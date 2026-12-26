import Foundation
import PolyCore
import PolyMetal
import simd

/// Whole sets of matching game assets from one sentence, and the look as something that an agent can read and follow.
extension MCPToolRegistry {
    static let gameSetSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let text = S.string("The game in a sentence, such as \"a cozy pirate island with barrels\".")
        let theme = S.string("The kind of place. Default: what the sentence says.", enumValues: GameSetTheme.allCases.map(\.rawValue))
        let pieces = S.array(items: S.string("A piece.", enumValues: GameSetPiece.allCases.map(\.rawValue)), description: "Exactly these ready pieces, repeats allowed. Default: five that suit the place.")
        let style = S.object(properties: [
            "name": S.string("A name of its own, such as Neon Noir."),
            "chunk": S.number("Thickness of posts, trunks and beams, 0.4 to 2.5. 1 is usual."), "tall": S.number("Height for the same width, 0.5 to 2."),
            "soft": S.number("How far edges are cut off, 0 (sharp) to 2."), "crooked": S.number("How far things lean and wobble, 0 to 2."),
            "sides": S.integer("Sides of round things, 5 to 16."), "pointed": S.number("0 blunt to 1 pointed tops."), "glow": S.number("Strength of glowing parts, 0 to 20."),
            "colors": S.object(properties: Dictionary(uniqueKeysWithValues: GameSetPart.allCases.map { ($0.rawValue, S.string("Such as #6b4a2f.")) }))
        ])
        return [
            MCPToolSchema(
                name: "game_set_looks",
                description: "Start here for a whole set of matching game assets. Give the game in one sentence and get the same five pieces drawn in three looks, to show to the person and let them choose. Changes nothing. Then build with game_set_build.",
                inputSchema: S.object(properties: ["game": text, "theme": theme, "pieces": pieces, "width": S.integer("Width of each picture, 160 to 1024. Default 480.")])),
            MCPToolSchema(
                name: "game_set_build",
                description: "Build a matching set in the chosen look: separate objects that share materials and a palette, with detail levels and collision. Replies with the game check and the rules of the look, so that you can build more pieces that fit. "
                    + "With only look or style, the set that is there changes. Works for any theme: give style your own colors and proportions, and add pieces of your own with the set's materials. One undo step.",
                inputSchema: S.object(properties: [
                    "game": text, "theme": theme, "pieces": pieces,
                    "look": S.string("storybook: round and chunky. clean: few crisp faces. tale: tall, thin and crooked. Default storybook, or the look the set has.", enumValues: GameSetLook.allCases.map(\.rawValue)),
                    "style": style.describing("Your own changes to the look. What you leave out stays."),
                    "seed": S.integer("Another number gives other variants of the same pieces. Default 1."),
                    "island": S.boolean("Stand a new set on a small island with a camera, for a good picture, and at sea with water and sky. It has a collection of its own. Default false.")
                ])),
            MCPToolSchema(
                name: "game_set_check",
                description: "Read the look of the set as rules (materials, colors, thickness, edge widths, triangle budget) and see which pieces don't fit it and why. Call it before you build a piece of your own, and again afterwards.",
                inputSchema: S.object(properties: ["objects": S.array(items: S.string("Object name or UUID."), description: "Default: the set and everything in its collection.")]))
        ]
    }()

    private static func refused(_ message: String) -> MCPToolError { MCPToolError(code: "GAME_SET_REFUSED", message: message + " Nothing was changed.") }

    private func gameSetSettings(_ args: [String: JSONValue], tool: String) throws -> [String: JSONValue] {
        let args = args.filter { !$0.value.isNull }
        if let schema = Self.gameSetSchemas.first(where: { $0.name == tool })?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") { throw Self.refused(problem) }
        return args
    }

    private static func brief(_ args: [String: JSONValue], usual: GameSetTheme? = nil) throws -> (brief: GameSetBrief, notes: [String]) {
        func value<T: RawRepresentable & CaseIterable>(_ text: String, _ kind: String, _ type: T.Type) throws -> T where T.RawValue == String {
            if let found = T.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(text) == .orderedSame }) { return found }
            throw refused("'\(text)' is not a \(kind). Use \(T.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        let text = args["game"]?.stringValue ?? "", theme = try args["theme"]?.stringValue.map { try value($0, "theme", GameSetTheme.self) }
        let pieces = try (args["pieces"]?.arrayValue ?? []).compactMap(\.stringValue).map { try value($0, "piece", GameSetPiece.self) }
        guard text.count <= 2000 else { throw refused("Describe the game in up to 2000 letters.") }
        guard pieces.count <= 40 else { throw refused("A set takes up to 40 pieces at a time.") }
        guard !text.isEmpty || theme != nil || !pieces.isEmpty else { throw refused("Describe the game in 'game', such as \"a cozy pirate island\".") }
        var brief = GameSetBrief(text, theme: theme, pieces: pieces), notes = [String]()
        if theme == nil, !text.isEmpty, !GameSetTheme.allCases.contains(where: { !Set($0.words).isDisjoint(with: brief.words) }) {
            if let usual { brief = GameSetBrief(text, theme: usual, pieces: pieces) } else {
                notes.append("The sentence names no place that MacPoly has ready pieces for, so this is a \(brief.theme.rawValue). Choose a theme and pieces that come close, or give your own style and colors and build pieces that follow its rules.")
            }
        }
        return (brief, notes)
    }

    func handleGameSetLooks(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let args = try gameSetSettings(args, tool: "game_set_looks"), (brief, notes) = try Self.brief(args)
        let width = args["width"]?.intValue ?? 480
        guard (160...1024).contains(width) else { throw Self.refused("width goes from 160 to 1024.") }
        var looks = [JSONValue](), pictures = [MCPContent]()
        for look in GameSetLook.allCases {
            let scene = try DocumentSnapshot.gameSetPreview(brief, style: GameSetStyle(look, in: brief.theme))
            // The same light for all three, so that the choice is about the look.
            let picture = try renderEngine.renderFrame(snapshot: ViewLight.lit(scene, named: "goldenHour") ?? scene, clipID: nil, frame: 0, cameraObjectID: scene.renderSettings.activeCameraID,
                                                       width: width, height: width * 3 / 4, samples: 4, shadingMode: .sceneLit, transparent: false)
            pictures.append(.text("\(look.title) (look: \(look.rawValue))"))
            pictures.append(.image(base64Data: picture.pngData.base64EncodedString(), mimeType: "image/png"))
            looks.append(.object(["look": .string(look.rawValue), "title": .string(look.title), "summary": .string(look.summary)]))
        }
        var reply: [String: JSONValue] = [
            "theme": .string(brief.theme.rawValue), "pieces": .array(brief.pieces.map { .string($0.rawValue) }), "understood": .array(brief.words.map { .string($0) }), "looks": .array(looks),
            "next": .string("Show the person the three pictures and let them choose. Then call game_set_build with the same settings and 'look'.")
        ]
        if !notes.isEmpty { reply["notes"] = .array(notes.map { .string($0) }) }
        return .json(.object(reply), extraContent: pictures)
    }

    func handleGameSetBuild(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let args = try gameSetSettings(args, tool: "game_set_build"), scene = await host.readSnapshot(), present = scene.gameSetStyle
        let member = scene.gameSetPieces.first.flatMap { scene.objects[$0]?.gameSet }
        let onlyLook = args["game"] == nil && args["theme"] == nil && args["pieces"] == nil
        if onlyLook, present == nil { throw Self.refused("There is no set yet. Describe the game in 'game', such as \"a cozy pirate island\".") }
        if onlyLook, args["look"] == nil, args["style"] == nil { throw Self.refused("Say what to build in 'game' or 'pieces', or which 'look' the set should get.") }
        var (brief, notes) = onlyLook ? (GameSetBrief("", theme: member?.theme), []) : try Self.brief(args, usual: member?.theme)
        // More pieces for a set that is there stay in its place, unless another one is asked for.
        if let member, args["theme"] == nil, args["game"] == nil { brief.theme = member.theme }
        var style: GameSetStyle
        if let text = args["look"]?.stringValue {
            guard let look = GameSetLook.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(text) == .orderedSame }) else { throw Self.refused("'\(text)' is not a look. Use \(GameSetLook.allCases.map(\.rawValue).joined(separator: ", ")).") }
            style = GameSetStyle(look, in: brief.theme)
        } else if let present, member?.theme == brief.theme { style = present } else {
            style = GameSetStyle(present.flatMap { p in GameSetLook.allCases.first { $0.title == p.name } } ?? .storybook, in: brief.theme)
        }
        if let own = args["style"]?.objectValue { try Self.change(&style, own) }
        let made: MadeGameSet
        do {
            made = onlyLook ? try scene.gameSetLookCommand(style) : try scene.gameSetCommand(brief, style: style, seed: Int(args["seed"]?.intValue ?? 1), onIsland: args["island"]?.boolValue ?? false)
        } catch let error as PolyCoreError { throw Self.refused(error.localizedDescription) }
        _ = try await host.applyCommand(made.command, label: made.command.undoLabel)
        notes += made.notes
        let done = await host.readSnapshot()
        var reply = try gameSetReport(done, ids: nil)
        reply["objects"] = .array(made.objectIDs.compactMap { id in done.objects[id].map { .object(["name": .string($0.name), "id": .string(id.uuidString), "piece": .string($0.gameSet?.piece.rawValue ?? "")]) } })
        reply["understood"] = .array(brief.words.map { .string($0) })
        let check = try await handleGameAssetCheck(["objects": .array(done.gameSetPieces.map { .string($0.uuidString) })])
        if case .text(let text)? = check.content.first { reply["gameCheck"] = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        if !notes.isEmpty { reply["notes"] = .array(notes.map { .string($0) }) }
        return .json(.object(reply))
    }

    func handleGameSetCheck(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let args = try gameSetSettings(args, tool: "game_set_check"), scene = await host.readSnapshot()
        let ids = try args["objects"]?.arrayValue.map { try $0.compactMap(\.stringValue).map { try resolveObject($0, in: scene).id } }
        guard scene.gameSetStyle != nil else { throw MCPToolError(code: "NO_GAME_SET", message: "There is no game set in this project yet.", suggestedAction: "Make one with game_set_looks and game_set_build.") }
        return .json(.object(try gameSetReport(scene, ids: ids)))
    }

    private static func change(_ style: inout GameSetStyle, _ own: [String: JSONValue]) throws {
        let known = ["name", "chunk", "tall", "soft", "crooked", "sides", "pointed", "glow", "colors"]
        if let odd = own.keys.sorted().first(where: { !known.contains($0) }) { throw refused("'style' has no setting '\(odd)'. It takes \(known.joined(separator: ", ")).") }
        if let name = own["name"]?.stringValue { style.name = name }
        for (key, path) in [("chunk", \GameSetShape.chunk), ("tall", \.tall), ("soft", \.soft), ("crooked", \.crooked), ("pointed", \.pointed)] as [(String, WritableKeyPath<GameSetShape, Double>)] {
            if let value = own[key]?.doubleValue { style.shape[keyPath: path] = value }
        }
        if let sides = own["sides"]?.intValue { style.shape.sides = Int(sides) }
        if let glow = own["glow"]?.doubleValue { style.glow = glow }
        for (key, value) in own["colors"]?.objectValue ?? [:] {
            guard let part = GameSetPart(rawValue: key) else { throw refused("There is no part '\(key)'. Use \(GameSetPart.allCases.map(\.rawValue).joined(separator: ", ")).") }
            style.paints[part]?.color = try color(value.stringValue ?? "", key)
        }
        // A changed ready look gets a name of its own, so that the ready one stays as it is.
        if own["name"] == nil, GameSetLook.allCases.contains(where: { $0.title == style.name }) { style.name = "My \(style.name)" }
    }

    /// The rules of the look, and what does not follow them.
    private func gameSetReport(_ scene: DocumentSnapshot, ids: [ObjectID]?) throws -> [String: JSONValue] {
        guard let style = scene.gameSetStyle, let member = scene.gameSetPieces.first.flatMap({ scene.objects[$0]?.gameSet }) else { return [:] }
        func number(_ value: Double) -> JSONValue { .double((value * 1000).rounded() / 1000) }
        let s = style.shape, fits = try scene.gameSetFit(ids)
        let materials: [JSONValue] = scene.gameSetMaterials.sorted { $0.key.rawValue < $1.key.rawValue }.compactMap { part, id in
            guard let material = scene.materials[id], let paint = style.paints[part] else { return nil }
            return .object(["for": .string(part.rawValue), "material": .string(material.name), "materialID": .string(id.uuidString),
                            "color": .string(PaletteSheet.Swatch(color: paint.color, roughness: 0, metallic: 0).hex)])
        }
        let edges = style.edgeWidth == 0 ? "Keep edges sharp and faces flat and few. No bevels."
            : "Cut edges off by about \(Int((style.edgeWidth * 100).rounded())) cm with one flat step, on pieces as tall as a person."
        let posture = s.crooked < 0.1 ? "Straight and upright." : "Lean and bend things by up to \(Int((s.crooked * 6).rounded())) degrees, each one differently."
        return [
            "look": .object([
                "name": .string(style.name), "theme": .string(member.theme.rawValue), "glow": number(style.glow),
                "chunk": number(s.chunk), "tall": number(s.tall), "soft": number(s.soft), "crooked": number(s.crooked), "sides": .int(Int64(s.sides)), "pointed": number(s.pointed),
                "rules": .array([
                    "Use only the materials listed here, assigned to faces. They follow the project palette, so another look recolors your piece too.",
                    "Posts, trunks and beams are about \(Int((style.postWidth * 100).rounded())) cm thick on something as tall as a person.",
                    "For the same width, things are \(String(format: "%.2f", s.tall)) times as tall as in life.",
                    edges, posture, "Round things have \(s.sides) sides, small ones fewer.",
                    "Stay within \(style.triangles(size: 1)) triangles for pieces up to 1.4 m, \(style.triangles(size: 2)) up to 2.5 m, and \(style.triangles(size: 3)) for buildings.",
                    "The pivot sits on the ground in the middle of the piece, and the front looks to +Z. A door is about 1.1 m tall."
                ].map { .string($0) })
            ]),
            "materials": .array(materials),
            "fit": .array(fits.map { .object(["name": .string($0.name), "id": .string($0.objectID.uuidString), "fits": .bool($0.problems.isEmpty), "triangles": .int(Int64($0.triangles)),
                                              "budget": .int(Int64($0.budget)), "problems": .array($0.problems.map { .string($0) })]) }),
            "allFit": .bool(fits.allSatisfy(\.problems.isEmpty))
        ]
    }
}

private extension JSONValue {
    func describing(_ text: String) -> JSONValue {
        guard case .object(var values) = self else { return self }
        values["description"] = .string(text)
        return .object(values)
    }
}
