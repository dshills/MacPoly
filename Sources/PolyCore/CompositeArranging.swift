import CoreGraphics
import Foundation

/// The end of a wire on a card.
public struct NodeSocketID: Hashable {
    public let node: NodeID
    public let socket: String
    public let output: Bool

    public init(node: NodeID, socket: String, output: Bool) { (self.node, self.socket, self.output) = (node, socket, output) }
}

public enum NodeBoardPlacement {
    /// The free place for a card of this size that is nearest to `point`.
    public static func freeSpot(near point: CGPoint, for size: CGSize, among frames: [CGRect]) -> SIMD2<Double> {
        let taken = frames.map { $0.insetBy(dx: -18, dy: -18) }
        func isFree(_ p: CGPoint) -> Bool { !taken.contains { $0.intersects(CGRect(origin: p, size: size)) } }
        func distance(_ p: CGPoint) -> CGFloat { hypot(p.x - point.x, p.y - point.y) }
        var best = point
        search: if !isFree(point) {
            for ring in 1...60 {
                let reach = CGFloat(ring) * 32
                var free: [CGPoint] = []
                for offset in stride(from: -reach, through: reach, by: 32) {
                    for way in [CGSize(width: offset, height: reach), CGSize(width: offset, height: -reach),
                                CGSize(width: reach, height: offset), CGSize(width: -reach, height: offset)] {
                        let spot = CGPoint(x: point.x + way.width, y: point.y + way.height)
                        if isFree(spot) { free.append(spot) }
                    }
                }
                if let nearest = free.min(by: { distance($0) < distance($1) }) {
                    best = nearest
                    break search
                }
            }
        }
        return SIMD2(Double(best.x.rounded()), Double(best.y.rounded()))
    }
}

/// A part of a render that a source can read.
public struct CompositeRenderPass: Hashable, Identifiable {
    public let pass: String
    public let socket: CompositeSocket
    public let title: String
    /// Quick renders have colors and distances only.
    public var needsRealistic = true
    public var id: String { pass }

    public static func all(custom: [ShaderAOV]) -> [CompositeRenderPass] {
        [.init(pass: "Combined", socket: .color, title: "Picture", needsRealistic: false), .init(pass: "Depth", socket: .depth, title: "Distance", needsRealistic: false),
         .init(pass: "Normal", socket: .normal, title: "Surface Direction"), .init(pass: "Albedo", socket: .albedo, title: "Surface Color"),
         .init(pass: "Vector", socket: .motion, title: "Motion"), .init(pass: "Direct", socket: .color, title: "Direct Light"),
         .init(pass: "Indirect", socket: .color, title: "Bounced Light"), .init(pass: "Glossy", socket: .color, title: "Reflections"),
         .init(pass: "Diffuse", socket: .color, title: "Matte Light"), .init(pass: "Transmission", socket: .color, title: "Light Through Glass"),
         .init(pass: "Emission", socket: .color, title: "Glow and Sky"),
         .init(pass: "Volume", socket: .color, title: "Fog and Smoke"), .init(pass: "Shadow", socket: .color, title: "Shadow")]
            + custom.map { .init(pass: $0.name, socket: $0.kind == .color ? .color : .mask, title: $0.name) }
    }
}

/// How the artist's gestures on the canvas change the graph. Each call succeeds or throws and changes nothing.
extension CompositeGraph {
    /// Stands for the finished picture on the canvas. It is not an operation, so files do not hold it.
    public static let outputCard = NodeID(rawValue: UUID(uuidString: "0A7B1C5E-6D2F-4C1B-9E38-5F0C0D9E0001")!)

    public func node(_ id: NodeID) -> CompositeNode? { nodes.first { $0.id == id } }
    public func linkedInputs(of id: NodeID) -> Set<String> { Set(links.lazy.filter { $0.toNodeID == id }.map(\.toSocket)) }
    public func isUsed(_ id: NodeID) -> Bool { outputs.contains { $0.node == id } || links.contains { $0.fromNodeID == id } }

    public func title(of id: NodeID) -> String {
        if id == Self.outputCard { return "Finished Picture" }
        guard let node = node(id) else { return "Missing" }
        return node.name.isEmpty ? node.operation.info.title : node.name
    }

    /// The picture as it comes from the render, to compare with.
    public var original: NodeID? {
        nodes.first { if case .input(let read) = $0.operation { read.socket == .color && read.pass == "Combined" } else { false } }?.id
    }

    public func readsPicture(_ node: CompositeNode) -> Bool {
        guard case .input(let read) = node.operation, case .picture = binding(of: read.source) else { return false }
        return true
    }

    // MARK: - Places

    public func cardLayout(_ node: CompositeNode, pictures: Bool) -> CompositeCardLayout {
        CompositeCardLayout(node, linked: linkedInputs(of: node.id), isPictureSource: readsPicture(node), picture: pictures)
    }

    /// Where every card lies, the finished picture included. Nobody placed the cards of a look or of automation by hand,
    /// so those are laid out here with their real sizes.
    public func places(pictures: Bool, output: SIMD2<Double>? = nil) -> [NodeID: SIMD2<Double>] {
        var automatic = self
        automatic.tidy()
        var places = layout ?? [:]
        if places.isEmpty || places == automatic.layout { places = tidyPlaces(pictures: pictures) } else if nodes.contains(where: { places[$0.id] == nil }) {
            var frames = nodes.compactMap { node in places[node.id].map { frame(node, at: $0, pictures: pictures) } }
            for node in nodes where places[node.id] == nil {
                let size = cardLayout(node, pictures: pictures).size
                let place = NodeBoardPlacement.freeSpot(near: CGPoint(x: frames.map(\.maxX).max() ?? 0, y: frames.map(\.minY).min() ?? 0), for: size, among: frames)
                places[node.id] = place
                frames.append(CGRect(origin: CGPoint(x: place.x, y: place.y), size: size))
            }
        }
        places[Self.outputCard] = output ?? {
            let right = nodes.compactMap { places[$0.id]?.x }.max() ?? 0
            return [right + 312, outputs.first.flatMap { places[$0.node]?.y } ?? 0]
        }()
        return places
    }

    private func frame(_ node: CompositeNode, at place: SIMD2<Double>, pictures: Bool) -> CGRect {
        CGRect(origin: CGPoint(x: place.x, y: place.y), size: cardLayout(node, pictures: pictures).size)
    }

    /// Columns from the sources to the finished picture, with room for the real height of every card.
    private func tidyPlaces(pictures: Bool) -> [NodeID: SIMD2<Double>] {
        var depth = [NodeID: Int](), waiting = Set(nodes.map(\.id))
        let after = Dictionary(grouping: links, by: \.fromNodeID)
        while !waiting.isEmpty {
            let ready = waiting.filter { id in after[id, default: []].allSatisfy { depth[$0.toNodeID] != nil } }
            guard !ready.isEmpty else { break } // A circle, which stored graphs never have.
            for id in ready { depth[id] = (after[id, default: []].compactMap { depth[$0.toNodeID] }.max() ?? -1) + 1 }
            waiting.subtract(ready)
        }
        // Loose cards wait at the left.
        let last = depth.values.max() ?? 0
        for node in nodes where !isUsed(node.id) && nodes.count > 1 { depth[node.id] = max(1, depth[node.id] ?? 1) }
        var middle = [NodeID: Double](), places = [NodeID: SIMD2<Double>]()
        for column in 0...max(last, depth.values.max() ?? 0) {
            func wish(_ node: CompositeNode) -> Double {
                let near = after[node.id, default: []].compactMap { middle[$0.toNodeID] }
                return near.isEmpty ? 0 : near.reduce(0, +) / Double(near.count)
            }
            func rank(_ node: CompositeNode) -> Int {
                // The main picture runs along the top, masks and distances below it.
                after[node.id, default: []].compactMap { link in self.node(link.toNodeID)?.operation.ports.firstIndex { $0.name == link.toSocket } }.min() ?? 0
            }
            let cards = nodes.enumerated().filter { depth[$0.element.id] == column }
                .sorted { (wish($0.element), rank($0.element), $0.offset) < (wish($1.element), rank($1.element), $1.offset) }.map(\.element)
            let heights = cards.map { Double(cardLayout($0, pictures: pictures).size.height) }
            var y = 0.0
            for (card, height) in zip(cards, heights) {
                places[card.id] = [Double(last - column) * 312, y]
                middle[card.id] = y + height / 2
                y += height + 28
            }
        }
        let left = places.values.map(\.x).min() ?? 0
        return clearingWires(places.mapValues { [$0.x - left, $0.y] }, pictures: pictures)
    }

    /// A wire behind a card looks as if it belonged to that card. So cards in the way move down, with all that lies under them.
    private func clearingWires(_ start: [NodeID: SIMD2<Double>], pictures: Bool) -> [NodeID: SIMD2<Double>] {
        let layouts = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, cardLayout($0, pictures: pictures)) })
        var places = start
        // Cards only move down, and hardly ever more than once. The limit is for graphs in which one wire always follows another.
        for _ in 0..<nodes.count * 4 {
            var moved = false
            for link in links {
                guard let from = places[link.fromNodeID], let to = places[link.toNodeID], let source = layouts[link.fromNodeID], let target = layouts[link.toNodeID] else { continue }
                let a = from + [Double(CompositeCardLayout.width), Double(source.resultY)], b = to + [0, Double(target.inputY(link.toSocket))]
                for node in nodes where node.id != link.fromNodeID && node.id != link.toNodeID {
                    guard let place = places[node.id], let size = layouts[node.id]?.size else { continue }
                    let inside = CompositeCardLayout.wire(from: a, to: b).filter { $0.x > place.x - 12 && $0.x < place.x + Double(size.width) + 12 }
                    guard let low = inside.map(\.y).max(), inside.contains(where: { $0.y > place.y - 12 && $0.y < place.y + Double(size.height) + 12 }) else { continue }
                    let way = low + 24 - place.y
                    for other in nodes { if let at = places[other.id], at.x == place.x, at.y >= place.y { places[other.id] = at + [0, way] } }
                    moved = true
                }
            }
            if !moved { return places }
        }
        return start
    }

    public mutating func tidy(pictures: Bool) { layout = tidyPlaces(pictures: pictures) }

    // MARK: - Wires

    public func wires() -> [NodeLink] {
        links + outputs.enumerated().map { i, output in
            NodeLink(id: Self.outputWire(i), fromNodeID: output.node, fromSocket: CompositeCardLayout.resultName, toNodeID: Self.outputCard, toSocket: output.name)
        }
    }

    private static func outputWire(_ i: Int) -> UUID { UUID(uuidString: String(format: "0A7B1C5E-6D2F-4C1B-9E38-5F0C0D9F%04X", i))! }

    /// The input that a wire from `source` should go to when it is dropped on the card itself.
    public func mainPort(from source: NodeID, on target: NodeID) -> String? {
        if target == Self.outputCard { return outputs.first?.name }
        guard let given = node(source)?.operation.socket, let ports = node(target)?.operation.ports else { return nil }
        let taken = linkedInputs(of: target)
        func first(_ isRight: ((name: String, socket: CompositeSocket)) -> Bool) -> String? {
            (ports.first { isRight($0) && !taken.contains($0.name) } ?? ports.first(where: isRight))?.name
        }
        return first { $0.socket == given } ?? first { given.connects(to: $0.socket) }
    }

    /// Joins two sockets, given in any order.
    public mutating func join(_ a: NodeSocketID, _ b: NodeSocketID, removing old: NodeLink? = nil) throws {
        let (from, to) = a.output ? (a, b) : (b, a)
        guard from.output, !to.output else { return }
        var next = self
        if let old { next.links.removeAll { $0.id == old.id } }
        if to.node == Self.outputCard {
            guard let i = next.outputs.firstIndex(where: { $0.name == to.socket }) else { return }
            next.outputs[i].node = from.node
            try next.validateStructure()
        } else { try next.connect(from.node, to: to.node, port: to.socket) }
        self = next
    }

    public mutating func cut(_ link: NodeLink) throws {
        guard link.toNodeID != Self.outputCard else {
            throw CompositeError("The finished picture always shows something. Drop the wire on another card, or drag a new one to it.")
        }
        links.removeAll { $0.id == link.id }
    }

    /// Takes every wire that goes into a card away.
    public mutating func disconnectAll(_ id: NodeID) { links.removeAll { $0.toNodeID == id } }

    // MARK: - Adding

    /// Adds an operation where it has an effect right away: after the chosen card, or after whatever makes the finished picture.
    /// - Parameter wire: The socket that a loose wire came from. Then only that wire is connected.
    public mutating func insert(_ operation: CompositeOperation, near wish: CGPoint, after chosen: NodeID?, wire: NodeSocketID? = nil, pictures: Bool, id: NodeID = NodeID()) throws -> NodeID {
        var next = self
        next.layout = places(pictures: pictures).filter { $0.key != Self.outputCard }
        try next.add(operation, id: id)
        if let wire {
            if wire.output {
                if let port = next.mainPort(from: wire.node, on: id) { try next.connect(wire.node, to: id, port: port) }
            } else { try next.join(.init(node: id, socket: CompositeCardLayout.resultName, output: true), wire) }
            try next.supply(id, pictures: pictures)
            next.settle(id, near: wish, pictures: pictures)
            self = next
            return id
        }
        let end = outputs[0].node
        func gives(_ id: NodeID?, _ socket: CompositeSocket) -> NodeID? { id.flatMap { node($0)?.operation.socket == socket ? $0 : nil } }
        let ports = operation.ports
        // A mask for the chosen effect looks at the picture that goes into that effect.
        let limited = chosen.flatMap { chosen -> NodeID? in
            guard let ports = node(chosen)?.operation.ports, ports.contains(where: { $0.name == "Mask" }), !linkedInputs(of: chosen).contains("Mask"),
                  let main = ports.first(where: { $0.socket == .color }) else { return nil }
            return gives(links.first { $0.toNodeID == chosen && $0.toSocket == main.name }?.fromNodeID, .color)
        }
        if operation.socket == .color, let port = ports.first(where: { $0.socket == .color }) ?? (ports.count == 1 ? ports.first : nil), let base = gives(chosen, .color) ?? gives(end, .color) {
            try next.pass(base, through: id, port: port.name)
        } else if operation.socket == .mask, let port = ports.first(where: { $0.socket == .mask }), let base = gives(chosen, .mask) {
            try next.pass(base, through: id, port: port.name)
        } else if operation.socket == .mask, let port = ports.first(where: { $0.socket == .color }), let base = limited ?? gives(chosen, .color) ?? gives(end, .color) {
            try next.connect(base, to: id, port: port.name)
        }
        // A new mask limits the chosen effect.
        if operation.socket == .mask, let chosen, next.node(chosen)?.operation.ports.contains(where: { $0.name == "Mask" }) == true,
           !next.linkedInputs(of: chosen).contains("Mask"), !next.links.contains(where: { $0.toNodeID == id && $0.fromNodeID == chosen }) {
            try next.connect(id, to: chosen, port: "Mask")
        }
        try next.supply(id, pictures: pictures)
        next.settle(id, near: wish, pictures: pictures)
        self = next
        return id
    }

    /// Puts an operation between a card and everything that takes its picture as the main one.
    private mutating func pass(_ base: NodeID, through id: NodeID, port: String) throws {
        let after = links.filter { link in
            guard link.fromNodeID == base, let ports = node(link.toNodeID)?.operation.ports else { return false }
            let mine = node(base)?.operation.socket
            return ports.first { $0.socket == mine }?.name == link.toSocket || mine == .mask
        }
        for i in outputs.indices where outputs[i].node == base { outputs[i].node = id }
        try connect(base, to: id, port: port)
        for link in after where link.toNodeID != id { try connect(id, to: link.toNodeID, port: link.toSocket) }
    }

    /// Operations that work by distance or motion do nothing without it, so they get it from the same render.
    private mutating func supply(_ id: NodeID, pictures: Bool) throws {
        guard let node = node(id) else { return }
        for port in node.operation.ports where port.socket == .depth || port.socket == .motion {
            guard !linkedInputs(of: id).contains(port.name) else { continue }
            let read = CompositeReference(original.flatMap { source(of: $0) } ?? "Render", pass: port.socket == .depth ? "Depth" : "Vector", socket: port.socket)
            guard case .render? = binding(of: read.source) else { continue }
            let known = nodes.first { $0.operation == .input(read) }?.id
            let from = try known ?? add(.input(read), name: port.socket == .depth ? "Distance" : "Motion")
            try connect(from, to: id, port: port.name)
            if known == nil, let below = original.flatMap({ layout?[$0] }) ?? layout?.values.first { settle(from, near: CGPoint(x: below.x, y: below.y + 200), pictures: pictures) }
        }
    }

    private func source(of id: NodeID) -> String? { if case .input(let read)? = node(id)?.operation { read.source } else { nil } }

    /// Finds a place for a new card. In a chain it stands right of what it reads, and what follows makes room.
    private mutating func settle(_ id: NodeID, near wish: CGPoint, pictures: Bool) {
        guard let node = node(id) else { return }
        let size = cardLayout(node, pictures: pictures).size
        var place = wish
        let links = links
        let main = node.operation.ports.lazy.compactMap { port in links.first { $0.toNodeID == id && $0.toSocket == port.name }?.fromNodeID }.first
        if let main, let from = layout?[main] {
            place = CGPoint(x: from.x + 312, y: from.y)
            var later = Set<NodeID>(), front = [id]
            while let now = front.popLast() { for link in links where link.fromNodeID == now && later.insert(link.toNodeID).inserted { front.append(link.toNodeID) } }
            if let first = later.compactMap({ layout?[$0]?.x }).min(), first < place.x + 312 {
                for card in later { layout?[card]?.x += Double(place.x) + 312 - first }
            }
        }
        let frames = nodes.compactMap { other in other.id == id ? nil : layout?[other.id].map { frame(other, at: $0, pictures: pictures) } }
        layout = (layout ?? [:]).merging([id: NodeBoardPlacement.freeSpot(near: place, for: size, among: frames)]) { $1 }
    }

    // MARK: - Sources

    /// Lets a source or mask read something else. Names of sources nobody reads any more are forgotten.
    public mutating func use(_ source: CompositeSource, named title: String, on id: NodeID) throws {
        var next = self
        guard let i = next.nodes.firstIndex(where: { $0.id == id }) else { return }
        var name = next.sources?.first { $0.value == source }?.key ?? (source == .shot && next.sources?["Render"] == nil ? "Render" : nil)
        if name == nil {
            var number = 1, wish = title.isEmpty ? "Source" : String(title.prefix(40))
            let base = wish
            while next.binding(of: wish) != nil { number += 1; wish = "\(base) \(number)" }
            name = wish
        }
        next.sources = (next.sources ?? [:]).merging([name!: source]) { $1 }
        try next.nodes[i].operation.set("source", .string(name!))
        if case .picture = source, case .input = next.nodes[i].operation {
            next.nodes[i].operation = .input(.init(name!))
            let before = next
            next.links.removeAll { link in
                link.fromNodeID == id && before.node(link.toNodeID)?.operation.ports.first { $0.name == link.toSocket }.map { !CompositeSocket.color.connects(to: $0.socket) } == true
            }
        }
        next.forgetSources()
        guard next.renderSourceCount <= Self.maximumRenderSources else {
            throw CompositeError("A graph can read up to \(Self.maximumRenderSources) different renders. Remove one first.")
        }
        try next.validateStructure()
        self = next
    }

    private mutating func forgetSources() {
        let used = Set(nodes.compactMap(\.operation.sourceName))
        sources = sources?.filter { used.contains($0.key) }
    }

    /// Shows another part of the render. Wires that cannot carry it are taken away, because they would mean something else.
    public mutating func read(_ pass: CompositeRenderPass, on id: NodeID) throws {
        var next = self
        guard let i = next.nodes.firstIndex(where: { $0.id == id }), case .input(var reference) = next.nodes[i].operation else { return }
        let old = CompositeRenderPass.all(custom: []).first { $0.pass == reference.pass }?.title
        (reference.pass, reference.socket) = (pass.pass, pass.socket)
        next.nodes[i].operation = .input(reference)
        if next.nodes[i].name == old || next.nodes[i].name == "Distance" || next.nodes[i].name == "Motion" { next.nodes[i].name = pass.title }
        let before = next
        next.links.removeAll { link in
            link.fromNodeID == id && before.node(link.toNodeID)?.operation.ports.first { $0.name == link.toSocket }.map { !pass.socket.connects(to: $0.socket) } == true
        }
        try next.validateStructure()
        self = next
    }

    /// Changes everything that a source card reads. Wires that cannot carry the result are taken away.
    public mutating func read(_ reference: CompositeReference, on id: NodeID) throws {
        var next = self
        guard let i = next.nodes.firstIndex(where: { $0.id == id }), case .input = next.nodes[i].operation else { return }
        next.nodes[i].operation = .input(reference)
        let ports = Dictionary(next.nodes.map { ($0.id, $0.operation.ports) }) { a, _ in a }
        next.links.removeAll { link in
            link.fromNodeID == id && ports[link.toNodeID]?.first { $0.name == link.toSocket }.map { !reference.socket.connects(to: $0.socket) } == true
        }
        next.forgetSources()
        try next.validateStructure()
        self = next
    }

    public mutating func change(_ id: NodeID, _ body: (inout CompositeOperation) throws -> Void) throws {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        var next = nodes[i].operation
        try body(&next)
        nodes[i].operation = next
    }

    /// Adds an object or material to a mask, or takes it out again.
    public mutating func toggleTarget(_ target: UUID, on id: NodeID) throws {
        try change(id) { operation in
            guard case .effect(var effect) = operation else { return }
            var targets = effect.targets
            if let i = targets.firstIndex(of: target) { targets.remove(at: i) } else {
                guard targets.count < CompositeEffect.targetLimit else { throw CompositeError("A mask can hold up to \(CompositeEffect.targetLimit) choices.") }
                targets.append(target)
            }
            effect.targets = targets
            operation = .effect(effect)
        }
    }
}

extension CompositeOperation {
    /// The name of the source that a card reads.
    public var sourceName: String? {
        switch self {
        case .input(let read): read.source
        case .effect(let effect) where effect.kind == .objectMask || effect.kind == .materialMask: effect.text("source")
        default: nil
        }
    }
}
