import Foundation

/// A value with a name that one node puts on parts of the geometry and later nodes read.
public enum GeometryStoredValue {
    public static let nameLimit = 64
    /// As many different names as one graph can carry at a time.
    public static let limit = 32

    public static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= nameLimit && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static let settings: [GeometryNodeParameter] = [
        .init("name", "Name", .string("Value"), help: "Later nodes read the value by this name."),
        .init("on", "Store On", .string("face"), choices: [
            .init(value: "face", label: "Faces"), .init(value: "vertex", label: "Points"), .init(value: "edge", label: "Edges"),
            .init(value: "corner", label: "Face Corners"), .init(value: "instance", label: "Copies")
        ], help: "The parts that each get a value of their own."),
        .init("value", "Value", .float(1), -1e6...1e6, help: "Used when no value field is set."),
        .init("pointColors", "Show as Point Colors", .bool(false),
              help: "Also puts the value in the color layer of the same name, for the color brush, materials and game files.")
    ]

    static func check(_ node: GeometryNode) throws {
        guard validName(node.setting("name").stringValue ?? "") else {
            throw PolyCoreError.invalidOperation("Give the value on “\(node.name)” a name of 1 to \(nameLimit) characters.")
        }
        if node.setting("on") == .string("instance"), node.setting("pointColors") == .bool(true) {
            throw PolyCoreError.invalidOperation("Copies share one mesh, so they cannot have point colors of their own. Use Realize Instances before “\(node.name)” and store on Faces.")
        }
    }
}

public extension GeometryNodeKind {
    var storesValue: Bool { self == .storeValue || self == .storeOnPoints || self == .storeOnCurve }
}

public extension GeometryFieldNode {
    /// Reads a stored value of a known kind.
    static func stored(_ id: String, _ name: String, _ type: GeometryFieldType) -> GeometryFieldNode {
        .init(id, .storedValue, value: .string(name), key: type.rawValue)
    }
}

public extension GeometryNodeGraph {
    var usesStoredValues: Bool {
        allNodes.contains { node in
            node.kind.storesValue || node.each != nil
                || (node.fields.map { $0.nodes + $0.groups.flatMap(\.nodes) } ?? []).contains { $0.op == .storedValue }
        }
    }

    /// The names that nodes of this graph store, in order.
    var storedValueNames: [String] {
        var seen = Set<String>()
        return allNodes.compactMap { $0.kind.storesValue ? $0.setting("name").stringValue : nil }.filter { seen.insert($0).inserted }
    }
}
