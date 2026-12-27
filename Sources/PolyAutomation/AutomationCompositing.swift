import Foundation
import PolyCore

/// Commands of `AutomationRegistry` for the compositing graph. They share the reading of their settings with the tool `composite_graph`.
enum AutomationCompositing {
    typealias Action = AutomationRegistry.Action
    typealias Outcome = AutomationAuthoring.Outcome

    static let fields: [String: Set<String>] = [
        "composite.get": [],
        "composite.look": ["look", "objectIDs", "distance"],
        "composite.add": ["nodeID", "operation", "name", "settings", "objectIDs", "materialIDs", "afterID", "fromID", "x", "y"],
        "composite.set": ["nodeID", "name", "settings", "objectIDs", "materialIDs", "x", "y"],
        "composite.source": ["nodeID", "name", "sceneID", "viewLayerID", "cameraID", "imageID"],
        "composite.edit": ["operation", "nodeID", "fromID", "input", "newNodeID"]
    ]
    static let operations = ["connect", "disconnect", "output", "remove", "duplicate", "mute", "unmute", "tidy", "useInRenders", "skipInRenders", "colorsLikeScene", "colorsAsInFile", "clear"]

    /// Nil when the command belongs to someone else.
    static func perform(_ a: Action, scene: DocumentSnapshot) throws -> Outcome? {
        guard fields[a.op] != nil else { return nil }
        if a.op == "composite.get" { return Outcome(output: report(scene)) }
        do {
            let edit = try scene.prepare(try request(a))
            return Outcome(output: a.op == "composite.add" ? ["nodeID": edit.node!.uuidString] : [:], command: .setCompositeGraph(edit.graph))
        } catch let error as CompositeError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }

    private static func request(_ a: Action) throws -> CompositeRequest {
        func needsNode() throws { if a.nodeID == nil { throw CompositeError("'nodeID' is missing.") } }
        var request: CompositeRequest
        switch a.op {
        case "composite.look":
            request = .init(.look)
            (request.look, request.distance) = (a.look, a.distance)
        case "composite.add":
            try needsNode()
            request = .init(.insert)
            (request.newNode, request.node, request.from, request.operation) = (a.nodeID, a.afterID, a.fromID, a.operation)
        case "composite.set":
            try needsNode()
            guard a.name != nil || a.settings != nil || a.objectIDs != nil || a.materialIDs != nil || a.x != nil || a.y != nil else {
                throw CompositeError("Give 'name', 'settings', 'objectIDs', 'materialIDs', or 'x' and 'y'.")
            }
            request = .init(.set)
            request.node = a.nodeID
        case "composite.source":
            try needsNode()
            guard a.imageID == nil || (a.sceneID == nil && a.viewLayerID == nil && a.cameraID == nil) else { throw CompositeError("A source is a picture or a render, not both.") }
            request = .init(.source)
            request.node = a.nodeID
            request.source = a.imageID.map { .picture($0) } ?? .render(scene: a.sceneID, layer: a.viewLayerID, camera: a.cameraID)
        default:
            let plain: [String: CompositeRequest.Action] = ["connect": .connect, "disconnect": .disconnect, "output": .output, "remove": .remove, "duplicate": .duplicate,
                "mute": .mute, "unmute": .mute, "tidy": .tidy, "useInRenders": .activate, "skipInRenders": .activate, "colorsLikeScene": .output, "colorsAsInFile": .output, "clear": .clear]
            guard let action = plain[a.operation ?? ""] else { throw CompositeError("Use \(operations.joined(separator: ", ")) for 'operation'.") }
            request = .init(action)
            (request.node, request.from, request.input, request.newNode) = (a.nodeID, a.fromID, a.input, a.newNodeID)
            if action == .output, a.operation != "output" { (request.tone, request.node) = (a.operation == "colorsLikeScene" ? .scene : .file, nil) }
            request.on = !["unmute", "skipInRenders"].contains(a.operation)
        }
        request.name = try a.name.map { try AutomationRegistry.name($0) }
        request.settings = try Dictionary(uniqueKeysWithValues: (a.settings ?? [:]).map { key, value in
            let input: CompositeSettingInput = switch value {
            case .flag(let on): .value(.bool(on))
            case .number(let number): .value(.float(number))
            case .text(let text): .value(.string(text))
            case .numbers(let numbers): .numbers(numbers)
            case .texts: throw CompositeError("'\(key)' takes one value, not a list of texts. Name objects in 'objectIDs' and materials in 'materialIDs'.")
            }
            return (key, input)
        })
        (request.objects, request.materials, request.x, request.y) = (a.objectIDs, a.materialIDs, a.x, a.y)
        return request
    }

    private static func report(_ scene: DocumentSnapshot) -> [String: Any] {
        guard let graph = scene.compositeGraph else { return ["usedInRenders": false, "nodes": [[String: Any]](), "links": [[String: Any]]()] }
        let nodes = graph.nodes.map { node -> [String: Any] in
            var item: [String: Any] = ["id": node.id.uuidString, "name": graph.title(of: node.id), "operation": node.operation.typeName, "muted": graph.muted?.contains(node.id) == true]
            var settings = [String: Any]()
            for setting in node.operation.info.settings {
                let effect: CompositeEffect? = if case .effect(let effect) = node.operation { effect } else { nil }
                switch setting.control {
                case .ramp: settings[setting.key] = effect?.stops.flatMap { [$0.position, $0.color.x, $0.color.y, $0.color.z, $0.color.w] }
                case .curves: for channel in CompositeEffect.Channel.allCases { settings[channel.rawValue] = effect?[curve: channel].flatMap { [$0.x, $0.y] } }
                case .objects: item["objectIDs"] = effect?.targets.map(\.uuidString)
                case .materials: item["materialIDs"] = effect?.targets.map(\.uuidString)
                case .plain, .source: settings[setting.key] = json(node.operation.value(setting.key))
                }
            }
            item["settings"] = settings
            if let place = graph.layout?[node.id] { (item["x"], item["y"]) = (place.x, place.y) }
            return item
        }
        var result: [String: Any] = ["usedInRenders": graph.isActive == true, "nodes": nodes,
                                     "links": graph.links.map { ["fromID": $0.fromNodeID.uuidString, "nodeID": $0.toNodeID.uuidString, "input": $0.toSocket] }]
        result["colors"] = graph.displayTone.rawValue
        result["outputID"] = graph.outputs.first?.node.uuidString
        return result
    }

    private static func json(_ value: NodeValue) -> Any {
        switch value {
        case .float(let x): x
        case .int(let n): n
        case .bool(let on): on
        case .string(let text): text
        case .vec3(let v): [v.x, v.y, v.z]
        case .color(let c): [c.x, c.y, c.z, c.w]
        }
    }

    // MARK: Description

    /// Every operation that `composite.add` offers in menus, with its settings.
    static let variants: [ScriptingAPI.Variant] = CompositeOperation.menu(canvas: .init(width: 1920, height: 1080)).map { operation in
        let info = operation.info
        let settings = info.settings.flatMap { setting -> [String] in
            switch setting.control {
            case .ramp: return ["\(setting.key):numbers"]
            case .curves: return CompositeEffect.Channel.allCases.map { "\($0.rawValue):numbers" }
            case .objects, .materials: return []
            case .source: return ["\(setting.key):text"]
            case .plain:
                let type = switch setting.standard {
                case .float: "number"
                case .int: "integer"
                case .bool: "flag"
                case .vec3: "vector3"
                case .color: "color"
                // One choice alone has no bar to tell it from a type.
                case .string: setting.choices.count > 1 ? setting.choices.map(\.value).joined(separator: "|") : "text"
                }
                return ["\(setting.key):\(type)"]
            }
        }
        return .init(operation.typeName, info.help, settings.joined(separator: " "))
    }
}
