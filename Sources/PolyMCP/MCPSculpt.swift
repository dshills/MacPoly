import Foundation
import PolyCore
import simd

extension MCPToolRegistry {
    private static let faceSetActions = ["list", "fromMask", "fromParts", "fromUVs", "fromSharpEdges", "fromMaterials",
                                         "grow", "shrink", "hide", "isolate", "remove", "showAll", "clear"]
    private static let protections: [(String, SculptAutoMask)] = [
        ("faceSet", .faceSet), ("connected", .connected), ("openBorders", .openBorders), ("cavities", .cavities), ("edges", .edges)
    ]
    /// Arguments of mesh_sculpt_stroke that need the newer brush options.
    static let sculptOptionSchemas: [String: JSONValue] = {
        typealias S = MCPSchemaBuilder
        return [
            "protect": S.array(items: S.string("Protection", enumValues: protections.map(\.0)),
                               description: "Leave parts alone automatically. faceSet and connected keep the stroke on the face set or connected part where it starts. openBorders, cavities and edges stay as they are."),
            "protectAmount": S.number("How strongly cavities and edges are protected, 0 to 1 (default 1)."),
            "stamp": S.string("Built-in grayscale stamp.", enumValues: SculptStampPattern.allCases.map(\.rawValue)),
            "stampPath": S.string("Picture on disk to use as the stamp instead. White is high. Read at up to 1024 pixels a side."),
            "stampPlacement": S.string("upright repeats the stamp, along turns it with the stroke, rolled prints it like a paint roller, drag places one stamp from the first point with the size and turn of the last (default upright).",
                                       enumValues: SculptStamp.Placement.allCases.map(\.rawValue)),
            "stampScale": S.number("Stamp size relative to the brush, 0.05 to 20 (default 1)."),
            "stampAngle": S.number("Turn of the stamp in degrees."),
            "stampRandomTurn": S.number("Random turn per dab, 0 to 1."),
            "spacing": S.number("Distance between dabs relative to the radius, 0.05 to 4."),
            "layerHeight": S.number("Height of the layer brush in object units. 0 follows the brush size."),
            "planeAngle": S.number("Degrees between the planes of multiplaneScrape, 1 to 170 (default 60)."),
            "faceSet": S.integer("Set that the faceSet brush paints. A new set by default. Invert erases."),
            "viewDirection": S.vec3("World direction that the viewer looks in. Follows the surface by default.")
        ]
    }()

    static let sculptSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let outline: [String: JSONValue] = [
            "points": S.array(items: S.vec3("World position"), description: "3 to 512 points around the outline."),
            "viewDirection": S.vec3("World direction to look in, without perspective. Give this or eye."),
            "eye": S.vec3("World position to look from, with perspective."),
            "symmetryX": S.boolean("Mirror the outline across the object's X axis (default false).")
        ]
        return [
            MCPToolSchema(name: "mesh_face_sets", description: "List, make, change, hide or remove the face sets of a sculpt. Works on triangle, dynamic and detail-level sculpts. Paint sets with mesh_sculpt_stroke and the faceSet brush.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("Operation", enumValues: faceSetActions),
                    "set": S.integer("Set number from list. Needed for grow, shrink, hide, isolate and remove."),
                    "angle": S.number("Degrees that count as a sharp edge for fromSharpEdges, 1 to 180 (default 30).")
                ], required: ["object", "action"])),
            MCPToolSchema(name: "mesh_sculpt_mask", description: "Change the sculpt mask: grow, shrink, blur, sharpen, add cavities or edges, clear, invert, or mask inside an outline. extract makes a new closed object from the masked faces.",
                inputSchema: S.object(properties: outline.merging([
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("Operation", enumValues: SculptMaskEdit.allCases.map(\.rawValue) + ["clear", "invert", "outline", "extract"]),
                    "steps": S.integer("Repeats of grow, shrink, blur or sharpen, 1 to 64 (default 1)."),
                    "frontOnly": S.boolean("For outline: leave the far side alone (default false)."),
                    "erase": S.boolean("For outline: remove the mask there (default false)."),
                    "thickness": S.number("For extract: thickness in object units.")
                ]) { a, _ in a }, required: ["object", "action"])),
            MCPToolSchema(name: "mesh_sculpt_trim", description: "Cut away or fill the part of a closed triangle sculpt inside an outline, straight through in the viewing direction. The result is closed. Refuses detail levels, open meshes and hidden faces without changing anything.",
                inputSchema: S.object(properties: outline.merging([
                    "object": S.string("Mesh object name or UUID."),
                    "mode": S.string("cut or fill (default cut).", enumValues: ["cut", "fill"]),
                    "autoTriangulate": S.boolean("Turn quads into triangles first (default true).")
                ]) { a, _ in a }, required: ["object", "points"]))
        ]
    }()

    static func sculptKind(named raw: String) -> SculptBrushKind? {
        let key = raw.lowercased().filter(\.isLetter)
        return SculptBrushKind.allCases.first { $0.rawValue.lowercased() == key }
    }

    private func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SCULPT", message: message) }

    private func number(_ key: String, _ args: [String: JSONValue]) throws -> Double? {
        guard let raw = args[key] else { return nil }
        guard let value = raw.doubleValue, value.isFinite else { throw invalid("Provide a number for \(key).") }
        return value
    }
    private func whole(_ key: String, _ args: [String: JSONValue]) throws -> Int? {
        guard let value = try number(key, args) else { return nil }
        guard let exact = Int(exactly: value) else { throw invalid("Provide a whole number for \(key).") }
        return exact
    }
    private func direction(_ key: String, _ args: [String: JSONValue]) throws -> SIMD3<Double>? {
        guard let raw = args[key] else { return nil }
        guard let value = raw.vec3Value, value.isFinite else { throw invalid("Provide [x, y, z] for \(key).") }
        return value
    }

    /// The options in the arguments, or nil when none is used, which keeps the earlier behaviour exactly.
    private func sculptOptions(_ args: [String: JSONValue]) throws -> (options: SculptBrushOptions?, picture: StampPicture?) {
        guard Self.sculptOptionSchemas.keys.contains(where: { $0 != "faceSet" && $0 != "viewDirection" && args[$0] != nil }) else { return (nil, nil) }
        var options = SculptBrushOptions(), picture: StampPicture?
        if let raw = args["protect"] {
            guard let names = raw.arrayValue else { throw invalid("Provide a list for protect.") }
            for name in names {
                guard let part = Self.protections.first(where: { $0.0 == name.stringValue }) else {
                    throw invalid("protect takes \(Self.protections.map(\.0).joined(separator: ", ")).")
                }
                options.autoMask.insert(part.1)
            }
        }
        options.creaseAmount = try number("protectAmount", args) ?? options.creaseAmount
        options.spacing = try number("spacing", args)
        options.layerHeight = try number("layerHeight", args) ?? 0
        options.planeAngle = try number("planeAngle", args) ?? options.planeAngle
        if args.keys.contains(where: { $0.hasPrefix("stamp") }) {
            var stamp = SculptStamp()
            if let path = args["stampPath"]?.stringValue { picture = try StampPicture(contentsOf: resolvePathURL(path)) }
            else {
                guard let pattern = args["stamp"]?.stringValue.flatMap(SculptStampPattern.init) else {
                    throw invalid("Choose a stamp: \(SculptStampPattern.allCases.map(\.rawValue).joined(separator: ", ")), or a stampPath.")
                }
                stamp.pattern = pattern
            }
            if let raw = args["stampPlacement"] {
                guard let placement = raw.stringValue.flatMap(SculptStamp.Placement.init) else { throw invalid("Unknown stampPlacement.") }
                stamp.placement = placement
            }
            stamp.scale = try number("stampScale", args) ?? 1
            stamp.angle = try number("stampAngle", args) ?? 0
            stamp.randomTurn = try number("stampRandomTurn", args) ?? 0
            options.stamp = stamp
        }
        return (options, picture)
    }

    func usesSculptOptions(_ args: [String: JSONValue], brush: SculptBrushKind) -> Bool {
        !brush.isOriginal || Self.sculptOptionSchemas.keys.contains { args[$0] != nil }
    }

    /// Strokes with the newer brushes or options, on every kind of sculpt.
    func handleSculptOptionsStroke(_ args: [String: JSONValue], snapshot: DocumentSnapshot, object: SceneObject, id: MeshID, mesh: MeshHandle,
                                   brush: MultiresBrush, points: [SIMD3<Double>], world: simd_double4x4) async throws -> MCPToolCallResult {
        var brush = brush
        let (options, picture) = try sculptOptions(args)
        brush.options = options
        let surface: SculptStroke.Surface, sculpt = snapshot.sculpts[id]
        var source = sculpt?.activeMesh ?? mesh, triangulated = false
        if sculpt == nil, source.faces.contains(where: { $0.cornerCount != 3 }) {
            guard args["autoTriangulate"]?.boolValue ?? true else {
                throw MCPToolError(code: "SCULPT_REQUIRES_TRIANGLES", message: "The mesh has quads or larger faces and autoTriangulate is false.")
            }
            source = try source.commitTriangulate().get().mesh
            triangulated = true
        }
        if let detail = try number("detailSize", args) {
            guard detail > 1e-8, sculpt == nil, snapshot.geometrySources[id] == nil, snapshot.objectsUsingMesh(id).allSatisfy({ host in
                guard let data = snapshot.objects[host]?.kind.meshData else { return false }
                return data.skinBinding == nil && data.shapeKeys.isEmpty && snapshot.grooms[host] == nil
            }) else {
                throw MCPToolError(code: "DYNAMIC_TOPOLOGY_CONFLICT", message: "Use positive detail size and a mesh without live sculpt levels, geometry source, skin, shapes or groom.")
            }
            surface = .dynamic(source, edgeLength: detail)
        } else if let sculpt { surface = .levels(sculpt, cage: mesh) } else { surface = .mesh(source) }
        let axis: SIMD3<Double> = switch args["radialSymmetryAxis"]?.stringValue?.lowercased() ?? "y" {
        case "x": SIMD3(1, 0, 0)
        case "z": SIMD3(0, 0, 1)
        default: SIMD3(0, 1, 0)
        }
        var set: UInt32?
        if let raw = try whole("faceSet", args) {
            guard brush.kind == .faceSet, let exact = UInt32(exactly: raw), exact > 0 else { throw invalid("faceSet is a number from 1 for the faceSet brush.") }
            set = exact
        }
        let inverse = world.inverse
        let view = try direction("viewDirection", args).map { inverse.transformDirection($0) }
        guard view.map({ simd_length_squared($0) > 1e-18 }) ?? true else { throw invalid("viewDirection cannot be zero.") }
        let stroke = try SculptStroke(surface, brush: brush, radialCount: try whole("radialSymmetryCount", args) ?? 1, radialAxis: axis,
                                      picture: picture, faceSet: set, up: inverse.transformDirection(SIMD3(0, 1, 0)), documentID: snapshot.documentID)
        try stroke.run(try brushSamples(points, pressures: args["pressures"], mesh: source), view: view.map(simd_normalize))
        let outcome = try stroke.finish(), label = brush.kind.displayName + " Stroke"
        let command: DocumentCommand = switch outcome {
        case .mesh(let result): .replaceMesh(meshID: id, newMesh: result, label: label)
        case .levels(let result): .setMultires(meshID: id, sculpt: result)
        }
        try await publish(command, from: snapshot, label: label)
        var details: [String: JSONValue] = [
            "objectID": .string(object.id.uuidString), "brush": .string(brush.kind.rawValue), "pointCount": .int(Int64(points.count)),
            "autoTriangulated": .bool(triangulated), "vertexCount": .int(Int64(outcome.mesh.vertexCount)),
            "faceCount": .int(Int64(outcome.mesh.faceCount)), "bounds": .from(outcome.mesh.bounds)
        ]
        if brush.kind == .faceSet { details["faceSet"] = .int(Int64(stroke.faceSet)) }
        return .json(.object(details))
    }

    @discardableResult
    private func publish(_ command: DocumentCommand, from snapshot: DocumentSnapshot, label: String) async throws -> DocumentSnapshot {
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
        return try await host.applyCommand(command, label: label).snapshot
    }

    private func outline(_ args: [String: JSONValue], world: simd_double4x4) throws -> ScreenOutline {
        guard let raw = args["points"]?.arrayValue else { throw invalid("Provide points around the outline.") }
        let points = try raw.map { value -> SIMD3<Double> in
            guard let point = value.vec3Value else { throw invalid("Each point is [x, y, z].") }
            return point
        }
        let toward = try direction("viewDirection", args), eye = try direction("eye", args)
        guard (toward == nil) != (eye == nil) else { throw invalid("Give either viewDirection or eye.") }
        return try ScreenOutline(around: points, towards: toward, eye: eye, world: world, symmetryX: args["symmetryX"]?.boolValue ?? false)
    }

    func handleFaceSets(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        var snapshot = await host.readSnapshot()
        let (object, id, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        func set() throws -> UInt32 {
            guard let value = try whole("set", args), let exact = UInt32(exactly: value) else { throw invalid("Give the number of the set.") }
            return exact
        }
        let action: FaceSetAction? = switch try requireString("action", in: args) {
        case "list": nil
        case "fromMask": .fromMask
        case "fromParts": .fromParts
        case "fromUVs": .fromUVs
        case "fromMaterials": .fromMaterials
        case "fromSharpEdges": .fromSharpEdges(angle: try number("angle", args) ?? 30)
        case "grow": .grow(try set())
        case "shrink": .shrink(try set())
        case "hide": .hide(try set())
        case "isolate": .isolate(try set())
        case "remove": .remove(try set())
        case "showAll": .showAll
        case "clear": .clear
        default: throw MCPToolError(code: "INVALID_ACTION", message: "Use \(Self.faceSetActions.joined(separator: ", ")).")
        }
        if let action {
            snapshot = try await publish(try snapshot.sculptSurface(id).editing(action), from: snapshot, label: action.label)
        }
        let surface = try snapshot.sculptSurface(id)
        return .json(.object([
            "objectID": .string(object.id.uuidString), "hasHiddenFaces": .bool(surface.hasHiddenFaces),
            "sets": .array(surface.faceSets.map {
                .object(["set": .int(Int64($0.id)), "name": .string($0.name), "faceCount": .int(Int64($0.faceCount)),
                         "hidden": .bool($0.hidden), "color": .array([.double($0.color.x), .double($0.color.y), .double($0.color.z)])])
            })
        ]))
    }

    func handleSculptMask(_ args: [String: JSONValue], world: (SceneObject, DocumentSnapshot) throws -> simd_double4x4) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, id, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let action = try requireString("action", in: args), surface = try snapshot.sculptSurface(id)
        if action == "extract" {
            guard let thickness = try number("thickness", args) else { throw invalid("Give a thickness for the new object.") }
            let part = try snapshot.extractMask(objectID: object.id, thickness: thickness)
            let output = try await publish(part.command, from: snapshot, label: "Extract Masked Part")
            return .json(.object(["objectID": .string(part.object.uuidString), "name": .string(output.objects[part.object]?.name ?? ""),
                                  "vertexCount": .int(Int64(part.mesh.vertexCount)), "faceCount": .int(Int64(part.mesh.faceCount))]))
        }
        let result: MeshHandle, label: String
        switch action {
        case "clear": (result, label) = (try surface.mesh.clearMask().get(), "Clear Mask")
        case "invert": (result, label) = (try surface.mesh.invertMask().get(), "Invert Mask")
        case "outline":
            result = try surface.mesh.masking(try outline(args, world: try world(object, snapshot)),
                                              frontOnly: args["frontOnly"]?.boolValue ?? false, erase: args["erase"]?.boolValue ?? false)
            label = "Mask Outline"
        default:
            guard let edit = SculptMaskEdit(rawValue: action) else { throw MCPToolError(code: "INVALID_ACTION", message: "Unknown mask action.") }
            (result, label) = (try surface.mesh.editingMask(edit, steps: try whole("steps", args) ?? 1), edit.label)
        }
        try await publish(try surface.replacing(result, label: label), from: snapshot, label: label)
        return .json(.object(["objectID": .string(object.id.uuidString), "maskedVertices": .int(Int64(result.vertices.count { $0.mask >= 0.5 })),
                              "vertexCount": .int(Int64(result.vertexCount))]))
    }

    func handleSculptTrim(_ args: [String: JSONValue], world: (SceneObject, DocumentSnapshot) throws -> simd_double4x4) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (object, id, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let mode = args["mode"]?.stringValue ?? "cut"
        guard ["cut", "fill"].contains(mode) else { throw invalid("mode is cut or fill.") }
        let shape = try outline(args, world: try world(object, snapshot))
        var surface = try snapshot.sculptSurface(id)
        if surface.sculpt == nil, args["autoTriangulate"]?.boolValue ?? true, mesh.faces.contains(where: { $0.cornerCount != 3 }) {
            surface = SculptSurface(meshID: id, base: try mesh.commitTriangulate().get().mesh, sculpt: nil)
        }
        let command = try surface.trimming(shape, fill: mode == "fill")
        let output = try await publish(command, from: snapshot, label: command.undoLabel)
        guard let result = output.meshes[id] else { throw invalid("The mesh is missing.") }
        let report = try result.inspect().get()
        return .json(.object(["objectID": .string(object.id.uuidString), "vertexCount": .int(Int64(result.vertexCount)),
                              "faceCount": .int(Int64(result.faceCount)), "isWatertight": .bool(report.isWatertight),
                              "signedVolume": .double(report.signedVolume)]))
    }
}
