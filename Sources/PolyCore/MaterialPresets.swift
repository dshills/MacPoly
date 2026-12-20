import Foundation
import simd

public enum MaterialPreset: String, CaseIterable, Codable, Sendable {
    case cutout, continuous, metal, anisotropy, glass, subsurface, volume, hair, layered, emission, world, rayPortal

    public var alphaMode: AlphaMode {
        switch self {
        case .cutout: .mask(cutoff: 0.5)
        case .continuous: .blend
        default: .opaque
        }
    }

    public func graph() -> ShaderNodeGraph {
        if self == .rayPortal { return RayPortal.graph(offset: [2,0,0]) }
        let finish = MaterialGroup(id: "finish", name: "Surface finish", sockets: [
            .init(id: "amount", name: "Amount", value: .float(0.35))
        ], nodes: [
            .init("amount", .input, key: "amount"),
            .init("gain", .constant, value: .float(0.8)),
            .init("value", .multiply, inputs: ["a": "amount", "b": "gain"])
        ], output: "value")
        let metallic = self == .metal || self == .anisotropy
        let color = metallic ? SIMD4(0.92, 0.51, 0.18, 1) : SIMD4(0.18, 0.52, 0.77, 1)
        var nodes: [MaterialNode] = [
            .init("base", .constant, value: .color(color)),
            .init("metallic", .constant, value: .float(metallic ? 1 : 0)),
            .init("roughness", .group, key: "finish"),
            .init("strength", .constant, value: .float(0.8)),
            .init("amount", .group, inputs: ["amount": "strength"], key: "finish"),
            .init("opacity", .constant, value: .float(1)),
            .init("ior", .constant, value: .float(1.46)),
            .init("uv", .uv),
            .init("gradient", .x, inputs: ["vector": "uv"]),
            .init("surface", .principled, inputs: [
                "color": "base", "metallic": "metallic", "roughness": "roughness",
                "opacity": self == .cutout || self == .continuous ? "gradient" : "opacity"
            ])
        ]
        var output = "surface"
        switch self {
        case .anisotropy, .subsurface, .hair, .volume:
            let op: MaterialOp = switch self {
            case .subsurface: .subsurface
            case .hair: .hair
            case .volume: .volume
            default: .anisotropic
            }
            nodes.append(.init("finish", op, inputs: ["surface": "surface", "amount": "amount"]))
            output = "finish"
        case .glass, .layered:
            nodes.append(.init("glass", .glass, inputs: ["color": "base", "roughness": "roughness", "ior": "ior"]))
            output = "glass"
            if self == .layered {
                nodes.append(.init("mix", .layer, inputs: ["a": "surface", "b": "glass", "factor": "amount"]))
                output = "mix"
            }
        case .emission, .world:
            nodes.append(.init("light", self == .world ? .world : .emission, inputs: ["color": "base", "strength": "amount"]))
            output = "light"
        default: break
        }
        return ShaderNodeGraph(name: rawValue.capitalized,
                               program: MaterialProgram(nodes: nodes, groups: [finish], output: output))
    }
}
