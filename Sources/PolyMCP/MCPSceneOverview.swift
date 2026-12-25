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
            if all.count > 20 { more.append("\(all.count - 20) more \(list) are not listed." + (list == "materials" ? " scene_inspect_material_usage lists them all." : "")) }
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

    // MARK: Materials

    func handleMaterialList(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot(), limit = args["limit"]?.intValue ?? 100, offset = args["offset"]?.intValue ?? 0
        guard (1...200).contains(limit), offset >= 0 else { throw MCPToolError(code: "INVALID_PARAM", message: "limit goes from 1 to 200, and offset from 0.") }
        let top = try args["object"]?.stringValue.map { try resolveObject($0, in: scene).id }, part = top.map { Set(scene.descendantObjectIDs(of: $0)).union([$0]) }
        var slots = [MaterialID: Int](), users = [MaterialID: [String]](), inPart = Set<MaterialID>()
        for id in scene.objectOrder {
            guard let object = scene.objects[id], let used = object.kind.meshData?.materialSlots.compactMap({ $0 }) else { continue }
            for material in used { slots[material, default: 0] += 1 }
            for material in Set(used) { users[material, default: []].append(object.name) }
            if part?.contains(id) == true { inPart.formUnion(used) }
        }
        let all = scene.materials.values.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }, unused = all.filter { slots[$0.id] == nil }
        let match = args["match"]?.stringValue?.lowercased() ?? ""
        let found = all.filter { (part == nil || inPart.contains($0.id)) && (match.isEmpty || $0.name.lowercased().contains(match)) }
        let page = found.dropFirst(offset).prefix(limit)
        func color(_ x: Double, _ y: Double, _ z: Double) -> JSONValue { .array([x, y, z].map { .double(($0 * 1e4).rounded() / 1e4) }) }
        var reply: [String: JSONValue] = [
            "totalMaterials": .int(Int64(all.count)), "matching": .int(Int64(found.count)),
            "unusedMaterialCount": .int(Int64(unused.count)), "unusedMaterials": .array(unused.prefix(200).map { .string($0.name) }),
            "materials": .array(page.map { material in
                let names = users[material.id] ?? [], glow = material.emissiveFactor
                var line: [String: JSONValue] = [
                    "id": .string(material.id.uuidString), "name": .string(material.name),
                    "baseColor": color(material.baseColorFactor.x, material.baseColorFactor.y, material.baseColorFactor.z),
                    "metallic": .double(material.metallicFactor), "roughness": .double(material.roughnessFactor),
                    "surfacePattern": .string(material.surfacePattern.rawValue), "isEmissive": .bool(glow.x + glow.y + glow.z > 1e-4),
                    "referenceCount": .int(Int64(slots[material.id] ?? 0)), "objectCount": .int(Int64(names.count)), "objects": .array(names.prefix(10).map { .string($0) })
                ]
                if material.transmissionFactor > 0 { line["transmission"] = .double(material.transmissionFactor) }
                return .object(line)
            })
        ]
        let next = offset + page.count
        if next < found.count { reply["more"] = .string("\(found.count - next) more materials: call again with offset \(next).") }
        return .json(.object(reply))
    }
}
