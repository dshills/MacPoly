import Foundation
import os
import PolyCore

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
            ], required: ["action"]))]
    }()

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
                guard let values = raw.arrayValue?.compactMap(\.doubleValue), values.count == 3 else { throw invalid("offset must be three numbers.") }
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
        let clip = try snapshot.copyObjects(ids)
        if action == "cut" {
            _ = try await host.applyCommand(.deleteObjects(objectIDs: ids, keepChildren: false), label: ids.count == 1 ? "Cut \(clip.names[0])" : "Cut \(ids.count) Objects")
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
