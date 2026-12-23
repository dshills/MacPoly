import Foundation
import PolyCore
import PolyEvaluation

/// Building material nodes that keep their material up to date. The catalogue in PolyCore describes every node.
extension MCPToolRegistry {
    static let materialNodeSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let material = S.string("Material name or UUID.")
        let row = JSONValue.object(["type": .string("object")])
        let live: [String: JSONValue] = [
            "resolution": S.integer("Width and height of each image: 256, 512, 1024, 2048 or 4096. By default as before, or 1024."),
            "followObject": S.string("Mesh object whose real shape the patterns follow, by name or UUID. Empty text follows the flat UV map. By default as before."),
            "unwrap": S.boolean("Allow a new UV map on the followed object when it has none that works. Default false.")
        ]
        let parts = """
            settings by key, image (name or UUID) and wrap (repeat, clampToEdge, mirroredRepeat) for imageTexture, \
            ramp [{position, color}] for colorRamp, curves {all, red, green, blue: [[x, y]]} for colorCurves, position [x, y] on the canvas. Colors are linear.
            """
        func tool(_ name: String, _ text: String, _ properties: [String: JSONValue], _ required: [String]) -> MCPToolSchema {
            MCPToolSchema(name: name, description: text, inputSchema: S.object(properties: properties, required: required))
        }
        return [
            tool("material_nodes_catalog", "List every material node with its purpose, sockets, settings, ranges and choices.",
                 ["search": S.string("Words that the node's name, purpose or group must contain.")], []),
            tool("material_nodes_get", "Read a material's nodes, connections, image size, followed object and problems, and whether its images are up to date.",
                 ["material": material], ["material"]),
            tool("material_nodes_set", "Build a material from nodes, replacing the nodes it has. MacPoly makes its color, metal, roughness, bump and glow images as one undoable edit.",
                 live.merging(["material": material,
                    "nodes": S.array(items: row, description: "Up to 512 of {id, kind, name?} plus \(parts) One node has the kind principledOutput."),
                    "links": S.array(items: row, description: "Connections as {from: \"id.Socket\", to: \"id.Socket\"}.")]) { a, _ in a },
                 ["material", "nodes"]),
            tool("material_nodes_edit", "Change a material's nodes, image size or followed object as one undoable edit. Steps run in order and nothing changes if one fails.",
                 live.merging(["material": material, "steps": S.array(items: row, description: """
                    Up to 512 steps. Name nodes by name, UUID, or the id given in an earlier add. \
                    {do:add, id?, kind, name?, ...}, {do:set, node, name?, ...}, {do:remove, node}, {do:connect, from, to}, {do:disconnect, to}. \
                    from and to are "node.Socket". add and set take \(parts)
                    """)]) { a, _ in a }, ["material"]),
            tool("material_nodes_apply_ready", "Give a material a ready set of nodes, replacing the nodes it has. "
                    + MaterialNodeStarter.allCases.map { "\($0.rawValue): \($0.summary)" }.joined(separator: " "),
                 live.merging(["material": material, "ready": S.string("Ready material", enumValues: MaterialNodeStarter.allCases.map(\.rawValue))]) { a, _ in a },
                 ["material", "ready"]),
            tool("material_nodes_update", "Make a material's images again after the followed shape or a source picture changed.",
                 ["material": material, "unwrap": live["unwrap"]!], ["material"]),
            tool("material_nodes_remove", "Remove a material's nodes and keep its look as ordinary images.", ["material": material], ["material"])
        ]
    }()

    private func problem(_ text: String, _ action: String? = nil) -> MCPToolError {
        MCPToolError(code: "INVALID_MATERIAL_NODES", message: text, suggestedAction: action)
    }

    func handleMaterialNodes(_ name: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if name == "material_nodes_catalog" { return catalog(args["search"]?.stringValue ?? "") }
        let snapshot = await host.readSnapshot(), evaluator = renderEngine.evaluator
        let material = try resolveMaterial(try requireString("material", in: args), in: snapshot)
        let visual = material.shaderGraph.flatMap { $0.program == nil ? $0 : nil }
        func current() throws -> ShaderNodeGraph {
            if let visual { return visual }
            throw MCPToolError(code: "NO_MATERIAL_NODES", message: material.shaderGraph == nil ? "‘\(material.name)’ has no material nodes."
                : "‘\(material.name)’ uses a typed shader, which these tools do not change.", suggestedAction: "Build some with material_nodes_set or material_nodes_apply_ready.")
        }
        if name == "material_nodes_get" {
            _ = try current()
            return report(material, in: snapshot)
        }
        if name == "material_nodes_remove" {
            _ = try current()
            let command = try MaterialNodeBaker.detach(material.id, in: snapshot)
            try await unchanged(since: snapshot)
            let output = try await host.applyCommand(command, label: command.undoLabel).snapshot
            return .json(.object(["materialID": .string(material.id.uuidString), "hasNodes": .bool(output.materials[material.id]?.shaderGraph != nil)]))
        }

        var graph: ShaderNodeGraph, notes = [String](), ids = [String: NodeID]()
        switch name {
        case "material_nodes_set":
            graph = try build(args, ids: &ids, in: snapshot)
        case "material_nodes_apply_ready":
            guard let ready = MaterialNodeStarter(rawValue: try requireString("ready", in: args)) else {
                throw problem("Ready materials are \(MaterialNodeStarter.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            graph = ready.graph()
        case "material_nodes_update":
            graph = try current()
        default:
            graph = try current()
            guard let steps = (args["steps"] ?? .array([])).arrayValue, steps.count <= 512 else { throw problem("Pass a list of up to 512 steps.") }
            guard !steps.isEmpty || args["resolution"] != nil || args["followObject"] != nil else {
                throw problem("Nothing to change.", "Pass steps, resolution or followObject.")
            }
            for (i, step) in steps.enumerated() {
                do { try apply(step, to: &graph, ids: &ids, in: snapshot) } catch let error as MCPToolError {
                    throw MCPToolError(code: error.code, message: "Step \(i + 1): \(error.message)", suggestedAction: error.suggestedAction)
                }
            }
            if visual?.maps == nil { notes.append("These nodes now keep the material up to date.") }
        }
        if name == "material_nodes_set" || name == "material_nodes_apply_ready" {
            if let visual { graph = ShaderNodeGraph(id: visual.id, name: graph.name, nodes: graph.nodes, links: graph.links, maps: graph.maps) }
            if material.shaderGraph?.program != nil { notes.append("The typed shader was replaced.") }
        }
        // A replacement keeps the image size and the followed object unless told otherwise.
        var maps = visual?.maps ?? graph.maps ?? ShaderNodeMaps()
        if let raw = args["resolution"] {
            guard let size = raw.intValue, ShaderNodeMaps.resolutions.contains(size) else {
                throw MCPToolError(code: "INVALID_RESOLUTION", message: "Use an image size of 256, 512, 1024, 2048 or 4096.")
            }
            maps.resolution = size
        }
        if let raw = args["followObject"] {
            guard let text = raw.isNull ? "" : raw.stringValue else { throw problem("followObject takes a name or UUID.") }
            let object = text.isEmpty ? nil : try resolveMeshObject(text, in: snapshot).0.id
            if object != maps.surface?.objectID { maps.surface = object.map { .init(objectID: $0) } }
        }
        if let id = maps.surface?.objectID, snapshot.objects[id] == nil {
            throw MCPToolError(code: "SHAPE_NOT_FOUND", message: "The object these nodes follow is no longer in the project.",
                               suggestedAction: "Pass followObject with another object, or with empty text for the flat UV map.")
        }
        graph.maps = maps
        guard graph.nodes.filter({ $0.kind == .principledOutput }).count == 1 else {
            throw problem("Material nodes need exactly one Surface node.", "Use one node of the kind principledOutput.")
        }
        let unwrap = args["unwrap"]?.boolValue ?? false
        let result: MaterialNodeBaker.Result
        do {
            try graph.validateNodes()
            result = try MaterialNodeBaker.bake(graph, for: material.id, in: snapshot, unwrap: unwrap, evaluator: evaluator)
        } catch let error as MaterialNodeBaker.NeedsUnwrap {
            throw MCPToolError(code: "NEEDS_UNWRAP", message: error.localizedDescription,
                               suggestedAction: "Pass unwrap: true to allow a new UV map, or followObject with empty text for the flat UV map.")
        } catch let error as PolyCoreError {
            throw MCPToolError(code: "INVALID_MATERIAL_NODES", message: error.localizedDescription, suggestedAction: "Check the nodes with material_nodes_catalog.")
        }
        // Making images takes a while. A command made from an older document must not overwrite newer work.
        try await unchanged(since: snapshot)
        let label = name == "material_nodes_update" ? "Update Material Nodes" : "Edit Material Nodes"
        let output = try await host.applyCommand(result.command(label: label), label: label).snapshot
        guard let made = output.materials[material.id] else { throw problem("The material is missing.") }
        return report(made, in: output, notes: notes + result.notes, ids: ids)
    }

    private func unchanged(since snapshot: DocumentSnapshot) async throws {
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
    }

    // MARK: Building

    private func build(_ args: [String: JSONValue], ids: inout [String: NodeID], in snapshot: DocumentSnapshot) throws -> ShaderNodeGraph {
        guard let nodes = args["nodes"]?.arrayValue, (1...512).contains(nodes.count) else { throw problem("Pass 1 to 512 nodes.") }
        guard let links = (args["links"] ?? .array([])).arrayValue, links.count <= 2048 else { throw problem("Pass a list of up to 2,048 links.") }
        var graph = ShaderNodeGraph(name: "Material Nodes")
        for (i, raw) in nodes.enumerated() {
            guard let item = raw.objectValue, item["id"]?.stringValue?.isEmpty == false else { throw problem("Node \(i + 1) needs an id.") }
            do { try add(item, to: &graph, ids: &ids, in: snapshot) } catch let error as MCPToolError {
                throw MCPToolError(code: error.code, message: "Node \(i + 1): \(error.message)", suggestedAction: error.suggestedAction)
            }
        }
        for (i, raw) in links.enumerated() {
            do { try connect(raw.objectValue ?? [:], in: &graph, ids: ids) } catch let error as MCPToolError {
                throw MCPToolError(code: error.code, message: "Link \(i + 1): \(error.message)", suggestedAction: error.suggestedAction)
            }
        }
        arrange(&graph, keeping: Set(nodes.compactMap { $0["position"] == nil ? nil : $0["id"]?.stringValue.flatMap { ids[$0] } }))
        return graph
    }

    /// Places nodes in columns that lead to the Surface node.
    private func arrange(_ graph: inout ShaderNodeGraph, keeping fixed: Set<NodeID>) {
        guard case .success(let order) = graph.topologicalOrder() else { return }
        let next = Dictionary(grouping: graph.links, by: \.fromNodeID)
        var depth = [NodeID: Int](), rows = [Int: Int]()
        for id in order.reversed() { depth[id] = (next[id] ?? []).map { (depth[$0.toNodeID] ?? 0) + 1 }.max() ?? 0 }
        let last = depth.values.max() ?? 0
        for i in graph.nodes.indices where !fixed.contains(graph.nodes[i].id) {
            let column = depth[graph.nodes[i].id] ?? 0, row = rows[column, default: 0]
            rows[column] = row + 1
            graph.nodes[i].canvasPosition = SIMD2(Double(last - column) * 280 + 40, Double(row) * 260 + 40)
        }
    }

    private func apply(_ raw: JSONValue, to graph: inout ShaderNodeGraph, ids: inout [String: NodeID], in snapshot: DocumentSnapshot) throws {
        guard let step = raw.objectValue, let action = step["do"]?.stringValue else { throw problem("Every step needs “do”.") }
        switch action {
        case "add": try add(step, to: &graph, ids: &ids, in: snapshot)
        case "set": try change(&graph.nodes[try row(step["node"], in: graph, ids: ids)], step, in: snapshot)
        case "remove":
            let id = graph.nodes[try row(step["node"], in: graph, ids: ids)].id
            graph.nodes.removeAll { $0.id == id }
            graph.links.removeAll { $0.fromNodeID == id || $0.toNodeID == id }
        case "connect": try connect(step, in: &graph, ids: ids)
        case "disconnect":
            let end = try end(step["to"], "to", in: graph, ids: ids)
            let count = graph.links.count
            graph.links.removeAll { $0.toNodeID == end.id && plain($0.toSocket) == plain(end.socket) }
            guard graph.links.count < count else { throw problem("Nothing is connected to \(end.socket).") }
        default: throw problem("Unknown step “\(action.prefix(40))”.", "Use add, set, remove, connect or disconnect.")
        }
    }

    private func add(_ item: [String: JSONValue], to graph: inout ShaderNodeGraph, ids: inout [String: NodeID], in snapshot: DocumentSnapshot) throws {
        guard let text = item["kind"]?.stringValue, let kind = ShaderNodeKind(rawValue: text) else {
            throw problem("Unknown node kind “\((item["kind"]?.stringValue ?? "").prefix(40))”.", "List the kinds with material_nodes_catalog.")
        }
        guard graph.nodes.count < 512 else { throw problem("Use at most 512 nodes.") }
        var node = kind.fresh(at: SIMD2((graph.nodes.map(\.canvasPosition.x).max() ?? -240) + 280, 40))
        let names = Set(graph.nodes.map(\.name))
        if names.contains(node.name), let free = (2...513).first(where: { !names.contains("\(kind.title) \($0)") }) { node.name = "\(kind.title) \(free)" }
        try change(&node, item, in: snapshot)
        if let short = item["id"]?.stringValue {
            guard short.utf8.count <= 64, ids.updateValue(node.id, forKey: short) == nil else { throw problem("Use a different short id for every node.") }
        }
        graph.nodes.append(node)
    }

    private func connect(_ item: [String: JSONValue], in graph: inout ShaderNodeGraph, ids: [String: NodeID]) throws {
        let from = try end(item["from"], "from", in: graph, ids: ids), to = try end(item["to"], "to", in: graph, ids: ids)
        graph.links.removeAll { $0.toNodeID == to.id && plain($0.toSocket) == plain(to.socket) }
        graph.links.append(NodeLink(fromNodeID: from.id, fromSocket: from.socket, toNodeID: to.id, toSocket: to.socket))
        if case .failure = graph.topologicalOrder() { throw problem("That connection would make a loop.") }
    }

    private func plain(_ name: String) -> String { name.lowercased().filter { $0 != " " } }

    private func row(_ raw: JSONValue?, in graph: ShaderNodeGraph, ids: [String: NodeID]) throws -> Int {
        guard let name = raw?.stringValue, !name.isEmpty else { throw problem("Name a node.") }
        let id = ids[name] ?? NodeID(uuidString: name)
        if let i = graph.nodes.firstIndex(where: { $0.id == id }) { return i }
        let matches = graph.nodes.indices.filter { graph.nodes[$0].name == name }
        guard let i = matches.first, matches.count == 1 else {
            throw problem(matches.isEmpty ? "There is no node called “\(name.prefix(80))”." : "Several nodes are called “\(name.prefix(80))”.", "Read the nodes with material_nodes_get and use a UUID.")
        }
        return i
    }

    private func end(_ raw: JSONValue?, _ side: String, in graph: ShaderNodeGraph, ids: [String: NodeID]) throws -> (id: NodeID, socket: String) {
        guard let text = raw?.stringValue, let dot = text.lastIndex(of: "."), dot != text.startIndex else {
            throw problem("“\(side)” takes a node and a socket, such as noise.Fac.")
        }
        let node = graph.nodes[try row(.string(String(text[..<dot])), in: graph, ids: ids)], name = plain(String(text[text.index(after: dot)...]))
        let sockets = side == "from" ? node.kind.outputs : node.kind.inputs
        guard let socket = sockets.first(where: { plain($0.name) == name }) ?? sockets.first(where: { plain($0.label) == name }) else {
            throw problem("“\(node.name)” has no such \(side == "from" ? "output" : "input").",
                          sockets.isEmpty ? nil : "Use \(sockets.map(\.name).joined(separator: ", ")).")
        }
        return (node.id, socket.name)
    }

    private func change(_ node: inout ShaderNode, _ item: [String: JSONValue], in snapshot: DocumentSnapshot) throws {
        if let raw = item["name"] {
            guard let name = raw.stringValue, (1...256).contains(name.utf8.count) else { throw problem("A node name has 1 to 256 characters.") }
            node.name = name
        }
        if let raw = item["position"] {
            guard let pair = raw.arrayValue, pair.count == 2, let x = pair[0].doubleValue, let y = pair[1].doubleValue, max(abs(x), abs(y)) <= 100_000 else {
                throw problem("A position is [x, y].")
            }
            node.canvasPosition = SIMD2(x, y)
        }
        if let raw = item["settings"] {
            guard let values = raw.objectValue else { throw problem("Settings are a set of keys and values.") }
            for (key, value) in values.sorted(by: { $0.key < $1.key }) {
                guard let setting = node.kind.settings.first(where: { $0.key == key }) else {
                    throw problem("“\(node.name)” has no setting “\(key.prefix(40))”.",
                                  node.kind.settings.isEmpty ? nil : "Use \(node.kind.settings.map(\.key).joined(separator: ", ")).")
                }
                for older in setting.olderKeys { node.parameters[older] = nil }
                node.parameters[key] = try read(value, for: setting)
            }
        }
        if let raw = item["ramp"] {
            guard node.kind == .colorRamp else { throw problem("Only a colorRamp node has a ramp.") }
            guard let rows = raw.arrayValue, (1...ShaderColorRamp.limit).contains(rows.count) else { throw problem("A ramp has 1 to \(ShaderColorRamp.limit) stops.") }
            node.ramp = ShaderColorRamp(stops: try rows.map { stop in
                guard let at = stop["position"]?.doubleValue, (0...1).contains(at), let color = stop["color"]?.vec4Value else {
                    throw problem("Each stop is {position: 0 to 1, color: [r, g, b]}.")
                }
                return .init(at, color)
            })
        }
        if let raw = item["curves"] {
            guard node.kind == .colorCurves else { throw problem("Only a colorCurves node has curves.") }
            guard let channels = raw.objectValue else { throw problem("Curves are {all, red, green, blue}.") }
            var curves = node.curves
            for (key, value) in channels.sorted(by: { $0.key < $1.key }) {
                guard let channel = ShaderColorCurves.Channel(rawValue: key) else { throw problem("Curves are all, red, green and blue.") }
                guard let points = value.arrayValue, (2...ShaderColorCurves.limit).contains(points.count) else {
                    throw problem("A curve has 2 to \(ShaderColorCurves.limit) points.")
                }
                curves[channel] = try points.map { point in
                    guard let pair = point.arrayValue, pair.count == 2, let x = pair[0].doubleValue, let y = pair[1].doubleValue,
                          (0...1).contains(x), (0...1).contains(y) else { throw problem("Curve points are [x, y] from 0 to 1.") }
                    return SIMD2(x, y)
                }
            }
            node.curves = curves
        }
        guard item["image"] != nil || item["wrap"] != nil else { return }
        guard node.kind == .imageTexture else { throw problem("Only an imageTexture node has an image.") }
        if let raw = item["image"] {
            guard let text = raw.isNull ? "" : raw.stringValue else { throw problem("An image is a name or UUID.") }
            if text.isEmpty { node.texture = nil } else {
                let matches = ImageID(uuidString: text).flatMap { snapshot.images[$0] }.map { [$0] } ?? snapshot.images.values.filter { $0.name == text }
                guard let image = matches.first, matches.count == 1 else {
                    throw MCPToolError(code: "IMAGE_NOT_FOUND", message: matches.isEmpty ? "There is no image called “\(text.prefix(80))”." : "Several images are called “\(text.prefix(80))”.",
                                       suggestedAction: "Images: \(snapshot.images.values.sorted { $0.name < $1.name }.prefix(20).map { "\($0.name) (\($0.id.uuidString))" }.joined(separator: ", ")).")
                }
                if node.texture == nil { node.texture = TextureBinding(imageID: image.id) } else { node.texture?.imageID = image.id }
            }
        }
        if let raw = item["wrap"] {
            guard let wrap = raw.stringValue.flatMap(SamplerWrap.init), node.texture != nil else {
                throw problem("wrap is repeat, clampToEdge or mirroredRepeat, on a node that has an image.")
            }
            node.texture?.wrapS = wrap
            node.texture?.wrapT = wrap
        }
    }

    private func read(_ raw: JSONValue, for setting: ShaderNodeSetting) throws -> NodeValue {
        func number() throws -> Double {
            guard let value = raw.doubleValue, setting.range?.contains(value) ?? (abs(value) <= 1e6) else {
                throw problem("“\(setting.key)” takes \(setting.range.map { "\($0.lowerBound.formatted()) to \($0.upperBound.formatted())" } ?? "a number").")
            }
            return value
        }
        switch setting.standard {
        case .float: return .float(try number())
        case .int:
            guard let whole = Int(exactly: try number()) else { throw problem("“\(setting.key)” takes a whole number.") }
            return .int(whole)
        case .bool:
            guard let value = raw.boolValue else { throw problem("“\(setting.key)” takes true or false.") }
            return .bool(value)
        case .vec3:
            guard let value = raw.vec3Value else { throw problem("“\(setting.key)” takes [x, y, z].") }
            return .vec3(value)
        case .color:
            guard let value = raw.vec4Value, value.min() >= 0 else { throw problem("“\(setting.key)” takes [r, g, b] or [r, g, b, a], in linear color.") }
            return .color(value)
        case .string:
            guard let text = raw.stringValue, let choice = setting.choices.first(where: { $0.value == text }) ?? setting.choices.first(where: { $0.label == text }) else {
                throw problem("“\(setting.key)” takes \(setting.choices.map(\.value).joined(separator: ", ")).")
            }
            return .string(choice.value)
        }
    }

    // MARK: Reports

    private func json(_ value: NodeValue) -> JSONValue {
        switch value {
        case .float(let x): .double(x)
        case .int(let n): .int(Int64(n))
        case .bool(let b): .bool(b)
        case .vec3(let v): .from(v)
        case .color(let c): .from(c)
        case .string(let s): .string(s)
        }
    }

    private func report(_ material: MaterialResource, in snapshot: DocumentSnapshot, notes: [String] = [], ids: [String: NodeID] = [:]) -> MCPToolCallResult {
        guard let graph = material.shaderGraph else { return .json(.object(["materialID": .string(material.id.uuidString), "hasNodes": .bool(false)])) }
        let counts = Dictionary(graph.nodes.map { ($0.name, 1) }, uniquingKeysWith: +)
        let names = Dictionary(graph.nodes.map { ($0.id, counts[$0.name] == 1 ? $0.name : $0.id.uuidString) }) { a, _ in a }
        var problems = [String](), result: [String: JSONValue] = [
            "materialID": .string(material.id.uuidString), "materialName": .string(material.name), "isLive": .bool(graph.maps != nil)
        ]
        result["nodes"] = .array(graph.nodes.map { node in
            var item: [String: JSONValue] = [
                "id": .string(node.id.uuidString), "name": .string(node.name), "kind": .string(node.kind.rawValue),
                "position": .array([.double(node.canvasPosition.x), .double(node.canvasPosition.y)]),
                "settings": .object(Dictionary(node.kind.settings.map { ($0.key, json(node.value(of: $0))) }) { a, _ in a })
            ]
            if node.kind == .colorRamp { item["ramp"] = .array(node.ramp.stops.map { .object(["position": .double($0.position), "color": .from($0.color)]) }) }
            if node.kind == .colorCurves {
                item["curves"] = .object(Dictionary(uniqueKeysWithValues: ShaderColorCurves.Channel.allCases.map { channel in
                    (channel.rawValue, .array(node.curves[channel].map { .array([.double($0.x), .double($0.y)]) }))
                }))
            }
            if let texture = node.texture {
                item["image"] = .string(texture.imageID.uuidString)
                item["wrap"] = .string(texture.wrapS.rawValue)
                if snapshot.images[texture.imageID]?.isMissingOrCorrupt != false { problems.append("The picture of ‘\(node.name)’ is missing.") }
            } else if node.kind == .imageTexture { problems.append("‘\(node.name)’ has no picture yet.") }
            return .object(item)
        })
        result["links"] = .array(graph.links.map { link in
            .object(["from": .string("\(names[link.fromNodeID] ?? "?").\(link.fromSocket)"), "to": .string("\(names[link.toNodeID] ?? "?").\(link.toSocket)")])
        })
        var needed = Set(graph.nodes.filter { $0.kind == .principledOutput }.map(\.id)), queue = Array(needed)
        while let id = queue.popLast() {
            for link in graph.links where link.toNodeID == id && needed.insert(link.fromNodeID).inserted { queue.append(link.fromNodeID) }
        }
        if needed.isEmpty { problems.append("There is no Surface node.") }
        let idle = graph.nodes.filter { !needed.contains($0.id) }.map(\.name)
        if !needed.isEmpty, !idle.isEmpty { problems.append("Not connected to the Surface node: \(idle.joined(separator: ", ")).") }
        if let maps = graph.maps {
            result["resolution"] = .int(Int64(maps.resolution))
            result["followObject"] = maps.surface.map { .string($0.objectID.uuidString) } ?? .null
            switch MaterialNodeBaker.surfaceState(of: material.id, in: snapshot, evaluator: renderEngine.evaluator) {
            case .flat, .current: result["upToDate"] = .bool(true)
            case .outOfDate:
                result["upToDate"] = .bool(false)
                problems.append("The followed shape changed. Run material_nodes_update.")
            case .missing(let reason):
                result["upToDate"] = .bool(false)
                problems.append(reason)
            }
        } else { problems.append("These nodes do not keep the material up to date yet. Any material_nodes_edit turns that on.") }
        let slots: [(String, TextureBinding?)] = [("color", material.baseColorTexture), ("metallicRoughness", material.metallicRoughnessTexture),
                                                  ("normal", material.normalTexture), ("glow", material.emissiveTexture)]
        result["images"] = .object(Dictionary(uniqueKeysWithValues: slots.compactMap { slot in slot.1.map { (slot.0, .string($0.imageID.uuidString)) } }))
        if !ids.isEmpty { result["ids"] = .object(ids.mapValues { .string($0.uuidString) }) }
        result["problems"] = .array(problems.map { .string($0) })
        result["notes"] = .array(notes.map { .string($0) })
        return .json(.object(result))
    }

    private func catalog(_ search: String) -> MCPToolCallResult {
        let words = search.lowercased().split(separator: " ")
        func sockets(_ items: [ShaderNodeSocket]) -> JSONValue {
            .array(items.map { .object(["name": .string($0.name), "label": .string($0.label), "type": .string($0.type.rawValue)]) })
        }
        let nodes = ShaderNodeKind.allCases.filter { kind in
            let text = "\(kind.title) \(kind.summary) \(kind.category.rawValue) \(kind.rawValue)".lowercased()
            return words.allSatisfy { text.contains($0) }
        }.map { kind -> JSONValue in
            var item: [String: JSONValue] = ["kind": .string(kind.rawValue), "title": .string(kind.title), "group": .string(kind.category.rawValue),
                                             "purpose": .string(kind.summary), "inputs": sockets(kind.inputs), "outputs": sockets(kind.outputs)]
            item["settings"] = .array(kind.settings.map { setting in
                var row: [String: JSONValue] = ["key": .string(setting.key), "label": .string(setting.label), "default": json(setting.standard)]
                if let range = setting.range { row["range"] = .array([.double(range.lowerBound), .double(range.upperBound)]) }
                if !setting.choices.isEmpty { row["choices"] = .array(setting.choices.map { .object(["value": .string($0.value), "label": .string($0.label)]) }) }
                if !setting.help.isEmpty { row["help"] = .string(setting.help) }
                if let socket = setting.socket { row["replacedBy"] = .string(socket) }
                if let needs = setting.needs { row["needs"] = .object([needs.key: .array(needs.values.map { .string($0) })]) }
                return .object(row)
            })
            if kind == .colorRamp { item["ramp"] = .string("1 to \(ShaderColorRamp.limit) stops of {position, color}") }
            if kind == .colorCurves { item["curves"] = .string("all, red, green and blue, each with 2 to \(ShaderColorCurves.limit) points [x, y]") }
            if kind == .imageTexture { item["image"] = .string("Name or UUID of an image in the project") }
            return .object(item)
        }
        return .json(.object(["nodes": .array(nodes), "ready": .array(MaterialNodeStarter.allCases.map {
            .object(["ready": .string($0.rawValue), "title": .string($0.title), "purpose": .string($0.summary)])
        })]))
    }
}
