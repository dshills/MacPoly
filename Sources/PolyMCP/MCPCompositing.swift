import CoreGraphics
import Foundation
import PolyCore
import PolyMetal
import simd

extension MCPToolRegistry {
    private static let compositeActions = ["operations", "inspect", "look", "build", "add", "insert", "set", "pick", "connect", "disconnect", "remove", "duplicate", "mute", "output",
                                           "source", "tidy", "activate", "render", "clear"]

    static let compositingSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let operationHelp = "Operation type from the operations action, such as glare or colorBalance."
        return [
            MCPToolSchema(name: "composite_graph", description: "Edit the project's compositing graph, which finishes renders after the image is made: color, glow, blur by distance, masks, blending and more. operations lists every operation with inputs and settings. look replaces the graph with a ready look. build replaces it with your own nodes. add, set, connect, disconnect, remove, duplicate, mute, output, source and tidy change it. activate uses it in renders or not. render writes the picture of any node to a PNG file. clear removes the graph. Every change is one undo step. insert puts an operation into the chain after a node and wires what it needs. pick adds the object or material at a place in the picture to a mask, or takes it out.",
                inputSchema: S.object(properties: [
                    "action": S.string("What to do", enumValues: compositeActions),
                    "node": S.string("Node name or UUID."),
                    "nodes": S.array(items: S.object(properties: [
                        "name": S.string("Name, unique in this call. inputs refer to it."),
                        "operation": S.string(operationHelp),
                        "settings": S.object(properties: [:]),
                        "inputs": S.object(properties: [:]),
                        "objects": S.array(items: S.string("Object"), description: "For objectMask."),
                        "materials": S.array(items: S.string("Material"), description: "For materialMask."),
                        "muted": S.boolean("Let the picture pass unchanged.")
                    ], required: ["name", "operation"]), description: "For build: all nodes. Inputs may stay open: effects pass their picture on and a missing mask means everywhere."),
                    "names": S.array(items: S.string("Node name or UUID"), description: "Several nodes for remove, duplicate and mute, instead of node."),
                    "operation": S.string(operationHelp),
                    "name": S.string("Name of a new node, a new name for set, or the name of a source."),
                    "settings": S.object(properties: [:]),
                    "inputs": S.object(properties: [:]),
                    "from": S.string("Node whose result goes in, for connect. For insert: connect only this node to the new one."),
                    "input": S.string("Input name, for connect and disconnect. connect takes the first one that fits by default, disconnect without it frees all inputs."),
                    "objects": S.array(items: S.string("Object name or UUID"), description: "Objects of an objectMask, or what the look objectInColor keeps."),
                    "materials": S.array(items: S.string("Material name or UUID"), description: "Materials of a materialMask."),
                    "look": S.string("Ready look", enumValues: CompositeLook.allCases.map(\.rawValue)),
                    "distance": S.number("For looks with distance: meters from the camera to the subject. Default is measured to objects, or to the middle of the picture."),
                    "on": S.boolean("For activate and mute. Default true."),
                    "scene": S.string("For source: scene name or UUID."),
                    "layer": S.string("For source: view layer name or UUID."),
                    "camera": S.string("For source: camera object name or UUID."),
                    "picture": S.string("For source: project image name or UUID, instead of a render. With node, that node reads the source; without it, the source called name changes for every node that reads it."),
                    "x": S.number("Place of the card. For pick: place in the picture, 0 at the left to 1."), "y": S.number("Place of the card. For pick: place in the picture, 0 at the top to 1."),
                    "path": S.string("PNG file to write, for render."),
                    "width": S.integer("For render. Default is the render width of the project."),
                    "height": S.integer("For render. Default follows the width."),
                    "frame": S.integer("For render, pick and look. Default 0."),
                    "samples": S.integer("For render. Path tracing samples, 1 to 1024, default 32. For raster 1 or 4, default 4."),
                    "engine": S.string("For render: raster is Quick, pathtracer is Realistic. Default pathtracer.", enumValues: ["raster", "pathtracer"]),
                    "bounces": S.integer("Path tracer maximum bounces for render (1-16, default 6)."),
                    "denoise": S.boolean("Remove path tracer noise for render (default true)."),
                    "shutter": shutterProperty, "region": regionProperty,
                    "transparent": S.boolean("For render: see-through background. Default false."),
                    "draft": S.boolean("For render: coarser surfaces, as the canvas shows while something is dragged. Default false.")
                ], required: ["action"]))
        ]
    }()

    private func compositeError(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_COMPOSITE", message: message) }

    func handleComposite(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        do { return try await composite(args) } catch let error as CompositeError { throw compositeError(error.localizedDescription) }
    }

    private func composite(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let action = try requireString("action", in: args)
        guard Self.compositeActions.contains(action) else { throw compositeError("Actions are \(Self.compositeActions.joined(separator: ", ")).") }
        try checkCompositeTypes(args)
        let snapshot = await host.readSnapshot(), size = snapshot.renderSettings
        let canvas = snapshot.compositeGraph?.canvas ?? CompositeCanvas(width: size.width, height: size.height)
        switch action {
        case "operations": return .json(.object(["operations": .array(CompositeOperation.menu(canvas: canvas).map(Self.describe)),
                                                 "looks": .array(CompositeLook.allCases.map { .object(["look": .string($0.rawValue), "help": .string($0.help)]) })]))
        case "inspect": return try compositeReport(snapshot)
        case "render": return try renderComposite(args, snapshot: snapshot)
        default: break
        }

        var graph = snapshot.compositeGraph ?? .starter(canvas: canvas)
        func node(_ text: String) throws -> NodeID {
            if let id = NodeID(uuidString: text), graph.nodes.contains(where: { $0.id == id }) { return id }
            let found = graph.nodes.filter { Self.compositeName($0) == text }
            guard let first = found.first else { throw compositeError("There is no node ‘\(text)’. The graph has \(graph.nodes.map(Self.compositeName).joined(separator: ", ")).") }
            guard found.count == 1 else { throw compositeError("Several nodes are called ‘\(text)’. Use the UUID from inspect.") }
            return first.id
        }
        func chosen() throws -> Set<NodeID> {
            if let names = args["names"]?.arrayValue {
                guard !names.isEmpty else { throw compositeError("Name at least one node.") }
                return try Set(names.map { raw in
                    guard let name = raw.stringValue else { throw compositeError("Give node names as text.") }
                    return try node(name)
                })
            }
            return [try node(try requireString("node", in: args))]
        }
        func connect(_ inputs: JSONValue?, to id: NodeID, named: (String) throws -> NodeID) throws {
            guard let inputs else { return }
            guard let given = inputs.objectValue else { throw compositeError("inputs is an object of input names and node names.") }
            for (port, from) in given.sorted(by: { $0.key < $1.key }) {
                guard let from = from.stringValue else { throw compositeError("Name the node that goes into \(port).") }
                try graph.connect(try named(from), to: id, port: port)
            }
        }

        let label: String
        switch action {
        case "look":
            let name = try requireString("look", in: args)
            guard let look = CompositeLook(rawValue: name) else { throw compositeError("Looks are \(CompositeLook.allCases.map(\.rawValue).joined(separator: ", ")).") }
            let objects = try (args["objects"]?.arrayValue ?? []).map { try resolveObject($0.stringValue ?? "", in: snapshot).id }
            let distance = try args["distance"]?.doubleValue ?? shot(args, snapshot: snapshot, width: canvas.width, height: canvas.height).subjectDistance(objects) ?? 5
            var next = try look.graph(canvas: canvas, options: .init(distance: distance, objects: objects))
            next.isActive = graph.isActive
            graph = next
            label = "Apply \(look.title)"
        case "build":
            guard let given = args["nodes"]?.arrayValue, !given.isEmpty else { throw compositeError("Provide nodes for build.") }
            guard given.count <= 512 else { throw compositeError("A graph takes up to 512 nodes.") }
            var next = CompositeGraph.starter(canvas: canvas), ids = [String: NodeID]()
            next.isActive = graph.isActive
            next.sources = (graph.sources ?? [:]).merging(["Render": graph.sources?["Render"] ?? .shot]) { a, _ in a }
            let starter = next.nodes[0].id
            for raw in given {
                guard let item = raw.objectValue else { throw compositeError("Each node is an object with name and operation.") }
                let name = try requireString("name", in: item)
                guard ids[name] == nil else { throw compositeError("Two nodes are called ‘\(name)’.") }
                let id = try next.add(try operation(try requireString("operation", in: item), item, canvas: canvas, snapshot: snapshot), name: name)
                ids[name] = id
                if item["muted"]?.boolValue == true { try next.setMuted(true, [id]) }
            }
            func named(_ name: String) throws -> NodeID {
                guard let id = ids[name] else { throw compositeError("There is no node ‘\(name)’ among the given nodes.") }
                return id
            }
            graph = next
            for raw in given { try connect(raw.objectValue?["inputs"], to: named(raw.objectValue?["name"]?.stringValue ?? ""), named: named) }
            guard let end = try args["node"]?.stringValue.map(named) ?? given.last?.objectValue?["name"]?.stringValue.map(named) else { throw compositeError("Name the node to output.") }
            graph.outputs[0].node = end
            try graph.remove([starter])
            graph.tidy()
            label = "Build Compositing"
        case "add":
            let place: SIMD2<Double>? = if let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue { [x, y] } else { nil }
            let id = try graph.add(try operation(try requireString("operation", in: args), args, canvas: canvas, snapshot: snapshot), name: args["name"]?.stringValue ?? "", at: place)
            try connect(args["inputs"], to: id, named: node)
            if place == nil, let old = graph.layout {
                // A free place under everything else.
                graph.layout?[id] = [old.values.map(\.x).min() ?? 0, (old.values.map(\.y).max() ?? 0) + 240]
            }
            label = "Add \(graph.nodes[graph.nodes.count - 1].operation.info.title)"
        case "insert":
            let new = try operation(try requireString("operation", in: args), args, canvas: canvas, snapshot: snapshot)
            let wish = CGPoint(x: args["x"]?.doubleValue ?? 0, y: args["y"]?.doubleValue ?? 0)
            guard abs(wish.x) <= 1_000_000, abs(wish.y) <= 1_000_000 else { throw compositeError("That place is too far away.") }
            let wire = try args["from"]?.stringValue.map { NodeSocketID(node: try node($0), socket: CompositeCardLayout.resultName, output: true) }
            let id = try graph.insert(new, near: wish, after: try args["node"]?.stringValue.map(node), wire: wire, pictures: true)
            if let name = args["name"]?.stringValue, let i = graph.nodes.firstIndex(where: { $0.id == id }) { graph.nodes[i].name = name }
            label = "Add \(new.info.title)"
        case "pick":
            let id = try node(try requireString("node", in: args))
            guard case .effect(let effect)? = graph.node(id)?.operation, effect.kind == .objectMask || effect.kind == .materialMask else { throw compositeError("Pick for a node that masks objects or materials.") }
            guard let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue, (0...1).contains(x), (0...1).contains(y) else { throw compositeError("Provide x and y from 0 to 1.") }
            guard let spot = try shot(args, snapshot: snapshot, width: canvas.width, height: canvas.height).spot(at: [x, y]) else { throw compositeError("There is nothing at that spot. Choose a place on an object.") }
            try graph.toggleTarget(spot.target(for: effect), on: id)
            label = "Change \(effect.kind == .objectMask ? "Objects" : "Materials")"
        case "set":
            let id = try node(try requireString("node", in: args)), i = graph.nodes.firstIndex { $0.id == id }!
            if let settings = args["settings"]?.objectValue, settings["socket"] == nil, let pass = Self.renderPass(settings["pass"], in: snapshot) { try graph.read(pass, on: id) }
            graph.nodes[i].operation = try configured(graph.nodes[i].operation, args, snapshot: snapshot)
            if let name = args["name"]?.stringValue { graph.nodes[i].name = name }
            if let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue { graph.layout = (graph.layout ?? [:]).merging([id: [x, y]]) { $1 } }
            try connect(args["inputs"], to: id, named: node)
            label = "Change \(graph.nodes[i].operation.info.title)"
        case "connect":
            let from = try node(try requireString("from", in: args)), to = try node(try requireString("node", in: args))
            let source = graph.nodes.first { $0.id == from }!.operation.socket, ports = graph.nodes.first { $0.id == to }!.operation.ports
            guard let port = args["input"]?.stringValue ?? (ports.first { $0.socket == source } ?? ports.first { source.connects(to: $0.socket) })?.name else { throw compositeError("This node has no input that fits.") }
            try graph.connect(from, to: to, port: port)
            label = "Connect"
        case "disconnect":
            let id = try node(try requireString("node", in: args))
            if let port = args["input"]?.stringValue {
                guard graph.links.contains(where: { $0.toNodeID == id && $0.toSocket == port }) else { throw compositeError("Nothing is connected to ‘\(port)’.") }
                graph.disconnect(id, port: port)
            } else {
                guard !graph.linkedInputs(of: id).isEmpty else { throw compositeError("Nothing is connected to this node.") }
                graph.disconnectAll(id)
            }
            label = "Disconnect"
        case "remove":
            try graph.remove(try chosen())
            label = "Remove"
        case "duplicate":
            try graph.duplicate(try chosen())
            label = "Duplicate"
        case "mute":
            let isMuted = args["on"]?.boolValue ?? true
            try graph.setMuted(isMuted, try chosen())
            label = isMuted ? "Mute" : "Unmute"
        case "output":
            graph.outputs[0].node = try node(try requireString("node", in: args))
            label = "Change Output"
        case "source":
            let source: CompositeSource, title: String
            if let text = args["picture"]?.stringValue {
                guard args["scene"] == nil, args["layer"] == nil, args["camera"] == nil else { throw compositeError("A source is a picture or a render, not both.") }
                guard let image = ImageID(uuidString: text).flatMap({ snapshot.images[$0] }) ?? snapshot.images.values.filter({ $0.name == text }).min(by: { $0.id < $1.id }) else {
                    throw compositeError("The project has no image ‘\(text)’. Import it first.")
                }
                (source, title) = (.picture(image.id), image.name)
            } else {
                let scenes = snapshot.sceneLayout?.scenes ?? []
                let scene = try args["scene"]?.stringValue.map { text in
                    guard let found = scenes.first(where: { $0.id.uuidString == text || $0.name == text }) else { throw compositeError("There is no scene ‘\(text)’.") }
                    return found
                }
                let layer = try args["layer"]?.stringValue.map { text in
                    guard let found = (scene ?? snapshot.sceneLayout?.activeScene)?.layers.first(where: { $0.id.uuidString == text || $0.name == text }) else { throw compositeError("That scene has no view layer ‘\(text)’.") }
                    return found
                }
                let camera = try args["camera"]?.stringValue.map { text in
                    let object = try resolveObject(text, in: snapshot)
                    guard object.kind.cameraData != nil else { throw compositeError("‘\(object.name)’ is not a camera.") }
                    return object
                }
                (source, title) = (.render(scene: scene?.id, layer: layer?.id, camera: camera?.id), camera?.name ?? layer?.name ?? scene?.name ?? "Render")
            }
            if let target = args["node"]?.stringValue {
                // As the picker on the card does it: one node reads it, under a name of its own.
                try graph.use(source, named: args["name"]?.stringValue ?? title, on: try node(target))
            } else {
                graph.sources = (graph.sources ?? [:]).merging([try requireString("name", in: args): source]) { $1 }
            }
            label = "Change Source"
        case "tidy":
            graph.tidy()
            label = "Tidy Compositing"
        case "activate":
            graph.isActive = args["on"]?.boolValue ?? true
            label = graph.isActive == true ? "Use Compositing in Renders" : "Render Without Compositing"
        default:
            guard snapshot.compositeGraph != nil else { throw compositeError("The project has no compositing graph.") }
            return try await applyComposite(nil, label: "Remove Compositing", from: snapshot)
        }
        return try await applyComposite(graph, label: label, from: snapshot)
    }

    private func applyComposite(_ graph: CompositeGraph?, label: String, from snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        try graph?.validateStructure()
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
        return try compositeReport(try await host.applyCommand(.setCompositeGraph(graph), label: label).snapshot)
    }

    // MARK: Values

    private func operation(_ type: String, _ item: [String: JSONValue], canvas: CompositeCanvas, snapshot: DocumentSnapshot) throws -> CompositeOperation {
        guard let operation = CompositeOperation.named(type, canvas: canvas) else {
            throw compositeError("There is no operation ‘\(type)’. Known ones are \(CompositeOperation.menu(canvas: canvas).map(\.typeName).joined(separator: ", ")).")
        }
        return try configured(operation, item, snapshot: snapshot)
    }

    private func configured(_ operation: CompositeOperation, _ item: [String: JSONValue], snapshot: DocumentSnapshot) throws -> CompositeOperation {
        var next = operation
        let title = operation.info.title
        func edit(_ change: (inout CompositeEffect) throws -> Void) throws {
            guard case .effect(var effect) = next else { return }
            try change(&effect)
            try effect.validate(stored: true)
            next = .effect(effect)
        }
        if let raw = item["settings"] {
            guard let settings = raw.objectValue else { throw compositeError("settings is an object of setting names and values.") }
            for (key, value) in settings.sorted(by: { $0.key < $1.key }) {
                let control = operation.info.settings.first { $0.key == key }?.control
                switch control {
                case .ramp:
                    let stops = try (value.arrayValue ?? []).map { raw -> CompositeEffect.Stop in
                        guard let at = raw.objectValue?["at"]?.doubleValue, let color = raw.objectValue?["color"].flatMap(Self.compositeColor) else {
                            throw compositeError("ramp is a list of {\"at\": 0 to 1, \"color\": [red, green, blue, opacity]} in linear light.")
                        }
                        return .init(at, color)
                    }
                    guard (1...CompositeEffect.rampLimit).contains(stops.count) else { throw compositeError("A ramp has 1 to \(CompositeEffect.rampLimit) colors.") }
                    try edit { $0.stops = stops }
                case .curves:
                    for (name, raw) in value.objectValue ?? ["": .null] {
                        guard let channel = CompositeEffect.Channel(rawValue: name) else { throw compositeError("curves holds point lists for all, red, green and blue.") }
                        let points = try (raw.arrayValue ?? []).map { pair -> SIMD2<Double> in
                            guard let p = pair.arrayValue, p.count == 2, let x = p[0].doubleValue, let y = p[1].doubleValue else { throw compositeError("Curve points are pairs from 0 to 1.") }
                            return [x, y]
                        }
                        guard points.count >= 2 else { throw compositeError("A curve has at least two points.") }
                        try edit { $0[curve: channel] = points }
                    }
                case .objects, .materials: throw compositeError("Use objects or materials beside settings to choose what the mask covers.")
                default:
                    let isColor = if case .color = operation.info.settings.first(where: { $0.key == key })?.standard { true } else { false }
                    guard let converted = isColor ? Self.compositeColor(value).map({ .color($0) }) : Self.compositeValue(value) else { throw compositeError("\(key) in \(title) does not take this kind of value.") }
                    try next.set(key, converted)
                }
            }
        }
        // What a part of the render carries follows from its name, as in the picker on the card.
        if case .input(var reference) = next, let settings = item["settings"]?.objectValue, settings["socket"] == nil, let pass = Self.renderPass(settings["pass"], in: snapshot) {
            reference.socket = pass.socket
            next = .input(reference)
        }
        for (key, kind) in [("objects", CompositeEffectKind.objectMask), ("materials", .materialMask)] where item[key] != nil {
            guard case .effect(let effect) = next, effect.kind == kind else { throw compositeError("\(key) belongs to \(kind.rawValue).") }
            guard let names = item[key]?.arrayValue, names.count <= CompositeEffect.targetLimit else { throw compositeError("\(key) is a list of up to \(CompositeEffect.targetLimit) names.") }
            let ids = try names.map { raw -> UUID in
                let name = raw.stringValue ?? ""
                if kind == .objectMask { return try resolveObject(name, in: snapshot).id.rawValue }
                guard let id = MaterialID(uuidString: name).flatMap({ snapshot.materials[$0]?.id }) ?? snapshot.materials.values.filter({ $0.name == name }).map(\.id).min() else {
                    throw compositeError("There is no material ‘\(name)’.")
                }
                return id.rawValue
            }
            try edit { $0.targets = ids }
        }
        return next
    }

    private static func renderPass(_ name: JSONValue?, in snapshot: DocumentSnapshot) -> CompositeRenderPass? {
        name?.stringValue.flatMap { name in CompositeRenderPass.all(custom: snapshot.shaderAOVs).first { $0.pass == name } }
    }

    /// The shot that the canvas shows at a frame.
    private func shot(_ args: [String: JSONValue], snapshot: DocumentSnapshot, width: Int, height: Int) throws -> FrameFilmRequest {
        let frame = args["frame"]?.intValue.flatMap { Int(exactly: $0) } ?? 0
        guard (0...1_000_000).contains(frame) else { throw compositeError("frame goes from 0 to 1000000.") }
        let clip = snapshot.renderSettings.activeClipID
        return FrameFilmRequest(snapshot: snapshot, clip: clip, tick: clip.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24),
                                width: width, height: height)
    }

    private static func compositeColor(_ raw: JSONValue) -> SIMD4<Double>? {
        guard let parts = raw.arrayValue?.compactMap(\.doubleValue), parts.count == raw.arrayValue?.count, parts.count == 3 || parts.count == 4 else { return nil }
        return [parts[0], parts[1], parts[2], parts.count == 4 ? parts[3] : 1]
    }

    private static func compositeValue(_ raw: JSONValue) -> NodeValue? {
        switch raw {
        case .bool(let on): .bool(on)
        case .string(let text): .string(text)
        case .int, .double: raw.doubleValue.map { .float($0) }
        case .array: raw.vec3Value.map { .vec3($0) }
        default: nil
        }
    }

    private func checkCompositeTypes(_ args: [String: JSONValue]) throws {
        let fields = Self.compositingSchemas[0].inputSchema.objectValue?["properties"]?.objectValue ?? [:]
        for (key, value) in args.sorted(by: { $0.key < $1.key }) {
            guard let field = fields[key]?.objectValue else { throw compositeError("There is no parameter ‘\(key)’.") }
            switch field["type"]?.stringValue {
            case "string": guard value.stringValue != nil else { throw compositeError("Provide text for \(key).") }
            case "boolean": guard value.boolValue != nil else { throw compositeError("Provide true or false for \(key).") }
            case "number": guard value.doubleValue?.isFinite == true else { throw compositeError("Provide a number for \(key).") }
            case "integer": guard value.intValue != nil else { throw compositeError("Provide a whole number for \(key).") }
            case "array": guard value.arrayValue != nil else { throw compositeError("Provide a list for \(key).") }
            case "object": guard value.objectValue != nil else { throw compositeError("Provide an object for \(key).") }
            default: break
            }
        }
    }

    // MARK: Reports

    private static func compositeName(_ node: CompositeNode) -> String { node.name.isEmpty ? node.operation.info.title : node.name }

    private static func json(_ value: NodeValue) -> JSONValue {
        switch value {
        case .float(let x): .double(x)
        case .int(let n): .int(Int64(n))
        case .bool(let on): .bool(on)
        case .string(let text): .string(text)
        case .vec3(let v): .array([.double(v.x), .double(v.y), .double(v.z)])
        case .color(let c): .array([.double(c.x), .double(c.y), .double(c.z), .double(c.w)])
        }
    }

    private static func describe(_ operation: CompositeOperation) -> JSONValue {
        let info = operation.info
        return .object([
            "operation": .string(operation.typeName), "title": .string(info.title), "help": .string(info.help), "category": .string(info.category.rawValue), "result": .string(info.output.rawValue),
            "inputs": .array(info.ports.map { .object(["input": .string($0.name), "takes": .string($0.socket.rawValue)]) }),
            "settings": .array(info.settings.map { setting in
                var entry: [String: JSONValue] = ["setting": .string(setting.key), "label": .string(setting.label)]
                if setting.control == .plain || setting.control == .source { entry["default"] = json(setting.standard) }
                if let range = setting.range { entry["from"] = .double(range.lowerBound); entry["to"] = .double(range.upperBound) }
                if !setting.choices.isEmpty { entry["choices"] = .array(setting.choices.map { .string($0.value) }) }
                if !setting.help.isEmpty { entry["help"] = .string(setting.help) }
                if setting.isPixels { entry["unit"] = .string("pixels of the canvas") }
                return .object(entry)
            })
        ])
    }

    private func compositeReport(_ snapshot: DocumentSnapshot) throws -> MCPToolCallResult {
        guard let graph = snapshot.compositeGraph else { return .json(.object(["graph": .null, "usedInRenders": .bool(false)])) }
        let nodes = graph.nodes.map { node -> JSONValue in
            var entry: [String: JSONValue] = ["id": .string(node.id.uuidString), "name": .string(Self.compositeName(node)), "operation": .string(node.operation.typeName)]
            var settings = [String: JSONValue]()
            for setting in node.operation.info.settings {
                switch setting.control {
                case .ramp:
                    if case .effect(let effect) = node.operation { settings[setting.key] = .array(effect.stops.map { .object(["at": .double($0.position), "color": Self.json(.color($0.color))]) }) }
                case .curves:
                    if case .effect(let effect) = node.operation {
                        settings[setting.key] = .object(Dictionary(uniqueKeysWithValues: CompositeEffect.Channel.allCases.map { c in (c.rawValue, .array(effect[curve: c].map { .array([.double($0.x), .double($0.y)]) })) }))
                    }
                case .objects:
                    if case .effect(let effect) = node.operation { entry["objects"] = .array(effect.targets.map { .string(snapshot.objects[ObjectID($0)]?.name ?? "missing \($0.uuidString)") }) }
                case .materials:
                    if case .effect(let effect) = node.operation { entry["materials"] = .array(effect.targets.map { .string(snapshot.materials[MaterialID($0)]?.name ?? "missing \($0.uuidString)") }) }
                default: settings[setting.key] = Self.json(node.operation.value(setting.key))
                }
            }
            entry["settings"] = .object(settings)
            let inputs = graph.links.filter { $0.toNodeID == node.id }.compactMap { link in graph.nodes.first { $0.id == link.fromNodeID }.map { (link.toSocket, JSONValue.string($0.id.uuidString)) } }
            entry["inputs"] = .object(Dictionary(inputs) { a, _ in a })
            if graph.muted?.contains(node.id) == true { entry["muted"] = .bool(true) }
            return .object(entry)
        }
        return .json(.object([
            "usedInRenders": .bool(graph.isActive == true),
            "canvas": .object(["width": .int(Int64(graph.canvas.width)), "height": .int(Int64(graph.canvas.height))]),
            "output": .string(graph.outputs[0].node.uuidString),
            "nodes": .array(nodes),
            "sources": .object(Dictionary(uniqueKeysWithValues: (graph.sources ?? [:]).map { name, source in
                switch source {
                case .picture(let id): (name, .object(["picture": .string(snapshot.images[id]?.name ?? "missing")]))
                case .render(let scene, let layer, let camera):
                    (name, .object(["scene": scene.map { .string($0.uuidString) } ?? .string("active"), "layer": layer.map { .string($0.uuidString) } ?? .string("active"),
                                    "camera": camera.map { .string($0.uuidString) } ?? .string("shot")]))
                }
            }))
        ]))
    }

    private func renderComposite(_ args: [String: JSONValue], snapshot: DocumentSnapshot) throws -> MCPToolCallResult {
        guard let graph = snapshot.compositeGraph else { throw compositeError("The project has no compositing graph. Apply a look or build one first.") }
        let path = try requireString("path", in: args), url = URL(fileURLWithPath: path)
        guard url.pathExtension.lowercased() == "png" else { throw compositeError("path must end in .png.") }
        let width = args["width"]?.intValue.flatMap { Int(exactly: $0) } ?? graph.canvas.width
        let limits = RenderSettings.minDimension...RenderSettings.maxDimension
        guard limits.contains(width) else { throw compositeError("Pictures can be \(limits.lowerBound) to \(limits.upperBound) pixels wide here.") }
        let height = args["height"]?.intValue.flatMap { Int(exactly: $0) } ?? max(1, Int((Double(width) * Double(graph.canvas.height) / Double(graph.canvas.width)).rounded()))
        guard limits.contains(height) else { throw compositeError("Pictures can be \(limits.lowerBound) to \(limits.upperBound) pixels high here.") }
        let engine = try renderEngineKind(args, or: .pathTracer), isTraced = engine == .pathTracer
        try refuseMotionBlur(args, on: engine)
        let samples = args["samples"]?.intValue.flatMap { Int(exactly: $0) } ?? (isTraced ? 32 : 4)
        guard isTraced ? (1...1024).contains(samples) : samples == 1 || samples == 4 else { throw compositeError(isTraced ? "samples goes from 1 to 1024." : "samples is 1 or 4 for raster.") }
        var node = graph.outputs[0].node
        if let text = args["node"]?.stringValue {
            let found = graph.nodes.filter { $0.id.uuidString == text || Self.compositeName($0) == text }
            guard found.count == 1 else { throw compositeError(found.isEmpty ? "There is no node ‘\(text)’." : "Several nodes are called ‘\(text)’. Use the UUID from inspect.") }
            node = found[0].id
        }
        var request = try shot(args, snapshot: snapshot, width: width, height: height)
        request.engine = engine
        if isTraced {
            request.tracing = try tracingSettings(args, in: snapshot.renderSettings)
            request.tracing.samplesPerPixel = samples
        }
        request.samplesPerPixel = samples
        request.region = try renderRegion(args, width: width, height: height)
        request.isTransparent = args["transparent"]?.boolValue ?? false
        if args["draft"]?.boolValue == true { request.quality = .viewport }
        try renderEngine.compositor.png(graph, of: request, showing: node) { Task.isCancelled }.write(to: url, options: .atomic)
        return .json(.object(["path": .string(url.path), "node": .string(node.uuidString), "width": .int(Int64(width)), "height": .int(Int64(height)), "samples": .int(Int64(samples)), "engine": .string(isTraced ? "pathtracer" : "raster"),
                              "note": .string("Colors look as in a render of the project. Masks and distances are shown plainly, without exposure and tone mapping.")]))
    }
}
