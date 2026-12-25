import Foundation
import PolyCore

extension MCPToolRegistry {
    static let hairSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "character_hair",
            description: "Give a character hair that fits its head, follows it in every clip and goes out to games with it. Call it again to change that hair. One undo step.",
            inputSchema: S.object(properties: [
                "character": S.string("Name or UUID of the character, its armature or its hair."),
                "style": S.string("The cut. Default short. Another style brings its own curl, mess and part.", enumValues: HairStyle.Cut.allCases.map(\.rawValue)),
                "finish": S.string("Default locks: solid forms of 900 to 2,600 triangles for low-poly characters. cards: strips with a picture of strands, for detailed game characters. strands: fine hairs for close-ups, which game files do not contain.", enumValues: HairStyle.Finish.allCases.map(\.rawValue)),
                "length": S.number("0.3 to 3, where 1 is usual for the style."), "volume": S.number("0.3 to 2.5, where 1 is usual for the style."),
                "part": S.number("Where the hair parts: -1 at the character's right, 0 in the middle, 1 at the left."),
                "curl": S.number("0 straight to 1 curly."), "mess": S.number("0 tidy to 1 wild."),
                "density": S.number("0.3 to 4, where 1 is usual. More locks need more triangles."), "seed": S.integer("Another number lays the locks a little differently."),
                "color": S.string("Such as #6b3a1e. It also colors the painted scalp and, unless they have a color of their own, the brows. Default: the hair color of the character.")
            ], required: ["character"]))]
    }()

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
        var style = HairStyle.changing(old.flatMap { scene.objects[$0]?.hair }, to: try choice(HairStyle.Cut.self, "style"))
        if let finish = try choice(HairStyle.Finish.self, "finish") { style.finish = finish }
        for (field, key) in [(\HairStyle.length, "length"), (\.volume, "volume"), (\.part, "part"), (\.curl, "curl"), (\.mess, "mess"), (\.density, "density")] { if let value = args[key]?.doubleValue { style[keyPath: field] = value } }
        if let seed = args["seed"]?.intValue {
            guard seed >= 0 else { throw refused("seed must be 0 or more.") }
            style.seed = UInt64(seed)
        }
        if let color = args["color"]?.stringValue { style.color = try Self.color(color, "hair") } else if old == nil, let own = scene.hairColor(of: wearer) { style.color = own }
        do {
            let made = try scene.hairCommand(style, on: wearer, replacing: old)
            let done = try await applyRigging(made.command, from: scene, label: old == nil ? "Add Hair" : "Edit Hair")
            var reply: [String: JSONValue] = ["object": .string(done.objects[made.objectID]?.name ?? ""), "objectID": .string(made.objectID.uuidString), "triangles": .int(Int64(made.triangles))]
            if style.finish == .strands { reply["note"] = .string("Game files contain only the scalp of this hair. Use the finish cards or locks for a game.") }
            return .json(.object(reply))
        } catch let error as PolyCoreError { throw MCPToolError(code: "HAIR_REFUSED", message: error.localizedDescription + " Nothing was changed.") }
    }
}
