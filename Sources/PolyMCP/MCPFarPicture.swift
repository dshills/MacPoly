import PolyCore
import PolyEvaluation

/// Flat cards that stand in for a prop far away.
extension MCPToolRegistry {
    static let farPictureSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(
            name: "game_asset_far_picture",
            description: "Draw props from several sides onto a few flat cards that replace them far away (impostors, billboards). Suits trees, rocks, houses and other props that stay still. "
                + "The cards become the last detail level and go into every game engine export that has detail levels. Their images hold color, outline, roughness, metal, bumps and glow but no light, so the game lights them. "
                + "Run it again after the prop changes, and the same cards are drawn anew with the settings they had. Parts that are separate objects are not drawn, so join them first. Replies with triangles and image sizes. One undo step.",
            inputSchema: S.object(properties: [
                "objects": S.array(items: S.string("Object name or UUID."), description: "Mesh objects, each drawn on its own."),
                "cards": S.integer("Upright cards, \(FarPicture.cardRange.lowerBound) to \(FarPicture.cardRange.upperBound), each seen from both sides. Default 2. Use 1 for something flat and 3 for something round."),
                "fromAbove": S.boolean("Add a card for a camera that looks down. Default false."),
                "below": S.number("Share of the screen height below which the cards are shown, above 0 and below 1. Default \(FarPictureMaker.usualCoverage), or less when the level before needs it. Larger values make larger images.")
            ], required: ["objects"]))]
    }()

    func handleFarPicture(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_GAME_ASSET", message: message, suggestedAction: nil) }
        let scene = await host.readSnapshot()
        var ids = [ObjectID]()
        for name in args["objects"]?.arrayValue ?? [] {
            guard let name = name.stringValue else { throw invalid("'objects' must be a list of names.") }
            let id = try resolveMeshObject(name, in: scene).0.id
            if !ids.contains(id) { ids.append(id) }
        }
        guard !ids.isEmpty else { throw invalid("Name at least one mesh object in 'objects'.") }
        let evaluator = SceneEvaluator(particles: .hidden)
        let commands = try ids.map {
            try FarPictureMaker.command(for: $0, cards: args["cards"]?.intValue, fromAbove: args["fromAbove"]?.boolValue, coverage: args["below"]?.doubleValue, in: scene, evaluator: evaluator)
        }
        let command = DocumentCommand.batch(commands: commands, label: "Far-Away Picture")
        let next = try DocumentReducer.apply(command: command, to: scene, selection: await host.readSelection()).get().snapshot
        _ = try await host.applyCommand(command, label: nil)
        return .json(.object(["assets": .array(ids.compactMap { id in
            guard let owner = next.objects[id], let index = owner.gameAsset?.levels.firstIndex(where: { $0.picture != nil }), let level = owner.gameAsset?.levels[index],
                  let cards = level.source.objectID.flatMap({ next.objects[$0] }), let data = cards.kind.meshData, let mesh = next.meshes[data.meshID] else { return nil }
            let images = data.materialSlots.compactMap { $0 }.compactMap { next.materials[$0] }.flatMap(\.referencedImageIDs).compactMap { next.images[$0] }
            return .object(["object": .string(owner.name), "id": .string(id.uuidString), "level": .string("LOD\(index + 1)"), "below": .double(level.screenCoverage),
                            "cards": .string(cards.name), "triangles": .int(Int64(mesh.cornerCount - 2 * mesh.faceCount)),
                            "images": .array(images.map { .object(["image": .string($0.name), "size": .array([.int(Int64($0.width)), .int(Int64($0.height))])]) })])
        })]))
    }
}
