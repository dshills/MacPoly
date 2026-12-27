import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation

extension MCPToolRegistry {
    static let outfitSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let kinds = Garment.Kind.allCases.map(\.rawValue)
        return [MCPToolSchema(
            name: "character_dress",
            description: "Dress a character in clothes that fit its body, bend with it and go out to games with it. Call it again to change them. Replies where skin shows in its clips. One undo step.",
            inputSchema: S.object(properties: [
                "character": S.string("Name or UUID of the character, its armature or a piece of its clothing."),
                "outfit": S.string("Clothes that go together. everyday: T-shirt, trousers, low boots. explorer: trousers, shirt, boots, jacket, hat. rider and winter: a jacket and boots, no hat.", enumValues: Outfit.allCases.map(\.rawValue)),
                "pieces": S.array(items: S.string("A piece.", enumValues: kinds), description: "Pieces to put on, or to change when they are worn. The settings below go to these, or to all it wears when none is named."),
                "takeOff": S.array(items: S.string("A piece.", enumValues: kinds), description: "Pieces to take off."),
                "replace": S.boolean("True takes off everything that is not named here. Default false."),
                "looseness": S.number("0 close to the body to 1 wide."),
                "length": S.number("0.3 to 1.2, where 1 is usual: the hem of a shirt or jacket, the legs of trousers, the height of boots, the brim of a hat, how far gloves reach up the arm."),
                "sleeves": S.number("For a shirt or jacket: 0 to 1. 0.25 is a T-shirt, 1 ends at the wrist. For gloves, how much of the fingers they cover: 0 ends at the knuckles, 0.2 below the first joint, 1 covers the tips. Free fingers need full hands."),
                "shirtShape": S.string("For a shirt. plain hangs at the hips. blouse tucks the hem into a bodice and adds a gathered button front.", enumValues: Garment.ShirtShape.allCases.map(\.rawValue)),
                "bootShape": S.string("For boots. soft follows the foot on a flat sole. heeled has a block heel, a slim ankle and a worn toe.", enumValues: Garment.BootShape.allCases.map(\.rawValue)),
                "color": S.string("Such as #6b3a1e. Default: the colors of the outfit, or of the project palette."), "trim": S.string("The color of collars, cuffs, soles and hat bands."),
                "triangles": S.integer("A limit for all clothes together. If it is too small, the reply names the smallest that works.")
            ], required: ["character"]))]
    }()

    func handleDress(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SETTING", message: message + " Nothing was changed.") }
        if let schema = Self.outfitSchemas.first?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let scene = await host.readSnapshot(), name = try requireString("character", in: args), rig: SkeletonID
        if let found = scene.skeletons.values.first(where: { $0.id.uuidString.lowercased() == name.lowercased() || $0.name.lowercased() == name.lowercased() }) { rig = found.id } else {
            let object = try resolveObject(name, in: scene)
            guard let own = object.kind.meshData?.skinBinding?.skeletonID else { throw refused("‘\(object.name)’ follows no armature. Give it bones with rig_add_human first.") }
            rig = own
        }
        guard let wearer = scene.wearer(following: rig) else { throw refused("No mesh follows this armature, so there is nobody to dress.") }
        do {
            var request = OutfitRequest()
            if let text = args["outfit"]?.stringValue {
                guard let outfit = Outfit(rawValue: text.lowercased()) else { throw refused("'\(text)' is not an outfit. Use \(Outfit.allCases.map(\.rawValue).joined(separator: ", ")).") }
                request.outfit = outfit
            }
            request.pieces = try OutfitRequest.kinds(args["pieces"]?.arrayValue?.compactMap(\.stringValue))
            request.takeOff = try OutfitRequest.kinds(args["takeOff"]?.arrayValue?.compactMap(\.stringValue))
            request.replaces = args["replace"]?.boolValue ?? false
            (request.looseness, request.length, request.sleeves) = (args["looseness"]?.doubleValue, args["length"]?.doubleValue, args["sleeves"]?.doubleValue)
            if let value = args["shirtShape"] {
                guard let name = value.stringValue, let shape = Garment.ShirtShape(rawValue: name) else { throw refused("Use plain or blouse for shirtShape.") }
                request.shirtShape = shape
            }
            if let name = args["bootShape"]?.stringValue {
                guard let shape = Garment.BootShape(rawValue: name) else { throw refused("'\(name)' is not a boot shape. Use \(Garment.BootShape.allCases.map(\.rawValue).joined(separator: " or ")).") }
                request.bootShape = shape
            }
            if let color = args["color"]?.stringValue { request.color = try Self.color(color, "cloth") }
            if let trim = args["trim"]?.stringValue { request.trim = try Self.color(trim, "trim") }
            let limit = args["triangles"]?.intValue
            if let limit, limit < 4 { throw refused("triangles must be 4 or more.") }
            // With only the required character argument this is the same as Fit Again.
            let made = try scene.dressCommand(request.wardrobe(from: scene.wardrobe(on: wearer)), on: wearer, triangles: limit, refit: args.count == 1)
            let command = try scene.objects[wearer]?.kind.meshData?.skinBinding.map { try HairMotion.adding(to: made.command, of: $0.skeletonID, in: scene) } ?? made.command
            let done = try await applyRigging(command, from: scene, label: made.command.undoLabel)
            var reply: [String: JSONValue] = [
                "character": .string(done.objects[wearer]?.name ?? ""), "triangles": .int(Int64(made.pieces.reduce(0) { $0 + $1.triangles })),
                "pieces": .array(made.pieces.map { .object(["piece": .string($0.kind.rawValue), "object": .string(done.objects[$0.id]?.name ?? ""), "objectID": .string($0.id.uuidString), "triangles": .int(Int64($0.triangles))]) })
            ]
            let before = try? scene.heelHeight(of: wearer).height, now = try? done.heelHeight(of: wearer).height
            if let before, let now, abs(before - now) > 1e-6 {
                reply["heelHeight"] = .double((now * 10_000).rounded() / 10_000)
                let layered = done.layeredClips(of: wearer)
                reply["heels"] = .string((now > 0 ? "The figure stands on its heels now, and its clips and saved poses went along." : "The figure stands flat again, and its clips and saved poses went along.")
                    + (layered.isEmpty ? "" : " Layers in these clips did not, so look at their feet: \(layered.prefix(5).joined(separator: ", "))."))
            }
            // A quick look: detailed figures at fewer moments.
            let isLarge = (done.objects[wearer]?.kind.meshData).flatMap { done.meshes[$0.meshID] }?.faceCount ?? 0 > 4000
            let found = made.pieces.isEmpty ? [] : try OutfitCheck.findings(for: wearer, every: isLarge ? 12 : 4, in: done)
            reply["showsThrough"] = .array(found.map { f in
                .object(["clip": .string(f.clip), "frame": .int(Int64(f.frame)), "what": .string(f.under), "through": .string(f.piece), "bone": .string(f.bone), "millimeters": .double((f.depth * 10_000).rounded() / 10)])
            })
            if !found.isEmpty { reply["note"] = .string("Something comes through the clothes in these clips. More looseness helps.") }
            return .json(.object(reply))
        } catch let error as MCPToolError { throw error } catch { throw MCPToolError(code: "OUTFIT_REFUSED", message: error.localizedDescription + " Nothing was changed.") }
    }
}
