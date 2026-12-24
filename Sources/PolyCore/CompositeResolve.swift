import Foundation

/// What a source name of a graph stands for.
public enum CompositeSource: Codable, Hashable, Sendable {
    /// A render of this project. Nil means the active scene, all visible layers, and the camera of the shot.
    case render(scene: SceneID?, layer: ViewLayerID?, camera: ObjectID?)
    /// A picture stored in this project.
    case picture(ImageID)

    public static let shot = CompositeSource.render(scene: nil, layer: nil, camera: nil)
}

/// How the linear result of a graph turns into the colors of the finished picture.
public enum CompositeTone: String, Codable, CaseIterable, Hashable, Sendable {
    /// With the exposure and tone mapping of the scene, like every other render.
    case scene
    /// The colors that the pictures already have, and see-through where they are.
    case file

    public var title: String { self == .scene ? "Like the Scene" : "As in the File" }
}

/// How much of each pixel the chosen objects or materials cover.
public struct CompositeMaskRequest: Hashable, Sendable {
    /// The name of the pass. The film holds it as `ViewLayer.<pass>.X`, from 0 to 1.
    public let pass: String
    public let objects: Set<ObjectID>
    public let materials: Set<MaterialID>

    init(objects: Set<ObjectID> = [], materials: Set<MaterialID> = []) {
        self.objects = objects
        self.materials = materials
        // The same choice in several nodes is rendered once.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in objects.sorted().flatMap(\.bytes16) + materials.sorted().flatMap(\.bytes16) { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        pass = (objects.isEmpty ? "MaterialMask" : "ObjectMask") + "-" + String(hash, radix: 16)
    }
}

/// One film that a graph reads, at the size of the resolved canvas.
public struct CompositeRequirement: Hashable, Sendable {
    /// The name in `CompositeReference.source`. With `frameOffset` it is the key of the film.
    public let source: String
    public let frameOffset: Int
    /// Nil when the graph does not say what the name stands for, as in graphs for delivery files.
    public let binding: CompositeSource?
    /// Names as in `CompositeReference.pass`, such as Combined, Depth, Normal, Albedo and Vector.
    public var passes: Set<String> = []
    public var masks: Set<CompositeMaskRequest> = []
}

/// A graph that is ready to evaluate, and what it took to get there.
public struct CompositeResolution: Sendable {
    /// Every input is connected, muted operations are gone, lengths fit the canvas. `schedule()` accepts it.
    public let graph: CompositeGraph
    /// Films to supply, in a stable order.
    public let requirements: [CompositeRequirement]
    /// Where the result of each original node is now. A muted node leads to what it lets through. Missing when there is nothing.
    public let results: [NodeID: NodeID]
}

public extension CompositeGraph {
    static let maximumRenderSources = 8

    /// What a source name stands for. A source called Render is the shot itself unless the graph says otherwise.
    func binding(of source: String) -> CompositeSource? { sources?[source] ?? (source == "Render" ? .shot : nil) }

    /// A graph that reads pictures and files but no render leaves their colors alone.
    var displayTone: CompositeTone {
        if let tone { return tone }
        // Cards that the finished picture does not use have no say.
        var used = Set(outputs.map(\.node)), front = Array(used)
        let feeding = Dictionary(grouping: links, by: \.toNodeID)
        while let id = front.popLast() { for link in feeding[id] ?? [] where used.insert(link.fromNodeID).inserted { front.append(link.fromNodeID) } }
        let names = Set(nodes.filter { used.contains($0.id) }.compactMap(\.operation.sourceName))
        let readsRender = names.contains { if case .render? = binding(of: $0) { true } else { false } }
        return names.isEmpty || readsRender ? .scene : .file
    }

    /// Different renders for each frame. Two frames of one source count twice.
    var renderSourceCount: Int {
        var seen = Set<CompositeReference>()
        for node in nodes {
            let read: (name: String, offset: Int)
            switch node.operation {
            case .input(let ref): read = (ref.source, ref.frameOffset)
            case .effect(let effect) where effect.kind == .objectMask || effect.kind == .materialMask:
                read = (effect.text("source"), effect.value("offset").intValue ?? 0)
            default: continue
            }
            if case .render = binding(of: read.name) { seen.insert(CompositeReference(read.name, frameOffset: read.offset)) }
        }
        return seen.count
    }

    /// Pictures of the project that the graph reads. They must stay in the project.
    var imageIDs: Set<ImageID> { Set((sources ?? [:]).values.compactMap { if case .picture(let id) = $0 { id } else { nil } }) }

    /// Needs a version of MacPoly that has the compositing canvas.
    var usesCanvasFeatures: Bool {
        if isActive != nil || layout != nil || muted != nil || sources != nil || tone != nil { return true }
        if nodes.contains(where: { if case .effect = $0.operation { true } else { false } }) { return true }
        return needsResolving
    }

    /// Has open inputs, muted operations, results of another kind or masks by identity. `schedule` refuses such a graph.
    var needsResolving: Bool {
        if muted?.isEmpty == false { return true }
        let sockets = Dictionary(nodes.map { ($0.id, $0.operation.socket) }, uniquingKeysWith: { a, _ in a })
        if outputs.contains(where: { sockets[$0.node] != .color }) { return true }
        let inputs = Dictionary(grouping: links, by: \.toNodeID)
        return nodes.contains { node in
            if case .effect(let effect) = node.operation, effect.kind == .objectMask || effect.kind == .materialMask { return true }
            return node.operation.ports.contains { port in
                guard let link = inputs[node.id]?.first(where: { $0.toSocket == port.name }) else { return true }
                return sockets[link.fromNodeID] != port.socket
            }
        }
    }

    func resolved(for canvas: CompositeCanvas) throws -> CompositeGraph { try resolution(for: canvas).graph }

    /// Prepares the graph for a render of any size. With `showing`, the only output is the result of that node, as colors.
    func resolution(for canvas: CompositeCanvas, showing: NodeID? = nil) throws -> CompositeResolution {
        guard (1...16384).contains(canvas.width), (1...16384).contains(canvas.height) else { throw CompositeError("Pictures can be 1 to 16384 pixels wide and high.") }
        let structure = try checkedStructure()
        if let showing, structure.nodes[showing] == nil { throw CompositeError("The operation to show is not part of the graph.") }
        // Only what the wanted results read. Unfinished parts elsewhere neither cost time nor stand in the way.
        var used = showing.map { [$0] } ?? Set(outputs.map(\.node))
        for node in structure.order.reversed() where used.contains(node.id) { used.formUnion(structure.incoming[node.id, default: [:]].values) }

        var maker = Resolver(factor: Double(canvas.height) / Double(self.canvas.height), old: self.canvas, new: canvas)
        for node in structure.order where used.contains(node.id) {
            maker.add(node, inputs: structure.incoming[node.id] ?? [:], isMuted: muted?.contains(node.id) == true)
        }
        let ends = showing.map { [CompositeOutput("Shown", node: $0)] } ?? outputs
        let made = ends.map { end in CompositeOutput(end.name, node: maker.color(of: end.node), format: end.format) }
        // Muting and open inputs can cut off whole branches. Those must not ask for renders.
        var kept = Set(made.map(\.node)), front = Array(kept)
        let feeding = Dictionary(grouping: maker.links, by: \.toNodeID)
        while let id = front.popLast() {
            for link in feeding[id] ?? [] where kept.insert(link.fromNodeID).inserted { front.append(link.fromNodeID) }
        }
        let graph = CompositeGraph(canvas: canvas, nodes: maker.nodes.filter { kept.contains($0.id) },
                                   links: maker.links.filter { kept.contains($0.toNodeID) }, outputs: made)
        guard graph.nodes.count <= 512 else { throw CompositeError("This graph has too many operations. Remove some or render parts of it to pictures.") }
        _ = try graph.schedule()

        var wanted = [CompositeRequirement]()
        for reference in graph.inputs {
            let i: Int
            if let found = wanted.firstIndex(where: { $0.source == reference.source && $0.frameOffset == reference.frameOffset }) { i = found } else {
                i = wanted.count
                wanted.append(CompositeRequirement(source: reference.source, frameOffset: reference.frameOffset, binding: binding(of: reference.source)))
            }
            if let mask = maker.masks[reference.pass] { wanted[i].masks.insert(mask) } else { wanted[i].passes.insert(reference.pass) }
        }
        return CompositeResolution(graph: graph, requirements: wanted, results: maker.results.filter { kept.contains($0.value) })
    }
}

/// Copies operations into a complete graph, one after the other from the sources on.
private struct Resolver {
    let factor: Double
    let old, new: CompositeCanvas
    var nodes = [CompositeNode]()
    var links = [NodeLink]()
    var results = [NodeID: NodeID]()
    var masks = [String: CompositeMaskRequest]()
    private var sockets = [NodeID: CompositeSocket]()

    init(factor: Double, old: CompositeCanvas, new: CompositeCanvas) {
        self.factor = factor
        self.old = old
        self.new = new
    }

    /// An identity that stays the same from render to render, because cached results depend on it.
    private func derived(_ id: NodeID, _ use: String) -> NodeID {
        var bytes = id.bytes16
        for (i, byte) in use.utf8.enumerated() { bytes[i % 16] = (bytes[i % 16] &* 31) ^ byte &+ UInt8(truncatingIfNeeded: i) }
        return NodeID(bytes16: bytes)
    }

    @discardableResult
    private mutating func place(_ operation: CompositeOperation, _ id: NodeID, _ inputs: [String: NodeID] = [:]) -> NodeID {
        guard sockets[id] == nil else { return id }
        nodes.append(CompositeNode(operation, id: id))
        sockets[id] = operation.socket
        for (port, from) in inputs.sorted(by: { $0.key < $1.key }) {
            links.append(NodeLink(fromNodeID: from, fromSocket: "Result", toNodeID: id, toSocket: port))
        }
        return id
    }

    private mutating func converted(_ id: NodeID, to socket: CompositeSocket) -> NodeID {
        guard let now = sockets[id], now != socket else { return id }
        if socket == .mask { return place(.effect(.init(.separateChannel)), derived(id, "mask"), ["Image": id]) }
        return place(.effect(.init(.toColor, ["from": .string(now.rawValue)])), derived(id, "color"), ["Value": id])
    }

    /// The finished picture of an output. Nothing at all is transparent.
    mutating func color(of node: NodeID) -> NodeID {
        guard let result = results[node] else { return place(.solid(.zero), derived(node, "empty")) }
        return converted(result, to: .color)
    }

    mutating func add(_ node: CompositeNode, inputs: [String: NodeID], isMuted: Bool) {
        let ports = node.operation.ports
        var given = [String: NodeID]()
        for port in ports {
            guard let from = inputs[port.name], let result = results[from] else { continue }
            given[port.name] = converted(result, to: port.socket)
        }
        if isMuted {
            results[node.id] = ports.first { $0.socket == node.operation.socket && given[$0.name] != nil }.flatMap { given[$0.name] }
            return
        }
        let operation = node.operation.scaled(by: factor, from: old, to: new)
        func missing(_ port: String) -> Bool { given[port] == nil }
        let result: NodeID?
        switch operation {
        case .effect(var effect):
            switch effect.kind {
            case .objectMask, .materialMask:
                let ids = effect.targets
                // Without a choice this is the same as no mask.
                guard !ids.isEmpty else { result = nil; break }
                let request = effect.kind == .objectMask ? CompositeMaskRequest(objects: Set(ids.map { ObjectID($0) }))
                    : CompositeMaskRequest(materials: Set(ids.map { MaterialID($0) }))
                masks[request.pass] = request
                let read = CompositeReference(effect.text("source"), pass: request.pass, socket: .mask, frameOffset: effect.value("offset").intValue ?? 0)
                let id = place(.input(read), node.id)
                result = effect.flag("invert") ? place(.invert, derived(node.id, "invert"), ["Mask": id]) : id
            case .blend where missing("Image"), .blend where missing("Blend"):
                result = given["Image"] ?? given["Blend"]
            case .combineMasks where missing("A") || missing("B"):
                result = given["A"] ?? given["B"]
            case .refineMask where missing("Mask"), .depthMask where missing("Depth"), .toColor where missing("Value"),
                 .separateChannel where missing("Image"):
                result = nil
            case .defocus where missing("Depth"):
                result = given["Image"]
            case _ where effect.kind.isLimited && missing("Image"):
                result = nil
            default:
                let open = ports.map(\.name).filter { given[$0] == nil }
                if !open.isEmpty { effect.open = open }
                result = place(.effect(effect), node.id, given)
            }
        case .over where given.count < 2: result = given["Front"] ?? given["Back"]
        case .mix where given.count < 2: result = given["A"] ?? given["B"]
        case .mask where given.count < 2: result = given["Image"]
        case .invert where missing("Mask"): result = nil
        case .depthCombine where missing("A") || missing("B"): result = given["A"] ?? given["B"]
        case .depthCombine where given.count < 4:
            result = place(.over, node.id, ["Front": given["A"]!, "Back": given["B"]!])
        case .defocus where missing("Depth"), .vectorBlur where missing("Vector"): result = given["Image"]
        case .denoise where missing("Image"): result = nil
        case .denoise(let radius, let strength, _) where given.count < ports.count:
            let guidance: CompositeGuidance = missing("Albedo") ? (missing("Normal") ? .image : .normal) : (missing("Normal") ? .albedo : .both)
            result = place(.denoise(radius: radius, strength: strength, guidance: guidance), node.id, given)
        default:
            result = given.count == ports.count ? place(operation, node.id, given) : nil
        }
        results[node.id] = result
    }
}
