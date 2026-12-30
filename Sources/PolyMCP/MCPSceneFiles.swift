import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage

/// What the import window and the Recorded Motion section do, for agents.
extension MCPToolRegistry {
    static let sceneFileSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        return [
            MCPToolSchema(name: "inspect_blend",
                description: "Inspect a local Blender project. Returns its sourceSHA256, resources, editable controls and conversionLosses. Leaves the open scene unchanged. Embedded code stays inert and linked libraries stay closed.",
                inputSchema: S.object(properties: [
                    "path": S.string("Path to the local .blend file to inspect.")
                ], required: ["path"])),
            MCPToolSchema(name: "convert_blend",
                description: "Convert a local Blender project to a new .macpoly copy. Review conversionLosses with inspect_blend first. Returns the source inventory and leaves the open scene unchanged. Embedded code stays inert.",
                inputSchema: S.object(properties: [
                    "path": S.string("Path to the local .blend file."),
                    "destination": S.string("Path for a new .macpoly project. Existing files are refused."),
                    "acceptLosses": S.boolean("Accept reviewed conversion losses (default false). Required for library access."),
                    "libraryRoot": S.string("Optional authorized folder containing the project and direct linked Blender libraries. Omit to leave libraries closed.")
                ], required: ["path", "destination"])),
            MCPToolSchema(name: "import_scene",
                description: "Import one or more scene files of any supported kind (" + SceneImportPlan.extensions.map { "." + $0 }.joined(separator: ", ") + ") the way the app's import window does: " +
                    "characters, animation, moving points, cameras, lights and materials. All files join the scene in one undo step. An animated file sets the timeline when the scene had no animation. " +
                    "Use action inspect first to see in plain words what comes in, what changes or stays behind, and which versions (USD variants) a file offers. " +
                    "inspect also says when the scene has an earlier import of the file. With earlier set to replace, the changed file takes its place: shapes come from the file, while names, places, materials, modifiers, collision and motion stay as they are in the scene.",
                inputSchema: S.object(properties: [
                    "paths": S.array(items: S.string("Path to a file on disk."), description: "Files to read, at most 64."),
                    "action": S.string("Default import. inspect reads the files and changes nothing.", enumValues: ["import", "inspect"]),
                    "root": S.string("Folder that linked images and layers may be read from."),
                    "staticOnly": S.boolean("Leave out skeletons, shape keys and all motion (default false)."),
                    "alembicUnit": S.string("What one unit of an Alembic file is (default meters).", enumValues: LengthUnit.allCases.map(\.rawValue)),
                    "versions": .object(["type": .string("object"), "description": .string("Versions to use, by the id that inspect reports, such as {\"/Car{color}\": \"red\"}."), "additionalProperties": .object(["type": .string("string")])]),
                    "earlier": S.string("What to do when a file was imported before: add another copy (default), or replace the earlier import. replace fails when there is none. Characters keep moves made in the scene, fitted to the new body. Shape keys keep their sliders, and clothes and hair from MacPoly are fitted again.", enumValues: ["add", "replace"]),
                    "editedHere": S.string("With earlier replace, for shapes that were changed in the scene since the import: ask fails and names them (default), keep leaves them, replace takes the shape from the file.", enumValues: ImportReplacement.Edited.allCases.map(\.rawValue)),
                    "addNew": S.boolean("With earlier replace, also add objects that only the file has now (default true)."),
                    "replaceScene": S.boolean("Replace the current document instead of adding to it (default false).")
                ], required: ["paths"])),
            MCPToolSchema(name: "motion_cache",
                description: "Motion stored point by point on a mesh object. record stores how bones, shape keys and physics move it. open plays a PC2 or MDD file made from the same mesh. " +
                    "save writes its motion to a PC2 or MDD file. set changes speed, start, repeating or whether it plays. remove takes it off. inspect reports it. While it plays, it takes the place of bones and shape keys.",
                inputSchema: S.object(properties: [
                    "object": S.string("Mesh object name or UUID."),
                    "action": S.string("Operation", enumValues: ["record", "open", "save", "set", "remove", "inspect"]),
                    "path": S.string("The .pc2 or .mdd file for open and save. save does not replace a file."),
                    "upAxis": S.string("Which way is up in the file (default automatic for open, y for save).", enumValues: ["automatic", "y", "z"]),
                    "startFrame": S.integer("First frame to record or save. Default: start of the active clip."),
                    "endFrame": S.integer("Last frame to record or save. Default: end of the active clip."),
                    "playing": S.boolean("Whether the motion plays."),
                    "speed": S.number("0.001 to 1000."),
                    "delay": S.number("Seconds before the motion starts."),
                    "repeats": S.boolean("Start again at the end.")
                ], required: ["object", "action"]))
        ]
    }()

    private static func location(_ path: String) -> URL { URL(fileURLWithPath: (path as NSString).expandingTildeInPath) }

    func handleInspectBlend(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        let source = Self.location(try requireString("path", in: args))
        return try Self.blendInventory(BlendProject(from: source).inventory)
    }

    // A missing destination may have a missing parent too. Resolve the
    // existing prefix for both the script folder grant and publication.
    // Never follow the leaf, which must be unused even by a dangling link.
    static func blendDestination(_ target: URL) -> URL {
        var parent = target.standardizedFileURL.deletingLastPathComponent()
        var names = [target.lastPathComponent]
        while parent.path != "/", !LocalFileSystem().itemExists(at: parent) {
            names.append(parent.lastPathComponent)
            parent.deleteLastPathComponent()
        }
        return names.reversed().reduce(parent.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
    }

    func handleConvertBlend(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        let source = Self.location(try requireString("path", in: args))
        let destination = Self.blendDestination(Self.location(try requireString("destination", in: args)))
        guard destination.pathExtension.lowercased() == "macpoly",
              !destination.pathComponents.dropLast().contains(where: { $0.lowercased().hasSuffix(".macpoly") }) else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Choose a new .macpoly destination outside other projects.")
        }
        guard !LocalFileSystem().itemExists(at: destination) else {
            throw MCPToolError(code: "FILE_EXISTS", message: "Choose an unused .macpoly destination.")
        }
        if let approval = args["acceptLosses"], !approval.isNull, approval.boolValue == nil {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Use true or false for acceptLosses.")
        }
        let approved = args["acceptLosses"]?.boolValue ?? false
        var root: URL?
        if args["libraryRoot"]?.isNull == false {
            guard approved else {
                throw MCPToolError(code: "NEEDS_DECISION", message: "Review inspect_blend and set acceptLosses to true before authorizing libraryRoot.")
            }
            root = Self.location(try requireString("libraryRoot", in: args))
        }
        let project = try BlendProject(from: source)
        let snapshot = try project.convert(acceptLosses: approved, libraryRoot: root)
        let reply = try Self.blendInventory(project.inventory)
        try PackageMigration.saveMigratedCopy(snapshot: snapshot, from: source, to: destination)
        return reply
    }

    private static func blendInventory(_ inventory: BlendInventory) throws -> MCPToolCallResult {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return .init(content: [.text(String(decoding: try encoder.encode(inventory), as: UTF8.self))])
    }

    func handleImportScene(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let paths = args["paths"]?.arrayValue?.compactMap(\.stringValue) ?? []
        guard !paths.isEmpty, paths.count <= 64 else { throw MCPToolError(code: "MISSING_PARAM", message: "Give paths, a list of 1 to 64 files.") }
        let action = args["action"]?.stringValue ?? "import"
        guard ["import", "inspect"].contains(action) else { throw MCPToolError(code: "INVALID_ACTION", message: "Use import or inspect.") }
        var settings = SceneImportSettings()
        settings.staticOnly = args["staticOnly"]?.boolValue ?? false
        if let name = args["alembicUnit"]?.stringValue {
            guard let unit = LengthUnit(rawValue: name) else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "Use meters, centimeters or millimeters for alembicUnit.") }
            settings.alembicUnit = unit
        }
        let choices = args["versions"]?.objectValue?.compactMapValues(\.stringValue) ?? [:], root = args["root"]?.stringValue.map(Self.location)
        let earlier = args["earlier"]?.stringValue ?? "add", editedHere = args["editedHere"]?.stringValue ?? "ask"
        guard ["add", "replace"].contains(earlier) else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "Use add or replace for earlier.") }
        guard let edited = ImportReplacement.Edited(rawValue: editedHere) else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "Use ask, keep or replace for editedHere.") }
        guard earlier == "add" || args["replaceScene"]?.boolValue != true else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "Use either earlier replace or replaceScene.") }
        let choice = SceneImportReplace(edited: edited, addsNew: args["addNew"]?.boolValue ?? true)
        let before = await host.readSnapshot()
        let rate = args["replaceScene"]?.boolValue == true ? nil : before.renderSettings.activeClipID.flatMap { before.clips[$0]?.fps }
        var results = [ExchangeImportResult](), files = [JSONValue](), offered = Set<String>()
        for path in paths {
            let url = Self.location(path)
            guard FileManager.default.fileExists(atPath: url.path) else { throw MCPToolError(code: "FILE_NOT_FOUND", message: "No file at '\(url.path)'.") }
            let result = try settings.read(url, folder: root, variants: choices, projectRate: rate), summary = SceneImportSummary(result)
            results.append(result)
            offered.formUnion(result.variants.map(\.id))
            files.append(.object([
                "path": .string(url.path), "comesIn": .array(summary.contents.map { .string($0.text) }), "changesOrStaysBehind": .array(summary.changes.map { .string($0) }),
                "size": summary.size.map { .string($0) } ?? .null, "animated": .bool(summary.isAnimated), "wantsRoot": .bool(summary.wantsFolder),
                "earlierImport": action == "inspect" ? try result.replacement(in: before, choice).map(Self.earlierJSON) ?? .null : .null,
                "versions": .array(result.variants.map { .object(["id": .string($0.id), "part": .string($0.part), "name": .string($0.name), "options": .array($0.options.map { .string($0) }), "selected": $0.selected.map { .string($0) } ?? .null]) })
            ]))
        }
        if let unknown = choices.keys.sorted().first(where: { !offered.contains($0) }) {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "No file offers the version '\(unknown)'. Use action inspect to list them.")
        }
        var reply: [String: JSONValue] = ["files": .array(files)]
        guard action == "import" else { return .json(.object(reply)) }
        if args["replaceScene"]?.boolValue == true {
            let scene = try SceneImportPlan.scene(results)
            try await host.replaceDocument(snapshot: scene, selection: scene.defaultInitialSelection, fileURL: nil)
            reply["objectCount"] = .int(Int64(scene.objects.count))
        } else {
            if earlier == "replace", edited == .ask {
                let open = try results.compactMap { try $0.replacement(in: before, choice) }.flatMap { found in found.edited.compactMap { before.objects[$0]?.name } }
                guard open.isEmpty else {
                    throw MCPToolError(code: "NEEDS_DECISION", message: "Changed in the scene since the import: \(open.joined(separator: ", ")). Nothing was replaced. Set editedHere to keep or replace.")
                }
            }
            let plan = try SceneImportPlan.add(results, to: before, replacing: earlier == "replace" ? results.map { _ in choice } : [])
            guard await host.readSnapshot().revision == before.revision else { throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was added. Try again.") }
            let updated = try await host.applyCommand(plan.command, label: plan.command.undoLabel).snapshot
            reply["revision"] = .int(Int64(updated.revision))
            reply["addedObjects"] = .array(plan.objects.compactMap { updated.objects[$0].map { .string($0.name) } })
            if !plan.replacements.isEmpty { reply["replaced"] = .array(plan.replacements.map(Self.earlierJSON)) }
            reply["activeClip"] = plan.clip.flatMap { updated.clips[$0] }.map { .string($0.name) } ?? .null
            reply["history"] = historySummaryJSON(await host.readHistorySummary())
        }
        return .json(.object(reply))
    }

    private static func earlierJSON(_ item: ImportReplacement) -> JSONValue {
        func names(_ ids: [ObjectID]) -> JSONValue { .array(ids.compactMap { item.snapshot.objects[$0].map { .string($0.name) } }) }
        return .object([
            "sameFile": .bool(item.isSameFile), "summary": .array(item.lines.map { .string($0.text) }), "newShape": names(item.replaced), "moved": names(item.moved),
            "changedHereToo": names(item.edited), "added": names(item.added), "noLongerInFile": names(item.missing),
            "newShapeKeys": .array(item.newShapes.map { .string($0) }),
            "characters": .array(item.figures.map { figure in
                func list(_ names: [String]) -> JSONValue { .array(names.map { .string($0) }) }
                return .object([
                    "object": .string(item.snapshot.objects[figure.id]?.name ?? ""), "bones": .int(Int64(figure.bones)), "bonesMatched": .int(Int64(figure.matched)), "newBody": .bool(figure.hasNewBody),
                    "newRest": .bool(figure.hasNewRest), "newBones": list(figure.newBones), "bonesNoLongerInFile": list(figure.goneBones), "movesUpdated": list(figure.updatedMoves), "movesAdded": list(figure.newMoves),
                    "fittedAgain": list(figure.refitted), "movedAlongWithBones": list(figure.movedAlong), "movesKeptAsHere": list(figure.keptMoves), "movesNoLongerInFile": list(figure.goneMoves)
                ])
            }),
            "keptShape": .array(item.left.map { .object(["object": .string($0.name), "reason": .string("It " + $0.reason)]) })
        ])
    }

    func handleMotionCache(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let scene = await host.readSnapshot(), (object, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: scene), id = object.id
        let action = try requireString("action", in: args)
        func number(_ key: String) throws -> Double? {
            guard let raw = args[key] else { return nil }
            guard let value = raw.doubleValue, value.isFinite else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "Provide a number for \(key).") }
            return value
        }
        func recording() throws -> MotionRecording {
            guard let clip = scene.renderSettings.activeClipID.flatMap({ scene.clips[$0] }) else { return try MotionRecording(scene, objectID: id) }
            let first = try number("startFrame") ?? Double(clip.startFrame), last = try number("endFrame") ?? Double(clip.endFrame)
            guard abs(first) < 1e9, abs(last) < 1e9, first <= last else { throw MCPToolError(code: "INVALID_ARGUMENT", message: "endFrame must not come before startFrame.") }
            return try MotionRecording(scene, objectID: id, frames: Int(first)...Int(last))
        }
        func edited(_ cache: MeshCache) throws -> MeshCache {
            var cache = cache
            cache.isPlaying = args["playing"]?.boolValue ?? cache.isPlaying
            cache.repeats = args["repeats"]?.boolValue ?? cache.repeats
            cache.speed = try number("speed") ?? cache.speed
            cache.delay = try number("delay") ?? cache.delay
            try cache.validate()
            return cache
        }
        func existing() throws -> MeshCache {
            guard let cache = scene.meshCaches[id] else { throw MCPToolError(code: "MOTION_NOT_FOUND", message: "‘\(object.name)’ has no recorded motion. Use record or open first.") }
            return cache
        }
        let up = args["upAxis"]?.stringValue
        var notes = [String](), command: DocumentCommand?
        switch action {
        case "inspect": break
        case "record": command = try edited(MeshCache(motion: recording().motion(), name: "Recorded from \(object.name)")).command(for: id, in: scene)
        case "open":
            let fps = scene.renderSettings.activeClipID.flatMap { scene.clips[$0]?.preciseFPS } ?? 24
            let loaded = try PointCacheFile.load(Self.location(requireString("path", in: args)), onto: mesh, named: object.name, fps: fps, axes: up == "y" ? .yUp : up == "z" ? .zUp : .automatic)
            notes = loaded.warnings
            command = try edited(loaded.cache).command(for: id, in: scene)
        case "save":
            let url = Self.location(try requireString("path", in: args))
            guard !FileManager.default.fileExists(atPath: url.path) else { throw MCPToolError(code: "FILE_EXISTS", message: "'\(url.path)' already exists. Choose another name.") }
            try PointCacheFile.write(recording(), to: url, zUp: up == "z")
            return .json(.object(["object": .string(object.name), "path": .string(url.path)]))
        case "set": command = .setMeshCaches([id: try edited(existing())])
        case "remove":
            _ = try existing()
            command = .setMeshCaches([id: nil])
        default: throw MCPToolError(code: "INVALID_ACTION", message: "Use record, open, save, set, remove or inspect.")
        }
        var output = scene
        if let command {
            guard await host.readSnapshot().revision == scene.revision else { throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.") }
            output = try await host.applyCommand(command, label: command.undoLabel).snapshot
        }
        var reply: [String: JSONValue] = ["object": .string(object.name), "revision": .int(Int64(output.revision)), "notes": .array(notes.map { .string($0) }), "motion": .null]
        if let cache = output.meshCaches[id] {
            reply["motion"] = .object(["name": .string(cache.name), "frames": .int(Int64(cache.motion.frameCount)), "fps": .double(cache.motion.fps), "playing": .bool(cache.isPlaying),
                                       "speed": .double(cache.speed), "delay": .double(cache.delay), "repeats": .bool(cache.repeats), "startSecond": .double(cache.span.lowerBound), "endSecond": .double(cache.span.upperBound)])
        }
        return .json(.object(reply))
    }
}
