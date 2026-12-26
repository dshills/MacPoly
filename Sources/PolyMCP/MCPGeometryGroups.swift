import Foundation
import PolyCore
import PolyEvaluation

/// Reusable groups of geometry nodes: make one, use it in many objects, and change it once for all of them.
extension MCPToolRegistry {
    static let geometryGroupSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let object = S.string("Mesh object name or UUID.")
        let group = S.string("Group name or UUID, from geo_group_list.")
        let removeKeys = S.boolean("Also remove keys and drivers of settings that this edit takes away. Without it such an edit is refused.")
        return [
            MCPToolSchema(name: "geo_group_list", description: "List reusable geometry node groups with settings, users and whether the library keeps them, and ready groups such as a fence and a gable roof.",
                inputSchema: S.object(properties: [:])),
            MCPToolSchema(name: "geo_group_get", description: "Read the inside of a geometry node group: its nodes, links, settings, and what goes in and comes out.",
                inputSchema: S.object(properties: ["group": group], required: ["group"])),
            MCPToolSchema(name: "geo_group_create", description: "Turn nodes of an object's geometry graph into one reusable group. The result stays the same, and shown, keyed or driven settings become settings of the group.",
                inputSchema: S.object(properties: [
                    "object": object, "nodes": S.array(items: S.string("Node name or UUID."), description: "The nodes to put in the group. The input and output of the graph stay outside."),
                    "name": S.string("Name of the group.")
                ], required: ["object", "nodes", "name"])),
            MCPToolSchema(name: "geo_group_edit", description: "Change a geometry node group once for every object that uses it, as one undoable edit. Each object keeps its own values that still fit.",
                inputSchema: S.object(properties: [
                    "group": group, "name": S.string("New name for the group."),
                    "steps": S.array(items: .object(["type": .string("object")]), description: """
                        Up to 256 steps on the nodes inside, as in geo_nodes_edit_graph. There showOnObject offers a setting on the group, \
                        and editInput and hideFromObject change it. Also {do:setDefault, input, value}, {do:addPort, side:in|out, name, type:geometry|points|curve}, \
                        {do:renamePort, side, port, name} and {do:removePort, side, port}.
                        """),
                    "removeKeys": removeKeys
                ], required: ["group"])),
            MCPToolSchema(name: "geo_group_use", description: "Put a geometry node group on one or more objects, each with its own values, as one undoable edit. Ready groups work too, and a roof takes the size of its object.",
                inputSchema: S.object(properties: [
                    "objects": S.array(items: S.string("Mesh object name or UUID."), description: "The objects that get the group."), "group": group,
                    "placement": S.string("through sends what the object shows through the group, add shows both, replace shows only the group. By default through when geometry goes in, otherwise add, or replace on a plain curve.",
                                          enumValues: GeometryGroupPlacement.allCases.map(\.rawValue)),
                    "values": .object(["type": .string("object"), "description": .string("Setting ID or name to value, the same for every object listed."),
                                       "additionalProperties": S.nodeValue("Number, boolean, [x,y,z] or [r,g,b,a].")])
                ], required: ["objects", "group"])),
            MCPToolSchema(name: "geo_group_ungroup", description: "Take a group in an object's geometry graph apart into its nodes. The result stays the same, and other objects keep the group.",
                inputSchema: S.object(properties: ["object": object, "node": S.string("Name or UUID of the group's node in the graph.")], required: ["object", "node"]))
        ]
    }()

    func geometryGroup(_ text: String, among groups: [GeometryNodeGroup]) throws -> GeometryNodeGroup {
        let ready = GeometryReadyGroup(rawValue: text.lowercased())
        let matches = groups.filter { $0.id.uuidString.lowercased() == text.lowercased() }
        let named = matches.isEmpty ? groups.filter { $0.name == text } : matches
        let found = named.isEmpty ? groups.filter { $0.id == ready?.groupID } : named
        guard let group = found.first, found.count == 1 else {
            throw graphProblem(found.isEmpty ? "There is no group called “\(text)”. Groups: \(groups.map(\.name).joined(separator: ", "))."
                               : "Several groups are called “\(text)”. Use the UUID from geo_group_list.")
        }
        return group
    }

    func handleGeometryGroup(_ name: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        func node(_ text: String, in graph: GeometryNodeGraph) throws -> GeometryNode {
            let matches = graph.nodes.filter { $0.name == text || $0.id.uuidString.lowercased() == text.lowercased() }
            guard let node = matches.first, matches.count == 1 else {
                throw graphProblem(matches.isEmpty ? "There is no node called “\(text)”." : "Several nodes are called “\(text)”. Use the UUID.")
            }
            return node
        }
        switch name {
        case "geo_group_list":
            let choices = snapshot.geometryGroupsToAdd()
            return .json(.object([
                "groups": .array(choices.project.map { describe($0, in: snapshot) }),
                "ready": .array(try choices.ready.map { ready in
                    guard case .object(var item) = describe(try ready.group(), in: snapshot) else { return .null }
                    item["purpose"] = .string(ready.summary)
                    item["usedBy"] = nil
                    return .object(item)
                })
            ]))
        case "geo_group_get":
            let source = snapshot.geometryGroupSource(), group = try geometryGroup(try requireString("group", in: args), among: source)
            let library = GeometryNodeGraph(groups: source)
            guard case .object(var item) = describe(group, in: snapshot),
                  case .object(let inside) = reportGraph(group.body(with: library.groupsNeeded(by: group.id)), in: snapshot) else { return .json(.null) }
            item["nodes"] = inside["nodes"]
            item["links"] = inside["links"]
            return .json(.object(item))
        case "geo_group_create":
            let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
            guard let graph = object.kind.meshData?.geometryGraph else { throw graphProblem("‘\(object.name)’ has no geometry nodes.") }
            guard let names = args["nodes"]?.arrayValue, !names.isEmpty else { throw graphProblem("List at least one node.") }
            let chosen = try names.map { item in
                guard let text = item.stringValue else { throw graphProblem("Nodes are names or UUIDs.") }
                return try node(text, in: graph).id
            }
            let host = NodeID()
            let command = try snapshot.makingGeometryGroup(of: Set(chosen), named: try requireString("name", in: args), on: object.id, as: host)
            let after = try await commit(command, label: "Make Group", checking: [object.id], since: snapshot)
            guard let made = after.objects[object.id]?.kind.meshData?.geometryGraph, let group = made.nodes.first(where: { $0.id == host }).flatMap(made.group(of:)),
                  case .object(var item) = describe(group, in: after) else { return .json(.null) }
            item["node"] = .string(host.uuidString)
            return .json(.object(item))
        case "geo_group_edit":
            let group = try geometryGroup(try requireString("group", in: args), among: snapshot.geometryGroups)
            let steps = args["steps"]?.arrayValue ?? [], renamed = args["name"]?.stringValue
            guard steps.count <= 256, !steps.isEmpty || renamed != nil else { throw graphProblem("Pass a new name or 1 to 256 steps.") }
            let command = try snapshot.editingGeometryGroup(group.id, label: "Edit Group", removingKeys: args["removeKeys"]?.boolValue == true) { body in
                if let renamed { body.name = renamed }
                for (i, step) in steps.enumerated() {
                    do { try applyGroupStep(step, to: &body, in: snapshot) } catch let error as MCPToolError {
                        throw MCPToolError(code: error.code, message: "Step \(i + 1): \(error.message)")
                    } catch { throw graphProblem("Step \(i + 1): \(error.localizedDescription)") }
                }
            }
            let users = snapshot.objects(sharing: group), apart = snapshot.objects(partingFrom: group)
            let after = try await commit(command, label: "Edit Group", checking: users, since: snapshot)
            guard let made = after.geometryGroups.first(where: { $0.id == group.id }) else { return .json(.null) }
            guard case .object(var item) = describe(made, in: after) else { return .json(.null) }
            if !apart.isEmpty {
                item["unchanged"] = .array(apart.compactMap { snapshot.objects[$0].map { .string($0.name) } })
                item["note"] = .string("The objects under unchanged have a version of their own, from a linked project. This edit does not reach them.")
            }
            return .json(.object(item))
        case "geo_group_use":
            guard let names = args["objects"]?.arrayValue, (1...4096).contains(names.count) else { throw graphProblem("List at least one object.") }
            let source = snapshot.geometryGroupSource(), group = try geometryGroup(try requireString("group", in: args), among: source)
            let placement = try args["placement"]?.stringValue.map { text in
                guard let known = GeometryGroupPlacement(rawValue: text) else { throw graphProblem("Placements are through, add and replace.") }
                return known
            }
            let values = try geometryGroupValues(args["values"], for: group, from: source, in: snapshot)
            var graphs: [(id: ObjectID, graph: GeometryNodeGraph?)] = [], nodes: [(SceneObject, NodeID)] = []
            for item in names {
                guard let text = item.stringValue else { throw graphProblem("Objects are names or UUIDs.") }
                let object = try resolveMeshObject(text, in: snapshot).0, node = NodeID()
                guard !graphs.contains(where: { $0.id == object.id }) else { continue }
                graphs.append((object.id, try snapshot.addingGeometryGroup(group.id, to: object.id, placement: placement, values: values, node: node)))
                nodes.append((object, node))
            }
            let label = "Use “\(group.name)”"
            _ = try await commit(.batch(commands: graphs.map { .setGeometryGraph(objectID: $0.id, graph: $0.graph) }, label: label), label: label,
                                 checking: graphs.map(\.id), since: snapshot)
            return .json(.object(["group": .string(group.id.uuidString), "name": .string(group.name), "objects": .array(nodes.map { object, node in
                .object(["object": .string(object.name), "id": .string(object.id.uuidString), "node": .string(node.uuidString),
                         "inputs": .array(graphs.first { $0.id == object.id }?.graph?.inputs.filter { $0.targets.contains { $0.nodeID == node } }.map { .string($0.name) } ?? [])])
            }), "next": .string("geo_nodes_set_inputs gives one object its own values.")]))
        default:
            let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
            guard let graph = object.kind.meshData?.geometryGraph else { throw graphProblem("‘\(object.name)’ has no geometry nodes.") }
            let found = try node(try requireString("node", in: args), in: graph)
            guard found.kind == .group else { throw graphProblem("“\(found.name)” is not a group.") }
            let after = try await commit(try snapshot.ungroupingGeometry(found.id, on: object.id), label: "Ungroup", checking: [object.id], since: snapshot)
            return .json(after.objects[object.id]?.kind.meshData?.geometryGraph.map { reportGraph($0, in: after) } ?? .null)
        }
    }

    /// Settings by ID or name, each checked against what the group accepts.
    func geometryGroupValues(_ given: JSONValue?, for group: GeometryNodeGroup, from source: [GeometryNodeGroup], in snapshot: DocumentSnapshot) throws -> [String: NodeValue] {
        let body = group.body(with: GeometryNodeGraph(groups: source).groupsNeeded(by: group.id))
        var values: [String: NodeValue] = [:]
        for (key, raw) in given?.objectValue ?? [:] {
            let matches = body.inputs.filter { $0.id == key }.isEmpty ? body.inputs.filter { $0.name == key } : body.inputs.filter { $0.id == key }
            guard let input = matches.first, matches.count == 1 else {
                throw graphProblem("“\(group.name)” has no single setting “\(key)”. Settings: \(body.inputs.map(\.id).joined(separator: ", ")).")
            }
            let value = try nodeValue(raw, like: input.value, reference: body.reference(of: input), name: input.name, in: snapshot)
            try checkGraphRange(value, of: input, in: body)
            values[input.id] = value
        }
        return values
    }

    /// Try the change on a copy first. One that cannot run on an object is refused whole.
    private func commit(_ command: DocumentCommand, label: String, checking ids: [ObjectID], since snapshot: DocumentSnapshot) async throws -> DocumentSnapshot {
        let trial = try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
        for id in ids {
            guard let data = trial.objects[id]?.kind.meshData, let graph = data.geometryGraph, let mesh = trial.meshes[data.meshID] else { continue }
            let scene = try renderEngine.evaluator.geometryScene(for: id, graph: graph, snapshot: trial)
            if case .failure(let error) = GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: mesh, scene: scene) {
                throw graphProblem("‘\(trial.objects[id]?.name ?? "?")’ could not use this: \(error.localizedDescription)")
            }
        }
        try await requireUnchanged(since: snapshot)
        _ = try await host.applyCommand(command, label: label)
        return trial
    }

    private func applyGroupStep(_ raw: JSONValue, to body: inout GeometryNodeGraph, in snapshot: DocumentSnapshot) throws {
        guard let step = raw.objectValue, let action = step["do"]?.stringValue else { throw graphProblem("Every step needs “do”.") }
        func text(_ key: String) throws -> String {
            guard let value = step[key]?.stringValue, !value.isEmpty else { throw graphProblem("“\(action)” needs “\(key)”.") }
            return value
        }
        guard ["setDefault", "addPort", "renamePort", "removePort"].contains(action) else {
            if action == "add", ["groupInput", "groupOutput"].contains(step["kind"]?.stringValue) { throw graphProblem("Use addPort for what goes in or comes out.") }
            return try applyGraphStep(raw, to: &body, in: snapshot)
        }
        if action == "setDefault" {
            let key = try text("input"), exact = body.inputs.indices.filter { body.inputs[$0].id == key }
            let rows = exact.isEmpty ? body.inputs.indices.filter { body.inputs[$0].name == key } : exact
            guard let i = rows.first, rows.count == 1, let raw = step["value"] else { throw graphProblem("Name one setting of the group, and pass “value”.") }
            let value = try nodeValue(raw, like: body.inputs[i].value, reference: body.reference(of: body.inputs[i]), name: body.inputs[i].name, in: snapshot)
            try checkGraphRange(value, of: body.inputs[i], in: body)
            body.inputs[i].value = value
            return
        }
        guard let side = GeometryGroupSide(rawValue: try text("side")) else { throw graphProblem("“side” is in or out.") }
        if action == "addPort" {
            guard let type = NodeSocketType(rawValue: try text("type")), [.geometry, .points, .curve].contains(type) else { throw graphProblem("“type” is geometry, points or curve.") }
            body.addPort(side, name: try text("name"), type: type)
            return
        }
        let ports = body.ports(side), key = try text("port")
        let found = ports.filter { $0.id == key }.isEmpty ? ports.filter { $0.name == key } : ports.filter { $0.id == key }
        guard let port = found.first, found.count == 1 else { throw graphProblem("No single port is called “\(key)”. Ports: \(ports.map(\.name).joined(separator: ", ")).") }
        if action == "renamePort" { body.renamePort(side, port.id, to: try text("name")) } else { body.removePort(side, port.id) }
    }

    private func describe(_ group: GeometryNodeGroup, in snapshot: DocumentSnapshot) -> JSONValue {
        let body = group.body(with: GeometryNodeGraph(groups: snapshot.geometryGroups + [group]).groupsNeeded(by: group.id))
        func ports(_ items: [GeometryGroupPort]) -> JSONValue {
            .array(items.map { .object(["id": .string($0.id), "name": .string($0.name), "type": .string($0.type.rawValue)]) })
        }
        return .object([
            "id": .string(group.id.uuidString), "name": .string(group.name), "goesIn": ports(group.incoming), "comesOut": ports(group.outgoing),
            "settings": .array(group.inputs.map(body.narrowed).map { input in
                var item: [String: JSONValue] = ["id": .string(input.id), "name": .string(input.name), "kind": .string(input.kind.rawValue), "default": input.value.fieldJSON]
                if let low = input.minimum { item["minimum"] = .double(low) }
                if let high = input.maximum { item["maximum"] = .double(high) }
                if let heading = body.heading(of: input) { item["heading"] = .string(heading) }
                return .object(item)
            }),
            "inLibrary": .bool(snapshot.asset(.group(group.id)) != nil),
            "usedBy": .array(snapshot.objects(usingGeometryGroup: group.id).compactMap { snapshot.objects[$0].map { .string($0.name) } })
        ])
    }
}
