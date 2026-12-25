import Foundation
import os
import PolyCore
import PolyEvaluation
import PolyMetal

/// Many steps in one call, with the same commands that scripts use. Agents may write names where a command wants an ID.
struct BuildSteps {
    struct Field { let name: String, type: String, required: Bool }

    /// The shared description of the commands, as `ScriptingAPI` publishes it.
    static let description = (try? JSONDecoder().decode(JSONValue.self, from: ScriptingAPI.description()))?.objectValue ?? [:]
    static let commands = list("commands")
    private static let fields = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, Self.fields(of: $0.value["fields"])) })
    private static let modifierSettings = Dictionary(uniqueKeysWithValues: list("modifiers").map { ($0.name, Self.fields(of: $0.value["settings"])) })

    static func list(_ key: String) -> [(name: String, value: [String: JSONValue])] {
        (description[key]?.arrayValue ?? []).compactMap { item in
            guard let value = item.objectValue, let name = value["name"]?.stringValue else { return nil }
            return (name, value)
        }
    }

    private static func fields(of value: JSONValue?) -> [Field] {
        (value?.arrayValue ?? []).compactMap {
            guard let name = $0["name"]?.stringValue, let type = $0["type"]?.stringValue else { return nil }
            return Field(name: name, type: type, required: $0["required"]?.boolValue ?? false)
        }
    }

    // MARK: Names

    /// What each new thing is called in this batch, apart for objects, collections, materials and modifiers.
    private var made: [String: [String: String]] = [:]
    private let scene: DocumentSnapshot

    private init(scene: DocumentSnapshot) { self.scene = scene }

    /// The same steps with every name replaced by its ID, and new IDs for new things.
    static func withIDs(_ steps: [[String: JSONValue]], in scene: DocumentSnapshot) throws -> [[String: JSONValue]] {
        var names = BuildSteps(scene: scene)
        return try steps.enumerated().map { index, step in
            do { return try names.resolve(step) } catch let error as MCPToolError {
                throw MCPToolError(code: error.code, message: "\(place(index, steps, in: scene)): \(error.message) Nothing was changed.", suggestedAction: error.suggestedAction)
            }
        }
    }

    /// Which step it is and what it is about, such as "Step 3, object.transform of 'Top'".
    static func place(_ index: Int, _ steps: [[String: JSONValue]], in scene: DocumentSnapshot) -> String {
        let step = steps[index]
        /// The name behind an ID, from the project or from an earlier step that chose the ID itself.
        func called(_ text: String) -> String {
            if let name = steps[..<index].first(where: { $0["id"]?.stringValue == text && $0["op"]?.stringValue?.hasSuffix(".add") == true })?["name"]?.stringValue { return name }
            guard let id = UUID(uuidString: text) else { return text }
            return scene.objects[ObjectID(rawValue: id)]?.name ?? scene.materials[MaterialID(rawValue: id)]?.name ?? text
        }
        let subject = ["id", "ownerID", "materialID", "skeletonID", "collectionID"].lazy.compactMap { step[$0]?.stringValue }.first.map(called) ?? step["name"]?.stringValue
        let several = (step["ids"]?.arrayValue ?? []).compactMap(\.stringValue).map(called)
        let names = subject.map { [$0] } ?? several
        let shown = names.prefix(3).map { "'\($0.prefix(64))'" }.joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
        return "Step \(index + 1), \(step["op"]?.stringValue.map { String($0.prefix(64)) } ?? "without an op")" + (names.isEmpty ? "" : " of \(shown)")
    }

    /// Commands say their name and number first, counted from 0. The step in front says both already, counted from 1.
    static func withoutNumber(_ message: String) -> String {
        message.replacingOccurrences(of: #"^[A-Za-z]+\.[A-Za-z]+( \(command \d+\))?: "#, with: "", options: .regularExpression)
    }

    /// Commands that may have been meant: a small slip, the same last word, or the same kind of thing.
    static func near(_ name: String, in known: Set<String>) -> [String] {
        if let slip = MCPToolRegistry.closest(to: name, in: known) { return [slip] }
        func words(_ text: String) -> [String] { text.lowercased().split { !$0.isLetter }.map(String.init) }
        let wanted = words(name)
        let ranked = known.compactMap { command -> (String, Int)? in
            let parts = words(command), last = parts.last.map(wanted.contains) == true ? 2 : 0
            let score = last + parts.filter(wanted.contains).count
            return score == 0 ? nil : (command, score)
        }
        return ranked.sorted { ($1.1, $0.0) < ($0.1, $1.0) }.prefix(4).map(\.0)
    }

    private mutating func resolve(_ step: [String: JSONValue]) throws -> [String: JSONValue] {
        // The commands themselves refuse an unknown op.
        guard let op = step["op"]?.stringValue, let fields = Self.fields[op] else { return step }
        // Some clients send null for a field they leave out.
        var step = try Self.packed(step.filter { !$0.value.isNull }, op: op, fields: fields)
        let created: Set<String> = switch op {
        case "object.add", "mesh.add": ["id", "meshID"]
        case "material.add": ["materialID"]
        case "material.copy": ["newMaterialID"]
        case "collection.add": ["collectionID"]
        case "modifier.add": ["modifierID"]
        case "marker.edit" where step["operation"]?.stringValue == "add": ["markerID"]
        case "composite.add": ["nodeID"]
        case "composite.edit" where step["operation"]?.stringValue == "duplicate": ["newNodeID"]
        default: []
        }
        for field in fields {
            if created.contains(field.name) {
                step[field.name] = .string(name(new: field.name, step[field.name]?.stringValue, called: step["name"]?.stringValue))
            } else if field.type == "id", let text = step[field.name]?.stringValue {
                step[field.name] = .string(try id(of: text, as: field.name))
            } else if field.type == "ids", let list = step[field.name]?.arrayValue {
                step[field.name] = .array(try list.map { item in try item.stringValue.map { .string(try id(of: $0, as: ["materialIDs": "materialID", "collectionIDs": "collectionID"][field.name] ?? "id")) } ?? item })
            }
        }
        let known = fields.map(\.name), missing = fields.filter { $0.required && step[$0.name] == nil }.map(\.name)
        if let wrong = step.keys.filter({ $0 != "op" && !known.contains($0) }).min() {
            throw MCPToolError(code: "UNKNOWN_SETTING", message: "\(op) has no field named '\(wrong.prefix(64))'.",
                               suggestedAction: known.isEmpty ? "It has no fields." : "Fields of \(op): \(known.joined(separator: ", ")).")
        }
        guard missing.isEmpty else {
            throw MCPToolError(code: "MISSING_PARAM", message: "\(op) also needs \(missing.map { "'\($0)'" }.joined(separator: " and ")).",
                               suggestedAction: "Look up the command with build_commands.")
        }
        if op == "modifier.add", let kind = step["kind"]?.stringValue, var settings = step["settings"]?.objectValue {
            for field in Self.modifierSettings[kind] ?? [] where field.type == "id" {
                if let text = settings[field.name]?.stringValue { settings[field.name] = .string(try id(of: text, as: "id")) }
            }
            step["settings"] = .object(settings)
        }
        return step
    }

    /// Geometry goes to the commands as packed numbers, which nobody can write by hand. Plain lists work here too,
    /// nested or not, and 'faces' can stand for 'counts' and 'indices'.
    private static func packed(_ given: [String: JSONValue], op: String, fields: [Field]) throws -> [String: JSONValue] {
        var step = given
        func fail(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_LIST", message: "\(op): \(message)", suggestedAction: listHelp) }
        func numbers(_ value: JSONValue, _ name: String) throws -> [Double] {
            if let list = value.arrayValue { return try list.flatMap { try numbers($0, name) } }
            guard let number = value.doubleValue, number.isFinite else { throw fail("'\(name)' may only hold numbers.") }
            return [number]
        }
        func whole(_ value: Double, _ name: String) throws -> UInt32 {
            guard let number = UInt32(exactly: value) else { throw fail("'\(name)' needs whole numbers from 0.") }
            return number
        }
        func bytes<T>(_ values: [T]) -> JSONValue { .string(values.withUnsafeBytes { Data($0) }.base64EncodedString()) }
        if let faces = step["faces"], fields.contains(where: { $0.name == "counts" }) {
            guard step["counts"] == nil, step["indices"] == nil else { throw fail("use 'faces', or 'counts' with 'indices', not both.") }
            guard let list = faces.arrayValue, !list.isEmpty else { throw fail("'faces' has to be a list of faces.") }
            let corners = try list.enumerated().map { index, face in
                guard let items = face.arrayValue, items.count >= 3 else { throw fail("face \(index) needs at least 3 vertex numbers.") }
                return try numbers(face, "faces").map { try whole($0, "faces") }
            }
            step["counts"] = bytes(corners.map { UInt32($0.count) })
            step["indices"] = bytes(corners.flatMap { $0 })
            step["faces"] = nil
        }
        for field in fields {
            guard let list = step[field.name], list.arrayValue != nil, ["f64", "f32", "u32"].contains(where: field.type.hasPrefix) else { continue }
            let values = try numbers(list, field.name), group = field.type.split(separator: "x").dropFirst().first.flatMap { Int($0) } ?? 1
            guard values.count.isMultiple(of: group) else { throw fail("'\(field.name)' needs groups of \(group) numbers.") }
            switch field.type.prefix(3) {
            case "f64": step[field.name] = bytes(values)
            case "f32": step[field.name] = bytes(values.map { Float($0) })
            default: step[field.name] = bytes(try values.map { try whole($0, field.name) })
            }
        }
        return step
    }

    static let listHelp = "Write geometry as plain lists: positions [[0,0,0],[1,0,0],[1,0,1]], faces [[0,2,1]] with vertex numbers from 0, counterclockwise seen from outside, "
        + "uvs [[0.5,0.5],...] (V points down) and colors [[r,g,b,a],...] with one entry per face corner in the order of faces, and materials [0,...] with one slot per face."

    private mutating func name(new field: String, _ given: String?, called name: String?) -> String {
        let id = given.flatMap(UUID.init(uuidString:))?.uuidString ?? UUID().uuidString
        let kind = ["newMaterialID": "materialID", "newNodeID": "nodeID"][field] ?? field
        for label in [given, name].compactMap({ $0 }) { made[kind, default: [:]][label] = id }
        return id
    }

    private func id(of text: String, as field: String) throws -> String {
        if UUID(uuidString: text) != nil { return text }
        let kind = ["parentID": "id", "parentCollectionID": "collectionID", "parentBoneID": "boneID", "cameraID": "id", "toObjectID": "id", "toCollectionID": "collectionID", "toClipID": "clipID",
                    "afterID": "nodeID", "fromID": "nodeID"][field] ?? field
        if let id = made[kind]?[text] { return id }
        let (word, found): (String, [String]) = switch kind {
        case "id": ("object", scene.objects.values.filter { $0.name == text }.map(\.id.uuidString))
        case "imageID": ("image", scene.images.values.filter { $0.name == text }.map(\.id.uuidString))
        case "materialID": ("material", scene.materials.values.filter { $0.name == text }.map(\.id.uuidString))
        case "collectionID": ("collection", scene.collections.values.filter { $0.name == text }.map(\.id.uuidString))
        case "modifierID": ("modifier", scene.objects.values.flatMap { $0.kind.meshData?.modifiers ?? [] }.filter { $0.name == text }.map(\.id.uuidString))
        case "skeletonID": ("armature", scene.skeletons.values.filter { $0.name == text }.map(\.id.uuidString))
        case "boneID": ("bone", scene.skeletons.values.flatMap(\.joints).filter { $0.name == text }.map(\.id.uuidString))
        case "nodeID": ("compositing step", scene.compositeGraph.map { graph in graph.nodes.map(\.id).filter { graph.title(of: $0) == text }.map(\.uuidString) } ?? [])
        case "sceneID": ("scene", (scene.sceneLayout?.scenes ?? []).filter { $0.name == text }.map(\.id.uuidString))
        case "viewLayerID": ("view layer", (scene.sceneLayout?.scenes ?? []).flatMap(\.layers).filter { $0.name == text }.map(\.id.uuidString))
        case "clipID": ("clip", scene.clips.values.filter { $0.name == text }.map(\.id.uuidString))
        case "markerID": ("marker", Set(scene.clips.values.flatMap { $0.action?.markers ?? [] }.filter { $0.name == text }.map(\.id.uuidString)).sorted())
        case "ownerID": ("object, armature or material", [made["id"]?[text], made["materialID"]?[text]].compactMap { $0 }
            + scene.objects.values.filter { $0.name == text }.map(\.id.uuidString) + scene.skeletons.values.filter { $0.name == text }.map(\.id.uuidString)
            + scene.materials.values.filter { $0.name == text }.map(\.id.uuidString))
        case "poseID": ("saved pose", scene.skeletons.values.flatMap { $0.rigAuthoring?.poses ?? [] }.filter { $0.name == text }.map(\.id.uuidString))
        case "ikID": ("IK chain", scene.skeletons.values.flatMap(\.ikConstraints).filter { $0.name == text }.map(\.id.uuidString))
        case "shapeKeyID": ("shape", scene.objects.values.flatMap { $0.kind.meshData?.shapeKeys ?? [] }.filter { $0.name == text }.map(\.id.uuidString))
        default: ("ID", [])
        }
        guard found.count < 2 else {
            throw MCPToolError(code: "AMBIGUOUS_NAME", message: "\(found.count) \(word)s are named '\(text.prefix(64))'.", suggestedAction: "Use one of these IDs: \(found.sorted().prefix(8).joined(separator: ", ")).")
        }
        guard let id = found.first else {
            throw MCPToolError(code: "NOT_FOUND", message: "There is no \(word) '\(text.prefix(64))' for '\(field)'.",
                               suggestedAction: "Use the name or ID of something that exists, or that an earlier step in this call adds.")
        }
        return id
    }
}

// MARK: - Tools

extension MCPToolRegistry {
    static let buildStepSchemas: [MCPToolSchema] = [
        MCPToolSchema(
            name: "build_steps",
            description: "Run many steps in one call and one undo step. If one is refused, nothing changes. "
                + "Best for several parts at once. Names work as IDs, also for things that earlier steps add. "
                + "See build_commands for every command. Lengths are in meters and Y is up. "
                + #"Example steps: [{"op":"material.add","name":"Oak","settings":{"baseColor":[0.6,0.4,0.2,1],"roughness":0.6}},{"op":"object.add","name":"Top","primitive":"cube","size":[1.2,0.05,0.7]},{"op":"object.transform","id":"Top","translation":[0,0.7,0]},{"op":"mesh.edit","id":"Top","operation":"bevel","part":"top rim","settings":{"width":0.01}},{"op":"material.assign","id":"Top","materialID":"Oak"}]"#,
            inputSchema: MCPSchemaBuilder.object(properties: [
                "steps": .object(["type": .string("array"), "minItems": .int(1), "maxItems": .int(Int64(AutomationRegistry.maxCommands)),
                                  "items": .object(["type": .string("object"), "properties": .object(["op": MCPSchemaBuilder.string("Command name.")]),
                                                    "required": .array([.string("op")])]),
                                  "description": .string("Commands in order, each with 'op' and its own fields.")]),
                "label": MCPSchemaBuilder.string("What this builds, such as \"Front door\". The person sees it in the list and in Undo.")
            ], required: ["steps", "label"])
        ),
        MCPToolSchema(
            name: "build_commands",
            description: "Look up commands for build_steps. Without names it lists them all, with names it gives their fields. Also knows mesh operations and modifiers, such as bevel.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "names": .object(["type": .string("array"), "items": .object(["type": .string("string")]),
                                  "description": .string("Commands, mesh operations or modifiers to describe in full.")])
            ])
        )
    ]

    func runBuildSteps(_ settings: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard let given = settings["steps"]?.arrayValue, case let steps = given.compactMap(\.objectValue), !steps.isEmpty, steps.count == given.count else {
            throw MCPToolError(code: "INVALID_STEPS", message: "'steps' has to be a list of objects, each with an 'op'.", suggestedAction: "Look up the commands with build_commands.")
        }
        let label = try requireString("label", in: settings).split(whereSeparator: \.isNewline).joined(separator: " ")
        let scene = await host.readSnapshot(), selection = await host.readSelection()
        let data = try JSONEncoder().encode(try BuildSteps.withIDs(steps, in: scene))
        let step: LiveSession.Step
        do {
            step = try buildSession.withLock { session in
                // "result" means parts of the project it was made in.
                if session.project != scene.documentID { session = (scene.documentID, LiveSession(permissions: Set(ScriptingAPI.permissions))) }
                return try session.live.plan(data, label: String(label.prefix(80)), snapshot: scene, selection: selection,
                                             services: .traced(), cancelled: { Task.isCancelled })
            }
        } catch let error as ScriptError {
            let place = error.command.map { $0 < steps.count ? BuildSteps.place($0, steps, in: scene) + ": " : "" } ?? ""
            throw MCPToolError(code: error.code.rawValue.uppercased(), message: "\(place)\(BuildSteps.withoutNumber(error.message)) Nothing was changed.",
                               suggestedAction: "Look up the command with build_commands, correct the step and send all steps again.")
        }
        if let outcome = step.outcome {
            if let command = outcome.command {
                let applied = try await host.applyCommand(command, label: outcome.label)
                buildSession.withLock { if $0.project == applied.snapshot.documentID { $0.live.applied(revision: applied.snapshot.revision) } }
            } else {
                let now = await host.readSnapshot()
                guard now.documentID == outcome.documentID, now.revision == outcome.revision else {
                    throw MCPToolError(code: "PROJECT_CHANGED", message: "The project changed during this call. Nothing was changed.", suggestedAction: "Call the tool again.")
                }
                await host.setSelection(outcome.selection)
            }
        }
        return .json(try JSONDecoder().decode(JSONValue.self, from: step.reply))
    }

    static func describeBuildCommands(_ settings: [String: JSONValue]) throws -> MCPToolCallResult {
        let names = (settings["names"]?.arrayValue ?? []).compactMap(\.stringValue)
        let groups = [("commands", "commands"), ("meshOperations", "meshOperations"), ("modifiers", "modifiers")]
        guard !names.isEmpty else {
            var reply = Dictionary(uniqueKeysWithValues: groups.map { key, title in
                (title, JSONValue.object(Dictionary(uniqueKeysWithValues: BuildSteps.list(key).map { ($0.name, $0.value["summary"] ?? .null) })))
            })
            reply["next"] = .string("Call build_commands again with the names you need to see their fields.")
            return .json(.object(reply))
        }
        var reply: [String: JSONValue] = [:], known = Set<String>()
        for (key, title) in groups {
            let found = BuildSteps.list(key).filter { names.contains($0.name) }
            known.formUnion(found.map(\.name))
            // The schema repeats the fields, so one of them is enough.
            if !found.isEmpty { reply[title] = .array(found.map { .object($0.value.filter { $0.key != "input" }) }) }
        }
        let missing = names.filter { !known.contains($0) }
        if !missing.isEmpty {
            let all = Set(groups.flatMap { BuildSteps.list($0.0).map(\.name) })
            let near = missing.map { (name: $0, near: BuildSteps.near($0, in: all)) }
            let hints = near.filter { !$0.near.isEmpty }.map { "Instead of '\($0.name.prefix(64))', look at \($0.near.joined(separator: ", "))." }
            // One wrong name must not hide the others.
            guard !known.isEmpty else {
                throw MCPToolError(code: "UNKNOWN_COMMAND", message: "There is no command named \(missing.map { "'\($0.prefix(64))'" }.joined(separator: ", ")).",
                                   suggestedAction: (hints + ["Call build_commands without names to list them all."]).joined(separator: " "))
            }
            reply["unknown"] = .array(near.map { .object(["name": .string(String($0.name.prefix(64))), "closest": .array($0.near.map { .string($0) })]) })
        }
        if names.contains("composite.add") || names.contains("composite.set") { reply["compositeOperations"] = BuildSteps.description["compositeOperations"] }
        if names.contains("curve.edit") { reply["curveModifiers"] = BuildSteps.description["curveModifiers"] }
        if names.contains(where: { $0.hasPrefix("material.") || $0 == "objects.material" }) { reply["materialSettings"] = BuildSteps.description["materialSettings"] }
        if names.contains("textures.combine") { reply["combineSettings"] = BuildSteps.description["combineSettings"] }
        if names.contains("textures.bakeLight") || names.contains("textures.bakePointLight") { reply["lightBakeSettings"] = BuildSteps.description["lightBakeSettings"] }
        if names.contains("textures.bake") { reply["bakeSettings"] = BuildSteps.description["bakeSettings"] }
        if names.contains("material.texture") { reply["textureSettings"] = BuildSteps.description["textureSettings"] }
        if names.contains("volume.add") || names.contains("volume.set") { reply["volumeSettings"] = BuildSteps.description["volumeSettings"] }
        if names.contains("volume.emitter") { reply["emitterSettings"] = BuildSteps.description["emitterSettings"] }
        if names.contains(where: { $0.hasPrefix("light.") }) { reply["lightSettings"] = BuildSteps.description["lightSettings"] }
        if names.contains(where: { $0.hasPrefix("camera.") }) { reply["cameraSettings"] = BuildSteps.description["cameraSettings"] }
        if names.contains("objects.set") { for name in ["placeSettings", "lightSettings", "cameraSettings"] { reply[name] = BuildSteps.description[name] } }
        for (key, commands) in [("particleSettings", ["particles.set"]), ("forceSettings", ["force.add", "force.set"]), ("shatterSettings", ["shatter.break", "shatter.set"])]
        where commands.contains(where: names.contains) { reply[key] = BuildSteps.description[key] }
        reply["types"] = BuildSteps.description["types"]
        if names.contains(where: { ["mesh.add", "mesh.replace", "mesh.positions"].contains($0) }) { reply["plainLists"] = .string(BuildSteps.listHelp) }
        return .json(.object(reply))
    }
}
