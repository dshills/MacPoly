import Foundation
import PolyCore
import simd

extension MCPToolRegistry {
    static let colorPaintSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "mesh_paint_colors",
                description: "Color meshes on their points or faces, without images or UV maps. Use it for low-poly game models. The first paint moves the plain color of the material into the mesh and turns the material white, so the shape looks the same and new paint has exactly the given color. Shapes that share the material keep theirs. A picture or pattern on the material goes on tinting the paint, and the answer says so. Colors export to GLB and FBX. For detail finer than the faces, paint images with the paint tools.",
                inputSchema: S.object(properties: [
                    "action": S.string("fill colors whole meshes or the given faces. stroke paints along points on the surface. inspect reports the layers and the most common colors.",
                                       enumValues: ["fill", "stroke", "inspect"]),
                    "objects": S.array(items: S.string("Mesh object name or UUID."), description: "The meshes to color, in one undo step."),
                    "color": S.vec3("sRGB color, each 0 to 1. Needed for fill, and for stroke unless it erases or smooths."),
                    "paletteColor": S.string("Name of a color of the project palette, in place of color. The paint then follows the palette and its looks."),
                    "lineWeight": S.number("0 to 1. Paints how heavy the ink lines of an anime look are, in place of a color: 1 leaves them alone, 0 takes them away. The surface keeps its color."),
                    "faceIDs": S.array(items: .object(["type": .string("integer")]), description: "Color only these faces. Works with one object."),
                    "points": S.array(items: S.vec3("World position on the surface."), description: "For stroke: 1 to 4096 points in meters, in order."),
                    "radius": S.number("For stroke: brush radius in meters."),
                    "strength": S.number("For stroke: 0 to 1 (default 1)."),
                    "hardness": S.number("For stroke: the part of the radius at full strength, 0 to 1 (default 0.5)."),
                    "mode": S.string("For stroke: paint puts down color, erase brings the plain material back, smooth blends neighbors (default paint).",
                                     enumValues: ColorBrush.Mode.allCases.map(\.rawValue)),
                    "wholeFaces": S.boolean("For stroke: give each face one flat color, the usual low-poly look (default false)."),
                    "mirror": S.boolean("For stroke: paint the other side too, across the object's X axis (default false).")
                ], required: ["action", "objects"]))
        ]
    }()

    func handleColorPaint(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_COLORS", message: message) }
        // Some clients send null for a setting they leave out.
        let args = args.filter { !$0.value.isNull }
        let action = try requireString("action", in: args), stroke = ["points", "radius", "strength", "hardness", "mode", "wholeFaces", "mirror"]
        let known: [String]
        switch action {
        case "fill": known = ["color", "paletteColor", "lineWeight", "faceIDs"]
        case "stroke": known = ["color", "paletteColor", "lineWeight", "faceIDs"] + stroke
        case "inspect": known = []
        default: throw fail("Choose fill, stroke or inspect as the action.")
        }
        if let stray = args.keys.sorted().first(where: { !(["action", "objects"] + known).contains($0) }) {
            throw fail("\(action) has no setting '\(stray)'." + (known.isEmpty ? "" : " It takes \(known.joined(separator: ", "))."))
        }
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, value.isFinite else { throw fail("Give '\(key)' as a number.") }
            return value
        }
        func flag(_ key: String) throws -> Bool {
            guard let raw = args[key] else { return false }
            guard let value = raw.boolValue else { throw fail("Give '\(key)' as true or false.") }
            return value
        }
        let scene = await host.readSnapshot()
        guard let names = args["objects"]?.arrayValue, !names.isEmpty else { throw fail("Give 'objects' as a list of mesh names.") }
        let ids = try names.map { name -> ObjectID in
            guard let text = name.stringValue else { throw fail("Give 'objects' as a list of mesh names.") }
            return try resolveObject(text, in: scene).id
        }
        if action == "inspect" { return .json(try Self.colorReport(ids, in: scene)) }

        var faces: Set<UInt64>?
        if let raw = args["faceIDs"] {
            guard let list = raw.arrayValue, !list.isEmpty, list.allSatisfy({ $0.uint64Value != nil }) else { throw fail("Give 'faceIDs' as a list of face numbers.") }
            guard ids.count == 1 else { throw fail("Give one object with faceIDs.") }
            faces = Set(list.compactMap(\.uint64Value))
        }
        var color: SIMD3<Double>?
        if let raw = args["color"] {
            guard let value = raw.vec3Value, value.isFinite, value.min() >= 0, value.max() <= 1 else { throw fail("Give 'color' as [red, green, blue], each 0 to 1.") }
            color = SIMD3(Double(ColorService.sRGBToLinear(Float(value.x))), Double(ColorService.sRGBToLinear(Float(value.y))), Double(ColorService.sRGBToLinear(Float(value.z))))
        }
        let weight = try number("lineWeight")
        if let weight {
            guard (0...1).contains(weight), color == nil, args["paletteColor"] == nil else { throw fail("Give 'lineWeight' as a number from 0 to 1, without a color.") }
            color = SIMD3(repeating: weight)
        }
        let note = weight == nil ? ColorPainting.note(ids, in: scene) : nil
        var paletteSlot: Int?
        if let raw = args["paletteColor"] {
            guard color == nil else { throw fail("Give either color or paletteColor.") }
            guard let name = raw.stringValue, let swatch = scene.palette?.swatch(named: name) else {
                throw fail("The palette has no such color." + (scene.palette.map { " It has \($0.colors.map(\.name).joined(separator: ", "))." } ?? " Make one with project_palette first."))
            }
            (color, paletteSlot) = (scene.paletteColor(named: name), swatch.slot)
        }
        do {
            let command: DocumentCommand
            if action == "fill" {
                guard let color else { throw fail("Give a color to fill with.") }
                command = try weight.map { try ColorPainting.fillLineWeight(ids, weight: $0, faces: faces, in: scene) } ?? ColorPainting.fill(ids, color: color, faces: faces, paletteSlot: paletteSlot, in: scene)
            } else {
                guard let mode = ColorBrush.Mode(rawValue: args["mode"]?.stringValue ?? (args["mode"] == nil ? "paint" : "")) else { throw fail("Choose paint, erase or smooth as mode.") }
                guard color != nil || mode != .paint else { throw fail("Give a color to paint with.") }
                guard let raw = args["points"]?.arrayValue, !raw.isEmpty, raw.allSatisfy({ $0.vec3Value != nil }) else { throw fail("Give 'points' as a list of [x, y, z] positions on the surface.") }
                guard let radius = try number("radius") else { throw fail("Give the brush radius in meters.") }
                var brush = ColorBrush(radius: radius, strength: try number("strength") ?? 1, hardness: try number("hardness") ?? 0.5, mode: mode,
                                       wholeFaces: try flag("wholeFaces"), mirrored: try flag("mirror"), paletteSlot: paletteSlot)
                if let color { brush.color = color }
                command = try ColorPainting.stroke(ids, through: raw.compactMap(\.vec3Value), brush: brush, faces: faces, lineWeight: weight != nil, in: scene,
                                                   isCancelled: { Task.isCancelled }).command
            }
            _ = try await host.applyCommand(command, label: weight != nil ? "Paint Line Weight" : action == "fill" ? "Fill Colors" : "Paint Colors")
        } catch let error as PolyCoreError { throw fail(error.localizedDescription) }
        var report = try Self.colorReport(ids, in: await host.readSnapshot()).objectValue ?? [:]
        if let note { report["note"] = .string(note) }
        return .json(.object(report))
    }

    private static func colorReport(_ ids: [ObjectID], in scene: DocumentSnapshot) throws -> JSONValue {
        .object(["objects": .array(try ids.map { id in
            guard let object = scene.objects[id], let mesh = object.kind.meshData.flatMap({ scene.meshes[$0.meshID] }) else {
                throw MCPToolError(code: "INVALID_COLORS", message: "Colors can only be painted on meshes.")
            }
            var counts = [SIMD3<Int32>: Int]()
            let colors = mesh.activeColorLayerID.flatMap { mesh.cornerColors(layerID: $0) } ?? []
            for c in colors {
                counts[SIMD3(Int32(ColorService.linearToSRGB8(c.x)), Int32(ColorService.linearToSRGB8(c.y)), Int32(ColorService.linearToSRGB8(c.z))), default: 0] += 1
            }
            let common = counts.sorted { $0.value != $1.value ? $0.value > $1.value : ($0.key.x, $0.key.y, $0.key.z) < ($1.key.x, $1.key.y, $1.key.z) }.prefix(8)
            return .object([
                "object": .string(object.name),
                "layers": .array(mesh.colorLayers.map { .object(["name": .string($0.name), "painted": .bool($0.active), "exportedFirst": .bool($0.render)]) }),
                "hasLineWeight": .bool(mesh.lineWeights != nil),
                "colors": .array(common.map { item in
                    .object(["color": .array([item.key.x, item.key.y, item.key.z].map { .double((Double($0) / 255 * 1000).rounded() / 1000) }),
                             "share": .double((Double(item.value) / Double(max(1, colors.count)) * 1000).rounded() / 1000)])
                })
            ])
        })])
    }
}
