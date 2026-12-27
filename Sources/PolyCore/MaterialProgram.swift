import Foundation
import simd

/// All operations are application-defined. Documents contain values, socket IDs
/// and references, never executable shader source.
public enum MaterialOp: String, Codable, Sendable, Hashable, CaseIterable {
    case constant, input, group
    case uv, position, normal, mapping, x, y, imageColor, imageData, noise, checker
    case add, subtract, multiply, divide, ramp, alpha, normalMap, bump
    case principled, glass, emission, world, layer, anisotropic, subsurface, volume, hair
    case surfaceNormal, displacement, rayPortal
}

public enum MaterialType: String, Sendable, Hashable {
    case scalar, vector, color, closure
}

public struct MaterialNode: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public var op: MaterialOp
    public var inputs: [String: String]
    public var value: NodeValue?
    public var key: String?
    public var texture: TextureBinding?

    public init(_ id: String, _ op: MaterialOp, inputs: [String: String] = [:], value: NodeValue? = nil,
                key: String? = nil, texture: TextureBinding? = nil) {
        self.id = id
        self.op = op
        self.inputs = inputs
        self.value = value
        self.key = key
        self.texture = texture
    }
}

public struct MaterialGroup: Identifiable, Codable, Sendable, Hashable {
    public let id: String
    public var name: String
    public var sockets: [GeometryFieldSocket]
    public var nodes: [MaterialNode]
    public var output: String

    public init(id: String, name: String, sockets: [GeometryFieldSocket], nodes: [MaterialNode], output: String) {
        self.id = id
        self.name = name
        self.sockets = sockets
        self.nodes = nodes
        self.output = output
    }
}

public struct MaterialProgram: Codable, Sendable, Hashable {
    public var nodes: [MaterialNode]
    public var groups: [MaterialGroup]
    public var output: String
    /// A successful bake connects new maps without destroying their sources.
    public var baked: Bool

    public init(nodes: [MaterialNode], groups: [MaterialGroup] = [], output: String, baked: Bool = false) {
        self.nodes = nodes
        self.groups = groups
        self.output = output
        self.baked = baked
    }

    public var textures: [TextureBinding] {
        nodes.compactMap(\.texture) + groups.flatMap { $0.nodes.compactMap(\.texture) }
    }

    public struct Instruction: Sendable {
        public let op: MaterialOp
        public let type: MaterialType
        public let operands: [Int]
        public let value: NodeValue?
        public let texture: TextureBinding?
    }

    /// Flatten calls to immutable registers. Validate disconnected definitions as
    /// well as the active output so a later reconnection cannot expose a cycle.
    public func lower() throws -> (instructions: [Instruction], output: Int) {
        try lowerForPass(nil)
    }

    func lowerForPass(_ node: String?) throws -> (instructions: [Instruction], output: Int) {
        func error(_ detail: String) -> PolyCoreError { .invalidOperation("Material graph. \(detail)") }
        func valid(_ id: String) -> Bool { !id.isEmpty && id.utf8.count <= 128 }
        func type(_ value: NodeValue) throws -> MaterialType {
            switch value {
            case .float(let v) where v.isFinite && abs(v) <= 1e6: return .scalar
            case .vec3(let v) where v.isFinite && abs(v).max() <= 1e6: return .vector
            case .color(let c) where c.isFinite && abs(c).max() <= 1e6: return .color
            default: throw error("Provide a finite scalar, vector or color with magnitude at most 1,000,000.")
            }
        }
        guard groups.count <= 32, Set(groups.map(\.id)).count == groups.count,
              nodes.count + groups.reduce(0, { $0 + $1.nodes.count }) <= 256 else {
            throw error("Use unique groups, at most 32 groups and at most 256 authoring nodes.")
        }
        let table = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
        var code: [Instruction] = []
        var work = 0
        var reached = Set<String>()
        func emit(_ op: MaterialOp, _ type: MaterialType, _ args: [Int] = [],
                  value: NodeValue? = nil, texture: TextureBinding? = nil) throws -> Int {
            guard code.count < 512 else { throw error("Expanded program exceeds 512 operations.") }
            code.append(Instruction(op: op, type: type, operands: args, value: value, texture: texture))
            return code.count - 1
        }
        func scope(_ nodes: [MaterialNode], output: String, args: [String: Int], depth: Int) throws -> Int {
            guard depth <= 8, Set(nodes.map(\.id)).count == nodes.count else {
                throw error("Use unique node IDs and at most eight levels of groups.")
            }
            var registers: [String: Int] = [:]
            var pending = nodes
            while !pending.isEmpty {
                let oldCount = pending.count
                var deferred: [MaterialNode] = []
                for n in pending {
                    guard valid(n.id), n.inputs.count <= 16,
                          (n.texture != nil) == (n.op == .imageColor || n.op == .imageData),
                          (n.value != nil) == (n.op == .constant),
                          (n.key != nil) == (n.op == .input || n.op == .group) else {
                        throw error("Invalid inputs or payload at \(n.id).")
                    }
                    if n.inputs.values.contains(where: { registers[$0] == nil }) { deferred.append(n); continue }
                    work += 1
                    guard work <= 1024 else { throw error("Group expansion exceeds the work limit.") }
                    func apply(_ result: MaterialType, _ signature: (String, MaterialType)...) throws -> Int {
                        guard signature.count == n.inputs.count else { throw error("Check input count on \(n.id).") }
                        let operands = try signature.map { name, kind -> Int in
                            guard let id = n.inputs[name], let source = registers[id], code[source].type == kind else {
                                throw error("\(n.id).\(name) needs a \(kind.rawValue).")
                            }
                            return source
                        }
                        return try emit(n.op, result, operands, value: n.value, texture: n.texture)
                    }
                    let r: Int
                    switch n.op {
                    case .constant:
                        guard let v = n.value else { throw error("Missing constant.") }
                        r = try apply(type(v))
                    case .input:
                        guard let key = n.key, let input = args[key], n.inputs.isEmpty else {
                            throw error("Unknown group input at \(n.id).")
                        }
                        r = input
                    case .group:
                        guard let key = n.key, let group = table[key], valid(key), group.sockets.count <= 16,
                              Set(group.sockets.map(\.id)).count == group.sockets.count,
                              Set(n.inputs.keys).isSubset(of: Set(group.sockets.map(\.id))) else {
                            throw error("Unknown group or socket at \(n.id).")
                        }
                        var bindings: [String: Int] = [:]
                        for socket in group.sockets {
                            let t = try type(socket.value)
                            guard valid(socket.id) else { throw error("Invalid socket ID.") }
                            if let source = n.inputs[socket.id], let index = registers[source] {
                                guard code[index].type == t else { throw error("Type mismatch at \(n.id).\(socket.id).") }
                                bindings[socket.id] = index
                            } else {
                                bindings[socket.id] = try emit(.constant, t, value: socket.value)
                            }
                        }
                        reached.insert(key)
                        r = try scope(group.nodes, output: group.output, args: bindings, depth: depth + 1)
                    case .uv, .position, .normal: r = try apply(.vector)
                    case .mapping: r = try apply(.vector, ("vector", .vector), ("scale", .vector), ("offset", .vector))
                    case .x, .y: r = try apply(.scalar, ("vector", .vector))
                    case .imageColor, .imageData: r = try apply(.color, ("vector", .vector))
                    case .noise, .checker: r = try apply(.scalar, ("vector", .vector), ("scale", .scalar))
                    case .add, .subtract, .multiply, .divide: r = try apply(.scalar, ("a", .scalar), ("b", .scalar))
                    case .ramp: r = try apply(.color, ("a", .color), ("b", .color), ("factor", .scalar))
                    case .alpha: r = try apply(.scalar, ("color", .color))
                    case .normalMap: r = try apply(.vector, ("color", .color))
                    case .bump: r = try apply(.vector, ("dx", .scalar), ("dy", .scalar), ("strength", .scalar))
                    case .rayPortal:
                        r = try apply(.closure, ("color", .color), ("position", .vector), ("direction", .vector))
                    case .principled:
                        r = try apply(.closure, ("color", .color), ("metallic", .scalar), ("roughness", .scalar), ("opacity", .scalar))
                    case .glass: r = try apply(.closure, ("color", .color), ("roughness", .scalar), ("ior", .scalar))
                    case .emission, .world: r = try apply(.closure, ("color", .color), ("strength", .scalar))
                    case .layer: r = try apply(.closure, ("a", .closure), ("b", .closure), ("factor", .scalar))
                    case .anisotropic, .subsurface, .volume, .hair, .displacement:
                        r = try apply(.closure, ("surface", .closure), ("amount", .scalar))
                    case .surfaceNormal: r = try apply(.closure, ("surface", .closure), ("normal", .vector))
                    }
                    registers[n.id] = r
                }
                guard deferred.count < oldCount else { throw error("Cycle or missing source near \(deferred[0].id).") }
                pending = deferred
            }
            guard let result = registers[output] else { throw error("Missing output \(output).") }
            return result
        }
        let result = try scope(nodes, output: node ?? output, args: [:], depth: 0)
        for group in groups where !reached.contains(group.id) {
            _ = try scope([.init("check", .group, key: group.id)], output: "check", args: [:], depth: 0)
        }
        guard node != nil || code[result].type == .closure else { throw error("The output must be a surface or world closure.") }
        if node == nil, containsPortal {
            guard !baked else { throw error("Ray Portal cannot be represented by baked surface maps.") }
            _ = try RayPortal.decode(code, output: result)
        }
        return (code, result)
    }
}

public extension MaterialResource {
    func validateSurface() throws {
        try skinProfile?.validate()
        guard (0...1).contains(anisotropy), (0...1).contains(hairRoughness),
              (0...1_000).contains(volumeDensity) else {
            throw PolyCoreError.invalidOperation("Invalid anisotropy, volume density or hair roughness.")
        }
        if let light = bakedLight {
            guard light.strength.isFinite, BakedLight.strengths.contains(light.strength), light.texture.udimTiles == nil else {
                throw PolyCoreError.invalidOperation("Invalid baked light.")
            }
            try light.record?.validate()
        }
        try detailBake?.validate()
        try realSize?.validate()
        try copyVariety?.validate()
        try colorLink?.validate()
        for binding in allTextureBindings {
            if let tiles = binding.udimTiles {
                guard tiles.count <= 1000, tiles.keys.allSatisfy({ (1001...2000).contains($0) }),
                      tiles[1001] == nil || tiles[1001] == binding.imageID else {
                    throw PolyCoreError.invalidOperation("Use UDIM tiles 1001–2000 and retain 1001 as the base image.")
                }
            }
        }
        guard let graph = shaderGraph else { return }
        if case .failure(let issue) = graph.topologicalOrder() { throw PolyCoreError.invalidOperation(issue.message) }
        if graph.needsMaterialNodes { try graph.validateNodes() }
        if let program = graph.program {
            guard graph.nodes.isEmpty && graph.links.isEmpty else {
                throw PolyCoreError.invalidOperation("A typed shader cannot also contain legacy nodes.")
            }
            if program.containsPortal && alphaMode != .opaque {
                throw PolyCoreError.invalidOperation("Use opaque coverage for Ray Portal. Its tint controls transmission.")
            }
            _ = try program.lower()
        }
    }
}
