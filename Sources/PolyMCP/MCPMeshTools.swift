import Foundation
import PolyCore

/// One MCP tool for each mesh tool of the app, with the same values and limits.
/// The mesh tools by what they do to the shape. Each is one MCP tool with an action.
enum MeshToolFamily: String, CaseIterable {
    case reshape = "mesh_reshape", open = "mesh_open", simplify = "mesh_simplify"

    var tools: [MeshTool] {
        switch self {
        case .reshape: return [.pushPull, .shear, .solidifyFaces, .wireframeFaces, .bevelVertices]
        case .open: return [.rip, .intersect, .offsetEdgeLoops]
        case .simplify: return [.collapse, .deleteLoop, .dissolveFlat, .trianglesToQuads, .reduceSubdivision]
        }
    }

    private var summary: String {
        switch self {
        case .reshape: return "Move, slant, thicken or round selected parts of a mesh, or turn faces into bars. Use it to change form without redrawing faces."
        case .open: return "Tear a mesh open, cut or join it where its own parts cross, or add edge loops beside selected edges."
        case .simplify: return "Remove detail from a mesh: collapse parts, delete loops, clear flat areas, join triangles into quads or undo subdivision."
        }
    }

    var schema: MCPToolSchema {
        var properties: [String: JSONValue] = [
            "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
            "part": MCPToolRegistry.partSetting("\"top\", \"top rim\" or \"points of top\""),
            "action": MCPSchemaBuilder.string(tools.map { "\($0.snakeName): \($0.summary)" }.joined(separator: " "), enumValues: tools.map(\.snakeName))
        ]
        for domain in ComponentDomain.allCases {
            let users = tools.filter { $0.domains.contains(domain) }
            guard !users.isEmpty else { continue }
            properties[MCPToolRegistry.idsKey(domain)] = MCPSchemaBuilder.array(items: .object(["type": .string("integer")]),
                description: "\(domain == .vertex ? "Vertices" : domain == .edge ? "Edges" : "Faces") for \(users.map(\.snakeName).joined(separator: ", ")). Without IDs the current selection is used"
                    + (users.contains(where: \.takesAll) ? ", or else the whole mesh for \(users.filter(\.takesAll).map(\.snakeName).joined(separator: ", "))." : "."))
        }
        // Actions that share a setting each explain what it means there.
        var notes: [String: [String]] = [:]
        for tool in tools { for parameter in tool.parameters {
            notes[parameter.id, default: []].append("\(tool.snakeName): \(parameter.help) \(Self.range(parameter))")
        } }
        for parameter in tools.flatMap(\.parameters) {
            let text = notes[parameter.id]?.joined(separator: " ") ?? ""
            switch parameter.kind {
            case .length, .degrees, .fraction: properties[parameter.id] = MCPSchemaBuilder.number(text)
            case .count: properties[parameter.id] = MCPSchemaBuilder.integer(text)
            case .flag: properties[parameter.id] = MCPSchemaBuilder.boolean(text)
            case .choice(let names): properties[parameter.id] = MCPSchemaBuilder.string(text, enumValues: names.map { $0.lowercased() })
            }
        }
        return MCPToolSchema(name: rawValue, description: summary, inputSchema: MCPSchemaBuilder.object(properties: properties, required: ["object", "action"]))
    }

    private static func range(_ parameter: MeshToolParameter) -> String {
        switch parameter.kind {
        case .length: return "Meters, default \(parameter.initial)."
        case .degrees(let range): return "Degrees from \(Int(range.lowerBound)) to \(Int(range.upperBound)), default \(parameter.initial)."
        case .fraction: return "Default \(parameter.initial)."
        case .count(let range): return "From \(range.lowerBound) to \(range.upperBound), default \(Int(parameter.initial))."
        case .flag: return "Default \(parameter.initial != 0)."
        case .choice(let names): return "Default \(names[Int(parameter.initial)].lowercased())."
        }
    }
}

extension MCPToolRegistry {
    static let meshToolSchemas: [MCPToolSchema] = [
        MCPToolSchema(
            name: "mesh_bevel",
            description: "Bevel mesh edges (by part, edgeIDs, faceDirection, 'all' or the current edge selection).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "part": partSetting("\"top rim\" or \"vertical edges\""),
                    "edgeIDs": MCPSchemaBuilder.array(items: .object(["type": .string("integer")]), description: "Explicit edge IDs to bevel."),
                    "faceDirection": MCPSchemaBuilder.string("Select edges of faces matching direction (+X,-X,+Y,-Y,+Z,-Z) or 'all' for all edges."),
                    "angleToleranceDegrees": MCPSchemaBuilder.number("Angle tolerance when using faceDirection (default 35)."),
                    "width": MCPSchemaBuilder.number("Bevel width in meters."),
                    "segments": MCPSchemaBuilder.integer("Number of bevel profile segments, 1 to 32 (default 1)."),
                    "profile": MCPSchemaBuilder.number("Shape of the curve: 0 hollow, 0.25 straight, 0.5 round, 1 square (default 0.5)."),
                    "corner": MCPSchemaBuilder.string("How strips meet at a corner (default smooth).", enumValues: MeshBevelCorner.allCases.map(\.rawValue))
                ],
                required: ["object", "width"]
            )
        )
    ] + MeshToolFamily.allCases.map(\.schema) + [edgeValuesSchema, shapeSchema, surfaceSchema]

    /// The tools of one family differ by their action.
    func handleMeshTools(_ name: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        // Some clients send null for a setting they leave out.
        let args = args.filter { !$0.value.isNull }
        guard let family = MeshToolFamily(rawValue: name) else { throw MCPToolGuide.unknownTool(name) }
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }
        let choices = family.tools.map(\.snakeName).joined(separator: ", ")
        guard let action = args["action"]?.stringValue else { throw invalid("Set 'action' to one of \(choices).") }
        guard let tool = family.tools.first(where: { $0.snakeName == action }) else { throw invalid("'\(action)' is not an action of \(name). Use one of \(choices).") }
        let known = ["object", "action", "part"] + tool.domains.map(Self.idsKey) + tool.parameters.map(\.id)
        if let extra = args.keys.filter({ !known.contains($0) }).min() {
            throw invalid("\(action) has no setting '\(extra)'. It takes \(known.dropFirst(2).joined(separator: ", ")).")
        }
        return try await handleMeshTool(tool, try await withPart(args, domains: tool.domains))
    }

    func handleMeshBevel(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        // Some clients send null for a setting they leave out.
        let args = try await withPart(args.filter { !$0.value.isNull }, domains: [.edge])
        let snapshot = await host.readSnapshot()
        let selection = await host.readSelection()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let width = try requireDouble("width", in: args)
        let segments = max(1, args["segments"]?.intValue ?? 1)

        let edgeIDs: [UInt64]
        if let explicit = args["edgeIDs"]?.arrayValue {
            edgeIDs = explicit.compactMap(\.uint64Value)
        } else if let dir = args["faceDirection"]?.stringValue {
            if dir.lowercased() == "all" {
                edgeIDs = mesh.edges.map(\.id)
            } else {
                let tol = args["angleToleranceDegrees"]?.doubleValue ?? 35.0
                let faces = try selectFacesByDirection(mesh: mesh, direction: dir, angleToleranceDegrees: tol)
                edgeIDs = try mesh.convertSelection(from: .face, ids: faces, to: .edge).get()
            }
        } else if selection.activeObjectID == obj.id && !selection.selectedEdgeIDs.isEmpty {
            edgeIDs = Array(selection.selectedEdgeIDs).sorted()
        } else {
            edgeIDs = mesh.edges.map(\.id)
        }

        guard !edgeIDs.isEmpty else {
            throw MCPToolError(code: "NO_EDGES_SELECTED", message: "No edges matched for bevel.", suggestedAction: "Pass edgeIDs or faceDirection (e.g. '+Y' or 'all').")
        }

        let profile = args["profile"]?.doubleValue ?? 0.5
        let corner = try bevelCorner(args)
        let (editResult, sources) = try mesh.bevel(.edge, ids: edgeIDs, width: width, segments: UInt32(clamping: segments), profile: profile, corner: corner)
        let carried = snapshot.carryingVertexData(meshID, from: mesh, to: editResult.mesh, sources: sources)
        _ = try await host.applyCommand(
            .batch(commands: [.replaceMesh(meshID: meshID, newMesh: editResult.mesh, label: "Bevel Edges")] + carried, label: "Bevel Edges"),
            label: "Bevel Edges"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "beveledEdgeCount": .int(Int64(edgeIDs.count)),
            "width": .double(width),
            "segments": .int(Int64(segments)),
            "maxFeasibleWidth": .double(editResult.remap.maxFeasibleWidth),
            "vertexCount": .int(Int64(editResult.mesh.vertexCount)),
            "edgeCount": .int(Int64(editResult.mesh.edgeCount)),
            "faceCount": .int(Int64(editResult.mesh.faceCount)),
            "notes": .array(editResult.notes.map(JSONValue.string))
        ]))
    }

    static func idsKey(_ domain: ComponentDomain) -> String {
        switch domain {
        case .vertex: return "vertexIDs"
        case .edge: return "edgeIDs"
        case .face: return "faceIDs"
        }
    }

    func handleMeshTool(_ tool: MeshTool, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }
        let snapshot = await host.readSnapshot()
        let current = await host.readSelection()
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)

        var values = MeshToolValues()
        for parameter in tool.parameters {
            guard let given = args[parameter.id] else { continue }
            let number: Double
            switch parameter.kind {
            case .flag:
                guard let on = given.boolValue else { throw invalid("'\(parameter.id)' must be true or false.") }
                number = on ? 1 : 0
            case .choice(let names):
                guard let index = names.firstIndex(where: { $0.lowercased() == given.stringValue?.lowercased() }) else {
                    throw invalid("'\(parameter.id)' must be one of \(names.map { $0.lowercased() }.joined(separator: ", ")).")
                }
                number = Double(index)
            default:
                guard let value = given.doubleValue else { throw invalid("'\(parameter.id)' must be a number.") }
                number = value
            }
            guard parameter.clamped(number) == number else { throw invalid("'\(parameter.id)' is out of range. \(parameter.help)") }
            values[parameter] = number
        }

        let given = tool.domains.filter { args[Self.idsKey($0)] != nil }
        guard given.count <= 1 else { throw invalid("Give the IDs of one kind only: \(given.map(Self.idsKey).joined(separator: " or ")).") }
        var selection = SelectionState(mode: .edit, domain: given.first ?? tool.domains[0], selectedObjectIDs: [object.id], activeObjectID: object.id)
        var chosen = MeshComponentSelection()
        if let domain = given.first {
            guard let list = args[Self.idsKey(domain)]?.arrayValue else { throw invalid("'\(Self.idsKey(domain))' must be a list of IDs.") }
            let ids = list.compactMap(\.uint64Value)
            guard ids.count == list.count, !ids.isEmpty else { throw invalid("'\(Self.idsKey(domain))' must list at least one whole number.") }
            chosen[domain] = Set(ids)
        } else if current.mode == .edit, current.selectedObjectIDs.contains(object.id), tool.domains.contains(current.domain) {
            selection.domain = current.domain
            chosen = current.components(for: object.id)
        }
        selection.setComponents(chosen, for: object.id)

        let (output, edited) = try await applyKeepingSelection(.tool(tool, values), label: tool.title, snapshot: snapshot, selection: selection, current: current, mesh: mesh)
        let domain = output.selection.domain
        let result = output.selection.components(for: object.id)[domain].sorted()
        return .json(.object([
            "objectID": .string(object.id.uuidString),
            "objectName": .string(object.name),
            "vertexCount": .int(Int64(edited.vertexCount)),
            "edgeCount": .int(Int64(edited.edgeCount)),
            "faceCount": .int(Int64(edited.faceCount)),
            "resultCount": .int(Int64(result.count)),
            "notes": .array(output.notes.map(JSONValue.string)),
            Self.idsKey(domain): .array(result.prefix(1000).map { .int(Int64($0)) })
        ]))
    }
}

extension MCPToolRegistry {
    func bevelCorner(_ args: [String: JSONValue]) throws -> MeshBevelCorner {
        guard let name = args["corner"]?.stringValue?.lowercased() else { return .smooth }
        guard let corner = MeshBevelCorner(rawValue: name) else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "'corner' must be one of \(MeshBevelCorner.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return corner
    }

    func bevelShape(_ args: [String: JSONValue]) throws -> BevelShape {
        BevelShape(points: args["points"]?.boolValue ?? false, profile: args["profile"]?.doubleValue ?? 0.5, corner: try bevelCorner(args))
    }
}

extension MCPToolRegistry {
    static let edgeValuesSchema = MCPToolSchema(
        name: "edge_set_values",
        description: "Set the exact length, crease or bevel weight of several mesh edges at once. Use it for precise sizes and for edges that stay sharp or round.",
        inputSchema: MCPSchemaBuilder.object(properties: [
            "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
            "part": partSetting("\"top rim\" or \"vertical edges\""),
            "edgeIDs": MCPSchemaBuilder.array(items: .object(["type": .string("integer")]), description: "Edges to change. Without IDs the current edge selection is used."),
            "length": MCPSchemaBuilder.number("Length of every edge in meters. Connected edges stay centered."),
            "crease": MCPSchemaBuilder.number("From 0 to 1. How sharp the edges stay under Subdivide."),
            "bevelWeight": MCPSchemaBuilder.number("From 0 to 1. Share of the width of a Bevel modifier whose filter is weight.")
        ], required: ["object"])
    )

    func handleEdgeValues(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        // Some clients send null for a setting they leave out.
        let args = args.filter { !$0.value.isNull }
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }
        let settings = ["length", "crease", "bevelWeight"]
        if let extra = args.keys.filter({ !(["object", "part", "edgeIDs"] + settings).contains($0) }).min() {
            throw invalid("edge_set_values has no setting '\(extra)'. It takes part, edgeIDs, \(settings.joined(separator: ", ")).")
        }
        func number(_ key: String) throws -> Double? {
            guard let given = args[key] else { return nil }
            guard let value = given.doubleValue else { throw invalid("'\(key)' must be a number.") }
            return value
        }
        let picked = try await withPart(args, domains: [.edge])
        let values = MeshEdgeValues(crease: try number("crease"), bevelWeight: try number("bevelWeight"), length: try number("length"))
        guard values != MeshEdgeValues() else { throw invalid("Give at least one of \(settings.joined(separator: ", ")).") }
        let snapshot = await host.readSnapshot(), current = await host.readSelection()
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        var ids = current.mode == .edit && current.selectedObjectIDs.contains(object.id) ? current.components(for: object.id).edges : []
        if let given = picked["edgeIDs"] {
            guard let list = given.arrayValue, case let read = list.compactMap(\.uint64Value), read.count == list.count else { throw invalid("'edgeIDs' must be a list of whole numbers.") }
            ids = Set(read)
        }
        guard !ids.isEmpty else { throw invalid("Give 'edgeIDs', or select edges in Edit mode first.") }
        var selection = SelectionState(mode: .edit, domain: .edge, selectedObjectIDs: [object.id], activeObjectID: object.id), chosen = MeshComponentSelection()
        chosen.edges = ids
        selection.setComponents(chosen, for: object.id)
        let (_, edited) = try await applyKeepingSelection(.edgeValues(values), label: "Set Edge Values", snapshot: snapshot, selection: selection, current: current, mesh: mesh)
        guard let now = edited.edgeSummary(ids, world: snapshot.worldMatrix(objectID: object.id)) else { throw invalid("The edges no longer exist.") }
        func range(_ value: ClosedRange<Double>) -> JSONValue { .array([.double(value.lowerBound), .double(value.upperBound)]) }
        return .json(.object(["objectID": .string(object.id.uuidString), "objectName": .string(object.name), "edgeCount": .int(Int64(now.count)),
                              "edgeIDs": .array(ids.sorted().prefix(1000).map { .int(Int64($0)) }),
                              "lengthRange": range(now.lengths), "creaseRange": range(now.creases), "bevelWeightRange": range(now.bevelWeights)]))
    }

    /// Commits an edit as one undo step and leaves the selection of the person alone.
    private func applyKeepingSelection(_ operation: MeshEditOperation, label: String, snapshot: DocumentSnapshot, selection: SelectionState,
                                       current: SelectionState, mesh: MeshHandle) async throws -> (output: MeshEditOperation.Output, mesh: MeshHandle) {
        let output = try operation.prepare(label: label, snapshot: snapshot, selection: selection)
        // The person keeps the selection they had, as far as it still exists.
        guard case .batch(let commands, let title) = output.command else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "The tool made no change.") }
        var edited = mesh
        let quiet = commands.map { command -> DocumentCommand in
            guard case .replaceMesh(let id, let new, let label, _) = command else { return command }
            edited = new
            var kept = current
            for user in kept.selectedObjectIDs where snapshot.objects[user]?.kind.meshData?.meshID == id {
                var components = kept.components(for: user)
                for domain in ComponentDomain.allCases { components[domain] = components[domain].filter { new.containsComponent($0, in: domain) } }
                components.active = components.active.flatMap { components[kept.domain].contains($0) ? $0 : nil }
                kept.setComponents(components, for: user)
            }
            return .replaceMesh(meshID: id, newMesh: new, label: label, newSelection: kept)
        }
        _ = try await host.applyCommand(.batch(commands: quiet, label: title), label: title)
        return (output, edited)
    }
}
