import PolyCore

/// Keeps scene_inspect short enough to read, however large the scene is. Small scenes come back whole.
extension MCPToolRegistry {
    static let sceneInspectSchema = MCPToolSchema(
        name: "scene_inspect",
        description: "See what is in the scene: counts, bounds, objects, materials, cameras, lights, clips, environment and selection. "
            + "Large scenes come back as an overview with short lines. Use match to see chosen objects in full.",
        inputSchema: MCPSchemaBuilder.object(properties: [
            "match": MCPSchemaBuilder.string("Show only objects whose name contains this text, or that have this id or kind (mesh, light, camera, empty)."),
            "limit": MCPSchemaBuilder.integer("Most objects to return (1-200, default 40)."),
            "offset": MCPSchemaBuilder.integer("Objects to skip, to read on (default 0).")
        ])
    )

    /// Characters of a whole answer that an agent can still read comfortably.
    private static let comfortable = 16_000
    private static let brief: Set<String> = ["id", "name", "kind", "parentID", "translation"]

    func handleSceneInspect(_ settings: [String: JSONValue]) async -> MCPToolCallResult {
        let whole = await buildSceneInspectJSON()
        let match = settings["match"]?.stringValue?.lowercased() ?? ""
        let asked = !match.isEmpty || settings["limit"]?.intValue != nil || settings["offset"]?.intValue != nil
        guard var scene = whole.objectValue, asked || whole.toCompactJSONString().count > Self.comfortable else { return .json(whole) }

        let limit = min(200, max(1, settings["limit"]?.intValue ?? 40)), offset = max(0, settings["offset"]?.intValue ?? 0)
        let found = (scene["objects"]?.arrayValue ?? []).filter { object in
            match.isEmpty || object["name"]?.stringValue?.lowercased().contains(match) == true
                || object["id"]?.stringValue?.lowercased() == match || object["kind"]?.stringValue == match
        }
        let page = found.dropFirst(offset).prefix(limit)
        let next = offset + page.count
        var more = [String]()
        if next < found.count { more.append("\(found.count - next) more objects: call again with offset \(next), or use match.") }

        guard match.isEmpty else {
            var reply: [String: JSONValue] = ["revision": scene["revision"] ?? .null, "matching": .int(Int64(found.count)), "objects": .array(Array(page))]
            if !more.isEmpty { reply["more"] = .string(more[0]) }
            return .json(.object(reply))
        }
        scene["objects"] = .array(page.map { Self.shortened($0, to: Self.brief) })
        for (list, keys) in [("materials", ["id", "name", "baseColor"]), ("clips", ["id", "name", "endFrame"]), ("skeletons", ["id", "name", "jointCount"]),
                             ("cameras", ["id", "name", "isActive"]), ("lights", ["id", "name", "intensity"])] {
            let all = scene[list]?.arrayValue ?? []
            scene[list] = .array(all.prefix(20).map { Self.shortened($0, to: Set(keys)) })
            if all.count > 20 { more.append("\(all.count - 20) more \(list) are not listed.") }
        }
        if var chosen = scene["selection"]?.objectValue, let ids = chosen["selectedObjectIDs"]?.arrayValue, ids.count > 20 {
            chosen["selectedObjectIDs"] = .array(Array(ids.prefix(20)))
            scene["selection"] = .object(chosen)
            more.append("\(ids.count) objects are selected, and 20 are listed.")
        }
        more.append("Lines are short. Use match for every detail of an object.")
        scene["more"] = .string(more.joined(separator: " "))
        return .json(.object(scene))
    }

    private static func shortened(_ item: JSONValue, to keys: Set<String>) -> JSONValue {
        .object((item.objectValue ?? [:]).filter { keys.contains($0.key) && !$0.value.isNull })
    }
}
