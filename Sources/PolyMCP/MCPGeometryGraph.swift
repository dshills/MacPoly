import Foundation
import PolyCore
import PolyEvaluation

/// Building geometry node graphs, the settings they show on objects, and ready graphs.
extension MCPToolRegistry {
    static let geometryGraphSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let object = S.string("Mesh object name or UUID.")
        let removeKeys = S.boolean("Also remove keys and drivers of values that this edit takes away. Without it such an edit is refused.")
        return [
            MCPToolSchema(name: "geo_nodes_catalog", description: "List every geometry node with its purpose, sockets, settings and the fields it reads, and every field operation.",
                inputSchema: S.object(properties: ["search": S.string("Words that the node's name, purpose or group must contain.")])),
            MCPToolSchema(name: "geo_nodes_get", description: "Read an object's geometry node graph: nodes, settings, links, and the inputs it shows on the object with their values.",
                inputSchema: S.object(properties: ["object": object], required: ["object"])),
            MCPToolSchema(name: "geo_nodes_apply_starter", description: "Give an object a ready graph. vine runs a tube with leaves along a curve, fence sets posts and rails along a curve, scatterAvoiding scatters stones that keep clear of another object.",
                inputSchema: S.object(properties: [
                    "object": object, "starter": S.string("Starter graph", enumValues: GeometryStarter.allCases.map(\.rawValue)),
                    "source": S.string("Curve to follow or object to avoid, by name or UUID. By default the object's own curve, or the first match in the scene."),
                    "removeKeys": removeKeys
                ], required: ["object", "starter"])),
            MCPToolSchema(name: "geo_nodes_edit_graph", description: "Change a geometry node graph as one undoable edit. Steps run in order and nothing changes if one fails. The graph is created when the object has none.",
                inputSchema: S.object(properties: [
                    "object": object,
                    "steps": .object(["type": .string("array"), "description": .string("""
                        Up to 256 steps. Name nodes by name or UUID. \
                        {do:add, kind, name?, settings?}, {do:remove, node}, {do:set, node, settings}, {do:mute, node, muted}, \
                        {do:connect, from, fromSocket?, to, toSocket?}, {do:disconnect, to, toSocket?}, \
                        {do:showOnObject, node, setting?|fieldSocket?|lookup?, name?, minimum?, maximum?}, {do:hideFromObject, input}, \
                        {do:editInput, input, name?, minimum?, maximum?} where a null limit removes it. \
                        Settings are numbers, booleans, text, or [x,y,z]. Object, curve and collection settings take a name or UUID.
                        """), "items": .object(["type": .string("object")])]),
                    "removeKeys": removeKeys
                ], required: ["object", "steps"])),
            MCPToolSchema(name: "geo_nodes_set_inputs", description: "Set the values one object uses for the inputs its graph shows. Other objects with the same graph keep theirs.",
                inputSchema: S.object(properties: [
                    "object": object, "values": .object(["type": .string("object"), "description": .string("Input ID or name to value. Null returns to the default."),
                                                         "additionalProperties": S.nodeValue("Number, boolean, [x,y,z] or [r,g,b,a].", orNull: true)])
                ], required: ["object", "values"])),
            MCPToolSchema(name: "geo_nodes_share", description: "Give other mesh objects the same graph as one undoable edit. Each keeps its own input values that still fit.",
                inputSchema: S.object(properties: [
                    "object": object, "targets": .object(["type": .string("array"), "description": .string("Names or UUIDs. Leave out to update every object that already uses this graph."),
                                                          "items": .object(["type": .string("string")])]),
                    "removeKeys": removeKeys
                ], required: ["object"])),
            MCPToolSchema(name: "geo_nodes_key_input", description: "Key one input of an object's graph at a frame, as one undoable edit. Keying an existing frame changes that key.",
                inputSchema: S.object(properties: [
                    "object": object, "input": S.string("Input ID or name."), "frame": S.integer("Frame of the clip."),
                    "value": S.nodeValue("Number, boolean, [x,y,z] or [r,g,b,a]. By default the current value."),
                    "clip": S.string("Animation clip name or UUID. By default the active clip.")
                ], required: ["object", "input", "frame"]))
        ]
    }()

    private func problem(_ text: String) -> MCPToolError { MCPToolError(code: "INVALID_GEOMETRY_GRAPH", message: text) }

    func handleGeometryGraph(_ name: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if name == "geo_nodes_catalog" { return catalog(args["search"]?.stringValue ?? "") }
        let snapshot = await host.readSnapshot()
        let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let current = object.kind.meshData?.geometryGraph
        if name == "geo_nodes_get" {
            guard let current else { throw problem("‘\(object.name)’ has no geometry nodes.") }
            return .json(report(current, in: snapshot))
        }
        if name == "geo_nodes_share" {
            guard let current else { throw problem("‘\(object.name)’ has no geometry nodes to share.") }
            let targets: [ObjectID]
            if let raw = args["targets"] {
                guard let names = raw.arrayValue, !names.isEmpty, names.count <= 4096 else { throw problem("List at least one target.") }
                targets = try names.map { item in
                    guard let text = item.stringValue else { throw problem("Targets are names or UUIDs.") }
                    return try resolveMeshObject(text, in: snapshot).0.id
                }.filter { $0 != object.id }
            } else { targets = snapshot.objectsSharingGeometryGraph(with: object.id) }
            guard let command = try snapshot.sharingGeometryGraph(from: object.id, to: targets, removingKeys: args["removeKeys"]?.boolValue == true) else {
                throw problem("No other object uses this graph. List targets.")
            }
            try await unchanged(since: snapshot)
            _ = try await host.applyCommand(command, label: "Share Geometry Nodes")
            return .json(.object(["graphID": .string(current.id.uuidString), "updated": .array(targets.map { .string($0.uuidString) })]))
        }

        if name == "geo_nodes_key_input" {
            guard let current else { throw problem("‘\(object.name)’ has no geometry nodes.") }
            let input = try input(try requireString("input", in: args), of: current)
            let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
            guard let frame = args["frame"]?.doubleValue.flatMap(Int.init(exactly:)), (-1_000_000...1_000_000).contains(frame) else { throw problem("Pass a whole frame number.") }
            let value = try args["value"].map { try value($0, like: input.value, reference: nil, name: input.name, in: snapshot) } ?? current.value(of: input)
            try checkRange(value, of: input, in: current)
            let command = try snapshot.keyingGeometryInput(input.id, to: value, of: object.id, clip: clip.id, tick: clip.tick(atFrame: frame))
            try await unchanged(since: snapshot)
            _ = try await host.applyCommand(command, label: "Key \(input.name)")
            return .json(.object(["input": .string(input.id), "clip": .string(clip.name), "frame": .int(Int64(frame)), "value": value.fieldJSON]))
        }

        var graph: GeometryNodeGraph
        switch name {
        case "geo_nodes_apply_starter":
            guard let starter = GeometryStarter(rawValue: try requireString("starter", in: args)) else {
                throw problem("Starters are \(GeometryStarter.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            if let text = args["source"]?.stringValue {
                let source = try resolveMeshObject(text, in: snapshot).0
                guard source.id != object.id else { throw problem("Choose a source other than the object itself.") }
                guard starter == .scatterAvoiding || snapshot.curveSource(for: source.id) != nil else { throw problem("‘\(source.name)’ is not a curve.") }
                graph = starter.graph(path: .object(source.id), avoiding: source.id)
            } else { graph = try snapshot.geometryStarter(starter, for: object.id) }
        case "geo_nodes_set_inputs":
            guard let current else { throw problem("‘\(object.name)’ has no geometry nodes.") }
            guard let values = args["values"]?.objectValue, !values.isEmpty else { throw problem("Pass at least one input value.") }
            graph = current
            for (key, raw) in values.sorted(by: { $0.key < $1.key }) {
                let input = try input(key, of: current)
                if case .null = raw { graph.inputValues[input.id] = nil; continue }
                let reference: GeometryNodeParameter.Reference? = input.kind == .object ? .object : input.kind == .collection ? .collection : nil
                let value = try value(raw, like: input.value, reference: reference, name: input.name, in: snapshot)
                try checkRange(value, of: input, in: current)
                graph.inputValues[input.id] = value
            }
        default:
            guard let steps = args["steps"]?.arrayValue, (1...256).contains(steps.count) else { throw problem("Pass 1 to 256 steps.") }
            graph = current ?? {
                let input = GeometryNode(name: "Group Input", kind: .groupInput, canvasPosition: SIMD2(40, 120))
                let output = GeometryNode(name: "Group Output", kind: .groupOutput, canvasPosition: SIMD2(560, 120))
                return GeometryNodeGraph(name: "\(object.name) Nodes", nodes: [input, output],
                                         links: [NodeLink(fromNodeID: input.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
            }()
            graph.formatVersion = 2
            for (i, step) in steps.enumerated() {
                do { try apply(step, to: &graph, in: snapshot) } catch let error as MCPToolError {
                    throw MCPToolError(code: error.code, message: "Step \(i + 1): \(error.message)")
                } catch { throw problem("Step \(i + 1): \(error.localizedDescription)") }
            }
        }
        try graph.validateForEvaluation()
        // Try it on the document as it would be. An edit that cannot run is refused whole.
        let command = snapshot.settingGeometryGraphs([(object.id, graph)], label: "Edit Geometry Nodes", removingKeys: args["removeKeys"]?.boolValue == true)
        let trial = try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
        guard let input = trial.meshes[object.kind.meshData!.meshID] else { throw problem("The object's mesh is missing.") }
        let scene = try renderEngine.evaluator.geometryScene(for: object.id, graph: graph, snapshot: trial)
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, scene: scene).get()
        try await unchanged(since: snapshot)
        _ = try await host.applyCommand(command, label: "Edit Geometry Nodes")
        guard case .object(var response) = report(graph, in: snapshot) else { return .json(report(graph, in: snapshot)) }
        response["faces"] = .int(Int64(result.mesh.faceCount))
        response["copies"] = .int(Int64(result.instanceSets.reduce(0) { $0 + $1.placements.count }))
        return .json(.object(response))
    }

    private func unchanged(since snapshot: DocumentSnapshot) async throws {
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
    }

    private func input(_ key: String, of graph: GeometryNodeGraph) throws -> GeometryGraphInput {
        let found = graph.inputs.filter { $0.id == key }
        let matches = found.isEmpty ? graph.inputs.filter { $0.name == key } : found
        guard let input = matches.first, matches.count == 1 else {
            throw problem("No single input is called “\(key)”. Inputs: \(graph.inputs.map(\.id).joined(separator: ", ")).")
        }
        return input
    }

    private func checkRange(_ value: NodeValue, of input: GeometryGraphInput, in graph: GeometryNodeGraph) throws {
        let input = graph.narrowed(input)
        guard input.accepts(value) else {
            throw problem("“\(input.name)” takes \(range(input.minimum, input.maximum) ?? "another type of value").")
        }
    }

    // MARK: Steps

    private func apply(_ raw: JSONValue, to graph: inout GeometryNodeGraph, in snapshot: DocumentSnapshot) throws {
        guard let step = raw.objectValue, let action = step["do"]?.stringValue else { throw problem("Every step needs “do”.") }
        func text(_ key: String) throws -> String {
            guard let value = step[key]?.stringValue, !value.isEmpty else { throw problem("“\(action)” needs “\(key)”.") }
            return value
        }
        func row(_ key: String) throws -> Int {
            let name = try text(key)
            let matches = graph.nodes.indices.filter { graph.nodes[$0].name == name || graph.nodes[$0].id.uuidString.lowercased() == name.lowercased() }
            guard let i = matches.first, matches.count == 1 else {
                throw problem(matches.isEmpty ? "There is no node called “\(name)”." : "Several nodes are called “\(name)”. Use the UUID.")
            }
            return i
        }
        func socket(_ key: String, _ known: [String: NodeSocketType], _ node: GeometryNode, preferring type: NodeSocketType? = nil) throws -> String {
            if let name = step[key]?.stringValue {
                guard known[name] != nil else { throw problem("“\(node.name)” has no socket “\(name)”. Sockets: \(known.keys.sorted().joined(separator: ", ")).") }
                return name
            }
            let fitting = known.filter { type == nil || $0.value == type }.keys.sorted()
            guard let first = fitting.first, fitting.count == 1 else {
                throw problem("Name the \(key) of “\(node.name)”: \(known.keys.sorted().joined(separator: ", ")).")
            }
            return first
        }
        func settings(_ i: Int) throws {
            guard let items = step["settings"] else { return }
            guard let items = items.objectValue else { throw problem("Settings are a set of names and values.") }
            for (key, raw) in items.sorted(by: { $0.key < $1.key }) {
                guard let setting = graph.nodes[i].kind.parameter(key) else {
                    throw problem("“\(graph.nodes[i].name)” has no setting “\(key)”. Settings: \(graph.nodes[i].kind.parameterList.map(\.key).joined(separator: ", ")).")
                }
                // A setting offered on the object is stored there, and the node's own copy is not read.
                let target = GeometryGraphInput.Target(graph.nodes[i].id, key: key), input = graph.inputs.first { $0.targets.contains(target) }
                let known = input.map(graph.value(of:)) ?? graph.nodes[i].parameters[key] ?? setting.value
                let made = try value(raw, like: known, reference: setting.reference, name: setting.label, in: snapshot)
                if let input { try checkRange(made, of: input, in: graph) }
                graph = graph.setting(made, for: target)
            }
        }
        switch action {
        case "add":
            guard let kind = GeometryNodeKind(rawValue: try text("kind")) else { throw problem("Unknown node kind. See geo_nodes_catalog.") }
            var node = GeometryNode.fresh(kind, at: SIMD2((graph.nodes.map(\.canvasPosition.x).max() ?? 0) + 260, 120))
            if let name = step["name"]?.stringValue, !name.isEmpty { node.name = name }
            graph.nodes.append(node)
            try settings(graph.nodes.count - 1)
        case "remove":
            let id = graph.nodes[try row("node")].id
            graph.nodes.removeAll { $0.id == id }
            graph.links.removeAll { $0.fromNodeID == id || $0.toNodeID == id }
            graph.pruneInputs()
        case "set":
            guard step["settings"] != nil else { throw problem("“set” needs “settings”.") }
            try settings(try row("node"))
        case "mute":
            guard let muted = step["muted"]?.boolValue else { throw problem("“mute” needs “muted”.") }
            graph.nodes[try row("node")].muted = muted
        case "connect":
            let from = graph.nodes[try row("from")], to = graph.nodes[try row("to")]
            let output = try socket("fromSocket", from.kind.outputSockets, from)
            let input = try socket("toSocket", to.kind.inputSockets, to, preferring: from.kind.outputSockets[output])
            graph.links.removeAll { $0.toNodeID == to.id && $0.toSocket == input }
            graph.links.append(NodeLink(fromNodeID: from.id, fromSocket: output, toNodeID: to.id, toSocket: input))
        case "disconnect":
            let to = graph.nodes[try row("to")]
            let input = try socket("toSocket", to.kind.inputSockets, to)
            graph.links.removeAll { $0.toNodeID == to.id && $0.toSocket == input }
        case "showOnObject":
            let node = graph.nodes[try row("node")]
            let target: GeometryGraphInput.Target
            if let key = step["fieldSocket"]?.stringValue { target = .init(node.id, .field, key: key) }
            else if let key = step["lookup"]?.stringValue { target = .init(node.id, .lookup, key: key) }
            else { target = .init(node.id, key: try text("setting")) }
            try graph.expose(target, name: step["name"]?.stringValue ?? node.kind.parameter(target.key)?.label ?? target.key)
            let last = graph.inputs.count - 1
            if let low = step["minimum"]?.doubleValue { graph.inputs[last].minimum = low }
            if let high = step["maximum"]?.doubleValue { graph.inputs[last].maximum = high }
            graph.inputs[last].value = graph.clamped(graph.inputs[last].value, for: graph.inputs[last])
        case "hideFromObject": graph.removeInput(try input(try text("input"), of: graph).id)
        case "editInput":
            let known = try input(try text("input"), of: graph), i = graph.inputs.firstIndex { $0.id == known.id }!
            if let name = step["name"]?.stringValue { graph.inputs[i].name = name }
            func limit(_ key: String, _ old: Double?) throws -> Double? {
                guard let raw = step[key] else { return old }
                if case .null = raw { return nil }
                guard [.float, .int, .vec3].contains(known.kind), let number = raw.doubleValue else { throw problem("“\(key)” takes a number or null, on an input that is a number.") }
                return number
            }
            graph.inputs[i].minimum = try limit("minimum", known.minimum)
            graph.inputs[i].maximum = try limit("maximum", known.maximum)
            let changed = graph.inputs[i]
            graph.inputs[i].value = graph.clamped(changed.value, for: changed)
            if let own = graph.inputValues[known.id] { graph.inputValues[known.id] = graph.clamped(own, for: changed) }
        default: throw problem("Unknown step “\(action)”.")
        }
    }

    private func value(_ raw: JSONValue, like known: NodeValue, reference: GeometryNodeParameter.Reference?, name: String,
                       in snapshot: DocumentSnapshot) throws -> NodeValue {
        if let reference {
            guard let text = raw.stringValue else { throw problem("“\(name)” takes a name or UUID.") }
            if text.isEmpty { return .string("") }
            if reference == .collection {
                let matches = snapshot.collections.values.filter { $0.name == text || $0.id.uuidString.lowercased() == text.lowercased() }
                guard let item = matches.first, matches.count == 1 else { throw problem("No single collection is called “\(text)”.") }
                return .string(item.id.uuidString)
            }
            return .string(try resolveMeshObject(text, in: snapshot).0.id.uuidString)
        }
        switch known {
        case .string:
            guard let text = raw.stringValue else { throw problem("“\(name)” takes text.") }
            return .string(text)
        case .int:
            guard let number = raw.doubleValue, let whole = Int(exactly: number) else { throw problem("“\(name)” takes a whole number.") }
            return .int(whole)
        default:
            do { return try known.replacingFieldValue(raw) } catch { throw problem("“\(name)” has the wrong type of value.") }
        }
    }

    // MARK: Reports

    private func range(_ low: Double?, _ high: Double?) -> String? {
        switch (low, high) {
        case (nil, nil): nil
        case (let low?, nil): "at least \(low.formatted())"
        case (nil, let high?): "at most \(high.formatted())"
        case (let low?, let high?): "\(low.formatted()) to \(high.formatted())"
        }
    }

    private func report(_ graph: GeometryNodeGraph, in snapshot: DocumentSnapshot) -> JSONValue {
        let names = Dictionary(graph.nodes.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let used = graph.applyingInputs()
        return .object([
            "graphID": .string(graph.id.uuidString), "name": .string(graph.name),
            "nodes": .array(used.nodes.map { node in
                .object(["id": .string(node.id.uuidString), "name": .string(node.name), "kind": .string(node.kind.rawValue), "muted": .bool(node.muted),
                         "hasFields": .bool(node.fields != nil), "settings": .object(node.parameters.mapValues(\.fieldJSON))])
            }),
            "links": .array(graph.links.map { link in
                .string("\(names[link.fromNodeID] ?? "?").\(link.fromSocket) → \(names[link.toNodeID] ?? "?").\(link.toSocket)")
            }),
            "inputs": .array(graph.inputs.map(graph.narrowed).map { input in
                var item: [String: JSONValue] = ["id": .string(input.id), "name": .string(input.name), "kind": .string(input.kind.rawValue),
                                                 "value": graph.value(of: input).fieldJSON, "default": input.value.fieldJSON]
                if let low = input.minimum { item["minimum"] = .double(low) }
                if let high = input.maximum { item["maximum"] = .double(high) }
                return .object(item)
            })
        ])
    }

    private func catalog(_ search: String) -> MCPToolCallResult {
        let words = search.lowercased().split(separator: " ")
        func fits(_ text: String) -> Bool { let text = text.lowercased(); return words.allSatisfy { text.contains($0) } }
        func sockets(_ items: [String: NodeSocketType]) -> JSONValue { .object(items.mapValues { JSONValue.string($0.rawValue) }) }
        func describe(_ setting: GeometryNodeParameter) -> JSONValue {
            var item: [String: JSONValue] = ["key": .string(setting.key), "label": .string(setting.label), "default": setting.value.fieldJSON]
            if let range = setting.range { item["range"] = .array([.double(range.lowerBound), .double(range.upperBound)]) }
            if !setting.choices.isEmpty { item["choices"] = .array(setting.choices.map { JSONValue.string($0.value) }) }
            if let reference = setting.reference { item["takes"] = .string(reference.rawValue) }
            return .object(item)
        }
        var nodes: [JSONValue] = [], operations: [JSONValue] = []
        for kind in GeometryNodeKind.allCases {
            let group = kind.category?.rawValue ?? "Graph"
            guard fits("\(kind.title) \(kind.summary) \(group) \(kind.rawValue)") else { continue }
            var item: [String: JSONValue] = ["kind": .string(kind.rawValue), "title": .string(kind.title), "group": .string(group)]
            item["purpose"] = .string(kind.summary)
            item["inputs"] = sockets(kind.inputSockets)
            item["outputs"] = sockets(kind.outputSockets)
            item["fields"] = .object(kind.fieldOutputs.mapValues { JSONValue.string($0.rawValue) })
            item["settings"] = .array(kind.parameterList.map(describe))
            nodes.append(.object(item))
        }
        let empty = GeometryFieldProgram(nodes: [], outputs: [:])
        for op in GeometryFieldOperation.allCases where fits("\(op.title) \(op.category?.rawValue ?? "") \(op.rawValue)") {
            let ports = GeometryFieldNode("n", op).inputSocketIDs(in: empty)
            operations.append(.object(["op": .string(op.rawValue), "title": .string(op.title), "readsObject": .bool(op.looksUpObject),
                                       "inputs": .array(ports.map { JSONValue.string($0) })]))
        }
        return .json(.object(["nodes": .array(nodes), "fieldOperations": .array(operations)]))
    }
}
