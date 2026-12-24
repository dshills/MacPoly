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
    // The operations below came with scene graphs. Older readers cannot open them.
    case sine, cosine, power, modulo, floor, absolute, clamp, mapRange
    case dot, cross, normalize, scaleVector, addVectors, subtractVectors, combine
    case noise, voronoi
    case curveParameter, curveTangent
    case nearestPosition, nearestNormal, nearestDistance
    case raycastPosition, raycastNormal, raycastDistance, raycastHit
    case sampleNearest
    /// Reads what a Store Value node put on this part earlier. See GeometryStoredValue.swift.
    case storedValue

    public var needsSceneGraph: Bool { category != nil }

    /// Reads the finished surface of the object named by the node's key.
    public var looksUpObject: Bool { category == .surface }

    public enum Category: String, CaseIterable, Sendable {
        case math = "Math", vector = "Vectors", texture = "Texture", curve = "Curve", surface = "Another Object", stored = "Stored Values"
    }

    /// Nil for the operations that every version 2 graph can hold.
    public var category: Category? {
        switch self {
        case .sine, .cosine, .power, .modulo, .floor, .absolute, .clamp, .mapRange: .math
        case .dot, .cross, .normalize, .scaleVector, .addVectors, .subtractVectors, .combine: .vector
        case .noise, .voronoi: .texture
        case .curveParameter, .curveTangent: .curve
        case .nearestPosition, .nearestNormal, .nearestDistance, .raycastPosition, .raycastNormal, .raycastDistance,
             .raycastHit, .sampleNearest: .surface
        case .storedValue: .stored
        default: nil
        }
    }

    /// Plain name for menus.
    public var title: String {
        switch self {
        case .constant: "Value"
        case .input: "Input"
        case .index: "Index"
        case .elementID: "Stable ID"
        case .position: "Position"
        case .normal: "Normal"
        case .mask: "Mask"
        case .uv: "UV"
        case .materialIndex: "Material Slot"
        case .edgeLength: "Edge Length"
        case .faceArea: "Face Area"
        case .random: "Random"
        case .add: "Add"
        case .subtract: "Subtract"
        case .multiply: "Multiply"
        case .divide: "Divide"
        case .minimum: "Minimum"
        case .maximum: "Maximum"
        case .lessThan: "Less Than"
        case .greaterThan: "Greater Than"
        case .equal: "Equal"
        case .and: "And"
        case .or: "Or"
        case .not: "Not"
        case .select: "Choose"
        case .x: "X"
        case .y: "Y"
        case .z: "Z"
        case .length: "Length"
        case .mixColor: "Mix Colors"
        case .capture: "Capture"
        case .attribute: "Read Captured"
        case .group: "Group"
        case .repeatZone: "Repeat"
        case .simulationZone: "Simulation"
        case .sine: "Sine"
        case .cosine: "Cosine"
        case .power: "Power"
        case .modulo: "Modulo"
        case .floor: "Floor"
        case .absolute: "Absolute"
        case .clamp: "Clamp"
        case .mapRange: "Map Range"
        case .dot: "Dot Product"
        case .cross: "Cross Product"
        case .normalize: "Normalize"
        case .scaleVector: "Scale Vector"
        case .addVectors: "Add Vectors"
        case .subtractVectors: "Subtract Vectors"
        case .combine: "Combine XYZ"
        case .noise: "Noise"
        case .voronoi: "Voronoi"
        case .curveParameter: "Curve Parameter"
        case .curveTangent: "Curve Tangent"
        case .nearestPosition: "Nearest Surface Position"
        case .nearestNormal: "Nearest Surface Normal"
        case .nearestDistance: "Nearest Surface Distance"
        case .raycastPosition: "Raycast Position"
        case .raycastNormal: "Raycast Normal"
        case .raycastDistance: "Raycast Distance"
        case .raycastHit: "Raycast Hit"
        case .sampleNearest: "Sample Nearest Attribute"
        case .storedValue: "Stored Value"
        }
    }

    /// The input sockets of the operations added with scene graphs.
    public var scenePorts: [String] {
        switch self {
        case .sine, .cosine, .floor, .absolute: ["value"]
        case .power, .modulo, .dot, .cross, .addVectors, .subtractVectors: ["a", "b"]
        case .clamp: ["value", "low", "high"]
        case .mapRange: ["value", "fromLow", "fromHigh", "toLow", "toHigh"]
        case .normalize: ["vector"]
        case .scaleVector: ["vector", "scale"]
        case .combine: ["x", "y", "z"]
        case .noise, .voronoi: ["vector", "scale", "seed"]
        case .nearestPosition, .nearestNormal, .nearestDistance, .sampleNearest: ["vector"]
        case .raycastPosition, .raycastNormal, .raycastDistance, .raycastHit: ["origin", "direction"]
        default: []
        }
    }
}

/// How Map Range moves between its ends. Stored in the node's key.
public enum FieldEasing: String, CaseIterable, Sendable {
    case linear, smooth, smoother
}

/// What Sample Nearest Attribute reads. Stored in the node's value.
public enum FieldSurfaceAttribute: String, CaseIterable, Sendable {
    case position, normal, uv, mask, color, materialIndex

    public var type: GeometryFieldType {
        switch self {
        case .position, .normal, .uv: .vec3
        case .mask: .float
        case .color: .color
        case .materialIndex: .int
        }
    }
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
