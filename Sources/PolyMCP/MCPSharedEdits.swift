import Foundation
import PolyCore
import PolyAutomation
import PolyEvaluation
import PolyMetal

extension MCPToolRegistry {
    static let sharingSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        /// The settings as the script commands publish them, so that both always take the same names.
        func settings(_ key: String, _ description: String) -> JSONValue {
            let fields = BuildSteps.list(key).map { name, value in
                let type = value["type"]?.stringValue ?? "number"
                let schema: JSONValue = switch type {
                case "flag": .object(["type": .string("boolean")])
                case "choice", "text": .object(value["values"].map { ["type": .string("string"), "enum": $0] } ?? ["type": .string("string")])
                case "vector3", "color": .object(["type": .string("array"), "items": .object(["type": .string("number")])])
                default: .object(["type": .string("number")])
                }
                return (name, schema)
            }
            return .object(["type": .string("object"), "additionalProperties": .bool(false), "description": .string(description),
                            "properties": .object(Dictionary(uniqueKeysWithValues: fields))])
        }
        let names = S.array(items: S.string("Name or UUID."), description: "Objects to change. Default: the selection.")
        return [
            MCPToolSchema(name: "objects_edit",
                description: "Set the same values on many objects: visibility, place, light, camera, material or modifier. What you leave out stays as it is on each. One undo step.",
                inputSchema: S.object(properties: [
                    "objects": names,
                    "visible": S.boolean("Show them in the view."), "renderVisible": S.boolean("Include them in renders."), "locked": S.boolean("Lock them against changes."),
                    "place": settings("placeSettings", "Position in meters, rotation in degrees and scale, one axis at a time. With 'world' true from the world, otherwise from the parent."),
                    "light": settings("lightSettings", "For lights. Color from 0 to 1. Range in meters, 0 for no limit. Cones are for spot lights, width and height for area lights."),
                    "camera": settings("cameraSettings", "For cameras. Lens and sensor in millimeters."),
                    "material": .object(["type": .string("object"), "additionalProperties": .bool(false), "description": .string("Material of one slot. A material changes on every object that uses it."),
                        "properties": .object(["use": S.string("Material name or UUID to put on them."), "slot": S.integer("Slot, from 0. Default: 0."),
                                               "settings": settings("materialSettings", "New values for the materials they have.")])]),
                    "modifier": .object(["type": .string("object"), "additionalProperties": .bool(false), "description": .string("One modifier that they already have."),
                        "properties": .object(["kind": S.string("Such as bevel."), "index": S.integer("Which one of that kind, from 0. Default: 0."), "enabled": S.boolean("Turn it on or off."),
                                               "settings": .object(["type": .string("object"), "description": .string("New values by name. Look them up with build_commands.")])]),
                        "required": .array([.string("kind")])])
                ])),
            MCPToolSchema(name: "scene_arrange",
                description: "Tidy the scene list: order objects and collections, put them into a collection, or under a parent object. Nothing moves in the scene. One undo step.",
                inputSchema: S.object(properties: [
                    "items": S.array(items: S.string("Object or collection, by name or UUID."), description: "What to move, in the order wanted. Children come along."),
                    "place": S.string("Where it goes, seen from 'target'.", enumValues: ["before", "after", "inside"]),
                    "target": S.string("Object or collection, by name or UUID.")
                ], required: ["items", "place", "target"]))
        ]
    }()

    /// Runs commands that scripts have too, as one undo step, and gives back their results.
    private func runShared(_ steps: [[String: JSONValue]], label: String, in scene: DocumentSnapshot) async throws -> [[String: JSONValue]] {
        let request = JSONValue.object(["version": .int(1), "label": .string(label), "commands": .array(steps.map(JSONValue.object)),
                                        "documentID": .string(scene.documentID.uuidString), "revision": .int(Int64(scene.revision))])
        let plan: AutomationPlan
        do {
            plan = try AutomationRegistry.prepare(JSONEncoder().encode(request), snapshot: scene, selection: await host.readSelection(), services: .traced(), cancelled: { Task.isCancelled })
        } catch let error as CancellationError { throw error } catch {
            throw MCPToolError(code: "INVALID_ARGUMENTS", message: "\(error.localizedDescription) Nothing was changed.", suggestedAction: "Correct the value and call the tool again.")
        }
        if let command = plan.command { _ = try await host.applyCommand(command, label: label) }
        return (try JSONDecoder().decode(JSONValue.self, from: plan.reply))["results"]?.arrayValue?.compactMap(\.objectValue) ?? []
    }

    func handleObjectsEdit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        let args = args.filter { !$0.value.isNull }, known = ["objects", "visible", "renderVisible", "locked", "place", "light", "camera", "material", "modifier"]
        let unknown = args.keys.filter { !known.contains($0) }.sorted()
        guard unknown.isEmpty else { throw invalid("Remove \(unknown.joined(separator: ", ")). Use \(known.joined(separator: ", ")).") }
        let scene = await host.readSnapshot()
        var ids = await host.readSelection().selectedObjectIDs
        if let raw = args["objects"] {
            guard let list = raw.arrayValue, !list.isEmpty else { throw invalid("objects must list names or UUIDs.") }
            var seen = Set<ObjectID>()
            ids = try list.map { item in
                guard let name = item.stringValue else { throw invalid("objects must list names or UUIDs.") }
                return try resolveObject(name, in: scene).id
            }.filter { seen.insert($0).inserted }
        }
        guard !ids.isEmpty else { throw invalid("Nothing is selected. Name the objects.") }
        let who = JSONValue.array(ids.map { .string($0.uuidString) })

        var steps: [[String: JSONValue]] = []
        func part(_ name: String, _ known: [String]) throws -> [String: JSONValue]? {
            guard let raw = args[name] else { return nil }
            guard let given = raw.objectValue, !given.isEmpty else { throw invalid("\(name) must be an object with at least one value.") }
            let unknown = given.keys.filter { !known.contains($0) }.sorted()
            guard known.isEmpty || unknown.isEmpty else { throw invalid("\(name) has no \(unknown.joined(separator: ", ")). Use \(known.joined(separator: ", ")).") }
            return given
        }
        let flags = args.filter { ["visible", "renderVisible"].contains($0.key) }
        if args["locked"] == .bool(false) { steps.append(["op": .string("objects.set"), "ids": who, "locked": .bool(false)]) }
        if !flags.isEmpty { steps.append(flags.merging(["op": .string("objects.set"), "ids": who]) { $1 }) }
        for name in ["place", "light", "camera"] {
            if let given = try part(name, []) { steps.append(["op": .string("objects.set"), "ids": who, "part": .string(name), "settings": .object(given)]) }
        }
        if let given = try part("material", ["use", "slot", "settings"]) {
            var step = given.filter { $0.key != "use" }.merging(["op": .string("objects.material"), "ids": who]) { $1 }
            step["materialID"] = given["use"]
            steps.append(step)
        }
        if let given = try part("modifier", ["kind", "index", "enabled", "settings"]) { steps.append(given.merging(["op": .string("objects.modifier"), "ids": who]) { $1 }) }
        if let locked = args["locked"], locked != .bool(false) { steps.append(["op": .string("objects.set"), "ids": who, "locked": locked]) }
        guard !steps.isEmpty else { throw invalid("Give at least one thing to change, such as visible or light.") }

        let results = try await runShared(BuildSteps.withIDs(steps, in: scene), label: ids.count == 1 ? "Change Object" : "Change \(ids.count) Objects", in: scene)
        // An object that one part does not fit may still have changed in another way.
        func names(_ key: String) -> [String] { results.flatMap { $0[key]?.arrayValue ?? [] }.compactMap(\.stringValue) }
        let changed = Set(names("ids"))
        func title(_ id: ObjectID) -> JSONValue { .string(scene.objects[id]?.name ?? id.uuidString) }
        var reply: [String: JSONValue] = ["changed": .array(ids.filter { changed.contains($0.uuidString) }.map(title))]
        let skipped = Set(names("skipped"))
        if !skipped.isEmpty {
            reply["skipped"] = .array(ids.filter { skipped.contains($0.uuidString) }.map(title))
            reply["note"] = .string("Skipped objects are locked or do not have what one of the values is for.")
        }
        return .json(.object(reply))
    }

    func handleSceneArrange(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func invalid(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_ARGUMENTS", message: message) }
        let unknown = args.keys.filter { !["items", "place", "target"].contains($0) }.sorted()
        guard unknown.isEmpty else { throw invalid("Remove \(unknown.joined(separator: ", ")). Use items, place and target.") }
        let scene = await host.readSnapshot()
        func row(_ text: String) throws -> SceneListItem {
            if let id = UUID(uuidString: text) {
                if scene.objects[ObjectID(rawValue: id)] != nil { return .object(ObjectID(rawValue: id)) }
                if scene.collections[CollectionID(rawValue: id)] != nil { return .collection(CollectionID(rawValue: id)) }
            }
            let found = scene.objects.values.filter { $0.name == text }.map { ($0.id.uuidString, SceneListItem.object($0.id)) }
                + scene.collections.values.filter { $0.name == text }.map { ($0.id.uuidString, SceneListItem.collection($0.id)) }
            guard found.count < 2 else {
                throw MCPToolError(code: "AMBIGUOUS_NAME", message: "\(found.count) objects or collections are named '\(text.prefix(64))'.",
                                   suggestedAction: "Use one of these IDs: \(found.map(\.0).sorted().prefix(8).joined(separator: ", ")).")
            }
            guard let one = found.first else {
                throw MCPToolError(code: "NOT_FOUND", message: "There is no object or collection '\(text.prefix(64))'.", suggestedAction: "Call scene_inspect for the names.")
            }
            return one.1
        }
        guard let list = args["items"]?.arrayValue, !list.isEmpty, case let names = list.compactMap(\.stringValue), names.count == list.count else {
            throw invalid("items must list names or UUIDs.")
        }
        let target = try row(requireString("target", in: args)), place: SceneListPlace
        switch try requireString("place", in: args) {
        case "before": place = .before(target)
        case "after": place = .after(target)
        case "inside": place = .inside(target)
        default: throw invalid("place must be before, after or inside.")
        }
        let items = try names.map(row), after: DocumentSnapshot
        do { after = try scene.arranging(items, at: place) } catch {
            throw MCPToolError(code: "CANNOT_ARRANGE", message: "\(error.localizedDescription) Nothing was changed.", suggestedAction: "Choose another place, or unlock what is locked.")
        }
        if after != scene { _ = try await host.applyCommand(.arrangeScene(items: items, place: place), label: "Arrange Scene List") }
        return .json(.object(["changed": .bool(after != scene)]))
    }
}
