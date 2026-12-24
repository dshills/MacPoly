import Foundation
import PolyCore
import PolyEvaluation
import simd

extension MCPToolRegistry {
    static let wearSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "object_wear", description: "Age a mesh object along its own shape: worn edges, crevice dirt, dust, drips, fingerprints and wetness, baked into image maps on a material of its own. Materials with a real size keep their full detail below the wear. The original material stays untouched. apply starts from the object's present wear settings, or from a preset, and changes only what you pass. It also brings outdated wear up to date. remove restores the original. inspect reports settings, readiness and whether the wear is current.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("Operation", enumValues: ["apply", "remove", "inspect"]),
                    "preset": S.string("Starting point. Widths follow the object's size.", enumValues: SurfaceWearPreset.allCases.map(\.rawValue)),
                    "edges": S.boolean("Show worn edges."),
                    "edgeAmount": S.number("Opacity of worn edges, 0 to 1."),
                    "edgeWidth": S.number("Reach of worn edges in meters, before the object's scale."),
                    "edgeBreakup": S.number("0 is an even band, 1 leaves scattered chips."),
                    "edgeColor": S.vec3("Linear RGB of worn edges."),
                    "wornRoughness": S.number("Roughness of worn edges, 0 to 1."),
                    "wornMetalness": S.number("Metalness of worn edges, 0 to 1."),
                    "dirt": S.boolean("Show dirt in enclosed places."),
                    "dirtAmount": S.number("Opacity of dirt, 0 to 1."),
                    "dirtWidth": S.number("Reach of dirt in meters, before the object's scale."),
                    "dirtBreakup": S.number("0 is even, 1 is blotchy."),
                    "dirtColor": S.vec3("Linear RGB of dirt."),
                    "dust": S.number("Dust that settles on top where nothing is above it, 0 to 1. 0 turns it off."),
                    "drips": S.number("Streaks that run down from ledges and round tops, 0 to 1. They take the dirt's color when dirt is on. 0 turns them off."),
                    "fingerprints": S.number("Finger-size marks that dull the shine, 0 to 1. 0 turns them off."),
                    "wetness": S.number("Water that pools on top first, then covers everything rain can reach, 0 to 1. 0 turns it off."),
                    "seed": S.integer("Variation, 0 to 4294967295."),
                    "resolution": S.integer("Width and height of each image: 256, 512, 1024, 2048 or 4096."),
                    "unwrap": S.boolean("Allow a new UV layout when the object has none that works. Default false."),
                    "includeSharing": S.boolean("Also apply to or remove from the other unlocked objects with the same original material. Default false.")
                ], required: ["object", "action"]))
        ]
    }()

    func handleWear(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let action = try requireString("action", in: args), id = object.id
        guard ["apply", "remove", "inspect"].contains(action) else {
            throw MCPToolError(code: "INVALID_ACTION", message: "Use apply, remove or inspect.")
        }
        let evaluator = renderEngine.evaluator
        let command: DocumentCommand
        var notes = [String]()
        if action == "remove" {
            guard object.surfaceWear != nil else { throw MCPToolError(code: "WEAR_NOT_FOUND", message: "‘\(object.name)’ has no wear to remove.") }
            var ids = [id]
            if args["includeSharing"]?.boolValue == true {
                ids += try SurfaceWearBaker.inspect(objectID: id, in: snapshot, evaluator: evaluator).sharing.filter { snapshot.objects[$0]?.surfaceWear != nil }
            }
            command = SurfaceWearBaker.removal(of: ids)
        } else {
            let state = try SurfaceWearBaker.inspect(objectID: id, in: snapshot, evaluator: evaluator)
            if action == "inspect" { return wearReport(id, state: state, in: snapshot, notes: state.notes) }
            let recipe = try wearRecipe(args, current: object.surfaceWear?.recipe, size: state.size)
            let result = try SurfaceWearBaker.bake(objects: [id] + (args["includeSharing"]?.boolValue == true ? state.sharing : []), recipe: recipe,
                                                   in: snapshot, unwrap: args["unwrap"]?.boolValue ?? false, evaluator: evaluator)
            command = result.command
            notes = result.notes
        }
        // Baking takes a while. A command made from an older document must not overwrite newer work.
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
        let output = try await host.applyCommand(command, label: command.undoLabel).snapshot
        return wearReport(id, state: try SurfaceWearBaker.inspect(objectID: id, in: output, evaluator: evaluator), in: output, notes: notes)
    }

    private static let weatherFields: [(String, WritableKeyPath<SurfaceWear.Recipe, Double?> & Sendable)] = [
        ("dust", \.dust), ("drips", \.drips), ("fingerprints", \.fingerprints), ("wetness", \.wetness)]

    private func wearRecipe(_ args: [String: JSONValue], current: SurfaceWear.Recipe?, size: Double) throws -> SurfaceWear.Recipe {
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue else { throw MCPToolError(code: "INVALID_WEAR", message: "Provide a number for \(key).") }
            return value
        }
        func whole(_ key: String) throws -> Int? {
            guard let value = try number(key) else { return nil }
            guard let exact = Int(exactly: value) else { throw MCPToolError(code: "INVALID_WEAR", message: "Provide a whole number for \(key).") }
            return exact
        }
        var preset: SurfaceWearPreset?
        if let name = args["preset"] {
            guard let known = name.stringValue.flatMap(SurfaceWearPreset.init) else {
                throw MCPToolError(code: "INVALID_WEAR", message: "Presets are \(SurfaceWearPreset.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            preset = known
        }
        let base = (preset ?? .paintedMetal).recipe(size: size, seed: current?.seed ?? 1, resolution: current?.resolution ?? 1024)
        var recipe = preset == nil ? current ?? base : base
        func layer(_ prefix: String, _ shown: String, _ now: SurfaceWear.Layer?, _ fallback: SurfaceWear.Layer?) throws -> SurfaceWear.Layer? {
            let wanted = args[shown]?.boolValue
            let touched = ["Amount", "Width", "Breakup", "Color"].contains { args[prefix + $0] != nil }
            guard wanted ?? (now != nil || touched), var layer = now ?? fallback else { return nil }
            layer.amount = try number(prefix + "Amount") ?? layer.amount
            layer.width = try number(prefix + "Width") ?? layer.width
            layer.breakup = try number(prefix + "Breakup") ?? layer.breakup
            if let raw = args[prefix + "Color"] {
                guard let color = raw.vec3Value else { throw MCPToolError(code: "INVALID_WEAR", message: "Provide three numbers for \(prefix)Color.") }
                layer.color = color
            }
            return layer
        }
        recipe.edges = try layer("edge", "edges", recipe.edges, base.edges)
        recipe.dirt = try layer("dirt", "dirt", recipe.dirt, base.dirt)
        recipe.wornRoughness = try number("wornRoughness") ?? recipe.wornRoughness
        recipe.wornMetalness = try number("wornMetalness") ?? recipe.wornMetalness
        for (key, path) in Self.weatherFields {
            if let amount = try number(key) { recipe[keyPath: path] = amount == 0 ? nil : amount }
        }
        // Asking only for weather on an unworn object should not bring edges and dirt along.
        if current == nil, preset == nil, recipe.weathers {
            let wants = { (keys: [String]) in keys.contains { args[$0] != nil } }
            if args["edges"]?.boolValue != true, !wants(["edgeAmount", "edgeWidth", "edgeBreakup", "edgeColor", "wornRoughness", "wornMetalness"]) { recipe.edges = nil }
            if args["dirt"]?.boolValue != true, !wants(["dirtAmount", "dirtWidth", "dirtBreakup", "dirtColor"]) { recipe.dirt = nil }
        }
        if let seed = try whole("seed") {
            guard let seed = UInt32(exactly: seed) else { throw MCPToolError(code: "INVALID_WEAR", message: "Use a seed from 0 to 4294967295.") }
            recipe.seed = seed
        }
        recipe.resolution = try whole("resolution") ?? recipe.resolution
        try recipe.validate()
        return recipe
    }

    private func wearReport(_ id: ObjectID, state: SurfaceWearBaker.Inspection, in snapshot: DocumentSnapshot, notes: [String]) -> MCPToolCallResult {
        var result: [String: JSONValue] = [
            "objectID": .string(id.uuidString), "hasWear": .bool(snapshot.objects[id]?.surfaceWear?.isShown ?? false),
            "upToDate": .bool(state.isCurrent), "notes": .array(notes.map { .string($0) }),
            "sharing": .array(state.sharing.map { .string($0.uuidString) })
        ]
        switch state.readiness {
        case .ready: result["readiness"] = .string("ready")
        case .needsUnwrap(let reason):
            result["readiness"] = .string("needsUnwrap")
            result["reason"] = .string(reason)
        case .blocked(let reason):
            result["readiness"] = .string("blocked")
            result["reason"] = .string(reason)
        }
        if let wear = snapshot.objects[id]?.surfaceWear {
            func layer(_ layer: SurfaceWear.Layer?) -> JSONValue {
                guard let layer else { return .null }
                return .object(["amount": .double(layer.amount), "width": .double(layer.width), "breakup": .double(layer.breakup), "color": .from(layer.color)])
            }
            result["edges"] = layer(wear.recipe.edges)
            result["dirt"] = layer(wear.recipe.dirt)
            for (key, path) in Self.weatherFields { result[key] = .double(wear.recipe[keyPath: path] ?? 0) }
            result["wornRoughness"] = .double(wear.recipe.wornRoughness)
            result["wornMetalness"] = .double(wear.recipe.wornMetalness)
            result["seed"] = .int(Int64(wear.recipe.seed))
            result["resolution"] = .int(Int64(wear.recipe.resolution))
            result["slots"] = .array(wear.slots.map { slot in
                .object(["slot": .int(Int64(slot.index)), "original": slot.original.map { .string($0.uuidString) } ?? .null,
                         "worn": slot.worn.map { .string($0.uuidString) } ?? .null])
            })
        }
        return .json(.object(result))
    }
}
