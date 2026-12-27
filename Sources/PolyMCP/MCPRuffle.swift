import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation

extension MCPToolRegistry {
    static let ruffleSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        var properties: [String: JSONValue] = [
            "character": S.string("Name or UUID of the character, its armature or something it wears."),
            "action": S.string("add makes a new one. change needs ruffle, and without settings it fits it again. remove needs ruffle. list shows all with their settings.", enumValues: ["add", "change", "remove", "list"]),
            "place": S.string("For add: a skirt at the waist, a collar at the neck, puffed sleeves on both upper arms, or cuffs at both wrists.", enumValues: Ruffle.Place.allCases.map(\.rawValue)),
            "ruffle": S.string("Name or UUID of the ruffle to change or remove."),
            "style": S.string("Begin with a finished look, at its own place. Other settings here change it. heavyCloth is an overskirt with broad, uneven folds, coatTails has a split behind.", enumValues: RuffleStyle.allCases.map(\.rawValue)),
            "layers": S.integer("Tiers above each other, 1 to 8."),
            "print": S.string("A picture on the cloth: card suits with gold trim, only the trim, dots, stripes or checks.", enumValues: ClothPrint.allCases.map(\.rawValue)),
            "edge": S.string("plain, a folded hem, or lace with holes.", enumValues: Ruffle.Edge.allCases.map(\.rawValue)),
            "symbols": S.array(items: S.string("Such as heart 1 -20 0.5 0.8."), description: Ruffle.symbolHelp),
            "stitches": S.boolean("A line of stitches above the edge."),
            "bloomers": S.boolean("Short bloomers under a skirt. They keep hips and upper thighs covered in every pose. On unless turned off."),
            "color": S.string("The cloth, such as #f0e6d2."), "trim": S.string("Lace and stitches, such as #fff8e8."),
            "seed": S.integer("Another number gives other folds, 0 to 1000000."),
            "triangles": S.integer("The most triangles it may have. 0 takes the limit away. If it is too small, the reply names the smallest that works.")
        ]
        for setting in Ruffle.numbers { properties[setting.key] = S.number("\(setting.help) \(setting.range.lowerBound) to \(setting.range.upperBound).") }
        return [MCPToolSchema(
            name: "character_ruffle",
            description: "Gather cloth into folds on a character: layered skirts, overskirts, collars, puffed sleeves and cuffs, with lace. It fits the body and its clothes and bends with it. Put clothes on first. One undo step.",
            inputSchema: S.object(properties: properties, required: ["character", "action"]))]
    }()

    func handleRuffle(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_RUFFLE", message: message + " Nothing was changed.") }
        if let schema = Self.ruffleSchemas.first?.inputSchema {
            if let problem = Self.mistyped(.object(args), schema, "arguments") { throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.") }
            let known = Set(schema["properties"]?.objectValue?.keys.map { $0 } ?? []), unknown = args.keys.filter { !known.contains($0) }.sorted()
            guard unknown.isEmpty else { throw refused("There is no setting \(unknown.joined(separator: ", ")).") }
        }
        let scene = await host.readSnapshot(), name = try requireString("character", in: args), action = try requireString("action", in: args), rig: SkeletonID
        if let found = scene.skeletons.values.first(where: { $0.id.uuidString.lowercased() == name.lowercased() || $0.name.lowercased() == name.lowercased() }) { rig = found.id } else {
            let object = try resolveObject(name, in: scene)
            guard let own = object.kind.meshData?.skinBinding?.skeletonID else { throw refused("‘\(object.name)’ follows no armature. Give it bones with rig_add_human first.") }
            rig = own
        }
        guard let wearer = scene.wearer(following: rig) else { throw refused("No mesh follows this armature, so there is nobody to dress.") }
        func report(_ id: ObjectID, _ scene: DocumentSnapshot) -> JSONValue {
            guard let object = scene.objects[id], let ruffle = object.ruffle else { return .null }
            var all: [String: JSONValue] = [
                "ruffle": .string(object.name), "objectID": .string(id.uuidString), "place": .string(ruffle.place.rawValue), "layers": .int(Int64(ruffle.layers)), "print": .string(ruffle.print.rawValue), "edge": .string(ruffle.edge.rawValue),
                "symbols": .array(ruffle.symbols.map { .string($0.text) }), "stitches": .bool(ruffle.isStitched), "bloomers": .bool(ruffle.hasBloomers), "seed": .int(Int64(ruffle.seed)), "triangles": .int(Int64(object.kind.meshData.flatMap { scene.meshes[$0.meshID] }?.triangleCount ?? 0)),
                "materials": .array((object.kind.meshData?.materialSlots ?? []).compactMap { $0.flatMap { scene.materials[$0] }.map { .string($0.name) } })
            ]
            if let limit = ruffle.triangles { all["limit"] = .int(Int64(limit)) }
            for setting in Ruffle.numbers { all[setting.key] = .double(ruffle[keyPath: setting.path]) }
            return .object(all)
        }
        func chosen() throws -> ObjectID {
            let object = try resolveObject(try requireString("ruffle", in: args), in: scene)
            guard scene.ruffles(on: wearer).contains(object.id) else { throw refused("‘\(object.name)’ is no ruffle on this character.") }
            return object.id
        }
        do {
            var settings = args
            for key in ["character", "action", "place", "ruffle"] { settings[key] = nil }
            for key in ["color", "trim"] { if let text = args[key]?.stringValue { let c = try Self.color(text, key); settings[key] = .array([.double(c.x), .double(c.y), .double(c.z)]) } }
            switch action {
            case "list": return .json(.object(["ruffles": .array(scene.ruffles(on: wearer).map { report($0, scene) })]))
            case "remove":
                let id = try chosen(), command = try HairMotion.adding(to: scene.ruffleRemovalCommand(id), of: rig, in: scene)
                let done = try await applyRigging(command, from: scene, label: command.undoLabel)
                return .json(.object(["ruffles": .array(done.ruffles(on: wearer).map { report($0, done) })]))
            case "add", "change":
                let old = action == "change" ? try chosen() : nil
                guard let place = old.flatMap({ scene.objects[$0]?.ruffle?.place }) ?? args["place"]?.stringValue.flatMap(Ruffle.Place.init) ?? RuffleStyle.place(of: args["style"]?.stringValue) else { throw refused("Name a place: \(Ruffle.Place.allCases.map(\.rawValue).joined(separator: ", ")).") }
                if old != nil, let other = args["place"]?.stringValue, other != place.rawValue { throw refused("A ruffle stays where it is. Add one for another place.") }
                let ruffle = try Ruffle.changing(old.flatMap { scene.objects[$0]?.ruffle } ?? Ruffle(place), json: JSONEncoder().encode(settings), context: "character_ruffle")
                let made = try scene.ruffleCommand(ruffle, on: wearer, replacing: old), done = try await applyRigging(HairMotion.adding(to: made.command, of: rig, in: scene), from: scene, label: made.command.undoLabel)
                var answer = report(made.id, done)
                if made.newBones > 0, case .object(var all) = answer { all["note"] = .string("This change made the bones of the skirt anew. \(made.newBones) came that were not there before. Undo it, or reduce them again."); answer = .object(all) }
                return .json(answer)
            default: throw refused("Use add, change, remove or list.")
            }
        } catch let error as MCPToolError { throw error } catch { throw MCPToolError(code: "RUFFLE_REFUSED", message: error.localizedDescription + " Nothing was changed.") }
    }
}
