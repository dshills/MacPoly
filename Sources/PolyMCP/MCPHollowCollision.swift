import PolyCore
import PolyEvaluation

/// Collision that a character can walk through, sit on or reach into.
extension MCPToolRegistry {
    static let hollowCollisionSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "game_asset_hollow",
            description: "Give hollow props collision that keeps their openings free, so that a character can walk through an arch, into a hut, or sit on a chair. "
                + "Splits each mesh into a few convex hulls by itself. They go into every game engine export and into physics that uses Game Asset shapes. "
                + "The hulls keep their form when the mesh changes. game_asset_check then says so, and running this again fits them anew. Replies with the number of hulls and how much of the free space they still block. One undo step.",
            inputSchema: S.object(properties: [
                "objects": S.array(items: S.string("Object name or UUID."), description: "Mesh objects, each fitted on its own."),
                "limit": S.integer("Most hulls per object, 1 to \(GameAssetSpec.maximumCollisions). Default \(GameAssetRealization.hollowHullLimit). Fewer are used when they are enough."),
                "keepOthers": S.boolean("Keep boxes and other collision shapes that are already there, and replace only earlier fitted hulls. Default false replaces all.")
            ], required: ["objects"]))]
    }()

    func handleHollowCollision(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String, _ action: String? = nil) -> MCPToolError {
            MCPToolError(code: "INVALID_GAME_ASSET", message: message, suggestedAction: action)
        }
        let scene = await host.readSnapshot(), limit = args["limit"]?.intValue ?? GameAssetRealization.hollowHullLimit
        guard (1...GameAssetSpec.maximumCollisions).contains(limit) else { throw invalid("'limit' must be from 1 to \(GameAssetSpec.maximumCollisions).") }
        var ids = [ObjectID]()
        for name in args["objects"]?.arrayValue ?? [] {
            guard let name = name.stringValue else { throw invalid("'objects' must be a list of names.") }
            let id = try resolveMeshObject(name, in: scene).0.id
            if !ids.contains(id) { ids.append(id) }
        }
        guard !ids.isEmpty else { throw invalid("Name at least one mesh object in 'objects'.") }
        let evaluator = SceneEvaluator()
        var commands = [DocumentCommand](), report = [JSONValue]()
        for id in ids {
            guard let object = scene.objects[id] else { continue }
            var spec = object.gameAsset ?? GameAssetSpec()
            spec.collisions = args["keepOthers"]?.boolValue == true ? spec.collisions.filter { !$0.geometry.isFittedHull } : []
            let room = GameAssetSpec.maximumCollisions - spec.collisions.count
            guard room > 0 else { throw invalid("‘\(object.name)’ has no room for another collision shape.", "Leave out keepOthers.") }
            let made = try GameAssetRealization.hollowCollision(of: id, in: scene, limit: min(limit, room), evaluator: evaluator)
            spec.collisions += made.shapes
            spec.hullsFittedTo = made.mesh
            commands.append(.setGameAsset(objectID: id, spec: spec))
            report.append(.object([
                "object": .string(object.name), "id": .string(id.uuidString), "hulls": .int(Int64(made.shapes.count)),
                "blockedShare": .double((made.blocked * 1000).rounded() / 1000)
            ]))
        }
        _ = try await host.applyCommand(.batch(commands: commands, label: "Keep Openings Free"), label: nil)
        return .json(.object(["assets": .array(report)]))
    }
}
