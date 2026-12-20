import Foundation

/// An optional material filter restricts the output to samples hitting that
/// material. Node bindings address stable top-level IDs in its typed shader.
public struct ShaderAOV: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case color, value }
    public enum Source: String, Codable, Sendable, CaseIterable {
        case baseColor, emission, metallic, roughness, shaderNode
    }
    public var name: String
    public var kind: Kind
    public var source: Source
    public var materialID: MaterialID?
    public var nodeID: String?

    public init(name: String, kind: Kind, source: Source, materialID: MaterialID? = nil, nodeID: String? = nil) {
        self.name = name
        self.kind = kind
        self.source = source
        self.materialID = materialID
        self.nodeID = nodeID
    }

    public static let limit = 4
    public static let instructionLimit = 16
    private static let reserved: Set<String> = [
        "combined", "albedo", "normal", "depth", "mist", "direct", "indirect", "glossy",
        "transmission", "emission", "volume", "shadow", "diffuse", "position", "vector",
        "objectid", "materialid", "cryptoobject", "cryptomaterial", "cryptoobject00", "cryptomaterial00"
    ]

    public static func validate(_ outputs: [Self], materials: [MaterialID:MaterialResource]) throws {
        guard outputs.count <= limit, Set(outputs.map { $0.name.lowercased() }).count == outputs.count else {
            throw PolyCoreError.invalidOperation("Choose up to four unique shader pass names.")
        }
        for pass in outputs {
            guard (1...48).contains(pass.name.utf8.count), !reserved.contains(pass.name.lowercased()),
                  pass.name.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0)
                      || (48...57).contains($0) || $0 == 95 || $0 == 45 }) else {
                throw PolyCoreError.invalidOperation("Use a custom pass name with 1–48 letters, digits, underscores or hyphens. Built-in names are reserved.")
            }
            if let id = pass.materialID, materials[id] == nil {
                throw PolyCoreError.invalidOperation("Reassign or remove the shader pass ‘\(pass.name)’ before removing its material.")
            }
            _ = try pass.instructions(in: materials)
        }
    }

    /// Extract the reachable scalar/color DAG only. This excludes expensive
    /// surface closures and preserves shared registers from expanded groups.
    public func instructions(in materials: [MaterialID:MaterialResource]) throws -> [MaterialProgram.Instruction] {
        if source != .shaderNode {
            let expected: Kind = source == .baseColor || source == .emission ? .color : .value
            guard nodeID == nil, kind == expected else {
                throw PolyCoreError.invalidOperation("Pass ‘\(name)’ needs a \(expected.rawValue) output and no node.")
            }
            return []
        }
        guard let id = materialID, let program = materials[id]?.shaderGraph?.program,
              let nodeID, (1...128).contains(nodeID.utf8.count) else {
            throw PolyCoreError.invalidOperation("Select a typed material and a shader node for ‘\(name)’.")
        }
        let (code, root) = try program.lowerForPass(nodeID)
        guard code[root].type == (kind == .color ? .color : .scalar) else {
            throw PolyCoreError.invalidOperation("Node ‘\(nodeID)’ does not produce a \(kind.rawValue) pass.")
        }
        var used: Set<Int> = [root]
        for i in (0...root).reversed() where used.contains(i) { used.formUnion(code[i].operands) }
        guard used.count <= Self.instructionLimit else {
            throw PolyCoreError.invalidOperation("Simplify ‘\(name)’ to 16 operations or fewer after expanding groups.")
        }
        var result: [MaterialProgram.Instruction] = []
        var index: [Int:Int] = [:]
        for i in used.sorted() {
            let op = code[i]
            switch op.op {
            case .constant, .uv, .position, .normal, .mapping, .x, .y, .checker,
                 .add, .subtract, .multiply, .divide, .alpha, .ramp: break
            default:
                throw PolyCoreError.invalidOperation("‘\(name)’ cannot evaluate \(op.op.rawValue) per sample. Use a surface channel or a simpler node.")
            }
            index[i] = result.count
            result.append(.init(op: op.op, type: op.type, operands: op.operands.map { index[$0]! },
                                value: op.value, texture: nil))
        }
        return result
    }
}
