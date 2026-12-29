import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import simd

extension MCPToolRegistry {
    static let shapeKeySchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let texts = { (text: String) in S.array(items: .object(["type": .string("string")]), description: text) }
        return [
            MCPToolSchema(name: "shape_key_edit", description: "Change one shape key of a mesh, such as a smile. The base shape stays as it is, except when you blend into it. Make keys with shape_key_add.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "shapeKey": S.string("Shape key name or UUID."),
                    "action": S.string("move_points shapes the key. mirror makes the other side, as Smile Right from Smile Left. build_on makes it add only its difference from another key. solo shows it alone. limit lets it work in one area only.",
                                       enumValues: ShapeKeyOrder.allCases.map(\.rawValue)),
                    "name": S.string("New name for rename."),
                    "place": S.integer("Position in the list for reorder, from 0."),
                    "on": S.boolean("For mute, solo and limit. Default true. With limit, false lets the key work everywhere again."),
                    "minimum": S.number("Lowest weight for range, from -10. Default: as it is."),
                    "maximum": S.number("Highest weight for range, up to 10. Default: as it is."),
                    "other": S.string("Other shape key for build_on and blend. Leave out for the base shape."),
                    "amount": S.number("Share to blend. Default 1."),
                    "targets": texts("Objects that get the key with copy. They need the same points."),
                    "points": .object(["type": .string("object"), "description": .string("For move_points: offsets by vertex ID, as {\"12\": [0, 0.1, 0]}.")]),
                    "group": S.string("For limit: name or UUID of the vertex group where the key works. Its weights set the soft edge."),
                    "inverted": S.boolean("For limit: true to work everywhere but in the area. Default false."),
                    "center": S.vec3("For move_points without points, or limit without group: middle of the area, in the object's space."),
                    "radius": S.number("Size of that area. It fades out toward its edge. limit makes a vertex group from it."),
                    "offset": S.vec3("How far the middle of the area moves.")
                ], required: ["object", "shapeKey", "action"])),
            MCPToolSchema(name: "face_slider_edit", description: "Add, move, keyframe or remove the sliders beside a face, or let it blink by itself. One slider moves several shape keys. Use it to animate expressions.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("add makes sliders for keys that have none. blink turns automatic blinking on or off. glance keys approach, hold and return on a two-axis slider with no keys in this clip. Give clip, arrival frame, x and y.", enumValues: ["add", "move", "glance", "rename", "place", "remove", "blink"]),
                    "slider": S.string("Slider name or UUID. Needed for every action but add and blink."),
                    "shapeKeys": texts("Shape keys for add. Default all. A left and a right key share one pad."),
                    "x": S.number("Knob from -1 (left) to 1 (right) for move. Default: as it is."),
                    "y": S.number("Knob from -1 (down) to 1 (up) for move. Default: as it is."),
                    "clip": S.string("With move: write a keyframe into this clip."),
                    "frame": S.integer("Frame of the keyframe. Needs clip."),
                    "keyOnly": S.boolean("With move, clip and frame, write face keys without changing the rest expression. Requires an unlayered clip and undriven slider."),
                    "name": S.string("New name for rename."),
                    "position": S.vec3("New place in the object's space for place."),
                    "on": S.boolean("With blink: true to blink by itself, false to stop.")
                ], required: ["object", "action"]))
        ]
    }()

    private enum ShapeKeyOrder: String, CaseIterable {
        case movePoints = "move_points", rename, reorder, duplicate, mute, solo, range, mirror, blend
        case buildOn = "build_on", limit, copy, clear, remove

        var settings: Set<String> {
            switch self {
            case .movePoints: ["points", "center", "radius", "offset"]
            case .rename: ["name"]
            case .reorder: ["place"]
            case .mute, .solo: ["on"]
            case .range: ["minimum", "maximum"]
            case .blend: ["other", "amount"]
            case .buildOn: ["other"]
            case .limit: ["group", "inverted", "center", "radius", "on"]
            case .copy: ["targets"]
            case .duplicate, .mirror, .clear, .remove: []
            }
        }
    }

    private func problem(_ message: String, _ next: String? = nil) -> MCPToolError {
        MCPToolError(code: "INVALID_SHAPE_KEY_EDIT", message: message, suggestedAction: next)
    }

    /// A setting that the action does not use is a misunderstanding, so nothing happens.
    private func check(_ args: [String: JSONValue], tool: String, action: String, uses: Set<String>) throws {
        let extra = Set(args.keys).subtracting(uses).sorted()
        guard extra.isEmpty else {
            throw problem("“\(action)” does not use \(extra.joined(separator: ", ")). Nothing was changed.", "It uses \(uses.sorted().joined(separator: ", ")).")
        }
        if let schema = Self.shapeKeySchemas.first(where: { $0.name == tool })?.inputSchema, let text = Self.mistyped(.object(args), schema, "arguments") {
            throw problem(text + " Nothing was changed.")
        }
    }

    private func key(_ text: String, on object: SceneObject) throws -> ShapeKey {
        let keys = object.kind.meshData?.shapeKeys ?? []
        if let id = ShapeKeyID(uuidString: text), let key = keys.key(id) { return key }
        if let key = keys.first(where: { $0.name == text }) ?? keys.first(where: { $0.name.lowercased() == text.lowercased() }) { return key }
        throw problem("‘\(object.name)’ has no shape key ‘\(text)’.",
                      keys.isEmpty ? "Make one with shape_key_add." : "Choose one of \(keys.map(\.name).joined(separator: ", ")).")
    }

    func handleShapeKeyEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        do {
            return try await editKey(args, host.readSnapshot())
        } catch let error as PolyCoreError {
            throw problem(error.localizedDescription)
        }
    }

    func handleFaceSliderEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        do {
            return try await editSlider(args, host.readSnapshot())
        } catch let error as PolyCoreError {
            throw problem(error.localizedDescription)
        }
    }

    private func run(_ command: DocumentCommand, _ label: String, from snapshot: DocumentSnapshot) async throws -> DocumentSnapshot {
        try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), command], label: label), label: label).snapshot
    }

    private func editKey(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        // Some agents send null for everything they leave out.
        let args = args.filter { !$0.value.isNull }
        let word = try requireString("action", in: args)
        guard let order = ShapeKeyOrder(rawValue: word) else {
            throw problem("There is no action “\(word)”.", "Use \(ShapeKeyOrder.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        try check(args, tool: "shape_key_edit", action: word, uses: order.settings.union(["object", "shapeKey", "action"]))
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let key = try key(try requireString("shapeKey", in: args), on: object)
        let other = try args["other"]?.stringValue.map { try self.key($0, on: object).id }
        let action: ShapeKeyAction
        switch order {
        case .movePoints: action = .movePoints(key.id, try steps(args, key, object, mesh))
        case .rename: action = .rename(key.id, try requireString("name", in: args))
        case .reorder:
            guard let place = args["place"]?.intValue else { throw problem("reorder needs place, the new position from 0.") }
            action = .move(key.id, to: Int(clamping: place))
        case .duplicate: action = .duplicate(key.id)
        case .mute: action = .mute(key.id, args["on"]?.boolValue ?? true)
        case .solo: action = .solo(key.id, args["on"]?.boolValue ?? true)
        case .range:
            guard args["minimum"] != nil || args["maximum"] != nil else { throw problem("range needs minimum, maximum or both.") }
            let low = args["minimum"]?.doubleValue ?? key.range.lowerBound, high = args["maximum"]?.doubleValue ?? key.range.upperBound
            guard low < high else { throw problem("The minimum has to be below the maximum.") }
            action = .setRange(key.id, low...high)
        case .mirror: action = .mirror(key.id)
        case .blend: action = .blend(key.id, into: other, amount: args["amount"]?.doubleValue ?? 1)
        case .buildOn: action = .build(key.id, on: other)
        case .limit: action = .limit(key.id, to: try area(args, object, mesh))
        case .copy:
            let names = args["targets"]?.arrayValue?.compactMap(\.stringValue) ?? []
            guard !names.isEmpty else { throw problem("copy needs targets, the objects that get the key.") }
            action = .copy([key.id], to: try names.map { try resolveObject($0, in: snapshot).id })
        case .clear: action = .clear(key.id)
        case .remove: action = .remove([key.id])
        }
        let edit = try snapshot.prepareShapeKeys(action, on: object.id)
        let after = try await run(edit.command, "Edit Shape Key", from: snapshot)
        var result: [String: JSONValue] = ["objectID": .string(object.id.uuidString)]
        if let note = edit.note { result["note"] = .string(note) }
        let changed = Set(edit.created.isEmpty ? [key.id] : edit.created)
        result["shapeKeys"] = .array(after.objects.values.flatMap { item in
            (item.kind.meshData?.shapeKeys ?? []).filter { changed.contains($0.id) }.map { Self.describe($0, on: item) }
        })
        if order == .remove { result["removed"] = .string(key.name) }
        return .json(.object(result))
    }

    /// Where a key should work: a group, a round area that becomes a group, or everywhere.
    private func area(_ args: [String: JSONValue], _ object: SceneObject, _ mesh: MeshHandle) throws -> ShapeKeyLimit {
        let groups = object.kind.meshData?.vertexGroups ?? [], inverted = args["inverted"]?.boolValue ?? false
        if args["on"]?.boolValue == false {
            guard args["group"] == nil, args["center"] == nil, args["radius"] == nil, args["inverted"] == nil else { throw problem("limit with on false takes the area away. Leave the other settings out.") }
            return .everywhere
        }
        if let name = args["group"]?.stringValue {
            guard args["center"] == nil, args["radius"] == nil else { throw problem("Give group, or center with radius, not both.") }
            let found = groups.first { $0.id.uuidString == name.uppercased() } ?? groups.first { $0.name == name } ?? groups.first { $0.name.lowercased() == name.lowercased() }
            guard let found else {
                throw problem("‘\(object.name)’ has no vertex group ‘\(name)’.", groups.isEmpty ? "Make one with group_edit, or give center and radius." : "Choose one of \(groups.map(\.name).joined(separator: ", ")).")
            }
            return .group(found.id, inverted: inverted)
        }
        guard let center = args["center"]?.vec3Value, let radius = args["radius"]?.doubleValue, radius > 0 else {
            throw problem("limit needs group, or center and radius.", "Set on to false to let the key work everywhere again.")
        }
        // Full in the inner half, then a soft edge.
        var weights = [UInt64: Float]()
        for v in mesh.vertices {
            let t = min(1, (1 - simd_distance(SIMD3(pgVec3d: v.position), center) / radius) * 2)
            if t > 0 { weights[v.id] = Float(t * t * (3 - 2 * t)) }
        }
        guard !weights.isEmpty else { throw problem("No points lie within \(radius) of the center.", "Move the center onto the mesh or use a larger radius.") }
        return .points(weights, fade: 0, inverted: inverted)
    }

    private func steps(_ args: [String: JSONValue], _ key: ShapeKey, _ object: SceneObject, _ mesh: MeshHandle) throws -> [UInt64: SIMD3<Double>] {
        if let points = args["points"]?.objectValue {
            guard args["center"] == nil, args["radius"] == nil, args["offset"] == nil else { throw problem("Give points, or center with radius and offset, not both.") }
            var result = [UInt64: SIMD3<Double>]()
            for (name, value) in points {
                guard let id = UInt64(name), let step = value.vec3Value, step.isFinite else { throw problem("‘\(name)’ needs a vertex ID and three numbers.") }
                result[id] = step
            }
            return result
        }
        guard let center = args["center"]?.vec3Value, let offset = args["offset"]?.vec3Value, let radius = args["radius"]?.doubleValue, radius > 0 else {
            throw problem("move_points needs points, or center, radius and offset.")
        }
        // Distances are measured on the shape as the key shows it, so that several moves build on each other.
        let shape = (object.kind.meshData?.shownShapeKeys(whole: key.id) ?? []).fullShape(key.id)
        var result = [UInt64: SIMD3<Double>]()
        for v in mesh.vertices {
            let far = simd_distance(SIMD3(pgVec3d: v.position) + (shape[v.id] ?? .zero), center) / radius
            if far < 1 { result[v.id] = offset * pow(1 - far * far, 2) }
        }
        guard !result.isEmpty else { throw problem("No points lie within \(radius) of the center.", "Move the center onto the mesh or use a larger radius.") }
        return result
    }

    static func describe(_ key: ShapeKey, on object: SceneObject) -> JSONValue {
        var result: [String: JSONValue] = ["id": .string(key.id.uuidString), "name": .string(key.name), "object": .string(object.name),
            "weight": .double(key.weight), "minimum": .double(key.range.lowerBound), "maximum": .double(key.range.upperBound),
            "deltaCount": .int(Int64(key.vertexDeltas.count))]
        if key.isMuted { result["muted"] = .bool(true) }
        if key.isSolo { result["solo"] = .bool(true) }
        if let basis = key.basis, let name = object.kind.meshData?.shapeKeys.key(basis)?.name { result["builtOn"] = .string(name) }
        if let area = key.area, let group = object.kind.meshData?.vertexGroups.first(where: { $0.id == area.group }) {
            result["area"] = .object(["group": .string(group.name), "inverted": .bool(area.inverted), "vertexCount": .int(Int64(group.weights.count))])
        }
        return .object(result)
    }

    static func describe(_ control: FaceControl, on object: SceneObject) -> JSONValue {
        let keys = object.kind.meshData?.shapeKeys ?? []
        return .object(["id": .string(control.id.uuidString), "name": .string(control.name),
            "x": .double(control.value.x), "y": .double(control.value.y), "position": .from(control.position),
            "moves": .array(control.links.map { link in
                .object(["shapeKey": .string(keys.key(link.shapeKeyID)?.name ?? ""), "direction": .string(link.direction.rawValue), "amount": .double(link.amount)])
            })])
    }

    private func editSlider(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let args = args.filter { !$0.value.isNull }
        let action = try requireString("action", in: args)
        let uses: [String: Set<String>] = ["add": ["shapeKeys"], "glance": ["slider", "x", "y", "clip", "frame"], "move": ["slider", "x", "y", "clip", "frame", "keyOnly"], "rename": ["slider", "name"],
                                           "place": ["slider", "position"], "remove": ["slider"], "blink": ["on"]]
        guard let settings = uses[action] else { throw problem("There is no action “\(action)”.", "Use add, move, glance, rename, place, remove or blink.") }
        try check(args, tool: "face_slider_edit", action: action, uses: settings.union(["object", "action"]))
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        guard let data = object.kind.meshData else { throw problem("‘\(object.name)’ is not a mesh.") }
        var controls = data.faceControls
        if action == "add" {
            let keys = try args["shapeKeys"]?.arrayValue?.map { try key($0.stringValue ?? "", on: object).id } ?? data.shapeKeys.map(\.id)
            guard !keys.isEmpty else { throw problem("‘\(object.name)’ has no shape keys yet.", "Make some with shape_key_add.") }
            let added = data.suggestedFaceControls(for: keys, mesh: mesh)
            guard !added.isEmpty else { throw problem("These shape keys already have sliders.", "Move them with the action move.") }
            _ = try await run(.setFaceControls(objectID: object.id, controls: controls + added, label: "Add Face Sliders"), "Add Face Sliders", from: snapshot)
            return .json(.object(["objectID": .string(object.id.uuidString), "sliders": .array(added.map { Self.describe($0, on: object) })]))
        }
        if action == "blink" {
            guard let on = args["on"]?.boolValue else { throw problem("blink needs on, true or false.") }
            guard !on || !data.blinkKeys.isEmpty else {
                throw problem("‘\(object.name)’ has no shape key that closes the eyes.", "Make one with shape_key_add and put blink in its name, such as eyeBlinkLeft.")
            }
            _ = try await run(try snapshot.blinkingCommand(on, for: object.id), on ? "Blink by Itself" : "Stop Blinking", from: snapshot)
            return .json(.object(["objectID": .string(object.id.uuidString), "blinksByItself": .bool(on)]))
        }
        let name = try requireString("slider", in: args)
        guard let i = controls.firstIndex(where: { $0.id.uuidString.lowercased() == name.lowercased() }) ?? controls.firstIndex(where: { $0.name == name })
                ?? controls.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) else {
            throw problem("‘\(object.name)’ has no face slider ‘\(name)’.",
                          controls.isEmpty ? "Add sliders with the action add." : "Choose one of \(controls.map(\.name).joined(separator: ", ")).")
        }
        let id = controls[i].id
        var glanceFrames: [JSONValue]?
        var keyed: FaceControl?
        let command: DocumentCommand
        switch action {
        case "glance":
            guard let raw = args["frame"]?.intValue, let frame = Int(exactly: raw),
                  let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue else {
                throw problem("Give a frame, x and y for this glance.")
            }
            let clip = try resolveClip(try requireString("clip", in: args), in: snapshot)
            let points = try snapshot.faceGlance(id, of: object.id, to: [x, y], clipID: clip.id, frame: frame)
            var copy = snapshot
            for p in points {
                let edit = try copy.movingFaceControl(id, of: object.id, to: p.value,
                    key: (clip.id, clip.tick(atFrame: p.frame)), keyOnly: true)
                guard case .setPropertyAnimation(let next) = edit else { throw problem("Could not key the glance.") }
                copy.propertyAnimation = next
            }
            command = .setPropertyAnimation(copy.propertyAnimation)
            glanceFrames = points.map { .int(Int64($0.frame)) }
            keyed = controls[i]
            keyed?.value = [x, y]
        case "move":
            guard args["x"] != nil || args["y"] != nil else { throw problem("move needs x, y or both.") }
            guard (args["clip"] == nil) == (args["frame"] == nil) else { throw problem("Give clip and frame together to write a keyframe.") }
            var moment: (clip: ClipID, tick: Int64)?, now = controls[i].value
            if let frame = args["frame"]?.intValue {
                let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
                let tick = clip.tick(atFrame: Int(clamping: frame))
                moment = (clip.id, tick)
                // An axis that is left out keeps the place it has at that frame.
                now = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: clip.id, tick: tick).pose.value(of: controls[i], on: object.id)
            }
            let knob = SIMD2(args["x"]?.doubleValue ?? now.x, args["y"]?.doubleValue ?? now.y), reach = controls[i].reach
            guard reach.x.contains(knob.x), reach.y.contains(knob.y) else {
                throw problem("‘\(controls[i].name)’ moves from \(reach.x.lowerBound) to \(reach.x.upperBound) on x and from \(reach.y.lowerBound) to \(reach.y.upperBound) on y.")
            }
            guard args["keyOnly"] == nil || args["keyOnly"]?.boolValue != nil else { throw problem("keyOnly must be true or false.") }
            let keyOnly = args["keyOnly"]?.boolValue == true
            if keyOnly {
                keyed = controls[i]
                keyed?.value = knob
            }
            command = try snapshot.movingFaceControl(id, of: object.id, to: knob, key: moment, keyOnly: keyOnly)
        case "rename":
            controls[i].name = try requireString("name", in: args)
            command = .setFaceControls(objectID: object.id, controls: controls, label: "Rename Face Slider")
        case "place":
            guard let place = args["position"]?.vec3Value, place.isFinite else { throw problem("place needs position, three numbers.") }
            controls[i].position = place
            command = .setFaceControls(objectID: object.id, controls: controls, label: "Place Face Slider")
        default:
            let gone = controls.remove(at: i)
            _ = try await run(.setFaceControls(objectID: object.id, controls: controls, label: "Remove Face Slider"), "Remove Face Slider", from: snapshot)
            return .json(.object(["objectID": .string(object.id.uuidString), "removed": .string(gone.name)]))
        }
        let after = try await run(command, "Edit Face Slider", from: snapshot)
        let shown = after.objects[object.id]?.kind.meshData?.faceControls.first { $0.id == id }
        if let keyed, let shown {
            var response: [String: JSONValue] = ["objectID": .string(object.id.uuidString),
                "sliders": .array([Self.describe(shown, on: object)]),
                "keyed": Self.describe(keyed, on: object), "frame": args["frame"] ?? .null]
            if let glanceFrames { response["frames"] = .array(glanceFrames) }
            return .json(.object(response))
        }
        return .json(.object(["objectID": .string(object.id.uuidString), "sliders": .array(shown.map { [Self.describe($0, on: object)] } ?? [])]))
    }
}
