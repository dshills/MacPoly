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
            MCPToolSchema(name: "geo_nodes_apply_starter", description: "Give an object a ready graph. vine runs a tube with leaves along a curve, fence sets posts and rails along a curve, scatterAvoiding scatters stones that keep clear of another object, building makes a house whose windows differ, radial repeats this shape in a ring or spiral.",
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
                        {do:add, kind, name?, settings?} where kind group also needs group, {do:remove, node}, {do:set, node, settings}, {do:mute, node, muted}, \
                        {do:forEach, node, part, name?, placed?, settings?} runs a group node once for every copy, face, piece, or stored value called name; part null runs it once. \
                        Its settings map a group setting to {from:number|count|random|stored|width|height|depth|place|turn, name?, low?, high?, seed?}, \
                        and placed sets results built at the origin onto each face. {do:addForEach} adds such a group before the result. \
                        {do:connect, from, fromSocket?, to, toSocket?}, {do:disconnect, to, toSocket?}, \
                        {do:showOnObject, node, setting?|fieldSocket?|lookup?, name?, minimum?, maximum?, heading?}, {do:hideFromObject, input}, \
                        {do:editInput, input, name?, minimum?, maximum?, heading?} where a null limit or heading removes it. \
                        Inputs with the same heading are shown together. \
                        Settings are numbers, booleans, text, or [x,y,z]. Object, curve and collection settings take a name or UUID.
                        """), "items": .object(["type": .string("object")])]),
                    "removeKeys": removeKeys
                ], required: ["object", "steps"])),
            MCPToolSchema(name: "geo_nodes_set_inputs", description: "Set the values one object uses for the inputs its graph shows. Other objects with the same graph keep theirs.",
                inputSchema: S.object(properties: [
                    "object": object, "values": .object(["type": .string("object"), "description": .string("Input ID or name to value. A color input also takes the name of a palette color and follows it from then on. Null returns to the default."),
                                                         "additionalProperties": S.nodeValue("Number, boolean, [x,y,z], [r,g,b,a], or the name of a palette color or object.", orNull: true, orName: true)])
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

    func graphProblem(_ text: String) -> MCPToolError { MCPToolError(code: "INVALID_GEOMETRY_GRAPH", message: text) }

    func handleGeometryGraph(_ name: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if name == "geo_nodes_catalog" { return catalog(args["search"]?.stringValue ?? "") }
        let snapshot = await host.readSnapshot()
        let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let current = object.kind.meshData?.geometryGraph
        if name == "geo_nodes_get" {
            guard let current else { throw graphProblem("‘\(object.name)’ has no geometry nodes.") }
            return .json(reportGraph(current, in: snapshot))
        }
        if name == "geo_nodes_share" {
            guard let current else { throw graphProblem("‘\(object.name)’ has no geometry nodes to share.") }
            let targets: [ObjectID]
            if let raw = args["targets"] {
                guard let names = raw.arrayValue, !names.isEmpty, names.count <= 4096 else { throw graphProblem("List at least one target.") }
                targets = try names.map { item in
                    guard let text = item.stringValue else { throw graphProblem("Targets are names or UUIDs.") }
                    return try resolveMeshObject(text, in: snapshot).0.id
                }.filter { $0 != object.id }
            } else { targets = snapshot.objectsSharingGeometryGraph(with: object.id) }
            guard let command = try snapshot.sharingGeometryGraph(from: object.id, to: targets, removingKeys: args["removeKeys"]?.boolValue == true) else {
                throw graphProblem("No other object uses this graph. List targets.")
            }
            try await requireUnchanged(since: snapshot)
            _ = try await host.applyCommand(command, label: "Share Geometry Nodes")
            return .json(.object(["graphID": .string(current.id.uuidString), "updated": .array(targets.map { .string($0.uuidString) })]))
        }

        if name == "geo_nodes_key_input" {
            guard let current else { throw graphProblem("‘\(object.name)’ has no geometry nodes.") }
            let input = try input(try requireString("input", in: args), of: current)
            let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
            guard let frame = args["frame"]?.doubleValue.flatMap(Int.init(exactly:)), (-1_000_000...1_000_000).contains(frame) else { throw graphProblem("Pass a whole frame number.") }
            let value = try args["value"].map { try nodeValue($0, like: input.value, reference: nil, name: input.name, in: snapshot) } ?? current.value(of: input)
            try checkGraphRange(value, of: input, in: current)
            let command = try snapshot.keyingGeometryInput(input.id, to: value, of: object.id, clip: clip.id, tick: clip.tick(atFrame: frame))
            try await requireUnchanged(since: snapshot)
            _ = try await host.applyCommand(command, label: "Key \(input.name)")
            return .json(.object(["input": .string(input.id), "clip": .string(clip.name), "frame": .int(Int64(frame)), "value": value.fieldJSON]))
        }

        var graph: GeometryNodeGraph
        switch name {
        case "geo_nodes_apply_starter":
            guard let starter = GeometryStarter(rawValue: try requireString("starter", in: args)) else {
                throw graphProblem("Starters are \(GeometryStarter.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            if let text = args["source"]?.stringValue {
                guard starter != .radial else { throw graphProblem("Radial Array uses the object itself. Omit source.") }
                let source = try resolveMeshObject(text, in: snapshot).0
                guard source.id != object.id else { throw graphProblem("Choose a source other than the object itself.") }
                guard starter == .scatterAvoiding || snapshot.curveSource(for: source.id) != nil else { throw graphProblem("‘\(source.name)’ is not a curve.") }
                graph = starter.graph(path: .object(source.id), avoiding: source.id)
            } else { graph = try snapshot.geometryStarter(starter, for: object.id) }
        case "geo_nodes_set_inputs":
            guard let current else { throw graphProblem("‘\(object.name)’ has no geometry nodes.") }
            guard let values = args["values"]?.objectValue, !values.isEmpty else { throw graphProblem("Pass at least one input value.") }
            graph = current
            for (key, raw) in values.sorted(by: { $0.key < $1.key }) {
                let input = try input(key, of: current)
                if case .null = raw { graph.choose(nil, for: input.id); continue }
                if input.kind == .color, let name = raw.stringValue {
                    guard let palette = snapshot.palette, let color = palette.swatch(named: name) else {
                        throw graphProblem("‘\(input.name)’ takes [r,g,b,a] or the name of a palette color. There is no ‘\(name)’ in the palette.")
                    }
                    try graph.follow(color.slot, of: palette, for: input.id)
                    continue
                }
                let reference: GeometryNodeParameter.Reference? = input.kind == .object ? .object : input.kind == .collection ? .collection : nil
                let value = try nodeValue(raw, like: input.value, reference: reference, name: input.name, in: snapshot)
                try checkGraphRange(value, of: input, in: current)
                graph.choose(value, for: input.id)
            }
        default:
            guard let steps = args["steps"]?.arrayValue, (1...256).contains(steps.count) else { throw graphProblem("Pass 1 to 256 steps.") }
            graph = current ?? {
                let input = GeometryNode(name: "Group Input", kind: .groupInput, canvasPosition: SIMD2(40, 120))
                let output = GeometryNode(name: "Group Output", kind: .groupOutput, canvasPosition: SIMD2(560, 120))
                return GeometryNodeGraph(name: "\(object.name) Nodes", nodes: [input, output],
                                         links: [NodeLink(fromNodeID: input.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")])
            }()
            graph.formatVersion = 2
            for (i, step) in steps.enumerated() {
                do { try applyGraphStep(step, to: &graph, in: snapshot) } catch let error as MCPToolError {
                    throw MCPToolError(code: error.code, message: "Step \(i + 1): \(error.message)")
                } catch { throw graphProblem("Step \(i + 1): \(error.localizedDescription)") }
            }
        }
        try graph.validateForEvaluation()
        // Try it on the document as it would be. An edit that cannot run is refused whole.
        let command = snapshot.settingGeometryGraphs([(object.id, graph)], label: "Edit Geometry Nodes", removingKeys: args["removeKeys"]?.boolValue == true)
        let trial = try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
        guard let input = trial.meshes[object.kind.meshData!.meshID] else { throw graphProblem("The object's mesh is missing.") }
        let scene = try renderEngine.evaluator.geometryScene(for: object.id, graph: graph, snapshot: trial)
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, scene: scene).get()
        try await requireUnchanged(since: snapshot)
        _ = try await host.applyCommand(command, label: "Edit Geometry Nodes")
        guard case .object(var response) = reportGraph(graph, in: snapshot) else { return .json(reportGraph(graph, in: snapshot)) }
        response["faces"] = .int(Int64(result.mesh.faceCount))
        response["copies"] = .int(Int64(result.instanceSets.reduce(0) { $0 + $1.placements.count }))
        return .json(.object(response))
    }

    func requireUnchanged(since snapshot: DocumentSnapshot) async throws {
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
    }

    private func input(_ key: String, of graph: GeometryNodeGraph) throws -> GeometryGraphInput {
        let found = graph.inputs.filter { $0.id == key }
        let matches = found.isEmpty ? graph.inputs.filter { $0.name == key } : found
        guard let input = matches.first, matches.count == 1 else {
            throw graphProblem("No single input is called “\(key)”. Inputs: \(graph.inputs.map(\.id).joined(separator: ", ")).")
        }
        return input
    }

    func checkGraphRange(_ value: NodeValue, of input: GeometryGraphInput, in graph: GeometryNodeGraph) throws {
        let input = graph.narrowed(input)
        guard input.accepts(value) else {
            throw graphProblem("“\(input.name)” takes \(graphRange(input.minimum, input.maximum) ?? "another type of value").")
        }
    }

    // MARK: Steps

    func applyGraphStep(_ raw: JSONValue, to graph: inout GeometryNodeGraph, in snapshot: DocumentSnapshot) throws {
        guard let step = raw.objectValue, let action = step["do"]?.stringValue else { throw graphProblem("Every step needs “do”.") }
        func text(_ key: String) throws -> String {
            guard let value = step[key]?.stringValue, !value.isEmpty else { throw graphProblem("“\(action)” needs “\(key)”.") }
            return value
        }
        func row(_ key: String) throws -> Int {
            let name = try text(key)
            let matches = graph.nodes.indices.filter { graph.nodes[$0].name == name || graph.nodes[$0].id.uuidString.lowercased() == name.lowercased() }
            guard let i = matches.first, matches.count == 1 else {
                throw graphProblem(matches.isEmpty ? "There is no node called “\(name)”." : "Several nodes are called “\(name)”. Use the UUID.")
            }
            return i
        }
        func socket(_ key: String, _ known: [String: NodeSocketType], _ node: GeometryNode, preferring type: NodeSocketType? = nil) throws -> String {
            if let name = step[key]?.stringValue {
                if known[name] == nil, let port = (graph.inputPorts(of: node) + graph.outputPorts(of: node)).first(where: { $0.name == name && known[$0.id] != nil }) { return port.id }
                guard known[name] != nil else { throw graphProblem("“\(node.name)” has no socket “\(name)”. Sockets: \(known.keys.sorted().joined(separator: ", ")).") }
                return name
            }
            let fitting = known.filter { type == nil || $0.value == type }.keys.sorted()
            guard let first = fitting.first, fitting.count == 1 else {
                throw graphProblem("Name the \(key) of “\(node.name)”: \(known.keys.sorted().joined(separator: ", ")).")
            }
            return first
        }
        func settings(_ i: Int) throws {
            guard let items = step["settings"] else { return }
            guard let items = items.objectValue else { throw graphProblem("Settings are a set of names and values.") }
            for (key, raw) in items.sorted(by: { $0.key < $1.key }) {
                guard let setting = graph.parameter(key, of: graph.nodes[i]) else {
                    throw graphProblem("“\(graph.nodes[i].name)” has no setting “\(key)”. Settings: \(graph.parameters(of: graph.nodes[i]).map(\.key).joined(separator: ", ")).")
                }
                // A setting offered on the object is stored there, and the node's own copy is not read.
                let target = GeometryGraphInput.Target(graph.nodes[i].id, key: key), input = graph.inputs.first { $0.targets.contains(target) }
                // Only an unbound Cube can switch between uniform and separate dimensions.
                let known: NodeValue
                if let input { known = graph.value(of: input) }
                else if graph.nodes[i].kind == .primitiveCube && key == "size" {
                    known = raw.arrayValue == nil ? setting.value : .vec3(.zero)
                } else { known = graph.nodes[i].parameters[key] ?? setting.value }
                let made = try nodeValue(raw, like: known, reference: setting.reference, name: setting.label, in: snapshot)
                if let input { try checkGraphRange(made, of: input, in: graph) }
                graph = graph.setting(made, for: target)
            }
        }
        switch action {
        case "add":
            guard let kind = GeometryNodeKind(rawValue: try text("kind")) else { throw graphProblem("Unknown node kind. See geo_nodes_catalog.") }
            let place = SIMD2((graph.nodes.map(\.canvasPosition.x).max() ?? 0) + 260, 120)
            if kind == .group {
                let source = snapshot.geometryGroupSource()
                try graph.addGroup(try geometryGroup(try text("group"), among: source).id, from: source, at: place)
                if let name = step["name"]?.stringValue, !name.isEmpty { graph.nodes[graph.nodes.count - 1].name = name }
                try settings(graph.nodes.count - 1)
                return
            }
            var node = GeometryNode.fresh(kind, at: place)
            if let name = step["name"]?.stringValue, !name.isEmpty { node.name = name }
            graph.nodes.append(node)
            try settings(graph.nodes.count - 1)
        case "remove":
            let id = graph.nodes[try row("node")].id
            graph.nodes.removeAll { $0.id == id }
            graph.links.removeAll { $0.fromNodeID == id || $0.toNodeID == id }
            graph.pruneInputs()
            graph.pruneGroups()
        case "set":
            guard step["settings"] != nil else { throw graphProblem("“set” needs “settings”.") }
            try settings(try row("node"))
        case "mute":
            guard let muted = step["muted"]?.boolValue else { throw graphProblem("“mute” needs “muted”.") }
            graph.nodes[try row("node")].muted = muted
        case "addForEach":
            let id = try graph.addForEachPart(at: SIMD2((graph.nodes.map(\.canvasPosition.x).max() ?? 0) + 260, 120))
            if let name = step["name"]?.stringValue, !name.isEmpty, let i = graph.nodes.firstIndex(where: { $0.id == id }) { graph.nodes[i].name = name }
        case "forEach":
            let i = try row("node")
            try graph.setParts(try eachPart(step, of: graph.nodes[i], in: graph), of: graph.nodes[i].id)
        case "connect":
            let from = graph.nodes[try row("from")], to = graph.nodes[try row("to")]
            let output = try socket("fromSocket", graph.outputSockets(of: from), from)
            let input = try socket("toSocket", graph.inputSockets(of: to), to, preferring: graph.outputSockets(of: from)[output])
            graph.links.removeAll { $0.toNodeID == to.id && $0.toSocket == input }
            graph.links.append(NodeLink(fromNodeID: from.id, fromSocket: output, toNodeID: to.id, toSocket: input))
        case "disconnect":
            let to = graph.nodes[try row("to")]
            let input = try socket("toSocket", graph.inputSockets(of: to), to)
            graph.links.removeAll { $0.toNodeID == to.id && $0.toSocket == input }
        case "showOnObject":
            let node = graph.nodes[try row("node")]
            let target: GeometryGraphInput.Target
            if let key = step["fieldSocket"]?.stringValue { target = .init(node.id, .field, key: key) }
            else if let key = step["lookup"]?.stringValue { target = .init(node.id, .lookup, key: key) }
            else { target = .init(node.id, key: try text("setting")) }
            try graph.expose(target, name: step["name"]?.stringValue ?? graph.parameter(target.key, of: node)?.label ?? target.key)
            let last = graph.inputs.count - 1
            try setHeading(step, on: &graph.inputs[last])
            if let low = step["minimum"]?.doubleValue { graph.inputs[last].minimum = low }
            if let high = step["maximum"]?.doubleValue { graph.inputs[last].maximum = high }
            graph.inputs[last].value = graph.clamped(graph.inputs[last].value, for: graph.inputs[last])
        case "hideFromObject": graph.removeInput(try input(try text("input"), of: graph).id)
        case "editInput":
            let known = try input(try text("input"), of: graph), i = graph.inputs.firstIndex { $0.id == known.id }!
            if let name = step["name"]?.stringValue { graph.inputs[i].name = name }
            try setHeading(step, on: &graph.inputs[i])
            func limit(_ key: String, _ old: Double?) throws -> Double? {
                guard let raw = step[key] else { return old }
                if case .null = raw { return nil }
                guard [.float, .int, .vec3].contains(known.kind), let number = raw.doubleValue else { throw graphProblem("“\(key)” takes a number or null, on an input that is a number.") }
                return number
            }
            graph.inputs[i].minimum = try limit("minimum", known.minimum)
            graph.inputs[i].maximum = try limit("maximum", known.maximum)
            let changed = graph.inputs[i]
            graph.inputs[i].value = graph.clamped(changed.value, for: changed)
            if let own = graph.inputValues[known.id] { graph.inputValues[known.id] = graph.clamped(own, for: changed) }
        default: throw graphProblem("Unknown step “\(action)”.")
        }
    }

    private func setHeading(_ step: [String: JSONValue], on input: inout GeometryGraphInput) throws {
        guard let raw = step["heading"] else { return }
        if case .null = raw { input.panel = nil; return }
        guard let text = raw.stringValue else { throw graphProblem("“heading” takes text or null.") }
        input.panel = GeometryNodeGraph.cleanHeading(text)
    }

    func nodeValue(_ raw: JSONValue, like known: NodeValue, reference: GeometryNodeParameter.Reference?, name: String,
                       in snapshot: DocumentSnapshot) throws -> NodeValue {
        if let reference {
            guard let text = raw.stringValue else { throw graphProblem("“\(name)” takes a name or UUID.") }
            if text.isEmpty { return .string("") }
            if reference == .collection {
                let matches = snapshot.collections.values.filter { $0.name == text || $0.id.uuidString.lowercased() == text.lowercased() }
                guard let item = matches.first, matches.count == 1 else { throw graphProblem("No single collection is called “\(text)”.") }
                return .string(item.id.uuidString)
            }
            return .string(try resolveMeshObject(text, in: snapshot).0.id.uuidString)
        }
        switch known {
        case .string:
            guard let text = raw.stringValue else { throw graphProblem("“\(name)” takes text.") }
            return .string(text)
        case .int:
            guard let number = raw.doubleValue, let whole = Int(exactly: number) else { throw graphProblem("“\(name)” takes a whole number.") }
            return .int(whole)
        default:
            do { return try known.replacingFieldValue(raw) } catch { throw graphProblem("“\(name)” has the wrong type of value.") }
        }
    }

    // MARK: Reports

    func graphRange(_ low: Double?, _ high: Double?) -> String? {
        switch (low, high) {
        case (nil, nil): nil
        case (let low?, nil): "at least \(low.formatted())"
        case (nil, let high?): "at most \(high.formatted())"
        case (let low?, let high?): "\(low.formatted()) to \(high.formatted())"
        }
    }

    func reportGraph(_ graph: GeometryNodeGraph, in snapshot: DocumentSnapshot) -> JSONValue {
        let names = Dictionary(graph.nodes.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let used = graph.applyingInputs()
        return .object([
            "graphID": .string(graph.id.uuidString), "name": .string(graph.name),
            "nodes": .array(used.nodes.map { node in
                var item: [String: JSONValue] = ["id": .string(node.id.uuidString), "name": .string(node.name), "kind": .string(node.kind.rawValue), "muted": .bool(node.muted),
                         "hasFields": .bool(node.fields != nil), "settings": .object(node.parameters.mapValues(\.fieldJSON))]
                if let each = node.each { item["forEach"] = describeParts(each) }
                return .object(item)
            }),
            "links": .array(graph.links.map { link in
                .string("\(names[link.fromNodeID] ?? "?").\(link.fromSocket) → \(names[link.toNodeID] ?? "?").\(link.toSocket)")
            }),
            "inputs": .array(graph.inputs.map(graph.narrowed).map { input in
                var item: [String: JSONValue] = ["id": .string(input.id), "name": .string(input.name), "kind": .string(input.kind.rawValue),
                                                 "value": graph.value(of: input).fieldJSON, "default": input.value.fieldJSON]
                if let slot = graph.inputColors[input.id], let color = snapshot.palette?.colors.first(where: { $0.slot == slot }) { item["paletteColor"] = .string(color.name) }
                if let low = input.minimum { item["minimum"] = .double(low) }
                if let high = input.maximum { item["maximum"] = .double(high) }
                if let heading = graph.heading(of: input) { item["heading"] = .string(heading) }
                return .object(item)
            })
        ])
    }

    private func catalog(_ search: String) -> MCPToolCallResult {
        let words = search.lowercased().split(separator: " ")
        func fits(_ text: String) -> Bool { let text = text.lowercased(); return words.allSatisfy { text.contains($0) } }
        func sockets(_ items: [String: NodeSocketType]) -> JSONValue { .object(items.mapValues { JSONValue.string($0.rawValue) }) }
        func describe(_ setting: GeometryNodeParameter, kind: GeometryNodeKind) -> JSONValue {
            var item: [String: JSONValue] = ["key": .string(setting.key), "label": .string(setting.label), "default": setting.value.fieldJSON]
            if let range = setting.range { item["range"] = .array([.double(range.lowerBound), .double(range.upperBound)]) }
            if !setting.choices.isEmpty { item["choices"] = .array(setting.choices.map { JSONValue.string($0.value) }) }
            if let reference = setting.reference { item["takes"] = .string(reference.rawValue) }
            if kind == .primitiveCube, setting.key == "size" { item["help"] = .string(setting.help) }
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
            item["settings"] = .array(kind.parameterList.map { describe($0, kind: kind) })
            // Keep the overview small. Targeted searches can copy the editor's
            // complete program directly into geo_nodes_edit_fields.
            if [.realizeInstances, .instanceOnPoints, .translateInstances, .scaleInstances, .rotateInstances].contains(kind), !words.isEmpty {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                item["fieldStarters"] = .array(kind.fieldStarters.compactMap { starter in
                    guard let data = try? encoder.encode(starter.program) else { return nil }
                    return .object(["title": .string(starter.title), "programJSON": .string(String(decoding: data, as: UTF8.self))])
                })
            }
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
