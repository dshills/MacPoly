import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Draws a finished thing on the surface of a model, the way a hand does it on the canvas.
extension MCPToolRegistry {
    static let drawnPieceSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "draw_piece", description: "Draw a finished rope, vine or wooden fence along a few places on a model. It lies on the surface and stays an editable curve.",
                inputSchema: S.object(properties: [
                    "piece": S.string("rope, vine, wooden fence, or a group from geo_group_list that takes one curve."),
                    "points": S.array(items: S.vec3("World position [x,y,z] in meters."), description: "2 to 1000 places in order. Each moves to the nearest surface, and so does the line between them."),
                    "on": S.array(items: S.string("Object name or UUID."), description: "Objects to draw on. Default: everything visible. Name the ground for a fence beside a wall."),
                    "size": S.number("1 is the real size (default), 2 is twice as large in every part."),
                    "calm": S.number("0 goes through the places closely (default 0.2), 1 draws long, quiet bends."),
                    "maxTriangles": S.integer("Triangle budget. Parts get simpler to stay below it, and the answer says when that is not enough."),
                    "values": .object(["type": .string("object"), "description": .string("Setting ID or name of the group to value, such as {\"leafSize\": 0.2}."),
                                       "additionalProperties": S.nodeValue("Number, boolean, [x,y,z] or [r,g,b,a].")]),
                    "name": S.string("Name of the new object. Default: the name of the piece.")
                ], required: ["piece", "points"]))
        ]
    }()

    func handleDrawPiece(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ text: String, _ next: String? = nil) -> MCPToolError { MCPToolError(code: "INVALID_STROKE", message: text, suggestedAction: next) }
        func number(_ key: String, _ standard: Double, _ range: ClosedRange<Double>) throws -> Double {
            guard let value = args[key] else { return standard }
            guard let result = value.doubleValue, range.contains(result) else { throw invalid("'\(key)' must be a number from \(range.lowerBound) to \(range.upperBound).") }
            return result
        }
        let snapshot = await host.readSnapshot(), source = snapshot.geometryGroupSource()
        let piece = try DrawnPiece(geometryGroup(try requireString("piece", in: args), among: source), from: source)
        guard let rows = args["points"]?.arrayValue, (2...1_000).contains(rows.count) else { throw invalid("'points' needs 2 to 1000 places [x,y,z].") }
        let places = try rows.map { row in
            guard let place = row.vec3Value, place.isFinite else { throw invalid("Every place must be [x,y,z].") }
            return place
        }
        let size = try number("size", 1, 0.001...1_000), calm = try number("calm", 0.2, 0...1)
        let budget = try args["maxTriangles"].map { value in
            guard let result = value.intValue, result > 0 else { throw invalid("'maxTriangles' must be a whole number above 0.") }
            return result
        }
        if let values = args["values"], values.objectValue == nil { throw invalid("'values' must be an object of group settings.") }
        let values = try geometryGroupValues(args["values"], for: piece.group, from: source, in: snapshot)
        let targets = try args["on"].map { value in
            guard let names = value.arrayValue?.map(\.stringValue), !names.isEmpty, names.allSatisfy({ $0 != nil }) else { throw invalid("'on' must be a list of object names.") }
            return Set(try names.compactMap { $0 }.map { try resolveObject($0, in: snapshot).id })
        }

        let packet = renderEngine.evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full), surfaces = DrawingSurfaces(packet, only: targets)
        guard !surfaces.isEmpty else {
            throw invalid(targets == nil ? "There is no visible surface to draw on." : "The objects in 'on' show no surface.", "Add a model first, or name a visible mesh object in 'on'.")
        }
        let settings = piece.stroke(calm: calm, size: size, values: values)
        guard let dense = Self.filled(places, step: settings.habit / 3) else { throw invalid("The distance between points is too large.") }
        let samples = try surfaces.closest(to: dense).map { hit -> DrawnStroke.Sample in
            guard let hit else { throw invalid("A point could not be placed on the selected surface.") }
            return DrawnStroke.Sample(hit.point, normal: hit.normal)
        }
        let path = try DrawnStroke.path(samples, settings: settings, surface: surfaces.near)

        let object = ObjectID(), mesh = MeshID(), white = MaterialID(), node = NodeID()
        let name = args["name"]?.stringValue.map { makeUniqueName(base: $0, in: snapshot) }
        var command: DocumentCommand?, triangles = 0, used = 0
        for step in 0..<DrawnPiece.steps {
            if step > 0, piece.values(step: step) == piece.values(step: step - 1) { break }
            let next = try snapshot.drawing(piece, along: path, size: size, values: values, step: step, named: name, as: object, mesh: mesh, white: white, node: node)
            let trial = try DocumentReducer.apply(command: next, to: snapshot, selection: .init()).get().snapshot
            guard let graph = trial.objects[object]?.kind.meshData?.geometryGraph, let input = trial.meshes[mesh] else { throw invalid("The stroke could not be made.") }
            if case .failure(let error) = GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, scene: try renderEngine.evaluator.geometryScene(for: object, graph: graph, snapshot: trial)) {
                throw invalid("“\(piece.name)” could not follow this stroke: \(error.localizedDescription)", "Change 'values' or 'size', or give fewer places.")
            }
            let shown = renderEngine.evaluator.evaluate(snapshot: trial, frame: 0, quality: .full)
            command = next
            used = step
            triangles = shown.triangleCount(of: object)
            guard let budget, triangles > budget else { break }
        }
        guard let command else { throw invalid("The stroke could not be made.") }
        try await requireUnchanged(since: snapshot)
        let result = try await host.applyCommand(command, label: "Draw \(piece.name)")
        var report: [String: JSONValue] = [
            "id": .string(object.uuidString), "name": .string(result.snapshot.objects[object]?.name ?? piece.name), "piece": .string(piece.name),
            "triangles": .int(Int64(triangles)), "length": .double(try path.measuredLength()), "points": .int(Int64(path.points.count)), "simplified": .bool(used > 0),
            "settings": .array(piece.group.inputs.map { .string($0.id) }),
            "next": .string("curve_edit reshapes the path, geo_nodes_set_inputs changes the settings.")
        ]
        if let budget, triangles > budget {
            report["overBudget"] = .string("This has \(triangles - budget) triangles more than the budget. Draw a shorter stroke, or a larger size with fewer parts.")
        }
        return .json(.object(report))
    }

    /// Places close enough together that the line between two of them follows the surface too.
    private static func filled(_ places: [SIMD3<Double>], step: Double) -> [SIMD3<Double>]? {
        let lengths = zip(places, places.dropFirst()).map { simd_distance($0, $1) }, room = Double(CurveFit.sampleLimit / 2 - places.count)
        let total = lengths.reduce(0, +)
        guard total.isFinite else { return nil }
        let step = max(step, total / max(1, min(room, 4_000)), 1e-6)
        var result = [places[0]]
        for (i, length) in lengths.enumerated() {
            let count = max(1, Int((length / step).rounded(.up)))
            for k in 1...count { result.append(simd_mix(places[i], places[i + 1], SIMD3(repeating: Double(k) / Double(count)))) }
        }
        return result
    }
}
