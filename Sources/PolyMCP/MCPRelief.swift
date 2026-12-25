import PolyCore

extension MCPToolRegistry {
    static let reliefSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "material_relief", description: "Check whether bumps are inside out, and turn them around. MacPoly reads the green of a normal map as pointing down the picture (DirectX), while most downloads point it up (OpenGL), which makes bumps look like dents. Imported GLB, USD and FBX files are converted already. Use this for pictures you add yourself. Without turn it only reports the direction that each picture shows: down is right, up is inside out, and unclear means flat or too faint to tell. With turn it turns the bumps of the named materials, also where other materials share the picture, as one undoable edit.",
                inputSchema: S.object(properties: [
                    "materials": S.array(items: S.string("Material name or UUID."), description: "Leave out to check every material with bumps. Required with turn."),
                    "turn": S.boolean("Turn the bumps of these materials around, whatever their pictures show.")
                ]))
        ]
    }()

    func handleRelief(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot(), turns = args["turn"]?.boolValue ?? false
        var chosen = [MaterialResource]()
        if let names = args["materials"] {
            guard let list = names.arrayValue?.map(\.stringValue), !list.isEmpty, !list.contains(nil) else {
                throw MCPToolError(code: "INVALID_MATERIALS", message: "Provide material names or UUIDs.")
            }
            chosen = try list.compactMap { $0 }.map { try resolveMaterial($0, in: snapshot) }
        } else {
            guard !turns else { throw MCPToolError(code: "INVALID_MATERIALS", message: "Name the materials to turn around.") }
            chosen = snapshot.materials.values.filter { $0.normalTexture != nil }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
        }
        var after = snapshot
        if turns {
            var commands: [DocumentCommand] = [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision)]
            var turned = Set<ImageID>()
            for material in chosen {
                // Materials that share a picture turn together, and only once.
                guard let picture = material.normalTexture?.imageID else { throw MCPToolError(code: "NO_RELIEF", message: "‘\(material.name)’ has no bumps to turn around.") }
                guard turned.insert(picture).inserted else { continue }
                do { commands.append(try snapshot.turningRelief(of: material.id)) } catch { throw MCPToolError(code: "NO_RELIEF", message: error.localizedDescription) }
            }
            _ = try await host.applyCommand(.batch(commands: commands, label: "Turn Bumps Around"), label: "Turn Bumps Around")
            after = await host.readSnapshot()
        }
        let list = chosen.compactMap { after.materials[$0.id] }.map { material -> JSONValue in
            var item: [String: JSONValue] = ["name": .string(material.name), "id": .string(material.id.uuidString)]
            if let image = material.normalTexture.flatMap({ after.images[$0.imageID] }) {
                item["picture"] = .string(image.name)
                item["green"] = .string(ReliefDirection.shown(by: image)?.rawValue ?? "unclear")
                item["insideOut"] = .bool(after.reliefInsideOut(material))
            }
            return .object(item)
        }
        return .json(.object(["materials": .array(list), "turned": .bool(turns)]))
    }
}
