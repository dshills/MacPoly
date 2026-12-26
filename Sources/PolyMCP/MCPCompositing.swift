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
            MCPToolSchema(name: "composite_graph", description: "Edit the project's compositing graph, which finishes renders after the image is made: color, glow, blur by distance, masks, blending and more. operations lists every operation with inputs and settings. look finishes the shot in a ready look, such as cinema, noir or dreamy, uses it in renders and returns a quick picture; light and objects stay as they are. It replaces the graph. build replaces it with your own nodes. add, set, connect, disconnect, remove, duplicate, mute, output, source and tidy change it. activate uses it in renders or not. render returns the picture of any node, or writes it to a PNG file. clear removes the graph. Every change is one undo step. insert puts an operation into the chain after a node and wires what it needs. pick adds the object or material at a place in the picture to a mask, or takes it out.",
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
                    "on": S.boolean("For activate and mute, default true. For look: whether renders use it. Default is yes, unless activate switched the graph off."),
                    "colors": S.string("For output, with or without node: scene gives the finished picture the exposure and tone mapping of the scene, file leaves the colors of images as they are. Default is file when nothing in the graph is a render.", enumValues: CompositeTone.allCases.map(\.rawValue)),
                    "scene": S.string("For source: scene name or UUID."),
                    "layer": S.string("For source: view layer name or UUID."),
                    "camera": S.string("For source: camera object name or UUID."),
                    "picture": S.string("For source: project image name or UUID, instead of a render. With node, that node reads the source; without it, the source called name changes for every node that reads it."),
                    "x": S.number("Place of the card. For pick: place in the picture, 0 at the left to 1."), "y": S.number("Place of the card. For pick: place in the picture, 0 at the top to 1."),
                    "path": S.string("PNG file to write, for render. Without it the picture comes back in the reply."),
                    "includeImage": S.boolean("Put the picture in the reply. For look the default is true, for render only without path."),
                    "width": S.integer("For render. Default is the render width of the project."),
                    "height": S.integer("For render. Default follows the width."),
                    "frame": S.integer("For render, pick and look. Default 0."),
                    "samples": S.integer("For render. Path tracing samples, 1 to 1024, default 32. For raster 1 or 4, default 4."),
                    "engine": S.string("For render: raster is Quick, pathtracer is Realistic. Default pathtracer.", enumValues: ["raster", "pathtracer"]),
                    "spp": S.integer("For the pathtracer, the same as samples, which wins."),
                    "quality": tracingProperties["quality"]!, "apertureFStop": tracingProperties["apertureFStop"]!, "focusDistance": tracingProperties["focusDistance"]!,
                    "bounces": S.integer("Path tracer maximum bounces for render (1-16, default 6)."),
                    "denoise": S.boolean("Remove path tracer noise for render (default true)."),
                    "sceneGlow": S.boolean("Path tracer: the scene's glow. Default from the project, or true."),
                    "tameDots": tameDotsProperty,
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

        let graph = snapshot.compositeGraph ?? .starter(canvas: canvas)
        func node(_ text: String) throws -> NodeID {
            if let id = NodeID(uuidString: text), graph.nodes.contains(where: { $0.id == id }) { return id }
            let found = graph.nodes.filter { graph.title(of: $0.id) == text }
            guard let first = found.first else { throw compositeError("There is no node ‘\(text)’. The graph has \(graph.nodes.map { graph.title(of: $0.id) }.joined(separator: ", ")).") }
            guard found.count == 1 else { throw compositeError("Several nodes are called ‘\(text)’. Use the UUID from inspect.") }
            return first.id
        }
        func inputs(_ raw: JSONValue?, named: (String) throws -> NodeID) throws -> [String: NodeID] {
            guard let raw else { return [:] }
            guard let given = raw.objectValue else { throw compositeError("inputs is an object of input names and node names.") }
            return try Dictionary(uniqueKeysWithValues: given.map { port, from in
                guard let from = from.stringValue else { throw compositeError("Name the node that goes into \(port).") }
                return (port, try named(from))
            })
        }

        // Two actions have no request of their own: one makes a whole graph, the other looks at the picture.
        switch action {
        case "build": return try await applyComposite(try built(args, on: graph, snapshot: snapshot, inputs: inputs), label: "Build Compositing", from: snapshot)
        case "pick":
            let id = try node(try requireString("node", in: args))
            guard case .effect(let effect)? = graph.node(id)?.operation, effect.kind == .objectMask || effect.kind == .materialMask else { throw compositeError("Pick for a node that masks objects or materials.") }
            guard let x = args["x"]?.doubleValue, let y = args["y"]?.doubleValue, (0...1).contains(x), (0...1).contains(y) else { throw compositeError("Provide x and y from 0 to 1.") }
            guard let spot = try shot(args, snapshot: snapshot, width: canvas.width, height: canvas.height).spot(at: [x, y]) else { throw compositeError("There is nothing at that spot. Choose a place on an object.") }
            var next = graph
            try next.toggleTarget(spot.target(for: effect), on: id)
            return try await applyComposite(next, label: "Change \(effect.kind == .objectMask ? "Objects" : "Materials")", from: snapshot)
        default: break
        }

        guard let kind = CompositeRequest.Action(rawValue: action) else { throw compositeError("There is no action ‘\(action)’.") }
        var request = try request(kind, args, snapshot: snapshot)
        let needsNode: Set<CompositeRequest.Action> = [.set, .connect, .disconnect], takesNames: Set<CompositeRequest.Action> = [.remove, .duplicate, .mute]
        if needsNode.contains(kind) || (takesNames.contains(kind) && args["names"] == nil) { _ = try requireString("node", in: args) }
        if kind == .output {
            if let colors = args["colors"]?.stringValue {
                guard let tone = CompositeTone(rawValue: colors) else { throw compositeError("colors is \(CompositeTone.allCases.map(\.rawValue).joined(separator: " or ")).") }
                request.tone = tone
            } else { _ = try requireString("node", in: args) }
        }
        if kind != .add { request.node = try args["node"]?.stringValue.map(node) }
        if takesNames.contains(kind), let names = args["names"]?.arrayValue {
            request.nodes = try Set(names.map { raw in
                guard let name = raw.stringValue else { throw compositeError("Give node names as text.") }
                return try node(name)
            })
        }
        if kind == .connect { _ = try requireString("from", in: args) }
        request.from = try args["from"]?.stringValue.map(node)
        request.input = args["input"]?.stringValue
        request.inputs = try inputs(args["inputs"], named: node)
        request.on = args["on"]?.boolValue
        switch kind {
        case .look:
            request.look = try requireString("look", in: args)
            guard CompositeLook(rawValue: request.look!) != nil else { break }
            request.distance = try args["distance"]?.doubleValue ?? shot(args, snapshot: snapshot, width: canvas.width, height: canvas.height).subjectDistance(request.objects ?? [])
        case .source: request.source = try source(args, snapshot: snapshot)
        default: break
        }
        let edit = try snapshot.prepare(request)
        let report = try await applyComposite(edit.graph, label: edit.label, from: snapshot)
        guard kind == .look, args["includeImage"]?.boolValue != false else { return report }
        return withPicture(report, args, of: await host.readSnapshot())
    }

    private func built(_ args: [String: JSONValue], on old: CompositeGraph, snapshot: DocumentSnapshot,
                       inputs: (JSONValue?, (String) throws -> NodeID) throws -> [String: NodeID]) throws -> CompositeGraph {
        guard let given = args["nodes"]?.arrayValue, !given.isEmpty else { throw compositeError("Provide nodes for build.") }
        guard given.count <= 512 else { throw compositeError("A graph takes up to 512 nodes.") }
        let canvas = old.canvas
        var next = CompositeGraph.starter(canvas: canvas), ids = [String: NodeID]()
        next.isActive = old.isActive
        next.sources = (old.sources ?? [:]).merging(["Render": old.sources?["Render"] ?? .shot]) { a, _ in a }
        let starter = next.nodes[0].id
        for raw in given {
            guard let item = raw.objectValue else { throw compositeError("Each node is an object with name and operation.") }
            let name = try requireString("name", in: item), type = try requireString("operation", in: item)
            guard ids[name] == nil else { throw compositeError("Two nodes are called ‘\(name)’.") }
            guard var operation = CompositeOperation.named(type, canvas: canvas) else {
                throw compositeError("There is no operation ‘\(type)’. Known ones are \(CompositeOperation.menu(canvas: canvas).map(\.typeName).joined(separator: ", ")).")
            }
            try snapshot.configure(&operation, try request(.add, item, snapshot: snapshot))
            let id = try next.add(operation, name: name)
            ids[name] = id
            if item["muted"]?.boolValue == true { try next.setMuted(true, [id]) }
        }
        func named(_ name: String) throws -> NodeID {
            guard let id = ids[name] else { throw compositeError("There is no node ‘\(name)’ among the given nodes.") }
            return id
        }
        for raw in given {
            let id = try named(raw.objectValue?["name"]?.stringValue ?? "")
            for (port, from) in try inputs(raw.objectValue?["inputs"], named).sorted(by: { $0.key < $1.key }) { try next.connect(from, to: id, port: port) }
        }
        guard let end = try args["node"]?.stringValue.map(named) ?? given.last?.objectValue?["name"]?.stringValue.map(named) else { throw compositeError("Name the node to output.") }
        next.outputs[0].node = end
        try next.remove([starter])
        next.tidy(pictures: true)
        return next
    }

    private func applyComposite(_ graph: CompositeGraph?, label: String, from snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        try graph?.validateStructure()
        guard await host.readSnapshot().revision == snapshot.revision else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The document changed meanwhile. Nothing was applied. Try again.")
        }
        return try compositeReport(try await host.applyCommand(.setCompositeGraph(graph), label: label).snapshot)
    }

    // MARK: Values

    /// Reads what a node holds: its operation, settings, and the objects and materials by name.
    private func request(_ action: CompositeRequest.Action, _ item: [String: JSONValue], snapshot: DocumentSnapshot) throws -> CompositeRequest {
        var request = CompositeRequest(action)
        (request.operation, request.name, request.x, request.y) = (item["operation"]?.stringValue, item["name"]?.stringValue, item["x"]?.doubleValue, item["y"]?.doubleValue)
        if let raw = item["settings"] {
            guard let settings = raw.objectValue else { throw compositeError("settings is an object of setting names and values.") }
            for (key, value) in settings {
                switch (key, value) {
                case ("ramp", .array(let stops)) where stops.contains { $0.objectValue != nil }:
                    request.settings[key] = .numbers(try stops.flatMap { stop -> [Double] in
                        guard let at = stop.objectValue?["at"]?.doubleValue, let color = stop.objectValue?["color"].flatMap(Self.numbers), color.count == 3 || color.count == 4 else {
                            throw compositeError("ramp is a list of {\"at\": 0 to 1, \"color\": [red, green, blue, opacity]} in linear light.")
                        }
                        return [at] + color + (color.count == 3 ? [1] : [])
                    })
                case ("curves", .object(let channels)):
                    for (channel, points) in channels {
                        guard CompositeEffect.Channel(rawValue: channel) != nil else { throw compositeError("curves holds point lists for all, red, green and blue.") }
                        guard let pairs = points.arrayValue?.map(Self.numbers), !pairs.contains(where: { $0?.count != 2 }) else { throw compositeError("Curve points are pairs from 0 to 1.") }
                        request.settings[channel] = .numbers(pairs.flatMap { $0 ?? [] })
                    }
                default:
                    guard let input = Self.input(value) else { throw compositeError("\(key) does not take this kind of value.") }
                    request.settings[key] = input
                }
            }
        }
        request.objects = try item["objects"]?.arrayValue?.map { try resolveObject($0.stringValue ?? "", in: snapshot).id }
        request.materials = try item["materials"]?.arrayValue?.map { raw in
            let name = raw.stringValue ?? ""
            guard let id = MaterialID(uuidString: name).flatMap({ snapshot.materials[$0]?.id }) ?? snapshot.materials.values.filter({ $0.name == name }).map(\.id).min() else {
                throw compositeError("There is no material ‘\(name)’.")
            }
            return id
        }
        return request
    }

    private func source(_ args: [String: JSONValue], snapshot: DocumentSnapshot) throws -> CompositeSource {
        if let text = args["picture"]?.stringValue {
            guard args["scene"] == nil, args["layer"] == nil, args["camera"] == nil else { throw compositeError("A source is a picture or a render, not both.") }
            guard let image = ImageID(uuidString: text).flatMap({ snapshot.images[$0] }) ?? snapshot.images.values.filter({ $0.name == text }).min(by: { $0.id < $1.id }) else {
                throw compositeError("The project has no image ‘\(text)’. Import it first.")
            }
            return .picture(image.id)
        }
        let scene = try args["scene"]?.stringValue.map { text in
            guard let found = snapshot.sceneLayout?.scenes.first(where: { $0.id.uuidString == text || $0.name == text }) else { throw compositeError("There is no scene ‘\(text)’.") }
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
        return .render(scene: scene?.id, layer: layer?.id, camera: camera?.id)
    }

    /// The shot that the canvas shows at a frame.
    private func shot(_ args: [String: JSONValue], snapshot: DocumentSnapshot, width: Int, height: Int) throws -> FrameFilmRequest {
        let frame = args["frame"]?.intValue.flatMap { Int(exactly: $0) } ?? 0
        guard (0...1_000_000).contains(frame) else { throw compositeError("frame goes from 0 to 1000000.") }
        let clip = snapshot.renderSettings.activeClipID
        return FrameFilmRequest(snapshot: snapshot, clip: clip, tick: clip.flatMap { snapshot.clips[$0]?.tick(atFrame: frame) } ?? TimeClock.frameToTicks(frame: frame, fps: 24),
                                width: width, height: height)
    }

    private static func numbers(_ raw: JSONValue) -> [Double]? {
        guard let list = raw.arrayValue else { return nil }
        let numbers = list.compactMap(\.doubleValue)
        return numbers.count == list.count ? numbers : nil
    }

    private static func input(_ raw: JSONValue) -> CompositeSettingInput? {
        switch raw {
        case .bool(let on): .value(.bool(on))
        case .string(let text): .value(.string(text))
        case .int, .double: raw.doubleValue.map { .value(.float($0)) }
        case .array: numbers(raw).map { .numbers($0) }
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
            var entry: [String: JSONValue] = ["id": .string(node.id.uuidString), "name": .string(graph.title(of: node.id)), "operation": .string(node.operation.typeName)]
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
            "usedInRenders": .bool(graph.isActive == true), "colors": .string(graph.displayTone.rawValue),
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

    /// The reply to a new look, with a quick picture of it. The look is in the project already, so a picture that fails is only told.
    private func withPicture(_ report: MCPToolCallResult, _ args: [String: JSONValue], of snapshot: DocumentSnapshot) -> MCPToolCallResult {
        var settings = args.filter { ["frame", "width", "height", "samples", "engine", "bounces", "denoise"].contains($0.key) }
        settings["engine"] = settings["engine"] ?? .string("raster")
        do {
            let picture = try renderComposite(settings, snapshot: snapshot).content.filter { if case .image = $0 { true } else { false } }
            return MCPToolCallResult(content: report.content + picture)
        } catch {
            return MCPToolCallResult(content: report.content + [.text("The look is set. Its picture could not be drawn: \(error.localizedDescription)")])
        }
    }

    private func renderComposite(_ args: [String: JSONValue], snapshot: DocumentSnapshot) throws -> MCPToolCallResult {
        guard let graph = snapshot.compositeGraph else { throw compositeError("The project has no compositing graph. Apply a look or build one first.") }
        let url = args["path"] == nil ? nil : URL(fileURLWithPath: try requireString("path", in: args))
        guard url == nil || url?.pathExtension.lowercased() == "png" else { throw compositeError("path must end in .png.") }
        // A picture in the reply is for looking at. One in a file has the size of a render.
        let width = args["width"]?.intValue.flatMap { Int(exactly: $0) } ?? (url == nil ? min(960, graph.canvas.width) : graph.canvas.width)
        let limits = RenderSettings.minDimension...RenderSettings.maxDimension
        guard limits.contains(width) else { throw compositeError("Pictures can be \(limits.lowerBound) to \(limits.upperBound) pixels wide here.") }
        let height = args["height"]?.intValue.flatMap { Int(exactly: $0) } ?? max(1, Int((Double(width) * Double(graph.canvas.height) / Double(graph.canvas.width)).rounded()))
        guard limits.contains(height) else { throw compositeError("Pictures can be \(limits.lowerBound) to \(limits.upperBound) pixels high here.") }
        let engine = try renderEngineKind(args, or: .pathTracer), isTraced = engine == .pathTracer
        try refuseMotionBlur(args, on: engine)
        let samples = (args["samples"] ?? (isTraced ? args["spp"] : nil))?.intValue.flatMap { Int(exactly: $0) } ?? (isTraced ? 32 : 4)
        guard isTraced ? (1...1024).contains(samples) : samples == 1 || samples == 4 else { throw compositeError(isTraced ? "samples goes from 1 to 1024." : "samples is 1 or 4 for raster.") }
        var node = graph.outputs[0].node
        if let text = args["node"]?.stringValue {
            let found = graph.nodes.filter { $0.id.uuidString == text || graph.title(of: $0.id) == text }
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
        let picture = try renderEngine.compositor.png(graph, of: request, showing: node) { Task.isCancelled }
        try url.map { try picture.write(to: $0, options: .atomic) }
        let shown: [MCPContent] = args["includeImage"]?.boolValue ?? (url == nil) ? [.image(base64Data: picture.base64EncodedString(), mimeType: "image/png")] : []
        return .json(.object(["path": url.map { .string($0.path) } ?? .null, "node": .string(node.uuidString), "width": .int(Int64(width)), "height": .int(Int64(height)), "samples": .int(Int64(samples)), "engine": .string(isTraced ? "pathtracer" : "raster"),
                              "note": .string("Colors look as in a render of the project. Masks and distances are shown plainly, without exposure and tone mapping."
                                                 + (request.region.flatMap { _ in isTraced ? glowRegionNote(snapshot, request.tracing).map { " " + $0 } : nil } ?? ""))]), extraContent: shown)
    }
}
