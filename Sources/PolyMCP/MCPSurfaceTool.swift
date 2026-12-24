import PolyCore
import simd

extension MCPToolRegistry {
    private enum SurfaceAction: String, CaseIterable {
        case add, read, setPoints = "set_points", addRow = "add_row", removeRow = "remove_row", adjust, convert

        /// The settings this action takes besides `action`.
        var settings: [String] {
            switch self {
            case .add: ["shape", "name", "positions", "weights", "acrossCount", "acrossSmoothness", "alongSmoothness", "detail", "translation", "material"]
            case .read, .convert: ["object"]
            case .setPoints: ["object", "points", "positions", "weights"]
            case .addRow, .removeRow: ["object", "direction", "row"]
            case .adjust: ["object", "acrossSmoothness", "alongSmoothness", "detail", "flipped"]
            }
        }
    }

    static let surfaceSchema = MCPToolSchema(
        name: "surface_edit",
        description: "Add or change a smooth surface shaped by a grid of control points (NURBS). Use it for car bodies, shells and other flowing forms.",
        inputSchema: MCPSchemaBuilder.object(properties: [
            "action": MCPSchemaBuilder.string("add: a new surface from a shape or positions. read: its points. set_points: move points or set weights. add_row: more points, same shape. remove_row: fewer points. adjust: smoothness, detail or front side. convert: turn it into an ordinary mesh.",
                                              enumValues: SurfaceAction.allCases.map(\.rawValue)),
            "object": MCPSchemaBuilder.string("Surface name or UUID. Needed for every action except add."),
            "shape": MCPSchemaBuilder.string("add: starting shape, default patch.", enumValues: SurfaceSource.Start.allCases.map(\.rawValue)),
            "name": MCPSchemaBuilder.string("add: object name."),
            "positions": MCPSchemaBuilder.array(items: MCPSchemaBuilder.vec3("Point [x,y,z] in meters."), description: "add: all points of an open surface, row by row, instead of a shape. set_points: one position for each of points."),
            "weights": MCPSchemaBuilder.array(items: MCPSchemaBuilder.number("Weight above 0."), description: "One weight per position or point. Above 1 pulls the surface closer."),
            "points": MCPSchemaBuilder.array(items: .object(["type": .string("integer")]), description: "set_points: point numbers from 0, counted across first, as read returns them."),
            "acrossCount": MCPSchemaBuilder.integer("add with positions: points in each row."),
            "acrossSmoothness": MCPSchemaBuilder.integer("1 to 8 across, below the number of points. 1 is straight, 3 is usual."),
            "alongSmoothness": MCPSchemaBuilder.integer("1 to 8 along, below the number of rows. 1 is straight, 3 is usual."),
            "detail": MCPSchemaBuilder.integer("Mesh faces between two rows of points, 1 to 64, default 8."),
            "flipped": MCPSchemaBuilder.boolean("adjust: turn the front to the other side."),
            "direction": MCPSchemaBuilder.string("add_row and remove_row: which way the rows are counted.", enumValues: ["across", "along"]),
            "row": MCPSchemaBuilder.integer("add_row: the row before the new one, from 0. remove_row: the row to take out."),
            "translation": MCPSchemaBuilder.vec3("add: object position [x,y,z] in meters."),
            "material": MCPSchemaBuilder.string("add: material name or UUID.")
        ], required: ["action"])
    )

    func handleSurface(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        // Some clients send null for a setting they leave out.
        let args = args.filter { !$0.value.isNull }
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }
        guard let action = args["action"]?.stringValue.flatMap(SurfaceAction.init(rawValue:)) else {
            throw invalid("'action' must be one of \(SurfaceAction.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        if let extra = args.keys.filter({ $0 != "action" && !action.settings.contains($0) }).min() {
            throw invalid("\(action.rawValue) has no setting '\(extra)'. It takes \(action.settings.joined(separator: ", ")).")
        }
        func whole(_ key: String) throws -> Int? {
            guard let given = args[key] else { return nil }
            guard let value = given.intValue else { throw invalid("'\(key)' must be a whole number.") }
            return Int(clamping: value)
        }
        func list<T>(_ key: String, _ kind: String, _ read: (JSONValue) -> T?) throws -> [T]? {
            guard let given = args[key] else { return nil }
            guard let all = given.arrayValue, case let values = all.compactMap(read), values.count == all.count, !values.isEmpty else { throw invalid("'\(key)' must be a list of \(kind).") }
            return values
        }
        func smoothed(_ surface: SurfaceSource) throws -> SurfaceSource {
            var result = surface
            if let degree = try whole("acrossSmoothness") { result = try result.smoothness(degree, along: .u) }
            if let degree = try whole("alongSmoothness") { result = try result.smoothness(degree, along: .v) }
            if let detail = try whole("detail") { result.detail = detail }
            try result.validate()
            return result
        }
        let positions = try list("positions", "[x,y,z] positions", \.vec3Value), weights = try list("weights", "numbers", \.doubleValue)
        let snapshot = await host.readSnapshot()
        if action == .add {
            guard positions == nil || args["shape"] == nil else { throw invalid("Give 'shape' or 'positions', not both.") }
            var surface: SurfaceSource
            if let positions {
                guard let across = try whole("acrossCount"), across >= 2, positions.count >= 2 * across, positions.count % across == 0 else {
                    throw invalid("'acrossCount' must be at least 2 and divide the number of positions into 2 or more rows.")
                }
                guard weights == nil || weights?.count == positions.count else { throw invalid("Give one weight for each of the \(positions.count) positions.") }
                let along = positions.count / across
                surface = SurfaceSource(u: .init(count: across, degree: min(3, across - 1)), v: .init(count: along, degree: min(3, along - 1)),
                                        points: positions.enumerated().map { SurfacePoint($1, weight: weights?[$0] ?? 1) })
            } else {
                guard args["acrossCount"] == nil, weights == nil else { throw invalid("'acrossCount' and 'weights' belong to 'positions'. Leave them out for a shape.") }
                guard let start = SurfaceSource.Start(rawValue: args["shape"].map { $0.stringValue ?? "" } ?? "patch") else {
                    throw invalid("'shape' must be one of \(SurfaceSource.Start.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                surface = SurfaceSource(start)
            }
            surface = try smoothed(surface)
            var place = SIMD3<Double>.zero
            if let given = args["translation"] {
                guard let value = given.vec3Value else { throw invalid("'translation' must be [x,y,z].") }
                place = value
            }
            let slot = try args["material"].map { try resolveMaterial($0.stringValue ?? "", in: snapshot).id } ?? snapshot.materials.keys.sorted().first
            let taken = Set(snapshot.objects.values.map(\.name)), base = args["name"]?.stringValue ?? "Surface"
            let name = taken.contains(base) ? (2...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0) }! : base
            let object = SceneObject(name: name, collectionID: snapshot.sceneLayout?.activeScene?.placements.keys.sorted().first ?? snapshot.rootCollectionID,
                                     transform: Transform(translation: place), kind: .mesh(MeshObjectData(meshID: MeshID(), materialSlots: [slot])))
            let (after, _, _) = try await host.applyCommand(.addGeometry(object: object, source: .surface(surface)), label: "Add Surface")
            return Self.report(surface, object, after, points: false)
        }
        guard let wanted = args["object"]?.stringValue else { throw invalid("Give 'object', the name or UUID of a surface.") }
        let (object, meshID, _) = try resolveMeshObject(wanted, in: snapshot)
        guard case .surface(var surface) = snapshot.geometrySources[meshID] else {
            throw MCPToolError(code: "NOT_A_SURFACE", message: "'\(object.name)' is not a smooth surface.", suggestedAction: "Use action add to make one. An ordinary mesh cannot become one.")
        }
        let axis: SurfaceDirection = args["direction"]?.stringValue == "along" ? .v : .u
        var row = 0, added: Int?
        if action == .addRow || action == .removeRow {
            guard ["across", "along"].contains(args["direction"]?.stringValue) else { throw invalid("'direction' must be across or along.") }
            guard let given = try whole("row"), (0..<surface[axis].count).contains(given) else { throw invalid("'row' must be from 0 to \(surface[axis].count - 1).") }
            row = given
        }
        switch action {
        case .add: break
        case .read: return Self.report(surface, object, snapshot, points: true)
        case .setPoints:
            guard let points = try list("points", "whole numbers", \.intValue), points.allSatisfy({ surface.points.indices.contains(Int(clamping: $0)) }), Set(points).count == points.count else {
                throw invalid("'points' must list different point numbers from 0 to \(surface.points.count - 1).")
            }
            guard positions != nil || weights != nil, [positions?.count, weights?.count].allSatisfy({ $0 == nil || $0 == points.count }) else {
                throw invalid("Give 'positions' or 'weights', with one entry for each of the \(points.count) points.")
            }
            for (k, point) in points.enumerated() {
                if let positions { surface.points[Int(point)].position = positions[k] }
                if let weights { surface.points[Int(point)].weight = weights[k] }
            }
        case .addRow: (surface, added) = try surface.insertingRow(after: row, along: axis)
        case .removeRow: surface = try surface.removingRow(row, along: axis)
        case .adjust:
            guard args.count > 2 else { throw invalid("Give at least one of \(action.settings.dropFirst().joined(separator: ", ")).") }
            surface = try smoothed(surface)
            if let given = args["flipped"] {
                guard let flipped = given.boolValue else { throw invalid("'flipped' must be true or false.") }
                surface.flipped = flipped
            }
        case .convert:
            let (after, _, _) = try await host.applyCommand(.convertGeometry(objectID: object.id, duplicate: false), label: "Convert Surface to Mesh")
            let mesh = after.objects[object.id]?.kind.meshData.flatMap { after.meshes[$0.meshID] }
            return .json(.object(["objectID": .string(object.id.uuidString), "objectName": .string(object.name), "faceCount": .int(Int64(mesh?.faceCount ?? 0))]))
        }
        let (after, _, _) = try await host.applyCommand(.reviseGeometry(objectID: object.id, source: .surface(surface)), label: "Edit Surface")
        return Self.report(surface, object, after, points: false, added: added)
    }

    private static func report(_ surface: SurfaceSource, _ object: SceneObject, _ scene: DocumentSnapshot, points: Bool, added: Int? = nil) -> MCPToolCallResult {
        let mesh = object.kind.meshData.flatMap { scene.meshes[$0.meshID] }
        var result: [String: JSONValue] = [
            "objectID": .string(object.id.uuidString), "objectName": .string(object.name), "faceCount": .int(Int64(mesh?.faceCount ?? 0)),
            "acrossCount": .int(Int64(surface.u.count)), "alongCount": .int(Int64(surface.v.count)),
            "acrossSmoothness": .int(Int64(surface.u.degree)), "alongSmoothness": .int(Int64(surface.v.degree)), "detail": .int(Int64(surface.detail)), "flipped": .bool(surface.flipped)
        ]
        if let added { result["row"] = .int(Int64(added)) }
        if points {
            result["positions"] = .array(surface.points.map { .array([.double($0.position.x), .double($0.position.y), .double($0.position.z)]) })
            result["weights"] = .array(surface.points.map { .double($0.weight) })
        }
        return .json(.object(result))
    }
}
