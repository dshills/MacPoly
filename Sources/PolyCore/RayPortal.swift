import Foundation
import simd

/// Top-level transmission closure. Positions and vectors are world-space.
/// A zero direction continues the incoming ray. Scale zero gives a fixed
/// origin. Scale one gives an offset relative to each hit.
public struct RayPortal: Hashable, Sendable {
    public static let maximumCrossings = 8
    public let tint, scale, offset, direction: SIMD3<Double>

    public init(tint: SIMD3<Double> = .one, scale: SIMD3<Double> = .one, offset: SIMD3<Double> = .zero,
                direction: SIMD3<Double> = .zero) throws {
        guard tint.isFinite, tint.min() >= 0, tint.max() <= 1, scale.isFinite, abs(scale).max() <= 64,
              offset.isFinite, abs(offset).max() <= 1e6, direction.isFinite, abs(direction).max() <= 1e6 else {
            throw PolyCoreError.invalidOperation("Ray Portal requires linear RGB 0–1, scale within ±64 and finite offsets and directions within ±1,000,000.")
        }
        self.tint = tint
        self.scale = scale
        self.offset = offset
        self.direction = direction
    }

    public var unitDirection: SIMD3<Double> {
        let peak = abs(direction).max()
        return peak == 0 ? .zero : simd_normalize(direction/peak)
    }

    public func exit(hit: SIMD3<Double>, incoming: SIMD3<Double>) -> (origin: SIMD3<Double>, direction: SIMD3<Double>) {
        (hit*scale + offset, direction == .zero ? incoming : unitDirection)
    }

    public static func graph(tint: SIMD3<Double> = .one, scale: SIMD3<Double> = .one,
                             offset: SIMD3<Double> = .zero, direction: SIMD3<Double> = .zero) -> ShaderNodeGraph {
        let nodes: [MaterialNode] = [
            .init("tint", .constant, value: .color(SIMD4(tint,1))),
            .init("hit", .position),
            .init("scale", .constant, value: .vec3(scale)),
            .init("offset", .constant, value: .vec3(offset)),
            .init("exit", .mapping, inputs:["vector":"hit","scale":"scale","offset":"offset"]),
            .init("direction", .constant, value: .vec3(direction)),
            .init("portal", .rayPortal, inputs:["color":"tint","position":"exit","direction":"direction"])
        ]
        return ShaderNodeGraph(name: "Ray Portal", program: MaterialProgram(nodes: nodes, output: "portal"))
    }

    /// Resolve only the supported, statically bounded form. Reject other
    /// combinations rather than sample a position-dependent graph at its center.
    static func decode(_ code: [MaterialProgram.Instruction], output: Int) throws -> Self? {
        guard code.contains(where: { $0.op == .rayPortal }) else { return nil }
        let root = code[output]
        let unsupported = PolyCoreError.invalidOperation(
            "Use one Ray Portal as the surface with constant tint and direction. Choose a fixed exit, Hit Position or a mapping of Hit Position with constant scale and offset.")
        guard root.op == .rayPortal, code.filter({ $0.op == .rayPortal }).count == 1,
              case .color(let color) = code[root.operands[0]].value,
              case .vec3(let direction) = code[root.operands[2]].value else { throw unsupported }
        let position = code[root.operands[1]]
        let scale, offset: SIMD3<Double>
        switch position.op {
        case .position: scale = .one; offset = .zero
        case .constant:
            guard case .vec3(let point) = position.value else { throw unsupported }
            scale = .zero
            offset = point
        case .mapping:
            guard code[position.operands[0]].op == .position,
                  case .vec3(let s) = code[position.operands[1]].value,
                  case .vec3(let delta) = code[position.operands[2]].value else { throw unsupported }
            scale = s
            offset = delta
        default: throw unsupported
        }
        return try Self(tint: [color.x,color.y,color.z], scale: scale, offset: offset, direction: direction)
    }
}

public extension MaterialProgram {
    var containsPortal: Bool {
        nodes.contains { $0.op == .rayPortal } || groups.contains { $0.nodes.contains { $0.op == .rayPortal } }
    }

    func rayPortal() throws -> RayPortal? {
        guard containsPortal else { return nil }
        let (code,root) = try lower()
        return try RayPortal.decode(code, output: root)
    }
}
