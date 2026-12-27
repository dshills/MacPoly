import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation

/// Tools for vertex groups, for limiting modifiers to part of a mesh, and for the modifiers that came with them.
extension MCPToolRegistry {
    private static let areaKeys = ["axis", "from", "to", "near", "full", "end", "image", "uvLayer"]

    private static var areaProperties: [String: JSONValue] {
        typealias S = MCPSchemaBuilder
        return [
            "axis": S.string("height: the object axis that points up (default y).", enumValues: ["x", "y", "z"]),
            "from": S.number("height: meters in object space where the area begins."),
            "to": S.number("height: meters where the area is full."),
            "near": S.string("near: name or UUID of the object to measure the distance from."),
            "full": S.number("near: the area is full within this distance in meters (default 0.2)."),
            "end": S.number("near: the area ends at this distance in meters (default 1)."),
            "image": S.string("picture: name or UUID of a picture in the project. Bright parts are inside."),
            "uvLayer": S.integer("picture: UV map ID. Omit for the main map.")
        ]
    }

    static let modifierAreaSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let ids = { (text: String) in S.array(items: .object(["type": .string("integer")]), description: text) }
        let names = { (text: String) in S.array(items: .object(["type": .string("string")]), description: text) }
        return [
            MCPToolSchema(name: "modifier_shape",
                description: "Add picture relief, waves, a bend between two objects, build up, follow, body from edges, a projected picture, hide part or triangulate, or change one that is there.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "kind": S.string("What to add. With 'modifier', the kind it already has.", enumValues: ModifierRequest.kinds),
                    "modifier": S.string("Name or UUID of an existing modifier to change instead of adding one."),
                    "settings": .object(["type": .string("object"), "description": .string("""
                        Settings by kind, in meters, degrees and seconds. relief: image, height, level 0-1, direction outward/x/y/z, repeats, uvLayer. \
                        waves: shape rows/rings, height, length, speed, shift, angle, fade, up, center. span: from, to, axis, leaving, arriving (+X, -X, +Y...), bend, sag, roll, stretch. \
                        build: order rise/scatter/asMade, axis, reversed, wholeParts, seed, seconds (0 uses progress), start, progress 0-1. \
                        follow: targetObject, manner surface/cage/object, strength, reach, smoothing. body: radius, detail, smoothing. \
                        project: source, width, aspect, roll, uvLayer. hide and triangulate have none. Objects and pictures are given by UUID.
                        """)])
                ], required: ["object", "kind"])),
            MCPToolSchema(name: "modifier_limit",
                description: "Limit a modifier to part of the mesh by a vertex group, bone, sculpt mask, height, distance or picture, and choose where it is shown.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "modifier": S.string("Name or UUID of the modifier."),
                    "area": S.string("Where it works. Omit to leave that as it is.", enumValues: ["whole", "group", "bone", "mask", "height", "near", "picture"]),
                    "group": S.string("group: name or UUID of the vertex group."),
                    "bone": S.string("bone: name or UUID of a bone that moves this mesh."),
                    "inverted": S.boolean("Work everywhere outside the area instead (default false)."),
                    "hiddenIn": S.array(items: S.string("Place.", enumValues: ["canvas", "editMode", "finalRender"]), description: "Places that leave the modifier out. An empty list shows it everywhere.")
                ].merging(areaProperties) { a, _ in a }, required: ["object", "modifier"])),
            MCPToolSchema(name: "modifier_copy",
                description: "Copy modifiers from one mesh object to others in one undo step. Reports what could not come along.",
                inputSchema: S.object(properties: [
                    "from": S.string("Object that has the modifiers."),
                    "to": names("Objects that receive them, by name or UUID."),
                    "modifiers": names("Names or UUIDs of the modifiers to copy. Omit for all of them."),
                    "replace": S.boolean("Remove the modifiers that the other objects have (default false).")
                ], required: ["from", "to"])),
            MCPToolSchema(name: "group_edit",
                description: "List, make, fill, soften, rename or remove the vertex groups of a mesh. A group is a named area with a weight for each vertex.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("assign gives vertexIDs a weight and makes the group if needed. fill measures the area by height, near or picture. soften gives it a soft edge.",
                                       enumValues: ["list", "assign", "fill", "soften", "rename", "remove"]),
                    "group": S.string("Name or UUID of the group."),
                    "name": S.string("rename: the new name."),
                    "vertexIDs": ids("assign: the vertices. Without IDs the current selection is used."),
                    "weight": S.number("assign: from 0 to 1 (default 1). 0 takes vertices out."),
                    "width": S.number("soften: how far the edge fades out, in the object's space. Leave out for a fitting width. Repeat to widen it."),
                    "area": S.string("fill: what to measure.", enumValues: ["height", "near", "picture"])
                ].merging(areaProperties) { a, _ in a }, required: ["object", "action"]))
        ]
    }()

    private func wrong(_ message: String, _ help: String? = nil) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENT", message: message, suggestedAction: help) }

    func handleModifierAreas(_ name: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        do {
            switch name {
            case "modifier_shape": return try await shape(args, snapshot)
            case "modifier_limit": return try await limit(args, snapshot)
            case "modifier_copy": return try await copy(args, snapshot)
            case "group_edit": return try await editGroups(args, snapshot)
            default: throw wrong("Unknown tool '\(name)'.")
            }
        } catch let error as AutomationError { throw wrong(error.localizedDescription) }
    }

    private func store(_ command: DocumentCommand, _ label: String, _ snapshot: DocumentSnapshot) async throws -> DocumentSnapshot {
        try await host.applyCommand(.batch(commands: [.requireRevision(documentID: snapshot.documentID, revision: snapshot.revision), command], label: label), label: label).snapshot
    }

    private func modifier(_ text: String, on object: SceneObject) throws -> ModifierSpec {
        let all = object.kind.meshData?.modifiers ?? []
        if let found = all.first(where: { $0.id == ModifierID(uuidString: text) }) { return found }
        let named = all.filter { $0.name == text }
        if named.count == 1 { return named[0] }
        guard named.isEmpty else { throw wrong("\(named.count) modifiers are named '\(text)'.", "Use the UUID of one: \(named.map(\.id.uuidString).joined(separator: ", ")).") }
        throw wrong("'\(object.name)' has no modifier '\(text)'.", all.isEmpty ? "Add one with modifier_add or modifier_shape." : "It has \(all.map(\.name).joined(separator: ", ")).")
    }

    private func group(_ text: String, in data: MeshObjectData) throws -> VertexGroup {
        if let found = try data.vertexGroups.first(where: { $0.id == VertexGroupID(uuidString: text) }) ?? oneNamed(text, "vertex groups", in: data.vertexGroups, name: \.name, id: \.id.uuidString) { return found }
        throw wrong("There is no vertex group '\(text)'.", data.vertexGroups.isEmpty ? "Make one with group_edit." : "The groups are \(data.vertexGroups.map(\.name).joined(separator: ", ")).")
    }

    private func number(_ key: String, _ args: [String: JSONValue], _ standard: Double? = nil) throws -> Double {
        guard let given = args[key] else {
            if let standard { return standard }
            throw wrong("Set '\(key)' to a number.")
        }
        guard let value = given.doubleValue, value.isFinite else { throw wrong("'\(key)' must be a number.") }
        return value
    }

    private func measured(_ area: String, _ args: [String: JSONValue], _ snapshot: DocumentSnapshot) throws -> ModifierReach.Source {
        switch area {
        case "height":
            guard let axis = Axis3D(rawValue: args["axis"]?.stringValue ?? "y") else { throw wrong("'axis' must be x, y or z.") }
            return .height(.init(axis: axis, from: try number("from", args), to: try number("to", args)))
        case "near":
            return .near(.init(object: try resolveObject(try requireString("near", in: args), in: snapshot).id, full: try number("full", args, 0.2), end: try number("end", args, 1)))
        case "picture":
            let text = try requireString("image", in: args)
            guard let image = try ImageID(uuidString: text).flatMap({ snapshot.images[$0] }) ?? oneNamed(text, "images", in: Array(snapshot.images.values), name: \.name, id: \.id.uuidString) else {
                throw wrong("There is no picture '\(text)' in the project.")
            }
            let layer = try args["uvLayer"].map { value -> UInt32 in
                guard let number = value.intValue.flatMap(UInt32.init(exactly:)) else { throw wrong("'uvLayer' must be the ID of a UV map.") }
                return number
            }
            return .picture(.init(image: image.id, uvLayer: layer))
        default: throw wrong("'area' must be height, near or picture.")
        }
    }

    private func report(_ modifier: ModifierSpec, _ object: SceneObject) -> MCPToolCallResult {
        .json(.object(["objectID": .string(object.id.uuidString), "modifierID": .string(modifier.id.uuidString), "name": .string(modifier.name),
                       "limited": .bool(modifier.reach != nil), "inverted": .bool(modifier.reach?.inverted ?? false)]))
    }

    private func shape(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let kind = try requireString("kind", in: args), given = args["settings"] ?? .object([:])
        guard case .object = given else { throw wrong("'settings' must be an object.") }
        let old = try args["modifier"].map { value -> ModifierSpec in
            guard let text = value.stringValue else { throw wrong("'modifier' must be a name or UUID.") }
            return try modifier(text, on: object)
        }
        var settings = given.objectValue ?? [:]
        if let old {
            guard let before = ModifierRequest.settings(of: old.kind), before.kind == kind else { throw wrong("'\(old.name)' is not a \(kind) modifier. Remove it and add the other kind.") }
            var kept = try JSONDecoder().decode(JSONValue.self, from: before.settings).objectValue ?? [:]
            // Another object to follow needs a fit of its own.
            if let target = settings["targetObject"], target != kept["targetObject"] { kept["fit"] = nil }
            settings = kept.merging(settings) { $1 }
        }
        let made = try ModifierRequest.make(kind, settings: JSONEncoder().encode(JSONValue.object(settings))) { text in
            guard let id = ObjectID(uuidString: text), id != object.id, snapshot.objects[id] != nil else { throw AutomationError("'\(text)' must be the UUID of another object.") }
            return id
        }.fittingFollow(host: object.id, in: snapshot)
        var next = old ?? ModifierSpec(kind: made)
        next.kind = made
        _ = try await store(old == nil ? .addModifier(objectID: object.id, modifier: next) : .updateModifier(objectID: object.id, modifier: next),
                            old == nil ? "Add \(next.name)" : "Change \(next.name)", snapshot)
        return report(next, object)
    }

    private func limit(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let (object, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        guard let data = object.kind.meshData else { throw wrong("'\(object.name)' is not a mesh.") }
        var next = try modifier(try requireString("modifier", in: args), on: object)
        if let given = args["area"] {
            switch given.stringValue {
            case "whole": next.reach = nil
            case "group": next.reach = .init(.group(try group(try requireString("group", in: args), in: data).id))
            case "bone":
                let text = try requireString("bone", in: args), rig = data.skinBinding.flatMap { snapshot.skeletons[$0.skeletonID] }
                let bones = rig?.joints ?? []
                guard let bone = try bones.first(where: { $0.id == JointID(uuidString: text) }) ?? oneNamed(text, "bones", in: bones, name: \.name, id: \.id.uuidString) else { throw wrong("No bone '\(text)' moves '\(object.name)'.") }
                next.reach = .init(.bone(bone.id))
            case "mask": next.reach = .init(.mask)
            case let area?: next.reach = .init(try measured(area, args, snapshot))
            case nil: throw wrong("'area' must be a word.")
            }
        }
        if let given = args["inverted"] {
            guard let value = given.boolValue else { throw wrong("'inverted' must be true or false.") }
            guard next.reach != nil else { throw wrong("Set 'area' before 'inverted'.") }
            next.reach?.inverted = value
        }
        if let given = args["hiddenIn"] {
            let places: [String: ModifierPlaces] = ["canvas": .canvas, "editMode": .editMode, "finalRender": .finalRender]
            guard let list = given.arrayValue, case let read = list.compactMap({ $0.stringValue.flatMap { places[$0] } }), read.count == list.count else {
                throw wrong("'hiddenIn' lists canvas, editMode or finalRender.")
            }
            let hidden = read.reduce(into: ModifierPlaces()) { $0.formUnion($1) }
            next.hiddenIn = hidden.isEmpty ? nil : hidden
        }
        _ = try await store(.updateModifier(objectID: object.id, modifier: next), "Limit \(next.name)", snapshot)
        return report(next, object)
    }

    private func copy(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        func list(_ key: String) throws -> [String]? {
            guard let given = args[key] else { return nil }
            guard let all = given.arrayValue, case let read = all.compactMap(\.stringValue), read.count == all.count, !read.isEmpty else { throw wrong("'\(key)' must list names or UUIDs.") }
            return read
        }
        let source = try resolveObject(try requireString("from", in: args), in: snapshot)
        guard let to = try list("to") else { throw wrong("List the objects in 'to'.") }
        let targets = try to.map { try resolveObject($0, in: snapshot).id }
        let wanted = try list("modifiers").map { Set(try $0.map { try modifier($0, on: source).id }) }
        let plan = try ModifierCopy(from: source.id, modifiers: wanted, to: targets, replacing: args["replace"]?.boolValue ?? false, in: snapshot)
        guard let command = plan.command else { throw wrong(plan.notes.isEmpty ? "There is no other object to copy to." : plan.notes.joined(separator: " ")) }
        _ = try await store(command, "Copy Modifiers", snapshot)
        return .json(.object(["changedObjectIDs": .array(plan.changed.map { .string($0.uuidString) }), "notes": .array(plan.notes.map { .string($0) })]))
    }

    private func editGroups(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        guard let data = object.kind.meshData else { throw wrong("'\(object.name)' is not a mesh.") }
        var groups = data.vertexGroups, commands = [DocumentCommand](), label = "Edit Vertex Groups"
        /// The place of the named group, which is made when it does not exist yet.
        func place() throws -> Int {
            let text = try requireString("group", in: args)
            if let found = try? group(text, in: data) { return groups.firstIndex { $0.id == found.id }! }
            groups.append(VertexGroup(name: text))
            return groups.count - 1
        }
        switch try requireString("action", in: args) {
        case "list": break
        case "assign":
            let weight = try number("weight", args, 1)
            guard (0...1).contains(weight) else { throw wrong("'weight' goes from 0 to 1.") }
            var ids = [UInt64]()
            if let given = args["vertexIDs"] {
                guard let list = given.arrayValue, case let read = list.compactMap(\.uint64Value), read.count == list.count else { throw wrong("'vertexIDs' must be a list of whole numbers.") }
                ids = read
            } else {
                let current = await host.readSelection()
                if current.mode == .edit, current.selectedObjectIDs.contains(object.id) { ids = Array(current.components(for: object.id).vertices) }
            }
            guard !ids.isEmpty else { throw wrong("Give 'vertexIDs', or select points in Edit mode first.") }
            if let missing = ids.first(where: { mesh.findVertex(id: $0) == nil }) { throw wrong("Vertex \(missing) is not on '\(object.name)'.") }
            let i = try place()
            var weights = Dictionary(uniqueKeysWithValues: zip(groups[i].weights.ids, groups[i].weights.values))
            for id in ids { weights[id] = Float(weight) }
            groups[i].weights = VertexWeights(weights)
            label = "Assign to Group"
        case "fill":
            let source = try measured(try requireString("area", in: args), args, snapshot), i = try place()
            groups[i].weights = try ModifierAreaPreview.measure(source, on: object.id, snapshot: snapshot)
            label = "Fill Group"
        case "soften":
            let found = try group(try requireString("group", in: args), in: data), i = groups.firstIndex { $0.id == found.id }!
            guard !found.weights.isEmpty else { throw wrong("'\(found.name)' is empty.", "Give it vertices with assign or fill first.") }
            if args["width"] == nil { groups[i].weights = found.weights.softer(on: mesh) } else {
                let width = try number("width", args)
                guard width > 0 else { throw wrong("'width' has to be above 0.") }
                groups[i].weights = found.weights.softened(by: width, on: mesh)
            }
            label = "Soften Group"
        case "rename":
            let found = try group(try requireString("group", in: args), in: data), name = try requireString("name", in: args)
            groups[groups.firstIndex { $0.id == found.id }!].name = name
            label = "Rename Group"
        case "remove":
            let found = try group(try requireString("group", in: args), in: data)
            groups.removeAll { $0.id == found.id }
            // Modifiers and shape keys that it limited work on the whole mesh again.
            if let keys = data.shapeKeys(leaving: found.id) { commands.append(.setShapeKeys(objectID: object.id, keys: keys, label: "Remove Group")) }
            for var used in data.modifiers where used.reach?.source == .group(found.id) {
                used.reach = nil
                commands.append(.updateModifier(objectID: object.id, modifier: used))
            }
            label = "Remove Group"
        default: throw wrong("'action' must be list, assign, fill, soften, rename or remove.")
        }
        if groups != data.vertexGroups {
            commands.append(.setVertexGroups(objectID: object.id, groups: groups, label: label))
            _ = try await store(.batch(commands: commands, label: label), label, snapshot)
        }
        return .json(.object(["objectID": .string(object.id.uuidString), "groups": .array(groups.map { group in
            .object(["groupID": .string(group.id.uuidString), "name": .string(group.name), "vertexCount": .int(Int64(group.weights.ids.count)),
                     "strongest": .double(Double(group.weights.values.max() ?? 0))])
        })]))
    }
}
