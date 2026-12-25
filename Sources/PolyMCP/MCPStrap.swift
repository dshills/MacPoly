import Foundation
import PolyCore

extension MCPToolRegistry {
    static let strapSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let fitting = S.object(properties: [
            "kind": S.string("buckle, loop and rivet lie on the strap. The others hang from it, each on a bone of its own.", enumValues: Strap.Fitting.Kind.allCases.map(\.rawValue)),
            "place": S.number("Its place along the strap: 0 at the buckle end, 1 at the other end. Default 0."), "size": S.number("0.2 to 5, where 1 suits the width of the strap."),
            "count": S.integer("How many. Default 1."), "spacing": S.number("From one to the next, as a share of the strap. Default 0.05.")
        ], required: ["kind"])
        return [MCPToolSchema(
            name: "character_strap",
            description: "Put belts, straps, cuffs, boot lacing, buckles and hanging pouches on a character, or change them. They lie on its clothes and move with it. One undo step.",
            inputSchema: S.object(properties: [
                "character": S.string("Name or UUID of the character, its armature or something it wears. Dress it first."),
                "set": S.string("A ready set. corset is the bodice with three buckled straps. belt is a tool belt with a pouch, vial, key, watch and a long strap with a ring. bracers are wide cuffs with two straps each. boots has soles, lacing and four straps.", enumValues: StrapSet.allCases.map(\.rawValue)),
                "strap": S.string("Name or UUID of a strap it wears, to change or remove that one. Without it, a new strap is added."),
                "remove": S.boolean("True takes off the named strap, or all of them when none is named."),
                "name": S.string("Name of a new strap."),
                "form": S.string("Default strap. lacing is a cord between two rows of eyelets, corset a bodice with boning, sole a thick sole with a heel for a boot.", enumValues: Strap.Form.allCases.map(\.rawValue)),
                "part": S.string("The part of the body it goes around, or up along with span.", enumValues: Strap.Part.allCases.map(\.rawValue)),
                "height": S.number("How far up the part: 0 at its lower end to 1 at its upper end."),
                "span": S.number("0 goes around the part. More goes up along it, over this share of the part. A lacing needs it. Over a shoulder: how far down both ends reach."),
                "sweep": S.number("Degrees that it goes around: 360 closes, less leaves both ends open. turn is then its middle."),
                "tilt": S.number("Degrees that it leans to the side, -60 to 60."), "lean": S.number("Degrees that it leans to the front, -60 to 60."),
                "turn": S.number("Where it closes: degrees from the front of the body toward its left. 0 is the front."),
                "points": S.array(items: S.array(items: S.number("A coordinate."), description: "x, y, z."), description: "Instead of a part: places on the surface that it runs along, in the space of the character."),
                "closed": S.boolean("For points: true goes back to the first point."),
                "width": S.number("Meters. For a lacing, from one row of eyelets to the other. For a corset or a sole, its height."), "thickness": S.number("Meters. For a lacing, of the cord."),
                "edge": S.number("0 square to 1 round."), "overlap": S.number("How far the end goes on beyond the buckle, in meters."), "holes": S.integer("0 to 24."),
                "stitched": S.boolean("A line of stitches along both edges."), "eyelets": S.integer("For a lacing: 2 to 40 pairs."), "bow": S.boolean("For a lacing: ends in a bow."),
                "panels": S.integer("For a corset: 4 to 32."), "dip": S.number("For a corset: how far its lower edge comes to a point in front, in meters."),
                "fittings": S.array(items: fitting, description: "Everything on the strap. This list takes the place of the old one."),
                "leather": S.string("Such as #6b4a2f."), "metal": S.string("The color of buckles and hooks."), "thread": S.string("The color of stitches and cords."),
                "detail": S.number("0.5 is light for games, 1 is usual, 2 is for close-ups.")
            ], required: ["character"]))]
    }()

    func handleStrap(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "STRAP_REFUSED", message: message + " Nothing was changed.") }
        if let schema = Self.strapSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let scene = await host.readSnapshot(), name = try requireString("character", in: args), rig: SkeletonID
        if let found = scene.skeletons.values.first(where: { $0.id.uuidString.lowercased() == name.lowercased() || $0.name.lowercased() == name.lowercased() }) { rig = found.id } else {
            let object = try resolveObject(name, in: scene)
            guard let own = object.kind.meshData?.skinBinding?.skeletonID else { throw refused("‘\(object.name)’ follows no armature. Give it bones with rig_add_human first.") }
            rig = own
        }
        guard let wearer = scene.wearer(following: rig) else { throw refused("No mesh follows this armature, so there is nobody to wear a strap.") }
        let target = try args["strap"]?.stringValue.map { try resolveObject($0, in: scene) }
        if let target, target.strap == nil { throw refused("‘\(target.name)’ is not a strap with settings.") }
        do {
            let set = try args["set"]?.stringValue.map { text in
                guard let set = StrapSet(rawValue: text.lowercased()) else { throw refused("'\(text)' is not a set. Use \(StrapSet.allCases.map(\.rawValue).joined(separator: ", ")).") }
                return set
            }
            let settings = args.filter { !["character", "set", "strap", "remove"].contains($0.key) }
            let edit = settings.isEmpty ? nil : try JSONDecoder().decode(StrapEdit.self, from: JSONEncoder().encode(JSONValue.object(settings)))
            let made = try scene.strapChange(on: wearer, set: set, edit: edit, target: target?.id, remove: args["remove"]?.boolValue ?? false)
            let done = try await applyRigging(made.command, from: scene, label: made.command.undoLabel), report = done.strapReport(made.straps)
            return .json(.object([
                "character": .string(done.objects[wearer]?.name ?? ""), "triangles": .int(Int64(report.reduce(0) { $0 + $1.triangles })),
                "straps": .array(report.map { .object(["object": .string($0.name), "objectID": .string($0.id.uuidString), "triangles": .int(Int64($0.triangles)), "hooks": .array($0.hooks.map(JSONValue.string))]) }),
                "worn": .array(done.straps(on: wearer).map { .string(done.objects[$0]?.name ?? "") })
            ]))
        } catch let error as MCPToolError { throw error } catch { throw refused(error.localizedDescription) }
    }
}
