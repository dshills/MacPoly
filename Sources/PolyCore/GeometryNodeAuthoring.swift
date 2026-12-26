import Foundation
import simd

public extension GeometryNodeGraph {
    /// Scatter a shared two-piece conifer on the object's own input cage.
    /// Keep the distribution and prototype independently editable.
    static func makeForestPreset(seed: Int = 421, count: Int = 256,
                                 coverage: Double = 0.75, density: Double = 1) -> Self {
        // IDs namespace placement streams. Use stable graph-local role IDs
        // so recreating the preset with the same seed also reproduces IDs.
        func role(_ index: UInt8) -> NodeID {
            NodeID(rawValue: UUID(uuid: (0x4D, 0x50, 0x46, 0x54, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, index)))
        }
        let surface = GeometryNode(id: role(1), name: "Terrain", kind: .groupInput, canvasPosition: SIMD2(30, 20))
        let distribution = GeometryNode(id: role(2), name: "Scatter", kind: .distributePointsOnFaces,
            canvasPosition: SIMD2(300, 50), parameters: ["count": .int(count), "seed": .int(seed)],
            fields: .scatter(seed: seed, coverage: coverage, density: density))
        let trunk = GeometryNode(id: role(3), name: "Trunk", kind: .primitiveCylinder, canvasPosition: SIMD2(30, 270),
            parameters: ["radius": .float(0.07), "height": .float(0.5), "segments": .int(8)])
        let crown = GeometryNode(id: role(4), name: "Crown", kind: .primitiveCone, canvasPosition: SIMD2(30, 490),
            parameters: ["radius": .float(0.38), "height": .float(1.4), "segments": .int(10)])
        let liftTrunk = GeometryNode(id: role(5), name: "Trunk origin", kind: .transform, canvasPosition: SIMD2(300, 270),
            parameters: ["translation": .vec3(SIMD3(0, 0.25, 0))])
        let liftCrown = GeometryNode(id: role(6), name: "Crown height", kind: .transform, canvasPosition: SIMD2(300, 500),
            parameters: ["translation": .vec3(SIMD3(0, 1.1, 0))])
        let tree = GeometryNode(id: role(7), name: "Tree", kind: .joinGeometry, canvasPosition: SIMD2(570, 380))
        let instances = GeometryNode(id: role(8), name: "Forest", kind: .instanceOnPoints, canvasPosition: SIMD2(830, 165),
            parameters: ["seed": .int(seed &+ 17), "minScale": .float(0.13),
                         "maxScale": .float(0.31), "alignNormal": .bool(true)])
        let joined = GeometryNode(id: role(9), name: "Terrain + forest", kind: .joinGeometry, canvasPosition: SIMD2(1100, 50))
        let output = GeometryNode(id: role(10), name: "Output", kind: .groupOutput, canvasPosition: SIMD2(1360, 50))
        func link(_ a: GeometryNode, _ b: GeometryNode, _ input: String = "Geometry") -> NodeLink {
            NodeLink(fromNodeID: a.id, fromSocket: a.kind == .distributePointsOnFaces ? "Points" : "Geometry",
                     toNodeID: b.id, toSocket: input)
        }
        return Self(name: "Seeded Forest", nodes: [
            surface, distribution, trunk, crown, liftTrunk, liftCrown, tree, instances, joined, output
        ], links: [
            link(surface, distribution), link(trunk, liftTrunk), link(crown, liftCrown),
            link(liftTrunk, tree, "GeometryA"), link(liftCrown, tree, "GeometryB"),
            link(distribution, instances, "Points"), link(tree, instances, "Instance"),
            link(surface, joined, "GeometryA"), link(instances, joined, "GeometryB"), link(joined, output)
        ], formatVersion: 2)
    }

    /// Insert before the graph output. Omitted count means all remaining
    /// placements. A zero count explicitly leaves every placement shared.
    /// Depth defaults to all levels. A depth of zero preserves the selection.
    /// Selection fields narrow this range. A depth field overrides the constant.
    mutating func insertRealization(start: Int = 0, count: Int? = nil, depth: Int? = nil,
                                    fields: GeometryFieldProgram? = nil) throws {
        guard start >= 0, (count ?? 0) >= 0, let output = nodes.firstIndex(where: { $0.kind == .groupOutput }),
              let edge = links.firstIndex(where: { $0.toNodeID == nodes[output].id && $0.toSocket == "Geometry" })
        else { throw PolyCoreError.invalidOperation("Connect a graph output and enter a nonnegative realization range.") }
        var copy = self
        var params: [String: NodeValue] = ["start": .int(start)]
        if let count { params["count"] = .int(count) }
        if let depth { params["depth"] = .int(depth) }
        let node = GeometryNode(name: "Realize Instances", kind: .realizeInstances,
                                canvasPosition: nodes[output].canvasPosition, parameters: params, fields: fields)
        copy.nodes[output].canvasPosition.x += 260
        copy.nodes.append(node)
        copy.links[edge].toNodeID = node.id
        copy.links[edge].toSocket = "Geometry"
        copy.links.append(NodeLink(fromNodeID: node.id, fromSocket: "Geometry",
                                   toNodeID: nodes[output].id, toSocket: "Geometry"))
        copy.formatVersion = 2
        try copy.validateForEvaluation()
        self = copy
    }

    mutating func editNode(_ id: NodeID, change: (inout GeometryNode) throws -> Void) throws {
        guard let index = nodes.firstIndex(where: { $0.id == id }) else {
            throw PolyCoreError.invalidOperation("The node is no longer present in this graph.")
        }
        var copy = self
        try change(&copy.nodes[index])
        copy.formatVersion = 2
        try copy.validateForEvaluation()
        self = copy
    }
}

public extension GeometryFieldProgram {
    /// Replayable field example. Mask values cross domains at capture time.
    /// The repeat and simulation executions share a body but have separate state.
    static func growingForest(seed: Int = 421, coverage: Double = 0.75, density: Double = 1,
                              iterations: Int = 2) -> Self {
        var program = Self.scatter(seed: seed, coverage: coverage, density: density)
        program.groups.append(GeometryFieldGroup(id: "growth", name: "Growth per step", sockets: [
            .init(id: "state", name: "Prior density", value: .float(1)),
            .init(id: "step", name: "Step", value: .int(0)),
            .init(id: "rate", name: "Increment", value: .float(0.01))
        ], nodes: [
            .init("state", .input, key: "state"), .init("rate", .input, key: "rate"),
            .init("sum", .add, inputs: ["a": "state", "b": "rate"])
        ], output: "sum"))
        program.nodes += [
            .init("mask", .mask),
            .init("captureMask", .capture, inputs: ["value": "mask"], key: "paint", domain: .vertex),
            .init("paintValue", .attribute, key: "paint"),
            .init("preGrow", .repeatZone, inputs: ["initial": "density"], key: "growth", iterations: iterations),
            .init("grow", .simulationZone, inputs: ["initial": "preGrow"], key: "growth")
        ]
        program.outputs["density"] = "grow"
        program.outputs["paint"] = "paintValue"
        return program
    }

    /// Bind by stable socket ID. Renaming a label does not change graph wiring.
    mutating func editSocket(id: String, group: String? = nil, label: String? = nil,
                             value: NodeValue? = nil) throws {
        func update(_ sockets: inout [GeometryFieldSocket]) throws {
            guard let i = sockets.firstIndex(where: { $0.id == id }) else {
                throw PolyCoreError.invalidOperation("Unknown field socket '\(id)'.")
            }
            if let label {
                guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PolyCoreError.invalidOperation("A socket label must not be empty.")
                }
                sockets[i].name = label
            }
            if let value {
                guard value.isFiniteValue, value.fieldType == sockets[i].value.fieldType else {
                    throw PolyCoreError.invalidOperation("Enter a finite value matching the type of '\(id)'.")
                }
                sockets[i].value = value
            }
        }
        var next = self
        if let group {
            guard let index = groups.firstIndex(where: { $0.id == group }) else {
                throw PolyCoreError.invalidOperation("Unknown field group '\(group)'.")
            }
            try update(&next.groups[index].sockets)
        } else {
            try update(&next.sockets)
        }
        try next.validate()
        self = next
    }
}
