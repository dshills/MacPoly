import Foundation
import PolyCore
import PolyEvaluation

extension MCPToolRegistry {
    static let geometryFieldSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let object = S.string("Host mesh object name or UUID.")
        let node = S.string("Geometry node name or UUID. Defaults to the first distribution node.")
        return [
            MCPToolSchema(name: "geo_nodes_create_forest", description: "Attach a seeded tree prototype with editable density and coverage fields.",
                inputSchema: S.object(properties: [
                    "object": object, "seed": S.integer("Stable seed, default 421."),
                    "count": S.integer("Requested point count, 1 to 1000000."),
                    "coverage": S.number("Coverage threshold from 0 to 1."),
                    "density": S.number("Nonnegative distribution density."),
                    "distanceMin": S.number("Minimum spacing in local meters for Poisson disk sampling. Zero disables."),
                    "growth": S.boolean("Include vertex mask capture and repeat and simulation zones.")
                ], required: ["object"])),
            MCPToolSchema(name: "geo_nodes_edit_fields", description: "Update a socket, mute a geometry node, or install a typed field program on any node that reads fields, as one undoable edit.",
                inputSchema: S.object(properties: [
                    "object": object, "node": node, "muted": S.boolean("Bypass or enable the geometry node."),
                    "distanceMin": S.number("Minimum local spacing on a distribution. Zero clears the setting."),
                    "group": S.string("Optional stable group ID, otherwise the root interface."),
                    "socket": S.string("Stable socket ID to update."),
                    "label": S.string("Display name for the socket. Links keep the original ID."),
                    "value": MCPSchemaBuilder.nodeValue("Typed socket value. Number, boolean, XYZ array or RGBA array."),
                    "programJSON": S.string("Complete GeometryFieldProgram JSON, as returned by geo_nodes_spreadsheet.")
                ], required: ["object"])),
            MCPToolSchema(name: "geo_nodes_spreadsheet", description: "Read a sorted page of mesh fields, scattered points or shared instances by stable element ID.",
                inputSchema: S.object(properties: [
                    "object": object, "node": node,
                    "domain": S.string("Domain, default face.", enumValues: GeometryFieldDomain.allCases.map(\.rawValue)),
                    "frame": S.integer("Nonnegative frame for active clip inputs and simulation, default zero."),
                    "offset": S.integer("Nonnegative row offset."),
                    "limit": S.integer("Page size, 1 through 256."),
                    "stableID": S.string("Optional decimal UInt64 to inspect a single element."),
                    "checkpointJSON": S.string("Earlier compatible field checkpoint."),
                    "includeCheckpoint": S.boolean("Include a resumable checkpoint for the field domain.")
                ], required: ["object"])),
            MCPToolSchema(name: "geo_nodes_realize", description: "Insert a non-destructive Realize Instances node before output.",
                inputSchema: S.object(properties: [
                    "object": object, "start": S.integer("First placement index, default zero."),
                    "count": S.integer("Number to realize, default all remaining. Zero keeps all shared."),
                    "depth": S.integer("Levels to realize, 0 through 16384. Omit for all. Zero preserves nesting.")
                ], required: ["object"]))
        ]
    }()

    func handleGeometryFields(_ name: String, _ args: [String: JSONValue], object: SceneObject,
                              input: MeshHandle, snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_GEOMETRY_FIELDS", message: message) }
        func integer(_ key: String, _ fallback: Int) throws -> Int {
            guard let raw = args[key] else { return fallback }
            if case .int(let value) = raw, let n = Int(exactly: value) { return n }
            if case .double(let value) = raw, let n = Int(exactly: value) { return n }
            throw invalid("Expected an integer for '\(key)'.")
        }
        func decode<T: Decodable>(_ type: T.Type, _ key: String) throws -> T? {
            guard let raw = args[key] else { return nil }
            guard let text = raw.stringValue, text.utf8.count <= 1_048_576 else {
                throw invalid("Expected at most 1 MiB of JSON for '\(key)'.")
            }
            return try JSONDecoder().decode(T.self, from: Data(text.utf8))
        }
        func encode<T: Encodable>(_ item: T) throws -> JSONValue {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(item)
            guard data.count <= 1_048_576 else { throw invalid("Requested program or checkpoint exceeds the 1 MiB transfer limit.") }
            return .string(String(decoding: data, as: UTF8.self))
        }
        func applySpacing(_ graph: inout GeometryNodeGraph, _ id: NodeID) throws {
            guard let raw = args["distanceMin"] else { return }
            guard let i = graph.nodes.firstIndex(where: { $0.id == id }), graph.nodes[i].kind == .distributePointsOnFaces, let distance = raw.doubleValue,
                  distance.isFinite, distance >= 0 else { throw invalid("Use nonnegative distanceMin on a distribution.") }
            let target = GeometryGraphInput.Target(id, key: "distanceMin")
            if let input = graph.inputs.first(where: { $0.targets.contains(target) }) {
                guard graph.narrowed(input).accepts(.float(distance)) else { throw invalid("distanceMin is outside the range set on the object.") }
                graph = graph.setting(.float(distance), for: target)
            } else { graph.nodes[i].parameters["distanceMin"] = distance > 0 ? .float(distance) : nil }
        }
        var graph: GeometryNodeGraph
        if name == "geo_nodes_create_forest" {
            let seed = try integer("seed", 421)
            let count = try integer("count", 256)
            let coverage = (args["coverage"] ?? .double(0.75)).doubleValue
            let density = (args["density"] ?? .double(1)).doubleValue
            guard let coverage, (0...1).contains(coverage), let density, density >= 0,
                  (1...GeometryInstanceSet.limit).contains(count) else {
                throw invalid("Check coverage (0–1), nonnegative density and the point limit.")
            }
            graph = .makeForestPreset(seed: seed, count: count, coverage: coverage, density: density)
            if let index = graph.nodes.firstIndex(where: { $0.kind == .distributePointsOnFaces }) {
                try applySpacing(&graph, graph.nodes[index].id)
                if args["growth"]?.boolValue == true {
                    graph.nodes[index].fields = .growingForest(seed: seed, coverage: coverage, density: density)
                }
            }
        } else {
            guard let current = object.kind.meshData?.geometryGraph else { throw invalid("Attach a geometry graph first.") }
            graph = current
        }
        switch name {
        case "geo_nodes_realize":
            try graph.insertRealization(start: integer("start", 0),
                                        count: args["count"] == nil ? nil : integer("count", 0),
                                        depth: args["depth"] == nil ? nil : integer("depth", 0))
        case "geo_nodes_edit_fields", "geo_nodes_spreadsheet":
            let frame = name == "geo_nodes_spreadsheet" ? try integer("frame", 0) : 0
            guard frame >= 0 else { throw invalid("Enter a nonnegative frame.") }
            if name == "geo_nodes_spreadsheet", snapshot.propertyAnimation != nil {
                // Playback projects keys and drivers onto the host before resolving its graph inputs.
                // Keep the authored snapshot for scene lookups, which evaluate their own pose.
                let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: snapshot.renderSettings.activeClipID, frame: frame)
                graph = pose.projectedSnapshot(from: snapshot).objects[object.id]?.kind.meshData?.geometryGraph ?? graph
            }
            let key = args["node"]?.stringValue
            let matches = graph.nodes.filter { n in
                guard let key else { return n.kind == .distributePointsOnFaces }
                return n.name == key || n.id.uuidString.lowercased() == key.lowercased()
            }
            // What the node uses now, with the values that the object chose.
            guard let match = matches.first, key == nil || matches.count == 1,
                  let node = graph.applyingInputs().nodes.first(where: { $0.id == match.id }) else {
                throw invalid("Choose an unambiguous geometry node by name or UUID.")
            }
            if name == "geo_nodes_spreadsheet" {
                guard let domain = GeometryFieldDomain(rawValue: args["domain"]?.stringValue ?? "face") else {
                    throw invalid("Unknown field domain.")
                }
                let id = args["stableID"]?.stringValue.flatMap(UInt64.init)
                guard args["stableID"] == nil || id != nil else { throw invalid("Supply a decimal UInt64 as a string.") }
                let scene = try renderEngine.evaluator.geometryScene(for: object.id, graph: graph, snapshot: snapshot, frame: frame)
                let page = try GeometrySpreadsheet.inspect(graph: graph, input: input, nodeID: node.id, domain: domain,
                    frame: frame, resume: decode(GeometryFieldCheckpoint.self, "checkpointJSON"),
                    offset: integer("offset", 0), limit: integer("limit", 64), stableID: id, scene: scene)
                var response: [String: JSONValue] = [
                    "domain": .string(domain.rawValue), "total": .int(Int64(page.total)), "offset": .int(Int64(page.offset)),
                    "nodeID": .string(node.id.uuidString), "columns": .array(page.columns.map(JSONValue.string)),
                    "rows": .array(page.rows.map { row in
                        .object(["stableID": .string(String(row.id)), "values": .object(row.values.mapValues(\.fieldJSON))])
                    })
                ]
                if let program = node.fields { response["programJSON"] = try encode(program) }
                if args["includeCheckpoint"]?.boolValue == true, let checkpoint = page.checkpoint {
                    response["checkpointJSON"] = try encode(checkpoint)
                }
                return .json(.object(response))
            }
            let before = graph
            try applySpacing(&graph, node.id)
            var item = node
            do {
                if let program = try decode(GeometryFieldProgram.self, "programJSON") { item.fields = program }
                if let socketID = args["socket"]?.stringValue {
                    let group = args["group"]?.stringValue
                    guard var program = item.fields else { throw invalid("The chosen node has no field program.") }
                    let sockets = group.map { id in program.groups.first { $0.id == id }?.sockets ?? [] } ?? program.sockets
                    guard let socket = sockets.first(where: { $0.id == socketID }) else { throw invalid("Unknown socket ID.") }
                    let value = try args["value"].map { try socket.value.replacingFieldValue($0) }
                    try program.editSocket(id: socketID, group: group, label: args["label"]?.stringValue, value: value)
                    item.fields = program
                }
            }
            if item.fields != node.fields { graph = try graph.replacingFields(of: node.id, with: item.fields) }
            if let muted = args["muted"]?.boolValue { try graph.editNode(node.id) { $0.muted = muted } }
            guard graph != before else { throw invalid("No field or mute value changed.") }
            graph.formatVersion = 2
        default: break
        }
        try graph.validateForEvaluation()
        let evaluated = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input,
            scene: renderEngine.evaluator.geometryScene(for: object.id, graph: graph, snapshot: snapshot)).get()
        let latest = await host.readSnapshot()
        guard latest.revision == snapshot.revision, latest.objects[object.id] == object else {
            throw invalid("The scene changed during evaluation. Read the current graph and retry.")
        }
        _ = try await host.applyCommand(.setGeometryGraph(objectID: object.id, graph: graph), label: graph.name)
        let instances = evaluated.instanceSets.reduce(0) { $0 + $1.placements.count }
        return .json(.object([
            "graphID": .string(graph.id.uuidString), "placementHashHex": .string(evaluated.placementHashHex),
            "instanceCount": .int(Int64(instances)), "realizedFaces": .int(Int64(evaluated.mesh.faceCount)),
            "nodes": .array(graph.nodes.map { .object(["id": .string($0.id.uuidString), "name": .string($0.name),
                "kind": .string($0.kind.rawValue), "muted": .bool($0.muted)]) })
        ]))
    }
}

extension NodeValue {
    var fieldJSON: JSONValue {
        switch self {
        case .int(let n): .int(Int64(n))
        case .bool(let b): .bool(b)
        case .float(let d): .double(d)
        case .vec3(let v): .array([.double(v.x), .double(v.y), .double(v.z)])
        case .color(let c): .array([.double(c.x), .double(c.y), .double(c.z), .double(c.w)])
        case .string(let s): .string(s)
        }
    }

    func replacingFieldValue(_ value: JSONValue) throws -> NodeValue {
        switch self {
        case .bool: if let b = value.boolValue { return .bool(b) }
        case .int:
            if case .int(let i) = value, let n = Int(exactly: i) { return .int(n) }
            if case .double(let d) = value, let n = Int(exactly: d) { return .int(n) }
        case .float: if let n = value.doubleValue { return .float(n) }
        case .vec3, .color:
            if let items = value.arrayValue, items.allSatisfy({ $0.doubleValue != nil }) {
                let values = items.compactMap(\.doubleValue)
                if case .vec3 = self, values.count == 3 { return .vec3(SIMD3(values)) }
                if case .color = self, values.count == 4 { return .color(SIMD4(values)) }
            }
        case .string: break
        }
        throw MCPToolError(code: "INVALID_FIELD_SOCKET_TYPE", message: "The value must match the existing socket type.")
    }
}
