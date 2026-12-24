import Foundation

/// Runs a group once for every part of what comes in, so that each part can get its own result.
public struct GeometryEachPart: Codable, Sendable, Hashable {
    /// What counts as one part.
    public enum Part: String, Codable, CaseIterable, Sendable, Hashable {
        case copy, face, piece, value

        public var title: String {
            switch self {
            case .copy: "Every Copy"
            case .face: "Every Face"
            case .piece: "Every Separate Piece"
            case .value: "Every Stored Value"
            }
        }

        public var help: String {
            switch self {
            case .copy: "Each copy is replaced by a result of its own, in its place."
            case .face: "Each face goes in alone. The results are put together."
            case .piece: "Each connected piece goes in alone. The results are put together."
            case .value: "Faces with the same stored value go in together, such as all faces of one floor."
            }
        }
    }

    /// Where a setting of the group gets its value for each part.
    public struct Source: Codable, Sendable, Hashable {
        public enum Kind: String, Codable, CaseIterable, Sendable, Hashable {
            case number, count, random, stored, width, height, depth, place, turn

            public var title: String {
                switch self {
                case .number: "Number of the Part"
                case .count: "Count of All Parts"
                case .random: "Random"
                case .stored: "Stored Value"
                case .width: "Width of the Part"
                case .height: "Height of the Part"
                case .depth: "Depth of the Part"
                case .place: "Place of the Part"
                case .turn: "Direction of the Face"
                }
            }
        }
        public var kind: Kind
        /// The stored value to read.
        public var name: String?
        /// The first number, or the lowest random value.
        public var low: Double?
        /// The highest random value.
        public var high: Double?
        public var seed: Int?

        public init(_ kind: Kind, name: String? = nil, low: Double? = nil, high: Double? = nil, seed: Int? = nil) {
            self.kind = kind
            self.name = name
            self.low = low
            self.high = high
            self.seed = seed
        }

        func fits(_ input: GeometryGraphInput.Kind) -> Bool {
            switch input {
            case .float, .int, .bool: kind != .place && kind != .turn
            case .vec3: kind == .place || kind == .turn || kind == .stored
            case .color: kind == .stored
            case .object, .collection: false
            }
        }
    }

    /// As many different results as one node may work out. Equal parts with equal settings share one.
    public static let resultLimit = 4096

    public var part: Part
    /// The stored value that tells the parts apart, for `value`.
    public var name: String?
    /// Settings of the group that differ from part to part, by input ID.
    public var settings: [String: Source]

    /// For faces: the group works in the middle of the scene, with X along the face, Y up and Z out of it, and its results
    /// are set onto the faces as copies. Equal parts share one mesh.
    public var placed = false

    private enum CodingKeys: String, CodingKey { case part, name, settings, placed }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Part.self, forKey: .part), name: try c.decodeIfPresent(String.self, forKey: .name),
                  settings: try c.decode([String: Source].self, forKey: .settings), placed: try c.decodeIfPresent(Bool.self, forKey: .placed) ?? false)
    }

    public init(_ part: Part, name: String? = nil, settings: [String: Source] = [:], placed: Bool = false) {
        self.placed = placed
        self.part = part
        self.name = name
        self.settings = settings
    }

    /// What goes in when the group itself takes nothing.
    static let port = GeometryGroupPort(id: "Parts", name: "Parts", type: .geometry)
}

extension GeometryNodeGraph {
    /// Checks the choice on a group node.
    func validateParts(of node: GeometryNode) throws {
        guard let each = node.each else { return }
        func fail(_ text: String) -> PolyCoreError { .invalidOperation("“\(node.name)” runs once for each part. \(text)") }
        guard node.kind == .group, let group = group(of: node) else { throw fail("Only a group can do that.") }
        guard group.incoming.count <= 1, group.incoming.allSatisfy({ $0.type == .geometry }), group.outgoing.count == 1, group.outgoing[0].type == .geometry else {
            throw fail("The group must take one geometry at most and give back one geometry.")
        }
        guard !each.placed || each.part == .face else { throw fail("Only results for single faces can be set in place.") }
        if each.part == .value {
            guard each.name.map(GeometryStoredValue.validName) ?? false else { throw fail("Choose the stored value that tells the parts apart.") }
        } else if each.name != nil { throw fail("Only Every Stored Value takes a name.") }
        for (key, source) in each.settings.sorted(by: { $0.key < $1.key }) {
            guard let input = group.inputs.first(where: { $0.id == key }) else { throw fail("The group has no setting named “\(key)”.") }
            guard source.fits(input.kind) else { throw fail("\(input.name) cannot take “\(source.kind.title)”.") }
            guard source.kind != .turn || each.part == .face else { throw fail("Only a single face has a direction. Choose Every Face, or another source for \(input.name).") }
            guard (source.kind == .stored) == (source.name != nil), source.name.map(GeometryStoredValue.validName) ?? true else {
                throw fail("Choose the stored value that sets \(input.name).")
            }
            guard [source.low, source.high].allSatisfy({ $0.map { $0.isFinite && abs($0) <= 1e9 } ?? true }), (source.low ?? 0) <= (source.high ?? .infinity) else {
                throw fail("The lowest value for \(input.name) must not be above the highest.")
            }
        }
    }

    /// The inside of a group as a graph that turns one mesh into one result.
    public func partBody(of node: GeometryNode, settings: [String: NodeValue]) -> GeometryNodeGraph? {
        guard let group = group(of: node) else { return nil }
        var body = group.body(with: groups, values: node.parameters.merging(settings) { $1 })
        body.formatVersion = 2
        let start = body.nodes.first { $0.kind == .groupInput }?.id, end = body.nodes.first { $0.kind == .groupOutput }?.id
        for i in body.links.indices {
            if body.links[i].fromNodeID == start { body.links[i].fromSocket = "Geometry" }
            if body.links[i].toNodeID == end { body.links[i].toSocket = "Geometry" }
        }
        for i in body.nodes.indices { body.nodes[i].ports = nil }
        return body
    }
}

// MARK: - Editing

public extension GeometryNodeGraph {
    /// Choose what a group runs for. Nil runs it once, for everything together.
    mutating func setParts(_ each: GeometryEachPart?, of id: NodeID) throws {
        var next = self
        guard let i = next.nodes.firstIndex(where: { $0.id == id }) else { throw PolyCoreError.invalidOperation("The node is no longer present in this graph.") }
        next.nodes[i].each = each
        let ports = Set(next.inputPorts(of: next.nodes[i]).map(\.id))
        next.links.removeAll { $0.toNodeID == id && !ports.contains($0.toSocket) }
        next.formatVersion = 2
        try next.validateWhileEditing()
        self = next
    }

    /// Adds a group that runs once for each part, right before the result. It changes nothing until nodes are put in it.
    @discardableResult
    mutating func addForEachPart(at position: SIMD2<Double>) throws -> NodeID {
        let start = GeometryNode(name: "One Part", kind: .groupInput, canvasPosition: SIMD2(40, 120), ports: [.init(id: "part", name: "Part", type: .geometry)])
        let end = GeometryNode(name: "Its Result", kind: .groupOutput, canvasPosition: SIMD2(700, 120), ports: [.init(id: "result", name: "Result", type: .geometry)])
        var free = "For Each Part", n = 2
        while groups.contains(where: { $0.name == free }) { free = "For Each Part \(n)"; n += 1 }
        let group = GeometryNodeGroup(name: free, nodes: [start, end], links: [.init(fromNodeID: start.id, fromSocket: "part", toNodeID: end.id, toSocket: "result")])
        var next = self
        next.formatVersion = 2
        next.groups.append(group)
        var node = GeometryNode(name: free, kind: .group, canvasPosition: position, group: group.id)
        var part = GeometryEachPart.Part.piece
        if let last = next.nodes.first(where: { $0.kind == .groupOutput }), let i = next.links.firstIndex(where: { $0.toNodeID == last.id }),
           next.nodes.first(where: { $0.id == next.links[i].fromNodeID }).map({ next.outputSockets(of: $0)[next.links[i].fromSocket] == .geometry }) == true {
            let old = next.links[i]
            if let source = next.nodes.first(where: { $0.id == old.fromNodeID }),
               [.instanceOnPoints, .translateInstances, .rotateInstances, .scaleInstances].contains(source.kind) { part = .copy }
            next.links.remove(at: i)
            next.links.append(.init(fromNodeID: old.fromNodeID, fromSocket: old.fromSocket, toNodeID: node.id, toSocket: "part"))
            next.links.append(.init(fromNodeID: node.id, fromSocket: "result", toNodeID: last.id, toSocket: old.toSocket))
        }
        node.each = .init(part)
        next.nodes.append(node)
        try next.validateWhileEditing()
        self = next
        return node.id
    }
}

public extension GeometryEachPart.Source {
    /// Sources that a setting of this kind can take for this kind of part.
    static func choices(for input: GeometryGraphInput.Kind, part: GeometryEachPart.Part) -> [Kind] {
        Kind.allCases.filter { Self($0).fits(input) && ($0 != .turn || part == .face) }
    }

    /// A new choice with values that make sense at once.
    static func fresh(_ kind: Kind, names: [String]) -> Self {
        switch kind {
        case .number: .init(kind, low: 0)
        case .random: .init(kind, low: 0, high: 1, seed: 1)
        case .stored: .init(kind, name: names.first ?? "Value")
        default: .init(kind)
        }
    }
}
