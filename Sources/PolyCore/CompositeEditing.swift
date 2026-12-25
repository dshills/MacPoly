import Foundation
import simd

/// Edits that keep a graph valid. Each either succeeds or throws the reason and changes nothing.
public extension CompositeGraph {
    static let outputName = "Image"

    /// The shot straight to the output: a render through this graph looks like one without it.
    static func starter(canvas: CompositeCanvas) -> Self {
        let render = CompositeNode(.input(.init("Render")), name: "Render")
        var graph = Self(canvas: canvas, nodes: [render], links: [], outputs: [.init(outputName, node: render.id)])
        graph.sources = ["Render": .shot]
        graph.tidy()
        return graph
    }

    @discardableResult
    mutating func add(_ operation: CompositeOperation, name: String = "", at place: SIMD2<Double>? = nil, id: NodeID = NodeID()) throws -> NodeID {
        try edit { next in
            let node = CompositeNode(operation, name: name, id: id)
            next.nodes.append(node)
            if let place { next.layout = (next.layout ?? [:]).merging([node.id: place]) { $1 } }
            return node.id
        }
    }

    /// Connects a result to an input and replaces what was connected there.
    mutating func connect(_ from: NodeID, to node: NodeID, port: String) throws {
        guard let source = nodes.first(where: { $0.id == from }), let target = nodes.first(where: { $0.id == node }) else { throw CompositeError("There is no such operation in the graph.") }
        guard let socket = target.operation.ports.first(where: { $0.name == port })?.socket else {
            throw CompositeError("\(target.operation.info.title) has no input ‘\(port)’. It has \(target.operation.ports.map(\.name).joined(separator: ", ")).")
        }
        guard source.operation.socket.connects(to: socket) else {
            throw CompositeError("\(source.operation.info.title) gives \(source.operation.socket.title.lowercased()), and this input takes \(socket.title.lowercased()).")
        }
        var reached: Set<NodeID> = [node], front = [node]
        while let id = front.popLast() {
            for link in links where link.fromNodeID == id && reached.insert(link.toNodeID).inserted { front.append(link.toNodeID) }
        }
        guard !reached.contains(from) else { throw CompositeError("This connection would run in a circle.") }
        try edit { next in
            next.links.removeAll { $0.toNodeID == node && $0.toSocket == port }
            next.links.append(source.link(to: target, port: port))
        }
    }

    mutating func disconnect(_ node: NodeID, port: String) { links.removeAll { $0.toNodeID == node && $0.toSocket == port } }

    /// Removes operations. What flowed through them flows past them.
    mutating func remove(_ ids: Set<NodeID>) throws {
        try edit { next in
            for id in ids {
                guard let node = next.nodes.first(where: { $0.id == id }) else { throw CompositeError("There is no such operation in the graph.") }
                let main = node.operation.ports.first { $0.socket == node.operation.socket }
                let before = next.links.first { $0.toNodeID == id && $0.toSocket == main?.name }?.fromNodeID
                for i in next.outputs.indices where next.outputs[i].node == id {
                    guard let before else { throw CompositeError("The output shows this operation. Connect the output to another one first.") }
                    next.outputs[i].node = before
                }
                let after = next.links.filter { $0.fromNodeID == id }
                next.links.removeAll { $0.fromNodeID == id || $0.toNodeID == id }
                if let before { next.links += after.map { NodeLink(fromNodeID: before, fromSocket: "Result", toNodeID: $0.toNodeID, toSocket: $0.toSocket) } }
                next.nodes.removeAll { $0.id == id }
                next.layout?[id] = nil
                next.muted?.remove(id)
            }
            if next.muted?.isEmpty == true { next.muted = nil }
        }
    }

    /// Copies operations with the connections among them and into them. Returns the copy of each.
    @discardableResult
    mutating func duplicate(_ ids: Set<NodeID>, offset: SIMD2<Double> = [40, 40], as names: [NodeID: NodeID] = [:]) throws -> [NodeID: NodeID] {
        try edit { next in
            var copies = [NodeID: NodeID]()
            for node in next.nodes where ids.contains(node.id) {
                let copy = CompositeNode(node.operation, name: node.name, id: names[node.id] ?? NodeID())
                copies[node.id] = copy.id
                next.nodes.append(copy)
                if let place = next.layout?[node.id] { next.layout?[copy.id] = place + offset }
                if next.muted?.contains(node.id) == true { next.muted?.insert(copy.id) }
            }
            for link in next.links {
                guard let to = copies[link.toNodeID] else { continue }
                next.links.append(NodeLink(fromNodeID: copies[link.fromNodeID] ?? link.fromNodeID, fromSocket: link.fromSocket, toNodeID: to, toSocket: link.toSocket))
            }
            return copies
        }
    }

    mutating func setMuted(_ isMuted: Bool, _ ids: Set<NodeID>) throws {
        try edit { next in
            let all = isMuted ? (next.muted ?? []).union(ids) : (next.muted ?? []).subtracting(ids)
            next.muted = all.isEmpty ? nil : all
        }
    }

    /// Lays the cards out from left to right, each to the right of everything it reads.
    mutating func tidy(column: Double = 260, row: Double = 220) {
        guard let structure = try? structure(complete: false) else { return }
        var columns = [NodeID: Int](), rows = [Int: Int](), places = [NodeID: SIMD2<Double>]()
        for node in structure.order {
            let x = (structure.incoming[node.id, default: [:]].values.compactMap { columns[$0] }.max() ?? -1) + 1
            columns[node.id] = x
            places[node.id] = [Double(x) * column, Double(rows[x, default: 0]) * row]
            rows[x, default: 0] += 1
        }
        layout = places
    }

    @discardableResult
    private mutating func edit<T>(_ body: (inout CompositeGraph) throws -> T) throws -> T {
        var next = self
        let result = try body(&next)
        try next.validateStructure()
        self = next
        return result
    }
}
