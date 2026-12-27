import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation

extension MCPToolRegistry {
    static let hairSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "character_hair",
            description: "Give a character hair that fits its head, follows it in every clip and goes out to games with it. Call it again to change that hair. One undo step.",
            inputSchema: S.object(properties: [
                "character": S.string("Name or UUID of the character, its armature or its hair."),
                "style": S.string("The cut. Default short. Another style brings its own curl, mess and part. \(LayeredCut.allCases.map(\.toolName).joined(separator: ", ")) are drawn in layers of pointed locks and braids, for anime and game characters.", enumValues: HairStyle.styleNames),
                "finish": S.string("Default locks: solid forms of 900 to 2,600 triangles for low-poly characters. cards: strips with a picture of strands, for detailed game characters. strands: fine hairs for close-ups, which game files do not contain.", enumValues: HairStyle.Finish.allCases.map(\.rawValue)),
                "length": S.number("0.3 to 3, where 1 is usual for the style."), "volume": S.number("0.3 to 2.5, where 1 is usual for the style."),
                "part": S.number("Where the hair parts: -1 at the character's right, 0 in the middle, 1 at the left."),
                "curl": S.number("0 straight to 1 curly."), "mess": S.number("0 tidy to 1 wild."),
                "density": S.number("0.3 to 4, where 1 is usual. More locks need more triangles."), "seed": S.integer("Another number lays the locks a little differently."),
                "color": S.string("Such as #6b3a1e. It also colors the painted scalp and, unless they have a color of their own, the brows. Default: the hair color of the character."),
                "layers": hairLayers,
                "picture": S.object(properties: [
                    "center": .object(["type": .string("array"), "description": .string("[x, y]: the middle of the head in the picture, in pixels from its upper left corner."), "items": .object(["type": .string("number")]), "minItems": .int(2), "maxItems": .int(2)]),
                    "size": S.number("The height of the head from chin to crown, without its hair, in pixels."),
                    "turn": S.number("Degrees that the head looks to the right of the picture, or to the left with a minus. Default 0."),
                    "nod": S.number("Degrees that it looks down. Default 0."), "lean": S.number("Degrees that it tips toward the right of the picture. Default 0.")
                ], required: ["center", "size"]),
                "swing": S.number("For drawn styles: how far braids and long locks swing behind the head. 0 keeps them fixed to it and gives them no bones, 1 swings freely. Default 0.7."),
                "stiffness": S.number("For drawn styles: 0 is loose and slow, 1 springy and quick. Default 0.35."),
                "overEyes": S.number("For drawn styles: how much of the eyes the hair may cover. 0 ends every lock above them or bends it around them, 1 lets it fall as drawn. Default 0.3."),
                "shineHeight": S.number("For drawn styles: how high the band of light runs, from 0 over the fringe to 1 near the top of the head. A new drawn style has 0.25. Each layer says with shine how wide it is there."),
                "shineStrength": S.number("For drawn styles: how bright the band of light is, from 0 like the hair to 1 white. A new drawn style has 0.65."),
                "darkness": S.number("For drawn styles: how dark the gaps between locks, roots and undersides are, from 0 like the hair to 1 black. A new drawn style has 0.55."),
                "ribbonColor": S.string("For drawn styles: the color of the ribbons, such as #8c0f1e.")
            ], required: ["character"]))]
    }()

    /// What one change to a layer can hold.
    private static var hairLayers: JSONValue {
        typealias S = MCPSchemaBuilder
        func list(_ words: String, of item: JSONValue, _ limits: [String: JSONValue] = [:]) -> JSONValue {
            .object(limits.merging(["type": .string("array"), "description": .string(words), "items": item]) { $1 })
        }
        let point = list("[x, y, z]: x to the left of the head, y up from its middle, z to the face. 1 is the height of the head.", of: .object(["type": .string("number")]), ["minItems": .int(3), "maxItems": .int(3)])
        var fields: [String: JSONValue] = [
            "name": S.string("The layer to change, such as Fringe. A name that no layer has makes a new one."),
            "rename": S.string("Its new name."), "like": S.string("For a new layer: the layer it starts as."), "remove": S.boolean("Takes the layer away."),
            "kind": S.string("locks are solid pointed locks. braid is a plaited braid along each guide. bow pins a ribbon at the first point, aimed toward the second. Set width, thickness, twist and length.", enumValues: HairLayer.Kind.allCases.map(\.rawValue)),
            "guides": list("Curves that the locks follow. Replaces all guides of the layer.", of: list("The points of one guide, from root to tip.", of: point)),
            "traced": list("Instead of guides: lines drawn over a picture, from root to tip. MacPoly lays them on the head as it stands in picture.", of: list("The points of one line.", of: list("[x, y] in pixels. A third number is the height over the skin, where 1 is the height of the head and 0.1 is usual. A fourth replaces it with the depth toward the viewer from the middle of the head, for hair that hangs free.", of: .object(["type": .string("number")]), ["minItems": .int(2), "maxItems": .int(4)]))),
            "mirrored": S.boolean("Also grows on the other side of the head."), "ribbon": S.boolean("Ties the end of a braid, or the roots of locks that hang from one place, with a ribbon and a bow."),
            "seed": S.integer("Another number lays the locks a little differently.")
        ]
        for setting in HairLayerSetting.all {
            let words = "\(setting.words) \(setting.range.lowerBound.formatted(.number.locale(Locale(identifier: "en_US")))) to \(setting.range.upperBound.formatted(.number.locale(Locale(identifier: "en_US"))))."
            fields[setting.key] = setting.isWhole ? S.integer(words) : S.number(words)
        }
        return list("Changes the layers of a drawn style, in this order. What you leave out stays. Call the tool with only character to list all layers with their guides.", of: S.object(properties: fields, required: ["name"]))
    }

    func handleHair(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SETTING", message: message + " Nothing was changed.") }
        if let schema = Self.hairSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let scene = await host.readSnapshot(), name = try requireString("character", in: args)
        // The rig, the figure or its hair, by ID or by a name that only one of them has.
        let rig: SkeletonID, named: ObjectID?
        if let found = try SkeletonID(uuidString: name).flatMap({ scene.skeletons[$0] }) ?? oneNamed(name, "armatures", in: Array(scene.skeletons.values), name: \.name, id: \.id.uuidString) { (rig, named) = (found.id, nil) } else {
            let object = try resolveObject(name, in: scene)
            guard let own = object.kind.meshData?.skinBinding?.skeletonID else { throw refused("‘\(object.name)’ follows no armature. Give it bones with rig_add_human first.") }
            (rig, named) = (own, object.hair == nil ? nil : object.id)
        }
        guard let wearer = scene.wearer(following: rig) else { throw refused("No mesh follows this armature, so there is no head to put hair on.") }
        let old = named ?? scene.hair(on: wearer).first
        func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ key: String) throws -> T? where T.RawValue == String {
            guard let text = args[key]?.stringValue else { return nil }
            guard let found = T(rawValue: text.lowercased()) else { throw refused("'\(text)' is not a choice for \(key). Use \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return found
        }
        let now = old.flatMap { scene.objects[$0]?.hair }
        func listed(_ style: HairStyle) throws -> JSONValue? {
            try style.layers.map { try JSONDecoder().decode(JSONValue.self, from: JSONSerialization.data(withJSONObject: $0.map(\.report))) }
        }
        if Set(args.keys) == ["character"], let old, let object = scene.objects[old], let now, let layers = try listed(now), let mesh = object.kind.meshData.flatMap({ scene.meshes[$0.meshID] }) {
            return .json(.object(["object": .string(object.name), "objectID": .string(old.uuidString), "triangles": .int(Int64(mesh.cornerCount - 2 * mesh.faceCount)), "layers": layers,
                                  "shineHeight": .double(now.tones.shineHeight), "shineStrength": .double(now.tones.shineStrength),
                                  "darkness": .double(now.tones.darkness)]))
        }
        let drawn = args["style"]?.stringValue.flatMap(LayeredCut.init(toolName:))
        if let text = args["style"]?.stringValue, drawn == nil, HairStyle.Cut(rawValue: text.lowercased()) == nil { throw refused("'\(text)' is not a choice for style. Use \(HairStyle.styleNames.joined(separator: ", ")).") }
        var style = HairStyle.changing(now, to: drawn == nil ? try choice(HairStyle.Cut.self, "style") : nil)
        if let finish = try choice(HairStyle.Finish.self, "finish") { style.finish = finish }
        for (field, key) in [(\HairStyle.length, "length"), (\.volume, "volume"), (\.part, "part"), (\.curl, "curl"), (\.mess, "mess"), (\.density, "density")] { if let value = args[key]?.doubleValue { style[keyPath: field] = value } }
        if let seed = args["seed"]?.intValue {
            guard seed >= 0 else { throw refused("seed must be 0 or more.") }
            style.seed = UInt64(seed)
        }
        if let color = args["color"]?.stringValue { style.color = try Self.color(color, "hair") } else if old == nil, let own = scene.hairColor(of: wearer) { style.color = own }
        do {
            if let drawn { style = try scene.drawnStyle(drawn, on: wearer, from: style) }
            if style.layers != nil, ["length", "volume", "part", "curl", "mess", "density"].contains(where: { args[$0] != nil }) || drawn != nil && args["finish"].map({ $0.stringValue?.lowercased() != "locks" }) == true { throw PolyCoreError.invalidOperation(HairStyle.layersDecide) }
            if let edits = args["layers"] { 
                let picture = try args["picture"].map { try JSONDecoder().decode(HairTrace.self, from: JSONEncoder().encode($0)) }
                style = try style.applying(HairLayerEdit.laid(JSONDecoder().decode([HairLayerEdit].self, from: JSONEncoder().encode(edits)), from: picture) { try scene.hairHead(of: wearer) })
            }
            style = try style.swinging(args["swing"]?.doubleValue, args["stiffness"]?.doubleValue).covering(args["overEyes"]?.doubleValue)
                .toned(shineHeight: args["shineHeight"]?.doubleValue, shineStrength: args["shineStrength"]?.doubleValue, darkness: args["darkness"]?.doubleValue)
            if let color = args["ribbonColor"]?.stringValue { style = try style.tied(with: Self.color(color, "ribbon")) }
            let made = try scene.hairCommand(style, on: wearer, replacing: old)
            let command = try scene.objects[wearer]?.kind.meshData?.skinBinding.map { try HairMotion.adding(to: made.command, of: $0.skeletonID, in: scene) } ?? made.command
            let done = try await applyRigging(command, from: scene, label: old == nil ? "Add Hair" : "Edit Hair")
            var reply: [String: JSONValue] = ["object": .string(done.objects[made.objectID]?.name ?? ""), "objectID": .string(made.objectID.uuidString), "triangles": .int(Int64(made.triangles))]
            if let layers = try listed(style) {
                let swing = style.swing ?? HairSwing()
                (reply["layers"], reply["swing"], reply["stiffness"], reply["overEyes"]) = (layers, .double(swing.swing), .double(swing.stiffness), .double(style.overEyes))
                (reply["shineHeight"], reply["shineStrength"], reply["darkness"]) = (.double(style.tones.shineHeight), .double(style.tones.shineStrength), .double(style.tones.darkness))
            }
            let notes = [made.newBones.note, style.finish == .strands ? "Game files contain only the scalp of this hair. Use the finish cards or locks for a game." : nil].compactMap { $0 }
            if !notes.isEmpty { reply["note"] = .string(notes.joined(separator: " ")) }
            return .json(.object(reply))
        } catch let error as PolyCoreError { throw MCPToolError(code: "HAIR_REFUSED", message: error.localizedDescription + " Nothing was changed.") }
        catch let error as AutomationError { throw refused(error.localizedDescription) }
        catch is DecodingError { throw refused("layers is a list of changes, each with the name of a layer, and picture says where the head stands in it.") }
    }
}
