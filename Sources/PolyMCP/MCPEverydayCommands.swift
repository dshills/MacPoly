import Foundation
import os
import PolyCore
import PolyEvaluation
import simd

extension MCPToolRegistry {
    static let everydaySchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [MCPToolSchema(name: "visibility_change",
            description: "Hide, reveal or isolate objects or parts of one mesh, to work without clutter. Hidden objects still render, and hidden parts stay in renders and exports. One undo step.",
            inputSchema: S.object(properties: [
                "action": S.string("What to do. 'isolate' shows only the given objects, 'endIsolation' shows everything again.",
                                   enumValues: ["hide", "hideOthers", "reveal", "isolate", "endIsolation"]),
                "objects": S.array(items: S.string("Object name or UUID."), description: "Objects to act on. Default: the current selection. Not used by 'reveal' for objects, which reveals all, or by 'endIsolation'."),
                "domain": S.string("Act on mesh parts of this kind. Needs exactly one mesh object.", enumValues: ComponentDomain.allCases.map(\.rawValue)),
                "ids": S.array(items: S.integer("Component ID."), description: "Parts to hide, or to keep with 'hideOthers'. Hiding a vertex or edge hides every face that uses it.")
            ], required: ["action"])),
        MCPToolSchema(name: "clipboard_use",
            description: "Copy, cut or paste objects with children, materials, modifiers, rigs and motion, also from one open project to another. Leaves the person's own clipboard alone.",
            inputSchema: S.object(properties: [
                "action": S.string("What to do.", enumValues: ["copy", "cut", "paste"]),
                "objects": S.array(items: S.string("Object name or UUID."), description: "Copy and cut: the objects. Default: the current selection."),
                "offset": S.array(items: S.number("Meters."), description: "Paste: how far to move the copy, as x, y and z. Default: none.")
            ], required: ["action"])),
        MCPToolSchema(name: "objects_join",
            description: "Join several mesh objects into one mesh, as Join Selected Meshes does. Every part keeps its place and materials. The first object keeps its name, pivot and modifiers, and the others are gone. Touching parts are not fused; mesh_boolean does that. One undo step.",
            inputSchema: S.object(properties: [
                "objects": S.array(items: S.string("Object name or UUID."), description: "Two or more mesh objects. The others go into the first one."),
                "newName": S.string("Name for the joined object. Default: the name of the first one.")
            ], required: ["objects"])),
        MCPToolSchema(name: "action_adjust",
            description: "Read or change the values of the newest Add, Duplicate or mesh tool within its own undo step, or repeat it for the current selection.",
            inputSchema: S.object(properties: [
                "action": S.string("What to do. 'read' lists the values that can be changed.", enumValues: ["read", "change", "repeat"]),
                "values": .object(["type": .string("object"), "description": .string("Change: new values by name, as numbers in meters and degrees. Use true or false for switches.")])
            ], required: ["action"])),
        MCPToolSchema(name: "history_go",
            description: "List the undo steps of the open project, or go back or forward to any of them. Later steps stay until something new is changed.",
            inputSchema: S.object(properties: [
                "step": S.integer("How many steps to keep. 0 is the project as it was opened. Leave out to only list the steps.")
            ], required: [])),
        MCPToolSchema(name: "selection_transform",
            description: "Move, turn or resize the selected objects or mesh parts along chosen directions and around a chosen point, as one undo step.",
            inputSchema: S.object(properties: [
                "action": S.string("What to do.", enumValues: ["move", "turn", "resize"]),
                "amount": S.array(items: S.number("One value."), description: "Along the three directions. Move: meters. Turn: degrees for one direction, zero for the others. Resize: factors, 1 keeps the size."),
                "directions": S.string("Which directions X, Y and Z follow. Default: world.", enumValues: Self.directionNames.map(\.0)),
                "around": S.string("The point that turn and resize work around. Default: middle.", enumValues: Self.pivotNames.map(\.0)),
                "anchor": S.array(items: S.number("Meters."), description: "Puts the anchor at this x, y and z first. Default: where it is."),
                "objects": S.array(items: S.string("Name or UUID."), description: "Whole objects to change. Default: the selection.")
            ], required: ["action", "amount"])),
        MCPToolSchema(name: "selection_region",
            description: "Select objects or mesh parts inside an outline drawn on the active camera's picture, like the lasso. Covered parts stay out by default.",
            inputSchema: S.object(properties: [
                "outline": S.array(items: S.array(items: S.number("From 0 to 1."), description: "x from the left and y from the top."), description: "At least three points."),
                "combine": S.string("What happens to the selection. Default: replace.", enumValues: ["replace", "add", "subtract"]),
                "object": S.string("Mesh object whose parts to select, by name or UUID. Leave out to select whole objects."),
                "domain": S.string("Which parts. Default: face.", enumValues: ["vertex", "edge", "face"]),
                "covered": S.boolean("Also select what other surfaces cover. Default: false.")
            ], required: ["outline"]))]
    }()

    func handleObjectsJoin(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot()
        guard let given = args["objects"]?.arrayValue, given.allSatisfy({ $0.stringValue != nil }) else {
            throw MCPToolError(code: "INVALID_ARGUMENTS", message: "'objects' has to be a list of names.")
        }
        var ids = [ObjectID]()
        for name in given.compactMap(\.stringValue) {
            let id = try resolveObject(name, in: scene).id
            if !ids.contains(id) { ids.append(id) }
        }
        guard ids.count > 1, let first = ids.first else { throw MCPToolError(code: "INVALID_ARGUMENTS", message: "Name at least two different objects to join.") }
        let names = ids.dropFirst().compactMap { scene.objects[$0]?.name }
        var command: DocumentCommand
        do {
            command = try MeshEditOperation.join(snapshot: scene, selection: SelectionState(selectedObjectIDs: ids, activeObjectID: first))
        } catch {
            let modified = ids.dropFirst().contains { scene.objects[$0]?.kind.meshData?.modifiers.isEmpty == false }
            throw MCPToolError(code: "JOIN_FAILED", message: "\(error.localizedDescription) Nothing was changed.",
                               suggestedAction: modified ? "modifier_apply_through applies the modifiers of an object." : nil)
        }
        if let name = args["newName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            command = .batch(commands: [command, .renameObject(objectID: first, newName: name)], label: "Join Meshes")
        }
        let (after, _, _) = try await host.applyCommand(command, label: "Join Meshes")
        guard let object = after.objects[first], let data = object.kind.meshData, let mesh = after.meshes[data.meshID] else {
            throw MCPToolError(code: "JOIN_FAILED", message: "The joined object could not be read back.")
        }
        return .json(.object(["objectID": .string(first.uuidString), "name": .string(object.name), "joined": .array(names.map { .string($0) }),
                              "faceCount": .int(Int64(mesh.faceCount)), "materialSlots": .int(Int64(data.materialSlots.count))]))
    }

    func handleActionAdjust(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        let action = try requireString("action", in: args)
        guard ["read", "change", "repeat"].contains(action) else { throw invalid("action must be read, change or repeat.") }
        let unknown = args.keys.filter { $0 != "action" && !($0 == "values" && action == "change") }.sorted()
        guard unknown.isEmpty else { throw invalid("Remove \(unknown.joined(separator: ", ")). Only 'change' takes values.") }
        func described(_ last: LastAction, canChange: Bool) -> MCPToolCallResult {
            .json(.object(["name": .string(last.label), "canChange": .bool(canChange), "canRepeat": .bool(last.canRepeat),
                "values": .array(last.fields.map { field in
                    var value: [String: JSONValue] = ["name": .string(field.id), "title": .string(field.title), "value": .double(field.value),
                                                      "minimum": .double(field.range.lowerBound), "maximum": .double(field.range.upperBound)]
                    if case .toggle = field.kind { value["value"] = .bool(field.value > 0.5) }
                    if case .choice(let names) = field.kind { value["choices"] = .array(names.map(JSONValue.string)) }
                    return .object(value)
                })]))
        }
        switch action {
        case "read":
            guard let last = await host.readLastAction() else {
                throw MCPToolError(code: "NOTHING_TO_ADJUST", message: "Add something, duplicate it or use a mesh tool in the app first.")
            }
            return described(last.action, canChange: last.canChange)
        case "change":
            guard let values = args["values"]?.objectValue, !values.isEmpty else { throw invalid("Give values, for example {\"width\": 0.1}. Use action 'read' for the names.") }
            let changes = try values.sorted { $0.key < $1.key }.map { name, value -> (String, Double) in
                guard let number = value.doubleValue ?? value.boolValue.map({ $0 ? 1 : 0 }) else { throw invalid("\(name) must be a number, or true or false.") }
                return (name, number)
            }
            return described(try await host.changeLastAction(changes), canChange: true)
        default:
            return described(try await host.repeatLastAction(), canChange: true)
        }
    }

    func handleHistoryGo(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        let unknown = args.keys.filter { $0 != "step" }.sorted()
        guard unknown.isEmpty else { throw invalid("Remove \(unknown.joined(separator: ", ")). Use only step.") }
        var steps = await host.readHistorySteps()
        if let raw = args["step"] {
            let total = steps.undo.count + steps.redo.count
            guard let value = raw.doubleValue, let step = Int(exactly: value), (0...total).contains(step) else { throw invalid("step must be a whole number from 0 to \(total).") }
            try await host.goToHistory(step: step)
            steps = await host.readHistorySteps()
        }
        return .json(.object(["currentStep": .int(Int64(steps.undo.count)), "steps": .array((steps.undo + steps.redo).map(JSONValue.string))]))
    }

    private static let directionNames: [(String, TransformSpace)] = [
        ("world", .world), ("object", .local), ("parent", .parent), ("surface", .normal), ("anchor", .cursor)]
    private static let pivotNames: [(String, PivotMode)] = [
        ("middle", .median), ("box", .bounds), ("each", .individualOrigins), ("last", .activeElement), ("anchor", .cursor3D)]

    private func numbers(_ raw: JSONValue, _ name: String, count: Int) throws -> [Double] {
        guard let list = raw.arrayValue, list.count == count, case let values = list.compactMap(\.doubleValue), values.count == count,
              values.allSatisfy(\.isFinite) else {
            throw MCPToolError(code: "INVALID_ARGUMENTS", message: "\(name) must be \(count) numbers.")
        }
        return values
    }

    private func refuseUnknown(_ args: [String: JSONValue], _ known: [String]) throws {
        let unknown = args.keys.filter { !known.contains($0) }.sorted()
        guard unknown.isEmpty else {
            throw MCPToolError(code: "INVALID_ARGUMENTS", message: "Remove \(unknown.joined(separator: ", ")). Use \(known.joined(separator: ", ")).")
        }
    }

    private func choice<Value>(_ name: String, _ args: [String: JSONValue], _ options: [(String, Value)]) throws -> Value {
        guard let raw = args[name] else { return options[0].1 }
        guard let found = options.first(where: { $0.0 == raw.stringValue }) else {
            throw MCPToolError(code: "INVALID_ARGUMENTS", message: "\(name) must be one of: \(options.map(\.0).joined(separator: ", ")).")
        }
        return found.1
    }

    func handleSelectionTransform(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        try refuseUnknown(args, ["action", "amount", "directions", "around", "anchor", "objects"])
        let action = try requireString("action", in: args)
        guard ["move", "turn", "resize"].contains(action) else { throw invalid("action must be move, turn or resize.") }
        guard let raw = args["amount"] else { throw invalid("Give amount as three numbers.") }
        let values = try numbers(raw, "amount", count: 3), amount = SIMD3(values[0], values[1], values[2])
        let space = try choice("directions", args, Self.directionNames), pivot = try choice("around", args, Self.pivotNames)
        let snapshot = await host.readSnapshot()
        var selection = await host.readSelection()
        if let raw = args["anchor"] {
            let place = try numbers(raw, "anchor", count: 3)
            selection.cursor3D = SIMD3(place[0], place[1], place[2])
        }
        if let names = args["objects"] {
            guard let list = names.arrayValue, !list.isEmpty else { throw invalid("objects must list names or UUIDs.") }
            let ids = try list.map { item in
                guard let name = item.stringValue else { throw invalid("objects must list names or UUIDs.") }
                return try resolveObject(name, in: snapshot).id
            }
            selection = SelectionState(selectedObjectIDs: ids, activeObjectID: ids.last, cursor3D: selection.cursor3D)
        }
        guard let point = snapshot.transformPivot(pivot, selection: selection) else {
            throw MCPToolError(code: "NOTHING_SELECTED", message: "Select objects or mesh parts first, or give objects.")
        }
        let axes = snapshot.transformAxes(space, selection: selection), motion: MeshEditTransform.Motion
        switch action {
        case "move": motion = .move(axes * amount)
        case "turn":
            let used = (0..<3).filter { amount[$0] != 0 }
            guard used.count == 1 else { throw invalid("Turn around one direction at a time: give one angle and two zeros.") }
            motion = .rotate(degrees: amount[used[0]], axis: axes[used[0]])
        default:
            guard abs(amount.x) > 1e-6, abs(amount.y) > 1e-6, abs(amount.z) > 1e-6 else { throw invalid("Resize factors cannot be 0. Use 1 to keep a size.") }
            motion = .scale(amount)
        }
        let request = MeshEditTransform(motion, pivot: point, individualOrigins: pivot == .individualOrigins, basis: axes)
        let label = ["move": "Move", "turn": "Rotate", "resize": "Scale"][action]!
        let work = selection.mode == .edit ? try LastAction(.transform(request), label: label)
            : try LastAction(request, objects: selection.selectedObjectIDs, label: label)
        _ = try await host.applyCommand(work.command(in: snapshot, selection: selection, at: .first(of: snapshot)), label: label)
        if args["anchor"] != nil {
            var current = await host.readSelection()
            current.cursor3D = selection.cursor3D
            await host.setSelection(current)
        }
        return .json(.object(["changed": .array(selection.selectedObjectIDs.compactMap { id in
            snapshot.objects[id].map { .object(["objectID": .string(id.uuidString), "name": .string($0.name)]) }
        }), "around": .array([point.x, point.y, point.z].map(JSONValue.double))]))
    }

    func handleSelectionRegion(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        try refuseUnknown(args, ["outline", "combine", "object", "domain", "covered"])
        guard let list = args["outline"]?.arrayValue, list.count >= 3 else { throw invalid("outline needs at least three points, such as [[0.1, 0.1], [0.9, 0.1], [0.5, 0.9]].") }
        let combine = try choice("combine", args, SelectionCombine.allCases.map { ($0.rawValue, $0) })
        let domain = try choice("domain", args, [("face", ComponentDomain.face), ("vertex", .vertex), ("edge", .edge)])
        guard args["object"] != nil || args["domain"] == nil else { throw invalid("domain needs an object whose parts to select.") }
        if let covered = args["covered"], covered.boolValue == nil { throw invalid("covered must be true or false.") }
        let snapshot = await host.readSnapshot(), before = await host.readSelection()
        let camera = SceneEvaluator().evaluate(snapshot: snapshot).activeCamera
        let size = SIMD2(1000 * camera.aspectRatio, 1000)
        let region = ScreenRegion(outline: try list.map { let p = try numbers($0, "Each outline point", count: 2); return SIMD2(p[0], p[1]) * size })
        var object: ObjectID?
        if let raw = args["object"] {
            guard let name = raw.stringValue else { throw invalid("object must be a name or UUID.") }
            object = try resolveObject(name, in: snapshot).id
            guard snapshot.objects[object!]?.kind.meshData != nil else { throw invalid("\(name) has no mesh parts to select.") }
        }
        let found = try snapshot.parts(inside: region, viewProjection: camera.viewProjMatrix, viewport: size, eye: camera.position,
                                       object: object, domain: domain, covered: args["covered"]?.boolValue ?? false)
        var next = before
        if let object {
            if before.mode != .edit || before.domain != domain || !before.selectedObjectIDs.contains(object) {
                next = SelectionState(mode: .edit, domain: domain, selectedObjectIDs: [object], activeObjectID: object, cursor3D: before.cursor3D)
            }
            next.combine(components: found, combine)
        } else {
            if before.mode != .object { next = SelectionState(cursor3D: before.cursor3D) }
            next.combine(objects: found.map(\.object), combine)
        }
        next.cursorRotation = before.cursorRotation
        await host.setSelection(next)
        if let object {
            return .json(.object(["domain": .string(domain.rawValue), "selected": .array(next.components(for: object)[domain].sorted().map { .int(Int64($0)) })]))
        }
        return .json(.object(["selected": .array(next.selectedObjectIDs.compactMap { id in
            snapshot.objects[id].map { .object(["objectID": .string(id.uuidString), "name": .string($0.name)]) }
        })]))
    }

    /// One for all projects of this app, so that a copy from one can be pasted into another.
    private static let objectClip = OSAllocatedUnfairLock<ObjectClip?>(initialState: nil)

    func handleClipboardUse(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        let action = try requireString("action", in: args)
        guard ["copy", "cut", "paste"].contains(action) else { throw invalid("action must be copy, cut or paste.") }
        let known: Set = action == "paste" ? ["action", "offset"] : ["action", "objects"]
        let unknown = args.keys.filter { !known.contains($0) }.sorted()
        guard unknown.isEmpty else { throw invalid("Remove \(unknown.joined(separator: ", ")). For \(action), use \(known.sorted().joined(separator: " and ")).") }
        let snapshot = await host.readSnapshot()
        func listed(_ ids: [ObjectID], in scene: DocumentSnapshot) -> JSONValue {
            .array(ids.compactMap { id in scene.objects[id].map { .object(["objectID": .string(id.uuidString), "name": .string($0.name)]) } })
        }
        if action == "paste" {
            guard let clip = Self.objectClip.withLock({ $0 }) else { throw MCPToolError(code: "NOTHING_COPIED", message: "Copy objects with action 'copy' first.") }
            var offset = SIMD3<Double>.zero
            if let raw = args["offset"] {
                let values = try numbers(raw, "offset", count: 3)
                offset = SIMD3(values[0], values[1], values[2])
            }
            let paste = try snapshot.paste(clip, offset: offset)
            let after = try await host.applyCommand(paste.command, label: paste.command.undoLabel).snapshot
            return .json(.object(["pasted": listed(paste.objects, in: after), "notes": .array(paste.notes.map(JSONValue.string))]))
        }
        var ids = await host.readSelection().selectedObjectIDs
        if let list = args["objects"] {
            guard let values = list.arrayValue, !values.isEmpty else { throw invalid("objects must be a list of names or UUIDs.") }
            ids = try values.map {
                guard let key = $0.stringValue else { throw invalid("objects must be a list of names or UUIDs.") }
                return try resolveObject(key, in: snapshot).id
            }
        }
        let clip = try BoneAttachmentMotion.copy(ids, in: snapshot, at: .first(of: snapshot))
        if action == "cut" {
            let command = try snapshot.cutObjects(ids)
            _ = try await host.applyCommand(command, label: command.undoLabel)
        }
        Self.objectClip.withLock { $0 = clip }
        return .json(.object([action == "cut" ? "removed" : "copied": listed(clip.objects, in: snapshot)]))
    }

    func handleViewVisibility(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        let known: Set = ["action", "objects", "domain", "ids"]
        let unknown = args.keys.filter { !known.contains($0) }.sorted()
        guard unknown.isEmpty else { throw invalid("Unknown setting \(unknown.joined(separator: ", ")). Use action, objects, domain and ids.") }
        let snapshot = await host.readSnapshot(), current = await host.readSelection()
        let name = try requireString("action", in: args)
        let action: VisibilityAction
        switch name {
        case "hide": action = .hide
        case "hideOthers": action = .hideOthers
        case "reveal": action = .reveal
        case "isolate", "endIsolation": action = .isolate
        default: throw invalid("action must be hide, hideOthers, reveal, isolate or endIsolation.")
        }
        var ids: [ObjectID] = current.selectedObjectIDs
        if let list = args["objects"] {
            guard let values = list.arrayValue else { throw invalid("objects must be a list of names or UUIDs.") }
            ids = []
            for value in values {
                guard let key = value.stringValue else { throw invalid("objects must be a list of names or UUIDs.") }
                let id = try resolveObject(key, in: snapshot).id
                if !ids.contains(id) { ids.append(id) }
            }
        }
        if let raw = args["domain"] {
            guard let domain = raw.stringValue.flatMap(ComponentDomain.init) else { throw invalid("domain must be vertex, edge or face.") }
            guard action != .isolate else { throw invalid("Isolation works on whole objects. Use hideOthers to keep a part of a mesh.") }
            guard ids.count == 1, let object = ids.first else { throw invalid("Give exactly one mesh object.") }
            let (_, meshID, mesh) = try resolveMeshObject(object.uuidString, in: snapshot)
            var parts = MeshComponentSelection()
            if action != .reveal {
                guard let list = args["ids"]?.arrayValue, !list.isEmpty else { throw invalid("Give the ids of the parts.") }
                parts[domain] = Set(try list.map {
                    guard let id = $0.uint64Value, mesh.containsComponent(id, in: domain) else { throw invalid("\($0) is not a \(domain.rawValue) of this mesh.") }
                    return id
                })
            }
            var selection = SelectionState(mode: .edit, domain: domain, selectedObjectIDs: [object], activeObjectID: object)
            selection.setComponents(parts, for: object)
            guard case .batch(let commands, let label) = try snapshot.visibilityCommand(action, selection: selection),
                  case .replaceMesh(_, let edited, _, _)? = commands.first else { throw MCPToolError(message: "Nothing changed.") }
            guard await host.readSnapshot().meshes[meshID] == mesh else {
                throw MCPToolError(code: "MESH_CHANGED", message: "The mesh changed meanwhile. Inspect it and try again.")
            }
            // Leave the person's own selection alone, apart from the parts that are hidden now.
            _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: edited, label: label), label: label)
            return .json(.object(["objectID": .string(object.uuidString), "faceCount": .int(Int64(edited.faceCount)),
                                  "hiddenFaceCount": .int(Int64(edited.hiddenComponents(in: .face).count))]))
        }
        guard args["ids"] == nil else { throw invalid("Give a domain together with ids.") }
        if name == "endIsolation", snapshot.isolatedObjectIDs == nil { throw invalid("Nothing is isolated.") }
        let command: DocumentCommand
        if name == "isolate" {
            // Isolating again replaces the earlier choice here. Only the key and the menu item work as a switch.
            guard !ids.isEmpty else { throw invalid("Give the objects to isolate.") }
            let hidden = ids.filter { !snapshot.viewportVisibleIgnoringIsolation(objectID: $0) }
            guard hidden.isEmpty else { throw invalid("Reveal \(hidden.compactMap { snapshot.objects[$0]?.name }.joined(separator: ", ")) first.") }
            command = .setIsolation(Set(ids))
        } else {
            let whole = try snapshot.visibilityCommand(action, selection: SelectionState(selectedObjectIDs: ids, activeObjectID: ids.last))
            // The person may be editing something else, so their mode and selection stay.
            if case .batch(let commands, let label) = whole {
                command = .batch(commands: commands.filter { if case .selectObjects = $0 { false } else { true } }, label: label)
            } else { command = whole }
        }
        let after = try await host.applyCommand(command, label: command.undoLabel).snapshot
        var selection = await host.readSelection()
        let visible = Set(selection.selectedObjectIDs.filter { after.effectiveViewportVisible(objectID: $0) })
        if visible.count != selection.selectedObjectIDs.count {
            selection.prune(validObjectIDs: visible)
            await host.setSelection(selection)
        }
        let changed = after.objectOrder.filter { snapshot.effectiveViewportVisible(objectID: $0) != after.effectiveViewportVisible(objectID: $0) }
        return .json(.object([
            "changed": .array(changed.compactMap { id in
                after.objects[id].map { .object(["objectID": .string(id.uuidString), "name": .string($0.name),
                                                 "visible": .bool(after.effectiveViewportVisible(objectID: id))]) }
            }),
            "isolated": .bool(after.isolatedObjectIDs != nil)
        ]))
    }
}
