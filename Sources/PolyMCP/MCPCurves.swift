import Foundation
import PolyCore
import simd

extension MCPToolRegistry {
    static let curveSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let place = S.vec3("World position [x,y,z].")
        let shapes = CurveProfile.Shape.allCases.map(\.rawValue)
        let profile: [String: JSONValue] = [
            "shape": S.string("Ready-made profile. round is the plain tube.", enumValues: ["round"] + shapes),
            "profileObject": S.string("Curve object whose shape is swept. The tube follows later edits of it."),
            "profilePoints": S.array(items: S.array(items: S.number("Coordinate"), description: "[x,y]"),
                                     description: "Own profile as [x,y] corners. 1 is the tube radius, x points right and y up along the curve."),
            "profileOpen": S.boolean("Leave profilePoints open, for a ribbon. Default false."),
            "profileScale": S.number("Size of the profile. For profileObject the default keeps its real size, otherwise 1.")
        ]
        return [
            MCPToolSchema(name: "curve_draw", description: "Draw an editable curve object through world positions, or continue an end of an existing curve. mode points places a point at every position. mode freehand fits few smooth points to a dense stroke and keeps its corners. All or nothing, one undo step.",
                inputSchema: S.object(properties: [
                    "points": S.array(items: place, description: "World positions in drawing order, at least 2 (1 when continuing)."),
                    "mode": S.string("Default points.", enumValues: ["points", "freehand"]),
                    "tolerance": S.number("Freehand: largest distance from the stroke in meters. Default 0.01."),
                    "cornerDegrees": S.number("Freehand: sharper turns stay corners. Default 45."),
                    "pressures": S.array(items: S.number("Thickness factor"), description: "Thickness factor for each position, for example pen pressure. Above 0."),
                    "handles": S.string("Points mode. Default smooth.", enumValues: ["smooth", "straight"]),
                    "closed": S.boolean("Close the curve. Default false."),
                    "radius": S.number("Tube radius in meters. Default 0.05. Not used when continuing."),
                    "resolution": S.integer("Samples per segment, 1 to 128. Default 12."),
                    "sides": S.integer("Sides of a round tube, 3 to 128. Default 12."),
                    "name": S.string("Name of the new object."),
                    "material": S.string("Material name or UUID for the new object."),
                    "continueObject": S.string("Curve object to continue instead of making a new one."),
                    "continueEnd": S.string("End to continue. Default end.", enumValues: ["start", "end"])
                ].merging(profile) { a, _ in a }, required: ["points"])),
            MCPToolSchema(name: "curve_edit", description: "Edit the points of an editable curve object. Start with inspect: it lists points with world positions. Point numbers start at 0 and change after insert, delete, extrude, split, join and reverse; every result lists the current selection. follow makes text run along a curve and keeps it linked. Each call is one undo step, and a refusal changes nothing.",
                inputSchema: S.object(properties: [
                    "object": S.string("Curve object name or UUID. For follow, the text object."),
                    "action": S.string("Operation", enumValues: CurveAction.allCases.map(\.rawValue)),
                    "points": S.array(items: S.integer("Point number"), description: "Points to act on. Default all, except for extrude, delete, set and split."),
                    "part": S.string("What moves with move, rotate, scale and handles. Default point, which takes its handles along.", enumValues: ["point", "incoming", "outgoing"]),
                    "offset": S.vec3("move and extrude: world offset in meters."),
                    "degrees": S.number("rotate and tilt: angle."),
                    "axis": S.vec3("rotate: world axis."),
                    "factor": S.number("scale and radius: factor."),
                    "scale": S.vec3("scale: factors for the world axes, instead of factor."),
                    "pivot": S.vec3("rotate and scale: world position. Default the middle of the chosen points."),
                    "softRadius": S.number("move, rotate and scale: neighbours within this distance in meters follow with a smooth falloff."),
                    "position": S.vec3("set: world position of the point."),
                    "incoming": S.vec3("set: world position of the handle before the point."),
                    "outgoing": S.vec3("set: world position of the handle after the point."),
                    "thickness": S.number("set: thickness factor of the point, above 0."),
                    "tiltDegrees": S.number("set: tilt of the point."),
                    "segment": S.integer("insert: the segment that starts at this point."),
                    "at": S.number("insert: place along the segment between 0 and 1. Default 0.5."),
                    "handle": S.string("handles: type.", enumValues: CurveHandle.allCases.map(\.rawValue)),
                    "end": S.string("join: end of this curve. Default end.", enumValues: ["start", "end"]),
                    "otherObject": S.string("join: the other curve object, which is removed. follow: the curve to run along; leave out to unlink and keep the shape."),
                    "otherEnd": S.string("join: end of the other curve. Default start.", enumValues: ["start", "end"]),
                    "basis": S.string("type: kind of curve.", enumValues: CurveSource.Basis.allCases.map(\.rawValue)),
                    "taperStart": S.number("taper: thickness factor at the start."),
                    "taperEnd": S.number("taper: thickness factor at the end."),
                    "tubeRadius": S.number("taper: radius of the whole tube in meters.")
                ].merging(profile) { a, _ in a }, required: ["object", "action"]))
        ]
    }()

    enum CurveAction: String, CaseIterable {
        case inspect, move, rotate, scale, set, extrude, insert, delete, split, join, close, open, reverse, handles, radius, tilt, profile, taper, type, follow
    }

    private func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message) }

    private func number(_ key: String, _ args: [String: JSONValue]) throws -> Double? {
        guard let value = args[key] else { return nil }
        guard let result = value.doubleValue else { throw invalid("'\(key)' must be a number.") }
        return result
    }

    private func whole(_ key: String, _ args: [String: JSONValue]) throws -> Int? {
        guard let value = args[key] else { return nil }
        guard let result = value.intValue else { throw invalid("'\(key)' must be a whole number.") }
        return result
    }

    private func vector(_ key: String, _ args: [String: JSONValue]) throws -> SIMD3<Double>? {
        guard let value = args[key] else { return nil }
        guard let result = value.vec3Value, result.isFinite else { throw invalid("'\(key)' must be three numbers.") }
        return result
    }

    private func needed<T>(_ value: T?, _ key: String, for action: String) throws -> T {
        guard let value else { throw MCPToolError(code: "MISSING_PARAM", message: "'\(action)' needs '\(key)'.") }
        return value
    }

    private func isEnd(_ key: String, _ args: [String: JSONValue], standard: Bool) throws -> Bool {
        switch args[key]?.stringValue {
        case nil where args[key] == nil: return standard
        case "end": return true
        case "start": return false
        default: throw invalid("'\(key)' must be start or end.")
        }
    }

    private func curveObject(_ name: String, in snapshot: DocumentSnapshot) throws -> (object: SceneObject, meshID: MeshID, curve: CurveSource) {
        let object = try resolveObject(name, in: snapshot)
        guard let id = object.kind.meshData?.meshID, let curve = snapshot.curveSource(for: object.id) else {
            throw MCPToolError(code: "NOT_A_CURVE", message: "‘\(object.name)’ is not an editable curve.",
                               suggestedAction: "Name a curve object, or make one with curve_draw.")
        }
        return (object, id, curve)
    }

    /// Nil when the arguments name no profile. The inner nil is the round tube.
    private func curveProfile(_ args: [String: JSONValue], tube: Double, host: MeshID?, in snapshot: DocumentSnapshot) throws -> CurveProfile?? {
        let given = ["shape", "profileObject", "profilePoints"].filter { args[$0] != nil }
        guard given.count <= 1 else { throw invalid("Use one of shape, profileObject and profilePoints.") }
        let scale = try number("profileScale", args)
        var profile: CurveProfile
        switch given.first {
        case "shape":
            let name = args["shape"]?.stringValue
            if name == "round" { return .some(nil) }
            guard let shape = name.flatMap(CurveProfile.Shape.init) else {
                throw invalid("'shape' must be round, \(CurveProfile.Shape.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            profile = CurveProfile(shape)
        case "profileObject":
            let source = try curveObject(try requireString("profileObject", in: args), in: snapshot)
            guard source.meshID != host else { throw invalid("A curve cannot be its own profile. Choose another curve.") }
            profile = try snapshot.linkedProfile(from: source.object.id, tubeRadius: tube)
        case "profilePoints":
            guard let rows = args["profilePoints"]?.arrayValue else { throw invalid("'profilePoints' must be a list of [x,y].") }
            profile = CurveProfile(points: try rows.map { row in
                guard let pair = row.arrayValue, pair.count == 2, let x = pair[0].doubleValue, let y = pair[1].doubleValue else {
                    throw invalid("Every profile point must be [x,y].")
                }
                return CurvePoint([x, y, 0])
            }, cyclic: args["profileOpen"]?.boolValue != true)
        default: return nil
        }
        if let scale { profile.scale = scale }
        _ = try profile.outline()
        return .some(profile)
    }

    func handleCurveDraw(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        guard let rows = args["points"]?.arrayValue, rows.count <= CurveFit.sampleLimit else {
            throw MCPToolError(code: "INVALID_POINTS", message: "'points' must be a list of up to \(CurveFit.sampleLimit) world positions.")
        }
        let places = try rows.map { row in
            guard let place = row.vec3Value, place.isFinite else { throw MCPToolError(code: "INVALID_POINTS", message: "Every point must be [x,y,z].") }
            return place
        }
        var thickness = [Double](repeating: 1, count: places.count)
        if let given = args["pressures"] {
            guard let values = given.arrayValue?.map({ $0.doubleValue ?? 0 }), values.count == places.count, values.allSatisfy({ $0 > 0 }) else {
                throw invalid("'pressures' needs one number above 0 for every point.")
            }
            thickness = values
        }
        let mode = args["mode"]?.stringValue ?? "points"
        guard ["points", "freehand"].contains(mode) else { throw invalid("'mode' must be points or freehand.") }
        guard let handles = CurveHandle(rawValue: args["handles"]?.stringValue ?? "smooth"), [.smooth, .straight].contains(handles) else {
            throw invalid("'handles' must be smooth or straight.")
        }
        let base = try (args["continueObject"] == nil ? nil : requireString("continueObject", in: args)).map { try curveObject($0, in: snapshot) }
        var drawn = zip(places, thickness).map { CurvePoint($0, radius: $1) }
        let atEnd = try isEnd("continueEnd", args, standard: true)
        let world = base.map { snapshot.worldMatrix(objectID: $0.object.id) }
        if let base, let world, drawn.count == 1 || mode == "freehand" {
            // The stroke begins where the curve ends.
            let last = atEnd ? base.curve.points[base.curve.points.count - 1] : base.curve.points[0]
            let start = world.transformPoint(last.position)
            if let first = drawn.first, simd_distance(first.position, start) > 1e-6 { drawn.insert(CurvePoint(start, radius: first.radius), at: 0) }
        }
        guard drawn.count >= 2 else { throw MCPToolError(code: "INVALID_POINTS", message: "Give at least 2 positions.") }
        if mode == "freehand" {
            drawn = try CurveFit.bezier(drawn, tolerance: try number("tolerance", args) ?? 0.01, cornerDegrees: try number("cornerDegrees", args) ?? 45)
        }
        var curve = CurveSource(points: drawn, basis: .bezier, resolution: try whole("resolution", args) ?? 12,
                                bevelRadius: try number("radius", args) ?? 0.05, profileSides: try whole("sides", args) ?? 12)
        try curve.validate()
        if mode == "points" { curve = try curve.applying(.handles(handles), to: .all(of: curve)).0 }

        if let base, let world {
            guard args["closed"]?.boolValue != true else { throw invalid("Continue the curve first, then close it with curve_edit.") }
            guard world.inverse.isFinite else { throw invalid("‘\(base.object.name)’ has a zero scale.") }
            // Thickness factors of the new part count from the tube it continues.
            curve = try curve.transformed(by: world.inverse, keepingTurn: false)
            curve.bevelRadius = base.curve.bevelRadius
            var joined = try base.curve.joined(end: atEnd, to: curve, otherEnd: false)
            if let profile = try curveProfile(args, tube: joined.bevelRadius, host: base.meshID, in: snapshot) { joined.profile = profile }
            let result = try await host.applyCommand(.reviseGeometry(objectID: base.object.id, source: .curve(joined)), label: "Draw Curve")
            return curveReport(base.object.id, in: result.snapshot, notes: result.diagnostics)
        }
        if args["closed"]?.boolValue == true { curve = try curve.applying(.close(true), to: .init()).0 }
        // The object sits where the drawing began.
        let origin = curve.points[0].position
        curve = curve.translated(by: -origin)
        if let profile = try curveProfile(args, tube: curve.bevelRadius, host: nil, in: snapshot) { curve.profile = profile }
        let material = try args["material"].map { value in
            guard let name = value.stringValue else { throw invalid("'material' must be a name or UUID.") }
            guard let found = snapshot.materials.values.sorted(by: { $0.id < $1.id }).first(where: { $0.id.uuidString == name || $0.name == name }) else {
                throw MCPToolError(code: "MATERIAL_NOT_FOUND", message: "No material is called ‘\(name)’.")
            }
            return found.id
        } ?? snapshot.materials.keys.sorted().first
        let names = Set(snapshot.objects.values.map(\.name))
        var name = args["name"]?.stringValue ?? "Curve", count = 1
        while args["name"] == nil, names.contains(name) { count += 1; name = "Curve \(count)" }
        let object = SceneObject(name: name, collectionID: snapshot.sceneLayout?.activeScene?.placements.keys.sorted().first ?? snapshot.rootCollectionID,
                                 transform: Transform(translation: origin), kind: .mesh(MeshObjectData(meshID: MeshID(), materialSlots: [material])))
        let result = try await host.applyCommand(.addGeometry(object: object, source: .curve(curve)), label: "Draw Curve")
        return curveReport(object.id, in: result.snapshot, notes: result.diagnostics)
    }

    func handleCurveEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let name = try requireString("action", in: args)
        guard let action = CurveAction(rawValue: name) else {
            throw MCPToolError(code: "INVALID_ACTION", message: "Use \(CurveAction.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        if action == .follow { return try await followCurve(args, in: snapshot) }
        let (object, meshID, curve) = try curveObject(try requireString("object", in: args), in: snapshot)
        if action == .inspect { return curveReport(object.id, in: snapshot, points: true) }

        var chosen: [Int]?
        if let given = args["points"] {
            guard let list = given.arrayValue?.map(\.intValue), list.allSatisfy({ $0 != nil }) else { throw invalid("'points' must be a list of point numbers.") }
            chosen = list.compactMap { $0 }
            guard chosen!.allSatisfy(curve.points.indices.contains) else {
                throw invalid("This curve has points 0 to \(curve.points.count - 1).")
            }
        }
        let part: CurveSelection.Part
        switch args["part"]?.stringValue ?? "point" {
        case "point": part = .point
        case "incoming": part = .incoming
        case "outgoing": part = .outgoing
        default: throw invalid("'part' must be point, incoming or outgoing.")
        }
        if [.extrude, .delete, .set, .split].contains(action) { _ = try needed(chosen, "points", for: name) }
        let selection = CurveSelection(items: Set((chosen ?? Array(curve.points.indices)).map { .init($0, part) }), active: chosen?.last)
        let world = snapshot.worldMatrix(objectID: object.id)
        guard world.inverse.isFinite else { throw invalid("‘\(object.name)’ has a zero scale. Fix its scale first.") }

        func motion(_ motion: MeshEditTransform.Motion) throws -> CurveEdit {
            let places = selection.items.compactMap { curve.position(of: $0).map(world.transformPoint) }
            let middle = places.isEmpty ? .zero : places.reduce(.zero, +) / Double(places.count)
            return .transform(MeshEditTransform(motion, pivot: try vector("pivot", args) ?? middle, proportionalRadius: try number("softRadius", args)), world: world)
        }
        let edit: CurveEdit
        switch action {
        case .move: edit = try motion(.move(try needed(vector("offset", args), "offset", for: name)))
        case .rotate: edit = try motion(.rotate(degrees: try needed(number("degrees", args), "degrees", for: name), axis: try needed(vector("axis", args), "axis", for: name)))
        case .scale:
            let scale = try vector("scale", args) ?? SIMD3(repeating: try needed(number("factor", args), "factor", for: name))
            edit = try motion(.scale(scale))
        case .extrude: edit = .extrude(world.inverse.transformDirection(try needed(vector("offset", args), "offset", for: name)))
        case .insert: edit = .insert(segment: try needed(whole("segment", args), "segment", for: name), at: try number("at", args) ?? 0.5)
        case .delete: edit = .delete
        case .close: edit = .close(true)
        case .open: edit = .close(false)
        case .reverse: edit = .reverse
        case .handles:
            guard let kind = try needed(args["handle"]?.stringValue, "handle", for: name) as String?, let handle = CurveHandle(rawValue: kind) else {
                throw invalid("'handle' must be \(CurveHandle.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            edit = .handles(handle)
        case .radius: edit = .radius(factor: try needed(number("factor", args), "factor", for: name))
        case .tilt: edit = .tilt(radians: try needed(number("degrees", args), "degrees", for: name) * .pi / 180)
        case .split:
            guard let chosen, chosen.count == 1 else { throw invalid("Split at exactly one point.") }
            let (command, created) = try snapshot.splitCurve(object.id, at: chosen[0])
            let result = try await host.applyCommand(command, label: "Split Curve")
            return curveReport(object.id, in: result.snapshot, notes: result.diagnostics, created: created)
        case .join:
            let other = try curveObject(try needed(args["otherObject"]?.stringValue, "otherObject", for: name), in: snapshot)
            let command = try snapshot.joinCurves(object.id, end: isEnd("end", args, standard: true), to: other.object.id, otherEnd: isEnd("otherEnd", args, standard: false))
            let result = try await host.applyCommand(command, label: "Join Curves")
            return curveReport(object.id, in: result.snapshot, notes: result.diagnostics)
        default:
            var next = curve
            switch action {
            case .set:
                guard let chosen, chosen.count == 1 else { throw invalid("Set one point at a time.") }
                let i = chosen[0], inverse = world.inverse
                if args["incoming"] != nil || args["outgoing"] != nil, curve.basis != .bezier { throw invalid("Only Bézier curves have handles. Use type first.") }
                let steps: [(CurveSelection.Part, String)] = [(.point, "position"), (.incoming, "incoming"), (.outgoing, "outgoing")]
                for (part, key) in steps {
                    guard let place = try vector(key, args) else { continue }
                    let item = CurveSelection.Item(i, part)
                    guard let now = next.position(of: item) else { throw invalid("An open end has no handle beyond it.") }
                    let move = MeshEditTransform(.move(place - world.transformPoint(now)), pivot: .zero)
                    next = try next.applying(.transform(move, world: world), to: .init(items: [item])).0
                    // Moving there adds rounding. The given place counts.
                    if part == .point { next.points[i].position = inverse.transformPoint(place) }
                }
                if let value = try number("thickness", args) { next.points[i].radius = value }
                if let value = try number("tiltDegrees", args) { next.points[i].tilt = value * .pi / 180 }
            case .profile:
                if let profile = try curveProfile(args, tube: curve.bevelRadius, host: meshID, in: snapshot) { next.profile = profile }
                else if let scale = try number("profileScale", args), next.profile != nil { next.profile?.scale = scale }
                else { throw invalid("Give shape, profileObject, profilePoints, or profileScale for a curve that has a profile.") }
            case .taper:
                guard ["taperStart", "taperEnd", "tubeRadius"].contains(where: { args[$0] != nil }) else { throw invalid("Give taperStart, taperEnd or tubeRadius.") }
                next.taperStart = try number("taperStart", args) ?? next.taperStart
                next.taperEnd = try number("taperEnd", args) ?? next.taperEnd
                next.bevelRadius = try number("tubeRadius", args) ?? next.bevelRadius
            case .type:
                guard let basis = CurveSource.Basis(rawValue: try needed(args["basis"]?.stringValue, "basis", for: name)) else {
                    throw invalid("'basis' must be poly, bezier or nurbs.")
                }
                next.basis = basis
                if basis == .nurbs { next.degree = min(next.degree, max(1, next.points.count - 1)) }
            default: throw MCPToolError(code: "INVALID_ACTION", message: "Unknown action.")
            }
            try next.validate()
            guard next != curve else { throw invalid("Nothing would change.") }
            let result = try await host.applyCommand(.reviseGeometry(objectID: object.id, source: .curve(next)), label: "Edit Curve")
            return curveReport(object.id, in: result.snapshot, notes: result.diagnostics, selection: selection)
        }
        let (next, after) = try curve.applying(edit, to: selection)
        let result = try await host.applyCommand(.reviseGeometry(objectID: object.id, source: .curve(next)), label: "Edit Curve")
        return curveReport(object.id, in: result.snapshot, notes: result.diagnostics, selection: after)
    }

    private func followCurve(_ args: [String: JSONValue], in snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let object = try resolveObject(try requireString("object", in: args), in: snapshot)
        guard let id = object.kind.meshData?.meshID, case .text(var text) = snapshot.geometrySources[id] else {
            throw MCPToolError(code: "NOT_TEXT", message: "‘\(object.name)’ is not editable text.", suggestedAction: "Make text with object_add_3d_text.")
        }
        if args["otherObject"] == nil {
            guard text.baselineLink != nil else { throw invalid("‘\(object.name)’ follows no curve. Name one in otherObject.") }
            text.baselineLink = nil
        } else {
            let path = try curveObject(try requireString("otherObject", in: args), in: snapshot)
            text.baseline = path.curve.baselineCopy
            text.baselineLink = path.meshID
        }
        let result = try await host.applyCommand(.reviseGeometry(objectID: object.id, source: .text(text)), label: "Follow Curve")
        return .json(.object([
            "objectID": .string(object.id.uuidString), "name": .string(object.name), "linked": .bool(text.baselineLink != nil),
            "vertexCount": .int(Int64(result.snapshot.meshes[id]?.vertexCount ?? 0)), "diagnostics": .array(result.diagnostics.map { .from($0) })
        ]))
    }

    private func curveReport(_ id: ObjectID, in snapshot: DocumentSnapshot, notes: [DiagnosticItem] = [], selection: CurveSelection? = nil,
                             created: ObjectID? = nil, points: Bool = false) -> MCPToolCallResult {
        guard let object = snapshot.objects[id], let meshID = object.kind.meshData?.meshID, let curve = snapshot.curveSource(for: id) else {
            return .json(.object(["objectID": .string(id.uuidString)]))
        }
        let world = snapshot.worldMatrix(objectID: id)
        func users(_ link: MeshID) -> JSONValue { .array(snapshot.objectsUsingMesh(link).compactMap { snapshot.objects[$0].map { .string($0.name) } }) }
        var report: [String: JSONValue] = [
            "objectID": .string(id.uuidString), "name": .string(object.name), "pointCount": .int(Int64(curve.points.count)),
            "basis": .string(curve.basis.rawValue), "closed": .bool(curve.cyclic), "tubeRadius": .double(curve.bevelRadius),
            "taper": .array([.double(curve.taperStart), .double(curve.taperEnd)]),
            "vertexCount": .int(Int64(snapshot.meshes[meshID]?.vertexCount ?? 0)), "diagnostics": .array(notes.map { .from($0) })
        ]
        if let length = try? curve.measuredLength() { report["localLength"] = .double(length) }
        if let profile = curve.profile {
            var entry: [String: JSONValue] = ["sides": .int(Int64(profile.sideCount)), "closed": .bool(profile.cyclic), "scale": .double(profile.scale)]
            if let link = profile.link { entry["follows"] = users(link) }
            report["profile"] = .object(entry)
        }
        let followers = snapshot.geometrySources.filter { $0.value.curveLink == meshID }.keys.sorted()
        if !followers.isEmpty {
            report["followedBy"] = .array(followers.flatMap { snapshot.objectsUsingMesh($0) }.compactMap { snapshot.objects[$0].map { .string($0.name) } })
        }
        if let selection { report["selection"] = .array(selection.touched.map { .int(Int64($0)) }) }
        if let created { report["createdObjectID"] = .string(created.uuidString); report["createdName"] = .string(snapshot.objects[created]?.name ?? "") }
        if points {
            report["points"] = .array(curve.points.enumerated().map { i, point in
                var row: [String: JSONValue] = ["index": .int(Int64(i)), "position": .from(world.transformPoint(point.position)),
                                                "thickness": .double(point.radius), "tiltDegrees": .double(point.tilt * 180 / .pi)]
                for (key, part, kind) in [("incoming", CurveSelection.Part.incoming, point.incomingKind), ("outgoing", .outgoing, point.outgoingKind)] {
                    if let place = curve.position(of: .init(i, part)) { row[key] = .from(world.transformPoint(place)) }
                    if let kind { row[key + "Handle"] = .string(kind.rawValue) }
                }
                if curve.basis == .nurbs { row["weight"] = .double(point.weight) }
                return .object(row)
            })
        }
        return .json(.object(report))
    }
}
