import Foundation
import simd

public struct NodeGroupID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

/// A place where geometry goes into or comes out of a group. Links use its ID, so renaming it keeps them.
public struct GeometryGroupPort: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public var name: String
    public var type: NodeSocketType

    public init(id: String, name: String, type: NodeSocketType) {
        self.id = id
        self.name = name
        self.type = type
    }
}

/// Nodes that work as one node, with settings of their own. Every graph carries the groups it uses, so a graph
/// can be evaluated, copied and saved by itself. The document keeps equal groups equal when one is edited.
///
/// What goes in and out is listed as `ports` on the group's own input and output nodes.
public struct GeometryNodeGroup: Codable, Sendable, Hashable, Identifiable {
    public let id: NodeGroupID
    public var name: String
    public var nodes: [GeometryNode]
    public var links: [NodeLink]
    /// The settings on the outside, with their defaults and ranges. They feed the nodes inside.
    public var inputs: [GeometryGraphInput]

    public init(id: NodeGroupID = .init(), name: String, nodes: [GeometryNode], links: [NodeLink], inputs: [GeometryGraphInput] = []) {
        self.id = id
        self.name = name
        self.nodes = nodes
        self.links = links
        self.inputs = inputs
    }

    public var incoming: [GeometryGroupPort] { nodes.first { $0.kind == .groupInput }?.ports ?? [] }
    public var outgoing: [GeometryGroupPort] { nodes.first { $0.kind == .groupOutput }?.ports ?? [] }

    /// The inside as a graph of its own, for checking and for the node editor.
    public func body(with groups: [GeometryNodeGroup], values: [String: NodeValue] = [:]) -> GeometryNodeGraph {
        GeometryNodeGraph(id: .init(rawValue: id.rawValue), name: name, nodes: nodes, links: links, inputs: inputs,
                          inputValues: values.filter { key, _ in inputs.contains { $0.id == key } }, groups: groups)
    }
}

private func groupFailure(_ text: String) -> PolyCoreError { .invalidOperation(text) }

extension UUID {
    /// Combining with the same identity twice gives back the first one.
    func combined(with other: UUID) -> UUID {
        let a = withUnsafeBytes(of: uuid, Array.init), b = withUnsafeBytes(of: other.uuid, Array.init)
        var result = uuid
        withUnsafeMutableBytes(of: &result) { bytes in for i in 0..<16 { bytes[i] = a[i] ^ b[i] } }
        return UUID(uuid: result)
    }
}

extension NodeID {
    /// The identity that a node inside a group has in the graph around it. Applying it twice leads back, so nodes keep
    /// their identity when they become a group. Scattered points are seeded with it and stay where they were.
    public func inside(_ group: NodeID) -> NodeID { NodeID(rawValue: rawValue.combined(with: group.rawValue)) }
}

// MARK: - Looking things up

public extension GeometryNodeGraph {
    static let groupDepthLimit = 12
    static let groupLimit = 256
    static let nodeLimit = 16384

    func group(_ id: NodeGroupID?) -> GeometryNodeGroup? { id.flatMap { id in groups.first { $0.id == id } } }
    func group(of node: GeometryNode) -> GeometryNodeGroup? { node.kind == .group ? group(node.group) : nil }

    /// Nodes of the graph and of its groups, each once.
    var allNodes: [GeometryNode] { nodes + groups.flatMap(\.nodes) }

    func inputPorts(of node: GeometryNode) -> [GeometryGroupPort] {
        if node.kind == .groupOutput, let ports = node.ports { return ports }
        if node.kind == .group {
            let ports = group(of: node)?.incoming ?? []
            return ports.isEmpty && node.each != nil ? [GeometryEachPart.port] : ports
        }
        return node.kind.inputSockets.sorted { $0.key < $1.key }.map { .init(id: $0.key, name: $0.key, type: $0.value) }
    }

    func outputPorts(of node: GeometryNode) -> [GeometryGroupPort] {
        if node.kind == .groupInput, let ports = node.ports { return ports }
        if node.kind == .group { return group(of: node)?.outgoing ?? [] }
        return node.kind.outputSockets.sorted { $0.key < $1.key }.map { .init(id: $0.key, name: $0.key, type: $0.value) }
    }

    func inputSockets(of node: GeometryNode) -> [String: NodeSocketType] {
        Dictionary(inputPorts(of: node).map { ($0.id, $0.type) }, uniquingKeysWith: { a, _ in a })
    }

    func outputSockets(of node: GeometryNode) -> [String: NodeSocketType] {
        Dictionary(outputPorts(of: node).map { ($0.id, $0.type) }, uniquingKeysWith: { a, _ in a })
    }

    /// What a muted node passes on in place of an output.
    func bypass(of node: GeometryNode, output: String) -> String? {
        guard node.kind == .group else { return node.kind.bypassSocket }
        guard let type = outputPorts(of: node).first(where: { $0.id == output })?.type else { return nil }
        return inputPorts(of: node).first { $0.type == type }?.id
    }

    func canMute(_ node: GeometryNode) -> Bool {
        node.kind == .group ? outputPorts(of: node).contains { bypass(of: node, output: $0.id) != nil } : node.kind.bypassSocket != nil
    }

    /// The settings of a node. Those of a group are the inputs it offers.
    func parameters(of node: GeometryNode) -> [GeometryNodeParameter] {
        guard node.kind == .group else { return node.kind.parameterList }
        guard let group = group(of: node) else { return [] }
        let body = group.body(with: groups)
        return group.inputs.map { input in
            let known = body.narrowed(input)
            let low = known.minimum ?? -1e9, high = known.maximum ?? 1e9
            let bounded = (known.minimum != nil || known.maximum != nil) && low <= high
            return GeometryNodeParameter(input.id, input.name, input.value, bounded ? low...high : nil, reference: body.reference(of: input))
        }
    }

    func parameter(_ key: String, of node: GeometryNode) -> GeometryNodeParameter? { parameters(of: node).first { $0.key == key } }

    /// The stored value of a setting, or its default.
    func setting(_ key: String, of node: GeometryNode) -> NodeValue {
        node.kind == .group ? node.parameters[key] ?? group(of: node)?.inputs.first { $0.id == key }?.value ?? .string("") : node.setting(key)
    }

    /// Which kind of item an input chooses.
    func reference(of input: GeometryGraphInput) -> GeometryNodeParameter.Reference? {
        switch input.kind {
        case .collection: .collection
        case .object:
            input.targets.contains { target in
                target.place == .setting && nodes.first { $0.id == target.nodeID }.flatMap { parameter(target.key, of: $0) }?.reference == .curve
            } ? .curve : .object
        default: nil
        }
    }

    /// Groups that `id` needs, itself included, with those inside first. Empty when one is missing or they go in a circle.
    func groupsNeeded(by id: NodeGroupID) -> [GeometryNodeGroup] {
        var done: [GeometryNodeGroup] = [], seen = Set<NodeGroupID>()
        func visit(_ id: NodeGroupID, _ depth: Int) -> Bool {
            if seen.contains(id) { return done.contains { $0.id == id } }
            guard depth <= Self.groupDepthLimit, let group = group(id) else { return false }
            seen.insert(id)
            for inner in Set(group.nodes.compactMap(\.group)).sorted(by: { $0.uuidString < $1.uuidString }) where !visit(inner, depth + 1) { return false }
            done.append(group)
            return true
        }
        return visit(id, 1) ? done : []
    }

    /// Forget groups that nothing uses.
    mutating func pruneGroups() {
        guard !groups.isEmpty else { return }
        var used = Set<NodeGroupID>(), waiting = nodes.compactMap(\.group)
        while let id = waiting.popLast() { if used.insert(id).inserted { waiting += group(id)?.nodes.compactMap(\.group) ?? [] } }
        groups.removeAll { !used.contains($0.id) }
    }
}

// MARK: - Checking

extension GeometryNodeGraph {
    func validateGroups() throws {
        guard groups.isEmpty else {
            guard formatVersion >= 2, groups.count <= Self.groupLimit, Set(groups.map(\.id)).count == groups.count else {
                throw groupFailure("Use at most \(Self.groupLimit) different groups on a version 2 graph.")
            }
            // Those inside come first, so every size is known when it is needed.
            var size: [NodeGroupID: Int] = [:], building = Set<NodeGroupID>()
            func count(_ nodes: [GeometryNode], _ path: [String]) throws -> Int {
                var total = 0
                for node in nodes {
                    guard node.kind == .group else { total += 1; continue }
                    guard let inner = group(node.group) else { throw groupFailure("The group of “\(node.name)” is missing.") }
                    guard !building.contains(inner.id) else { throw groupFailure("A group cannot contain itself: \((path + [inner.name]).joined(separator: " → ")).") }
                    guard path.count < Self.groupDepthLimit else { throw groupFailure("Groups can be nested up to \(Self.groupDepthLimit) deep: \(path.joined(separator: " → ")).") }
                    if size[inner.id] == nil {
                        building.insert(inner.id)
                        size[inner.id] = try count(inner.nodes, path + [inner.name])
                        building.remove(inner.id)
                    }
                    total += size[inner.id]!
                    guard total <= Self.nodeLimit else { throw groupFailure("With the nodes in its groups, this graph has more than \(Self.nodeLimit) nodes.") }
                }
                return total
            }
            for group in groups where size[group.id] == nil {
                building.insert(group.id)
                size[group.id] = try count(group.nodes, [group.name])
                building.remove(group.id)
            }
            _ = try count(nodes, [])
            for group in groups { try validate(group) }
            return
        }
        if let node = nodes.first(where: { $0.kind == .group }) { throw groupFailure("The group of “\(node.name)” is missing.") }
    }

    private func validate(_ group: GeometryNodeGroup) throws {
        guard !group.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, group.name.utf8.count <= 128 else {
            throw groupFailure("Give every group a name of up to 128 characters.")
        }
        let ends = [group.nodes.filter { $0.kind == .groupInput }, group.nodes.filter { $0.kind == .groupOutput }]
        guard ends[0].count <= 1, ends[1].count == 1, ends.joined().allSatisfy({ $0.ports != nil }), !group.outgoing.isEmpty else {
            throw groupFailure("“\(group.name)” needs one output, and at most one place where geometry comes in.")
        }
        for ports in [group.incoming, group.outgoing] {
            guard ports.count <= 64, Set(ports.map(\.id)).count == ports.count, ports.allSatisfy({ port in
                !port.id.isEmpty && port.id.utf8.count <= 64 && [.geometry, .points, .curve].contains(port.type)
                    && !port.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && port.name.utf8.count <= 128
            }) else { throw groupFailure("What goes in and out of “\(group.name)” needs a name, its own ID, and to be geometry, points or a curve.") }
        }
        do { try group.body(with: groups).validateNodes(inGroup: true) } catch let error as PolyCoreError {
            throw groupFailure("In the group “\(group.name)”: \(error.errorDescription ?? "\(error)")")
        }
    }

    func validateSettings(ofGroup node: GeometryNode) throws {
        guard let group = group(of: node) else { throw groupFailure("The group of “\(node.name)” is missing.") }
        let body = group.body(with: groups)
        for (key, value) in node.parameters.sorted(by: { $0.key < $1.key }) {
            guard let input = group.inputs.first(where: { $0.id == key }) else {
                throw groupFailure("“\(node.name)” has no setting named “\(key)”.")
            }
            guard body.narrowed(input).accepts(value) else {
                throw groupFailure("\(input.name) on “\(node.name)” has the wrong type or is outside its range.")
            }
        }
    }
}

// MARK: - Unfolding

public extension GeometryNodeGraph {
    /// The plain graph that is evaluated: every value in place, and the nodes of every group where the group was.
    /// A group that runs once for each part stays as it is, unless `parts` is false.
    func unfolded(parts: Bool = true) -> GeometryNodeGraph {
        var result = applyingInputs()
        guard !groups.isEmpty else { return result }
        while let i = result.nodes.firstIndex(where: { $0.kind == .group && ($0.each == nil || $0.muted || !parts) }) {
            guard result.nodes.count <= Self.nodeLimit else { return result }
            result.unfold(at: i, named: true)
        }
        result.pruneGroups()
        return result
    }

    /// Put the nodes of one group in its place. Their values are what the node had set.
    internal mutating func unfold(at i: Int, named: Bool) {
        let host = nodes[i]
        let into = links.filter { $0.toNodeID == host.id }, out = links.filter { $0.fromNodeID == host.id }
        func outside(_ port: String) -> NodeLink? { into.first { $0.toSocket == port } }
        links.removeAll { $0.toNodeID == host.id || $0.fromNodeID == host.id }
        func pass(_ link: NodeLink, from source: NodeLink) {
            links.append(NodeLink(id: link.id.combined(with: source.id), fromNodeID: source.fromNodeID, fromSocket: source.fromSocket,
                                  toNodeID: link.toNodeID, toSocket: link.toSocket))
        }
        guard let group = group(of: host), !host.muted else {
            for link in out { if let port = bypass(of: host, output: link.fromSocket), let source = outside(port) { pass(link, from: source) } }
            nodes.remove(at: i)
            return
        }
        let body = group.body(with: groups, values: host.parameters).applyingInputs()
        let start = body.nodes.first { $0.kind == .groupInput }?.id, end = body.nodes.first { $0.kind == .groupOutput }?.id
        for link in body.links where link.toNodeID != end {
            if link.fromNodeID == start {
                guard let source = outside(link.fromSocket) else { continue }
                links.append(NodeLink(id: link.id.combined(with: host.id.rawValue), fromNodeID: source.fromNodeID, fromSocket: source.fromSocket,
                                      toNodeID: link.toNodeID.inside(host.id), toSocket: link.toSocket))
            } else {
                links.append(NodeLink(id: link.id.combined(with: host.id.rawValue), fromNodeID: link.fromNodeID.inside(host.id), fromSocket: link.fromSocket,
                                      toNodeID: link.toNodeID.inside(host.id), toSocket: link.toSocket))
            }
        }
        for link in out {
            guard let last = body.links.first(where: { $0.toNodeID == end && $0.toSocket == link.fromSocket }) else { continue }
            if last.fromNodeID == start { if let source = outside(last.fromSocket) { pass(link, from: source) } } else {
                links.append(NodeLink(id: link.id, fromNodeID: last.fromNodeID.inside(host.id), fromSocket: last.fromSocket,
                                      toNodeID: link.toNodeID, toSocket: link.toSocket))
            }
        }
        let inner = body.nodes.filter { $0.id != start && $0.id != end }
        let middle = inner.isEmpty ? .zero : inner.reduce(SIMD2<Double>.zero) { $0 + $1.canvasPosition } / Double(inner.count)
        nodes.replaceSubrange(i...i, with: inner.map { node in
            GeometryNode(id: node.id.inside(host.id), name: named ? "\(host.name) › \(node.name)" : node.name, kind: node.kind,
                         canvasPosition: host.canvasPosition + node.canvasPosition - middle, parameters: node.parameters, fields: node.fields,
                         muted: node.muted, group: node.group, ports: node.ports, each: node.each)
        })
    }
}
