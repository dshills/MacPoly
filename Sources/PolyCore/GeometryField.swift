import Foundation
import simd

public enum GeometryFieldDomain: String, CaseIterable, Codable, Sendable, Hashable {
    case vertex, edge, face, corner, point, instance
}

public enum GeometryFieldOperation: String, CaseIterable, Codable, Sendable, Hashable {
    case constant, input, index, elementID, position, normal, mask, uv, materialIndex, edgeLength, faceArea
    case random, add, subtract, multiply, divide, minimum, maximum, lessThan, greaterThan, equal
    case and, or, not, select, x, y, z, length, mixColor
    case capture, attribute, group, repeatZone, simulationZone
}

/// The identifier is the link key. A label can be renamed or translated
/// without reconnecting any callers. The default carries the socket type.
public struct GeometryFieldSocket: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public var name: String
    public var value: NodeValue

    public init(id: String, name: String, value: NodeValue) {
        self.id = id
        self.name = name
        self.value = value
    }
}

public struct GeometryFieldNode: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public var op: GeometryFieldOperation
    /// Maps each stable input socket ID to an upstream node ID in this scope.
    public var inputs: [String: String]
    public var value: NodeValue?
    public var key: String?
    public var domain: GeometryFieldDomain?
    public var iterations: Int?
    public var muted: Bool

    public init(_ id: String, _ op: GeometryFieldOperation, inputs: [String: String] = [:],
                value: NodeValue? = nil, key: String? = nil, domain: GeometryFieldDomain? = nil,
                iterations: Int? = nil, muted: Bool = false) {
        self.id = id
        self.op = op
        self.inputs = inputs
        self.value = value
        self.key = key
        self.domain = domain
        self.iterations = iterations
        self.muted = muted
    }
}

/// A group owns a separate namespace. Repeat and simulation bodies take the
/// prior value through "state" and a zero-based integer "step". These are the
/// only feedback edges. All explicit links must form a DAG.
public struct GeometryFieldGroup: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public var name: String
    public var sockets: [GeometryFieldSocket]
    public var nodes: [GeometryFieldNode]
    public var output: String

    public init(id: String, name: String, sockets: [GeometryFieldSocket], nodes: [GeometryFieldNode], output: String) {
        self.id = id
        self.name = name
        self.sockets = sockets
        self.nodes = nodes
        self.output = output
    }
}

public struct GeometryFieldProgram: Codable, Sendable, Hashable {
    public var version: Int
    public var sockets: [GeometryFieldSocket]
    public var nodes: [GeometryFieldNode]
    public var groups: [GeometryFieldGroup]
    public var outputs: [String: String]

    public init(version: Int = 1, sockets: [GeometryFieldSocket] = [], nodes: [GeometryFieldNode],
                groups: [GeometryFieldGroup] = [], outputs: [String: String]) {
        self.version = version
        self.sockets = sockets
        self.nodes = nodes
        self.groups = groups
        self.outputs = outputs
    }

    public var usesSimulation: Bool {
        nodes.contains { $0.op == .simulationZone } || groups.contains { $0.nodes.contains { $0.op == .simulationZone } }
    }

    public static func scatter(seed: Int = 421, coverage: Double = 0.75, density: Double = 1) -> Self {
        let gate = GeometryFieldGroup(id: "threshold", name: "Select by coverage", sockets: [
            .init(id: "value", name: "Sample", value: .float(0)),
            .init(id: "amount", name: "Coverage", value: .float(1))
        ], nodes: [
            .init("sample", .input, key: "value"), .init("limit", .input, key: "amount"),
            .init("keep", .lessThan, inputs: ["a": "sample", "b": "limit"])
        ], output: "keep")
        return Self(sockets: [
            .init(id: "seed", name: "Seed", value: .int(seed)),
            .init(id: "coverage", name: "Coverage", value: .float(coverage)),
            .init(id: "density", name: "Density", value: .float(density)),
            .init(id: "low", name: "Shadow", value: .color(SIMD4(0.10, 0.26, 0.14, 1))),
            .init(id: "high", name: "Sun", value: .color(SIMD4(0.62, 0.85, 0.21, 1)))
        ], nodes: [
            .init("seed", .input, key: "seed"), .init("coverage", .input, key: "coverage"),
            .init("density", .input, key: "density"), .init("low", .input, key: "low"), .init("high", .input, key: "high"),
            .init("noise", .random, inputs: ["seed": "seed"]),
            .init("keep", .group, inputs: ["value": "noise", "amount": "coverage"], key: "threshold"),
            .init("tint", .mixColor, inputs: ["a": "low", "b": "high", "factor": "noise"])
        ], groups: [gate], outputs: ["selection": "keep", "density": "density", "color": "tint", "sample": "noise"])
    }
}
