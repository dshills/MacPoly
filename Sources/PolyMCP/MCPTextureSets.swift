import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal

/// One material for several objects, made from their own materials or from detailed models.
extension MCPToolRegistry {
    static let textureSetSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let names = S.string("Mesh object name or UUID.")
        let size = S.integer("Width of every shared image, and its height unless trim makes it flatter, \(TextureSetSettings.sizes.lowerBound) to \(TextureSetSettings.sizes.upperBound) (default 2048).")
        let padding = S.integer("Pixels kept free around each piece, \(TextureSetSettings.paddings.lowerBound) to \(TextureSetSettings.paddings.upperBound) (default 8).")
        let trim = S.boolean("Make the images flatter, such as 2048 by 256, when their lower part would stay empty. Detail stays the same (default true). Pass false for square images.")
        let cut = S.boolean("Give rings, frames and curved pieces extra seams in the new UV map when that leaves much less of the images empty (default true). The mesh stays as it is.")
        return [
            MCPToolSchema(name: "texture_set", description: "Give several textured objects one material with one shared set of images, looking the same as before, so a game draws them with one material. Packs their UV maps into a new shared one and draws color, opacity, roughness, metal, normal, occlusion and glow into it. Objects whose materials cannot be one, such as with another clear coat or transparency, get a set of their own in the same step, listed in sets. One object can be in several sets, such as a lantern whose glass and metal differ: it stays one mesh with one material slot for each set. The old materials stay in the project. One undo step.",
                inputSchema: S.object(properties: [
                    "objects": S.array(items: names, description: "1 to \(TextureSetSettings.maximumObjects) objects. Include every object that uses the same mesh."),
                    "name": S.string("Name of the material and the UV map (default Texture Set). Using it again on the same objects updates that material."),
                    "size": size, "padding": padding,
                    "detail": S.string("even gives every surface the same image detail. asBefore gives more room to pieces that had finer images (default even).", enumValues: TextureSetSettings.Detail.allCases.map(\.rawValue)),
                    "rotation": S.string("How pieces may turn to fit (default any).", enumValues: UVPackSettings.Rotation.allCases.map(\.rawValue)),
                    "sharePlaces": S.boolean("Equal pieces with the same material that lie on top of each other keep sharing one place (default true). Pass false when every surface needs its own place, such as for baked light."),
                    "keepMaps": S.boolean("Keep the earlier UV maps beside the new one (default true)."),
                    "trim": trim, "cut": cut
                ], required: ["objects"])),
            MCPToolSchema(name: "detail_bake", description: "Draw what detailed models show into one set of images for their low-poly copies: color, roughness, metal, glow, normal, occlusion, curvature and height, for one or many objects at once. Maps that are not baked keep the present look. Low-poly materials that cannot be one, such as the glass and the metal of a lantern, get a set of images each, listed in sets. Curvature and height become project images and never change the material. One undo step.",
                inputSchema: S.object(properties: [
                    "pairs": S.array(items: S.object(properties: [
                        "low": S.string("Low-poly object name or UUID."),
                        "high": S.array(items: names, description: "Detailed objects in the same place.")
                    ], required: ["low", "high"]), description: "Which detailed models belong to which low-poly object."),
                    "matchNames": S.array(items: names, description: "Instead of pairs: objects to pair by name, such as Barrel_low with Barrel_high and Barrel_high_bolts. An empty list pairs the whole scene."),
                    "again": S.string("Instead of pairs: a low-poly object whose bake should be made again with the same detailed models and settings, such as after its mesh changed. All objects of that bake are renewed. Takes no other settings."),
                    "maps": S.array(items: S.string("Map", enumValues: DetailMap.allCases.map(\.rawValue)), description: "What to bake. Default: color, roughness, metal, glow, normal, occlusion."),
                    "name": S.string("Name of the material (default Baked Textures)."),
                    "size": size, "padding": padding,
                    "distance": S.number("How far from the low-poly surface to look for detail, in meters before the object's scale. By default it follows each object's size."),
                    "occlusionSamples": S.integer("Rays for each occlusion pixel, \(DetailBakeSettings.sampleCounts.lowerBound) to \(DetailBakeSettings.sampleCounts.upperBound) (default 32)."),
                    "pack": S.boolean("Give all low-poly objects a new shared UV map first. By default true for several objects and false for one. Also takes apart faces that lie on each other in a UV map, which overlappingObjects in the result names."),
                    "trim": trim, "cut": cut
                ], required: [])),
            MCPToolSchema(name: "light_bake", description: "Trace the light and shadow of the scene once and draw them into one image with a second UV map, so that a low-poly game model looks lit at almost no cost. With into points, the light goes into the points of the meshes instead, which needs neither an image nor a UV map and suits small props with enough points. Lamps, sky, glowing surfaces and light that bounces all count. Colors and their UV map stay as they are, other objects keep their look, and GLB and FBX carry the second UV map, or the light in the vertex colors. Baking again replaces the earlier light. Renders in MacPoly go on using the real lamps. One undo step.",
                inputSchema: S.object(properties: [
                    "objects": S.array(items: names, description: "1 to \(TextureSetSettings.maximumObjects) mesh objects that share the image. Everything else in the scene still casts shadows on them."),
                    "again": S.boolean("Trace light that these objects already have again with the same settings, such as after a model or a lamp changed. All objects of that bake are renewed. Takes no other settings (default false)."),
                    "remove": S.boolean("Take baked light away from the objects instead (default false)."),
                    "into": S.string("Where the light goes (default image). Points take only samples and bounces.", enumValues: ["image", "points"]),
                    "name": S.string("Name of the image and the UV map (default Light)."),
                    "size": S.integer("Width of the image, \(LightBakeSettings.sizes.lowerBound) to \(LightBakeSettings.sizes.upperBound) (default 512). Light is soft, so small images are enough."),
                    "samples": S.integer("Rays for each image point, \(LightBakeSettings.sampleCounts.lowerBound) to \(LightBakeSettings.sampleCounts.upperBound) (default 64). More give less noise and take longer."),
                    "bounces": S.integer("How often light passes on from surface to surface, \(LightBakeSettings.bounceCounts.lowerBound) to \(LightBakeSettings.bounceCounts.upperBound) (default 3)."),
                    "padding": S.integer("Pixels kept free around each piece (default 4)."),
                    "smooth": S.boolean("Even out noise without crossing edges (default true).")
                ], required: ["objects"]))
        ]
    }()

    private func problem(_ text: String, _ action: String? = nil) -> MCPToolError {
        MCPToolError(code: "INVALID_TEXTURE_SET", message: text, suggestedAction: action)
    }

    private func objects(_ value: JSONValue?, _ key: String, in snapshot: DocumentSnapshot) throws -> [ObjectID] {
        guard let list = value?.arrayValue else { throw problem("Give a list of object names or UUIDs for \(key).") }
        return try list.map {
            guard let name = $0.stringValue else { throw problem("Give a list of object names or UUIDs for \(key).") }
            return try resolveMeshObject(name, in: snapshot).0.id
        }
    }

    private func read<T>(_ key: String, _ args: [String: JSONValue], _ kind: String, _ value: (JSONValue) -> T?) throws -> T? {
        guard let raw = args[key] else { return nil }
        guard let found = value(raw) else { throw problem("Give \(kind) for \(key).") }
        return found
    }

    private func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ args: [String: JSONValue]) throws -> T? where T.RawValue == String {
        try read(key, args, "one of \(T.allCases.map(\.rawValue).joined(separator: ", "))") { $0.stringValue.flatMap(T.init) }
    }

    func handleTextureSet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot(), ids = try objects(args["objects"], "objects", in: snapshot)
        var settings = TextureSetSettings()
        settings.name = try read("name", args, "some text") { $0.stringValue } ?? settings.name
        settings.size = try read("size", args, "a whole number") { $0.intValue } ?? settings.size
        settings.padding = try read("padding", args, "a whole number") { $0.intValue } ?? settings.padding
        settings.detail = try choice("detail", args) ?? settings.detail
        settings.rotation = try choice("rotation", args) ?? settings.rotation
        settings.sharesPlaces = try read("sharePlaces", args, "true or false") { $0.boolValue } ?? settings.sharesPlaces
        settings.keepsMaps = try read("keepMaps", args, "true or false") { $0.boolValue } ?? settings.keepsMaps
        settings.trims = try read("trim", args, "true or false") { $0.boolValue } ?? settings.trims
        settings.splits = try read("cut", args, "true or false") { $0.boolValue } ?? settings.splits
        return try await commit(try TextureSetMaker.combine(ids, settings: settings, in: snapshot), madeFrom: snapshot)
    }

    func handleDetailBake(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot(), pairs: [DetailPair]
        if let name = try read("again", args, "the name of a low-poly object", { $0.stringValue }) {
            guard args.count == 1 else { throw problem("again uses the earlier models and settings. Leave the others out.") }
            guard case .detail(let pairs, let settings) = try earlierBake(of: [try resolveMeshObject(name, in: snapshot).0.id], light: false, in: snapshot) else {
                throw problem("‘\(name)’ has no baked textures to renew.")
            }
            return try await commit(try TextureSetMaker.bake(pairs, settings: settings, in: snapshot, evaluator: renderEngine.evaluator), madeFrom: snapshot, baked: true)
        }
        switch (args["pairs"], args["matchNames"]) {
        case (let list?, nil):
            guard let rows = list.arrayValue, !rows.isEmpty else { throw problem("Give at least one pair of low and high.") }
            pairs = try rows.map { row in
                guard let row = row.objectValue, let low = row["low"]?.stringValue else { throw problem("Give each pair as {low, high: [names]}.") }
                return DetailPair(low: try resolveMeshObject(low, in: snapshot).0.id, high: try objects(row["high"], "high", in: snapshot))
            }
        case (nil, let names?):
            let ids = try objects(names, "matchNames", in: snapshot)
            pairs = DetailPair.matching(ids.isEmpty ? nil : ids, in: snapshot)
            guard !pairs.isEmpty else { throw problem("No objects pair up by name.", "Name them like Barrel_low and Barrel_high, or pass pairs.") }
        default: throw problem("Pass pairs, matchNames or again.")
        }
        var settings = DetailBakeSettings()
        settings.packs = try read("pack", args, "true or false") { $0.boolValue } ?? (pairs.count > 1)
        settings.name = try read("name", args, "some text") { $0.stringValue } ?? settings.name
        settings.size = try read("size", args, "a whole number") { $0.intValue } ?? settings.size
        settings.padding = try read("padding", args, "a whole number") { $0.intValue } ?? settings.padding
        settings.distance = try read("distance", args, "a number") { $0.doubleValue }
        settings.occlusionSamples = try read("occlusionSamples", args, "a whole number") { $0.intValue } ?? settings.occlusionSamples
        settings.trims = try read("trim", args, "true or false") { $0.boolValue } ?? settings.trims
        settings.splits = try read("cut", args, "true or false") { $0.boolValue } ?? settings.splits
        if let maps = try read("maps", args, "a list of maps", { $0.arrayValue }) {
            settings.maps = Set(try maps.map {
                guard let map = $0.stringValue.flatMap(DetailMap.init) else { throw problem("Maps are \(DetailMap.allCases.map(\.rawValue).joined(separator: ", ")).") }
                return map
            })
        }
        return try await commit(try TextureSetMaker.bake(pairs, settings: settings, in: snapshot, evaluator: renderEngine.evaluator), madeFrom: snapshot, baked: true)
    }

    func handleLightBake(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot(), ids = try objects(args["objects"], "objects", in: snapshot)
        if try read("remove", args, "true or false", { $0.boolValue }) == true {
            let command = try LightBaker.removal(ids, in: snapshot)
            try await unchanged(since: snapshot)
            let output = try await host.applyCommand(command, label: command.undoLabel).snapshot
            return .json(.object(["objects": .array(ids.map { .string(output.objects[$0]?.name ?? $0.uuidString) }), "removed": .bool(true)]))
        }
        if try read("again", args, "true or false", { $0.boolValue }) == true {
            guard Set(args.keys).isSubset(of: ["objects", "again"]) else { throw problem("again uses the earlier settings. Leave the others out.") }
            switch try earlierBake(of: ids, light: true, in: snapshot) {
            case .light(let all, let earlier): return try await traceLight(all, settings: earlier, in: snapshot)
            case .points(let all, let earlier): return try await tracePoints(all, settings: earlier, in: snapshot)
            case .detail: throw problem("These objects have no baked light to renew.")
            }
        }
        var settings = LightBakeSettings()
        settings.name = try read("name", args, "some text") { $0.stringValue } ?? settings.name
        settings.size = try read("size", args, "a whole number") { $0.intValue } ?? settings.size
        settings.samples = try read("samples", args, "a whole number") { $0.intValue } ?? settings.samples
        settings.bounces = try read("bounces", args, "a whole number") { $0.intValue } ?? settings.bounces
        settings.padding = try read("padding", args, "a whole number") { $0.intValue } ?? settings.padding
        settings.smooths = try read("smooth", args, "true or false") { $0.boolValue } ?? settings.smooths
        switch try read("into", args, "image or points", { $0.stringValue }) {
        case nil, "image": return try await traceLight(ids, settings: settings, in: snapshot)
        case "points":
            guard Set(args.keys).isDisjoint(with: ["name", "size", "padding", "smooth"]) else { throw problem("Light in points takes only samples and bounces.") }
            return try await tracePoints(ids, settings: settings, in: snapshot)
        default: throw problem("Light goes into image or points.")
        }
    }

    private func tracePoints(_ ids: [ObjectID], settings: LightBakeSettings, in snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let result = try LightBaker.bakePoints(ids, settings: settings, in: snapshot, evaluator: renderEngine.evaluator)
        try await unchanged(since: snapshot)
        let output = try await host.applyCommand(result.command, label: result.command.undoLabel).snapshot
        return .json(.object([
            "objects": .array(result.objectIDs.map { .string(output.objects[$0]?.name ?? $0.uuidString) }),
            "points": .int(Int64(result.points)), "notes": .array(result.notes.map { .string($0) })
        ]))
    }

    /// The one bake that these objects show.
    private func earlierBake(of ids: [ObjectID], light: Bool, in snapshot: DocumentSnapshot) throws -> OldBake.Work {
        let found = OldBake.find(ids, light: light, current: true, in: snapshot, evaluator: renderEngine.evaluator)
        guard let first = found.first else {
            throw problem("MacPoly does not know how \(light ? "this light was" : "these textures were") baked.", "Call \(light ? "light_bake" : "detail_bake with pairs") and the settings you want.")
        }
        guard found.count == 1 else { throw problem("These objects belong to \(found.count) bakes.", "Renew them one after the other.") }
        guard let again = first.again else { throw problem(first.message) }
        return again
    }

    private func traceLight(_ ids: [ObjectID], settings: LightBakeSettings, in snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let result = try LightBaker.bake(ids, settings: settings, in: snapshot, evaluator: renderEngine.evaluator)
        try await unchanged(since: snapshot)
        let output = try await host.applyCommand(result.command, label: result.command.undoLabel).snapshot
        return .json(.object([
            "imageID": .string(result.imageID.uuidString),
            "materials": .array(result.materialIDs.map { .string(output.materials[$0]?.name ?? $0.uuidString) }),
            "objects": .array(result.objectIDs.map { .string(output.objects[$0]?.name ?? $0.uuidString) }),
            "width": .int(Int64(result.width)), "height": .int(Int64(result.height)), "coverage": .double(result.coverage),
            "pixelsPerMeter": .double(result.pointsPerMeter), "notes": .array(result.notes.map { .string($0) })
        ]))
    }

    private func unchanged(since snapshot: DocumentSnapshot) async throws {
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
    }

    private func commit(_ result: TextureSetResult, madeFrom snapshot: DocumentSnapshot, baked: Bool = false) async throws -> MCPToolCallResult {
        try await unchanged(since: snapshot)
        let output = try await host.applyCommand(result.command, label: result.command.undoLabel).snapshot
        var report: [String: JSONValue] = [
            "materialID": .string(result.materialID.uuidString), "material": .string(output.materials[result.materialID]?.name ?? ""),
            "images": .object(result.images.mapValues { .string($0.uuidString) }),
            "objects": .array(result.objectIDs.map { .string(output.objects[$0]?.name ?? $0.uuidString) }),
            "materialsBefore": .int(Int64(result.materialsBefore)), "coverage": .double(result.coverage),
            "width": .int(Int64(result.width)), "height": .int(Int64(result.height)),
            "pixelsPerMeter": .double(result.pointsPerMeter), "notes": .array(result.notes.map { .string($0) })
        ]
        report["sets"] = .array(result.sets.map { set in
            .object(["materialID": .string(set.materialID.uuidString), "material": .string(set.name), "images": .object(set.images.mapValues { .string($0.uuidString) }),
                     "objects": .array(set.objectIDs.map { .string(output.objects[$0]?.name ?? $0.uuidString) }), "coverage": .double(set.coverage),
                     "width": .int(Int64(set.width)), "height": .int(Int64(set.height)), "pixelsPerMeter": .double(set.pointsPerMeter)])
        })
        if baked {
            report["missedShare"] = .double(result.missed)
            report["overlappingObjects"] = .array(result.overlapping.map { .string(output.objects[$0]?.name ?? $0.uuidString) })
        }
        return .json(.object(report))
    }
}
