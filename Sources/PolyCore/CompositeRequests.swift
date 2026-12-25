import CoreGraphics
import Foundation

// Edits of the compositing graph by name. The tool `composite_graph` and the script commands both fill in a request
// and read it here, so they accept and refuse the same.

/// The value of a setting as text formats carry it.
public enum CompositeSettingInput: Sendable, Equatable {
    case value(NodeValue)
    /// A color, three axes, the colors of a ramp by fives, or the points of a curve by twos.
    case numbers([Double])
}

public struct CompositeRequest: Sendable {
    public enum Action: String, CaseIterable, Sendable {
        case look, add, insert, set, connect, disconnect, remove, duplicate, mute, output, source, tidy, activate, clear
    }

    public var action: Action
    public var node: NodeID?
    /// Several nodes to remove, copy or mute.
    public var nodes: Set<NodeID>?
    /// The ID that a new node gets. Any without one.
    public var newNode: NodeID?
    public var operation: String?
    public var name: String?
    public var settings: [String: CompositeSettingInput] = [:]
    public var objects: [ObjectID]?
    public var materials: [MaterialID]?
    public var inputs: [String: NodeID] = [:]
    public var from: NodeID?
    public var input: String?
    public var look: String?
    public var distance: Double?
    public var on: Bool?
    public var source: CompositeSource?
    /// For output. Without a node only the colors change.
    public var tone: CompositeTone?
    public var x, y: Double?

    public init(_ action: Action) { self.action = action }
}

public struct CompositeEdit: Sendable {
    /// Nil takes the graph away.
    public let graph: CompositeGraph?
    public let label: String
    /// The node that was added.
    public var node: NodeID?
}

extension DocumentSnapshot {
    /// What the graph is before anybody edits it.
    public var compositeCanvas: CompositeCanvas { compositeGraph?.canvas ?? CompositeCanvas(width: renderSettings.width, height: renderSettings.height) }

    /// The graph after an edit. Throws the reason if it is not possible.
    public func prepare(_ request: CompositeRequest) throws -> CompositeEdit {
        let canvas = compositeCanvas
        var graph = compositeGraph ?? .starter(canvas: canvas)

        func known(_ id: NodeID?, _ what: String) throws -> NodeID {
            guard let id else { throw CompositeError("Name \(what).") }
            guard graph.node(id) != nil else { throw CompositeError("There is no node \(id.uuidString) in the compositing graph.") }
            return id
        }
        func node() throws -> NodeID { try known(request.node, "the node") }
        func chosen() throws -> Set<NodeID> {
            guard let nodes = request.nodes else { return [try node()] }
            guard !nodes.isEmpty else { throw CompositeError("Name at least one node.") }
            return Set(try nodes.map { try known($0, "the node") })
        }
        func place() throws -> SIMD2<Double>? {
            guard request.x != nil || request.y != nil else { return nil }
            guard let x = request.x, let y = request.y, abs(x) <= 1_000_000, abs(y) <= 1_000_000 else { throw CompositeError("A place needs x and y, both within 1,000,000 of zero.") }
            return [x, y]
        }
        func operation() throws -> CompositeOperation {
            guard var operation = CompositeOperation.named(request.operation ?? "", canvas: canvas) else {
                throw CompositeError("There is no operation ‘\((request.operation ?? "").prefix(64))’. Known ones are \(CompositeOperation.menu(canvas: canvas).map(\.typeName).joined(separator: ", ")).")
            }
            try configure(&operation, request)
            return operation
        }
        func connectInputs(of id: NodeID) throws {
            for (port, from) in request.inputs.sorted(by: { $0.key < $1.key }) { try graph.connect(try known(from, "the node that goes into \(port)"), to: id, port: port) }
        }
        func free() throws -> NodeID {
            guard let id = request.newNode else { return NodeID() }
            guard id != CompositeGraph.outputCard, graph.node(id) == nil else { throw CompositeError("Another node has the ID \(id.uuidString). Choose a new one.") }
            return id
        }

        switch request.action {
        case .look:
            guard let look = CompositeLook(rawValue: request.look ?? "") else { throw CompositeError("Looks are \(CompositeLook.allCases.map(\.rawValue).joined(separator: ", ")).") }
            let distance = request.distance ?? 5
            guard distance.isFinite, (0.001...100_000).contains(distance) else { throw CompositeError("distance goes from 0.001 to 100000 meters.") }
            let isActive = graph.isActive
            graph = try look.graph(canvas: canvas, options: .init(distance: distance, objects: try targets(request.objects ?? [])))
            // Choosing a look means wanting to see it. Only a canvas that somebody switched off stays off.
            graph.isActive = request.on ?? isActive ?? true
            return .init(graph: graph, label: "Apply \(look.title)")

        case .add:
            let spot = try place(), id = try graph.add(try operation(), name: request.name ?? "", at: spot, id: try free())
            try connectInputs(of: id)
            if spot == nil, let old = graph.layout {
                // A free place under everything else.
                graph.layout?[id] = [old.values.map(\.x).min() ?? 0, (old.values.map(\.y).max() ?? 0) + 240]
            }
            return .init(graph: graph, label: "Add \(graph.node(id)!.operation.info.title)", node: id)

        case .insert:
            let new = try operation(), wish = try place() ?? .zero
            let wire = try request.from.map { NodeSocketID(node: try known($0, "the node"), socket: CompositeCardLayout.resultName, output: true) }
            let id = try graph.insert(new, near: CGPoint(x: wish.x, y: wish.y), after: try request.node.map { try known($0, "the node") }, wire: wire, pictures: true, id: try free())
            if let name = request.name { graph.rename(id, name) }
            return .init(graph: graph, label: "Add \(new.info.title)", node: id)

        case .set:
            let id = try node()
            if request.settings["socket"] == nil, let pass = renderPass(request.settings["pass"]) { try graph.read(pass, on: id) }
            try graph.change(id) { try configure(&$0, request) }
            if let name = request.name { graph.rename(id, name) }
            if let spot = try place() { graph.layout = (graph.layout ?? [:]).merging([id: spot]) { $1 } }
            try connectInputs(of: id)
            try graph.validateStructure()
            return .init(graph: graph, label: "Change \(graph.node(id)!.operation.info.title)")

        case .connect:
            let from = try known(request.from, "the node to connect from"), to = try node()
            let source = graph.node(from)!.operation.socket, ports = graph.node(to)!.operation.ports
            guard let port = request.input ?? (ports.first { $0.socket == source } ?? ports.first { source.connects(to: $0.socket) })?.name else { throw CompositeError("This node has no input that fits.") }
            try graph.connect(from, to: to, port: port)
            return .init(graph: graph, label: "Connect")

        case .disconnect:
            let id = try node(), linked = graph.linkedInputs(of: id)
            if let port = request.input {
                guard linked.contains(port) else { throw CompositeError("Nothing is connected to ‘\(port.prefix(64))’.") }
                graph.disconnect(id, port: port)
            } else {
                guard !linked.isEmpty else { throw CompositeError("Nothing is connected to this node.") }
                graph.disconnectAll(id)
            }
            return .init(graph: graph, label: "Disconnect")

        case .remove:
            try graph.remove(try chosen())
            return .init(graph: graph, label: "Remove")

        case .duplicate:
            let ids = try chosen()
            guard request.newNode == nil || ids.count == 1 else { throw CompositeError("Copy one node at a time to choose the ID of the copy.") }
            let new = try free(), copies = try graph.duplicate(ids, as: request.newNode == nil ? [:] : [ids.first!: new])
            return .init(graph: graph, label: "Duplicate", node: ids.count == 1 ? copies.values.first : nil)

        case .mute:
            let isMuted = request.on ?? true
            try graph.setMuted(isMuted, try chosen())
            return .init(graph: graph, label: isMuted ? "Mute" : "Unmute")

        case .output:
            if let tone = request.tone { graph.tone = tone }
            if request.tone == nil || request.node != nil { graph.outputs[0].node = try node() }
            try graph.validateStructure()
            return .init(graph: graph, label: request.node == nil ? "Change Colors" : "Change Output")

        case .source:
            let source = request.source ?? .shot, title = try check(source)
            if let id = request.node {
                // As the picker on the card does it: one node reads it, under a name of its own.
                try graph.use(source, named: request.name ?? title, on: try known(id, "the node"))
            } else {
                guard let name = request.name, !name.isEmpty else { throw CompositeError("Name the source, or the node that reads it.") }
                graph.sources = (graph.sources ?? [:]).merging([name: source]) { $1 }
                try graph.validateStructure()
            }
            return .init(graph: graph, label: "Change Source")

        case .tidy:
            graph.tidy(pictures: true)
            return .init(graph: graph, label: "Tidy Compositing")

        case .activate:
            graph.isActive = request.on ?? true
            return .init(graph: graph, label: graph.isActive == true ? "Use Compositing in Renders" : "Render Without Compositing")

        case .clear:
            guard compositeGraph != nil else { throw CompositeError("The project has no compositing graph.") }
            return .init(graph: nil, label: "Remove Compositing")
        }
    }

    /// Fills in the settings, objects and materials of a request.
    public func configure(_ operation: inout CompositeOperation, _ request: CompositeRequest) throws {
        var next = operation
        let info = operation.info
        for (key, input) in request.settings.sorted(by: { $0.key < $1.key }) {
            let setting = info.settings.first { $0.key == key }
            func edit(_ change: (inout CompositeEffect) throws -> Void) throws {
                guard case .effect(var effect) = next else { return }
                try change(&effect)
                try effect.validate(stored: true)
                next = .effect(effect)
            }
            if setting?.control == .ramp {
                guard case .numbers(let all) = input, all.count.isMultiple(of: 5), (1...CompositeEffect.rampLimit).contains(all.count / 5) else {
                    throw CompositeError("A ramp has 1 to \(CompositeEffect.rampLimit) colors, each with a position from 0 to 1 and red, green, blue and opacity in linear light.")
                }
                try edit { $0.stops = stride(from: 0, to: all.count, by: 5).map { .init(all[$0], [all[$0 + 1], all[$0 + 2], all[$0 + 3], all[$0 + 4]]) } }
            } else if case .effect(let effect) = operation, effect.kind == .curves, let channel = CompositeEffect.Channel(rawValue: key) {
                guard case .numbers(let all) = input, all.count.isMultiple(of: 2), (2...CompositeEffect.curveLimit).contains(all.count / 2) else {
                    throw CompositeError("A curve has 2 to \(CompositeEffect.curveLimit) points, each two numbers from 0 to 1.")
                }
                try edit { $0[curve: channel] = stride(from: 0, to: all.count, by: 2).map { [all[$0], all[$0 + 1]] } }
            } else if setting?.control == .objects || setting?.control == .materials {
                throw CompositeError("Give the objects or materials beside settings to choose what the mask covers.")
            } else if setting?.control == .curves {
                throw CompositeError("Curves are set by channel: \(CompositeEffect.Channel.allCases.map(\.rawValue).joined(separator: ", ")).")
            } else {
                switch input {
                case .value(let value): try next.set(key, value)
                case .numbers(let parts):
                    let isColor = if case .color = setting?.standard { true } else { false }
                    guard parts.count == 3 || (isColor && parts.count == 4) else { throw CompositeError("\(key.prefix(64)) in \(info.title) does not take this kind of value.") }
                    let axes = SIMD3(parts[0], parts[1], parts[2])
                    try next.set(key, isColor ? .color(SIMD4(axes, parts.count == 4 ? parts[3] : 1)) : .vec3(axes))
                }
            }
        }
        // What a part of the render carries follows from its name, as in the picker on the card.
        if case .input(var reference) = next, request.settings["socket"] == nil, let pass = renderPass(request.settings["pass"]) {
            reference.socket = pass.socket
            next = .input(reference)
        }
        func choose(_ ids: [UUID], for kind: CompositeEffectKind) throws {
            guard case .effect(var effect) = next, effect.kind == kind else { throw CompositeError("\(kind == .objectMask ? "Objects belong" : "Materials belong") to \(kind.rawValue).") }
            guard ids.count <= CompositeEffect.targetLimit else { throw CompositeError("A mask can hold up to \(CompositeEffect.targetLimit) choices.") }
            effect.targets = ids
            try effect.validate(stored: true)
            next = .effect(effect)
        }
        if let ids = request.objects { try choose(try targets(ids).map(\.rawValue), for: .objectMask) }
        if let ids = request.materials {
            if let lost = ids.first(where: { materials[$0] == nil }) { throw CompositeError("There is no material \(lost.uuidString).") }
            try choose(ids.map(\.rawValue), for: .materialMask)
        }
        operation = next
    }

    private func targets(_ ids: [ObjectID]) throws -> [ObjectID] {
        if let lost = ids.first(where: { objects[$0] == nil }) { throw CompositeError("There is no object \(lost.uuidString).") }
        return ids
    }

    private func renderPass(_ input: CompositeSettingInput?) -> CompositeRenderPass? {
        guard case .value(.string(let name)) = input else { return nil }
        return CompositeRenderPass.all(custom: shaderAOVs).first { $0.pass == name }
    }

    /// Refuses a source that the project does not have. Returns a name for it.
    private func check(_ source: CompositeSource) throws -> String {
        switch source {
        case .picture(let id):
            guard let image = images[id] else { throw CompositeError("The project has no image \(id.uuidString). Import it first.") }
            return image.name
        case .render(let sceneID, let layerID, let cameraID):
            let scene = sceneID.flatMap { id in sceneLayout?.scenes.first { $0.id == id } }
            if let sceneID, scene == nil { throw CompositeError("There is no scene \(sceneID.uuidString).") }
            let layer = layerID.flatMap { id in (scene ?? sceneLayout?.activeScene)?.layers.first { $0.id == id } }
            if let layerID, layer == nil { throw CompositeError("That scene has no view layer \(layerID.uuidString).") }
            if let cameraID, objects[cameraID]?.kind.cameraData == nil { throw CompositeError("There is no camera \(cameraID.uuidString).") }
            return cameraID.flatMap { objects[$0]?.name } ?? layer?.name ?? scene?.name ?? "Render"
        }
    }
}

extension CompositeGraph {
    fileprivate mutating func rename(_ id: NodeID, _ name: String) {
        if let i = nodes.firstIndex(where: { $0.id == id }) { nodes[i].name = name }
    }
}
