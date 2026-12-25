import Foundation
import PolyCore
import PolyEvaluation

/// A whole building in one step, with the sliders of the ready graph.
extension MCPToolRegistry {
    static let buildingSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        var settings: [String: JSONValue] = [
            "name": S.string("Name of the new object. By default Building."),
            "position": .object(["type": .string("array"), "items": .object(["type": .string("number")]), "minItems": .int(3), "maxItems": .int(3),
                                 "description": .string("Where the middle of its ground floor stands, [x,y,z] in meters. By default the origin.")])
        ]
        for input in GeometryStarter.building.graph().inputs { settings[input.id] = schema(of: input) }
        return [MCPToolSchema(name: "building_add",
                              description: "Add a house or city building with floors, a front door, balconies and lit windows that differ. Its size, windows, variety and colors stay adjustable.",
                              inputSchema: S.object(properties: settings))]
    }()

    private static func schema(of input: GeometryGraphInput) -> JSONValue {
        let about: [String: String] = [
            "width": "Width of the front in meters.", "depth": "Depth in meters.", "floors": "Number of floors.", "height": "Height of one floor in meters.",
            "front": "Windows in a row on the front and back.", "side": "Windows in a row on each side.", "windowWidth": "Width of a window in meters.",
            "windowHeight": "Height of a window in meters.", "panesAcross": "Panes of glass side by side in a window.", "panesDown": "Panes of glass above each other in a window.",
            "simple": "True makes flat windows and plain balconies, about 1,000 triangles for the whole building instead of 12,000. For games and buildings far away.",
            "balconies": "Share of the upper windows with a balcony, 0 to 1.", "lights": "Share of the windows that are lit, 0 to 1.",
            "seed": "Another number puts balconies and lights elsewhere.", "wallColor": "Color of the walls, [r,g,b,a] from 0 to 1.",
            "groundColor": "Color of the ground floor, [r,g,b,a] from 0 to 1.", "trimColor": "Color of frames, ledges and balcony floors, [r,g,b,a] from 0 to 1.",
            "roofColor": "Color of the roof, [r,g,b,a] from 0 to 1.", "doorColor": "Color of the front door, [r,g,b,a] from 0 to 1.",
            "glassColor": "Color of windows without light, [r,g,b,a] from 0 to 1.", "litColor": "Color of lit windows, [r,g,b,a] from 0 to 1."
        ]
        var item: [String: JSONValue] = ["description": .string("\(about[input.id] ?? "\(input.name).") By default \(plain(input.value)).")]
        switch input.kind {
        case .bool: item["type"] = .string("boolean")
        case .color:
            item["type"] = .string("array")
            item["items"] = .object(["type": .string("number"), "minimum": .int(0), "maximum": .int(1)])
            item["minItems"] = .int(4)
            item["maxItems"] = .int(4)
        default:
            item["type"] = .string(input.kind == .int ? "integer" : "number")
            if let low = input.minimum { item["minimum"] = .double(low) }
            if let high = input.maximum { item["maximum"] = .double(high) }
        }
        return .object(item)
    }

    private static func plain(_ value: NodeValue) -> String {
        if case .color(let c) = value { return "[\(c.x.formatted()), \(c.y.formatted()), \(c.z.formatted()), \(c.w.formatted())]" }
        if case .bool(let on) = value { return on ? "true" : "false" }
        return value.floatValue?.formatted(.number.grouping(.never)) ?? ""
    }

    func handleBuilding(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot(), graph = GeometryStarter.building.graph()
        var values: [String: NodeValue] = [:]
        for (key, raw) in args.sorted(by: { $0.key < $1.key }) where key != "name" && key != "position" {
            guard let input = graph.inputs.first(where: { $0.id == key }) else {
                throw graphProblem("A building has no “\(key)”. It takes name, position, \(graph.inputs.map(\.id).joined(separator: ", ")).")
            }
            let value = try nodeValue(raw, like: input.value, reference: nil, name: input.name, in: snapshot)
            try checkGraphRange(value, of: input, in: graph)
            values[key] = value
        }
        var place = SIMD3<Double>.zero
        if let raw = args["position"] {
            guard let list = raw.arrayValue?.compactMap(\.doubleValue), list.count == 3, list.allSatisfy({ $0.isFinite && abs($0) <= 1e6 }) else { throw graphProblem("“position” is [x,y,z] in meters.") }
            place = SIMD3(list[0], list[1], list[2])
        }
        let name = args["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let (command, id) = try snapshot.addingBuilding(named: name?.isEmpty == false ? name : nil, at: place, values: values)
        let trial = try DocumentReducer.apply(command: command, to: snapshot, selection: .init()).get().snapshot
        guard let data = trial.objects[id]?.kind.meshData, let made = data.geometryGraph, let mesh = trial.meshes[data.meshID] else { throw graphProblem("The building could not be made.") }
        let result = try GeometryNodeEvaluator.evaluate(graph: made, inputMesh: mesh, scene: try renderEngine.evaluator.geometryScene(for: id, graph: made, snapshot: trial)).get()
        try await requireUnchanged(since: snapshot)
        _ = try await host.applyCommand(command, label: "Add Building")
        let size = result.instanceSets.reduce(result.mesh.bounds) { $0.union($1.bounds) }.extents
        let triangles = ModifierStackEvaluator.derivedTriangleCount(of: result.mesh)
            + result.instanceSets.reduce(0) { $0 + ModifierStackEvaluator.derivedTriangleCount(of: $1.prototype) * $1.placements.count }
        return .json(.object([
            "object": .string(trial.objects[id]!.name), "id": .string(id.uuidString), "triangles": .int(Int64(triangles)),
            "size": .array([.double(size.x), .double(size.y), .double(size.z)]),
            "settings": .object(Dictionary(uniqueKeysWithValues: made.inputs.map { ($0.id, made.value(of: $0).fieldJSON) })),
            "next": .string("Change it with geo_nodes_set_inputs, or its nodes with geo_nodes_edit_graph.")
        ]))
    }
}
