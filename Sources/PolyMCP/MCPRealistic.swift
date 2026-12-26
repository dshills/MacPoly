import Foundation
import PolyCore
import PolyEvaluation

extension MCPToolRegistry {
    static let realisticSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "make_realistic", description: "Make it look realistic. For the whole scene, keep the lighting layout, soften shadows, shade corners and use ACES. Add sunlit haze, glow, Fresnel reflections, water caustics and a denoised render where applicable. Name plain water Water and shiny floors Polished Floor. Give plain materials the surface of what they are made of, in one undo step: grain, relief, uneven shine, light inside skin and leaves, and worn edges on wood, metal and stone. Shapes and colors stay recognizable. Names of materials and objects decide the surface, so name things for what they are, such as Oak Door or Copper Pot. Materials that already have pictures, nodes, a pattern or glow are left alone. preview changes nothing and reports what would happen.",
                inputSchema: S.object(properties: [
                    "objects": .object(["type": .string("array"), "items": S.string("Mesh object name or UUID."), "minItems": .int(1), "maxItems": .int(10_000),
                                        "description": .string("Objects to improve. Leave it out for the whole scene. Materials shared with other objects are copied first.")]),
                    "surface": S.string("One surface for everything, instead of what the names say.", enumValues: RealMaterial.all.map(\.id)),
                    "leaveOut": .object(["type": .string("array"), "items": S.string("One part.", enumValues: RealisticTouch.Part.allCases.map(\.rawValue)),
                                         "description": .string("Parts to leave out: grain in the color, relief, uneven shine, light inside skin and leaves, or worn edges, which up to 24 shapes get. Default none.")]),
                    "weather": S.string("Optional weather for the whole scene. Leave out to keep the existing weather.", enumValues: ["rain", "snow"]),
                    "preview": S.boolean("Only report what would change. Default false.")
                ], required: []))
        ]
    }()

    func handleMakeRealistic(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let ids: [ObjectID]
        if let raw = args["objects"] {
            guard let names = raw.arrayValue, !names.isEmpty else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "Provide a list of objects, or leave it out for the whole scene.") }
            ids = try names.map { name in
                guard let name = name.stringValue else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "Every object needs a name or UUID.") }
                return try resolveMeshObject(name, in: snapshot).0.id
            }
        } else {
            ids = snapshot.objectOrder.filter { snapshot.objects[$0]?.kind.meshData != nil }
        }
        let preview = args["preview"]?.boolValue ?? false
        var without = Set<RealisticTouch.Part>()
        if let raw = args["leaveOut"] {
            guard let names = raw.arrayValue else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "leaveOut needs a list of parts.") }
            without = try Set(names.map { name in
                guard let part = name.stringValue.flatMap(RealisticTouch.Part.init) else {
                    throw MCPToolError(code: "INVALID_ARGUMENT", message: "leaveOut can hold \(RealisticTouch.Part.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                return part
            })
        }
        let weather = args["weather"]?.stringValue.flatMap(WeatherSettings.Kind.init(rawValue:))
        if args["weather"] != nil && (weather == nil || args["objects"] != nil) {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Use rain or snow with the whole scene.")
        }
        let wear = !without.contains(.edges)
        // A report needs neither full pictures nor baked edges.
        let result = try RealisticTouch.make(objects: ids, in: snapshot, surface: args["surface"]?.stringValue, without: preview ? without.union([.edges]) : without,
                                             sceneLook: args["objects"] == nil, weather: weather, pixels: preview ? 64 : nil, evaluator: renderEngine.evaluator)
        if !preview, let command = result.command {
            // Drawing takes a while. A command made from an older document must not overwrite newer work.
            guard await host.readSnapshot().revision == snapshot.revision else {
                throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
            }
            _ = try await host.applyCommand(command, label: command.undoLabel)
        }
        var notes = result.notes
        if preview, wear, result.offered.contains(.edges) { notes.append("Worn edges on wood, metal and stone come on top. A preview does not try them, because they have to be baked.") }
        return .json(.object([
            "applied": .bool(!preview && result.command != nil), "wornObjects": .int(Int64(result.wornObjects)),
            "parts": .array(RealisticTouch.Part.allCases.filter { result.offered.contains($0) && !without.contains($0) }.map { .string($0.rawValue) }),
            "materials": .array(result.changes.map { change in
                .object(["id": .string(change.material.uuidString), "name": .string(change.name), "surface": .string(change.surface), "surfaceName": .string(change.surfaceName),
                         "guessed": .bool(!change.isNamed)])
            }),
            "notes": .array(notes.map { .string($0) })
        ]))
    }
}
