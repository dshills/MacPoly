import Foundation
import PolyCore

/// Graphs that projects from before 1.14 can hold, including older names of sockets and settings.
enum MaterialNodeBaselineGraphs {
    static var all: [(String, ShaderNodeGraph)] {
        ["marble", "voronoi", "wood", "brushedMetal", "checker"].map { ($0, .makePreset($0)) } + [("everything", everything), ("older", older)]
    }

    private static func node(_ kind: ShaderNodeKind, _ parameters: [String: NodeValue] = [:]) -> ShaderNode {
        ShaderNode(name: "\(kind)", kind: kind, parameters: parameters)
    }

    private static func wire(_ a: ShaderNode, _ from: String, _ b: ShaderNode, _ to: String) -> NodeLink {
        NodeLink(fromNodeID: a.id, fromSocket: from, toNodeID: b.id, toSocket: to)
    }

    /// All ten kinds, every conversion and a wide choice of operations.
    static var everything: ShaderNodeGraph {
        let place = node(.texCoord), noise = node(.noiseTexture, ["scale": .float(6), "detail": .int(3)])
        let cells = node(.voronoiTexture), wave = node(.waveTexture, ["scale": .float(3)]), squares = node(.checkerTexture, ["scale": .float(3)])
        let screen = node(.mixColor, ["mode": .string("screen")]), multiply = node(.mixColor, ["mode": .string("multiply"), "fac": .float(0.7)])
        let add = node(.mixColor, ["mode": .string("add"), "fac": .float(0.3)])
        let power = node(.math, ["operation": .string("power"), "valueB": .float(0.6)])
        let smooth = node(.math, ["operation": .string("smoothstep"), "clamp": .bool(true)])
        let fresnel = node(.fresnel, ["ior": .float(1.5)]), surface = node(.principledOutput, ["metallic": .float(0.3)])
        return ShaderNodeGraph(name: "Everything", nodes: [place, noise, cells, wave, squares, screen, multiply, add, power, smooth, fresnel, surface], links: [
            wire(place, "Object", noise, "Vector"), wire(place, "Generated", cells, "Vector"), wire(noise, "Color", wave, "Vector"),
            wire(noise, "Fac", squares, "ColorA"), wire(cells, "Color", screen, "ColorA"), wire(squares, "Color", screen, "ColorB"),
            wire(wave, "Fac", screen, "Fac"), wire(screen, "Color", multiply, "ColorA"), wire(place, "UV", multiply, "ColorB"),
            wire(multiply, "Color", add, "ColorA"), wire(noise, "Color", add, "ColorB"), wire(add, "Color", surface, "BaseColor"),
            wire(cells, "Color", power, "ValueA"), wire(power, "Value", smooth, "ValueA"), wire(smooth, "Value", surface, "Roughness"),
            wire(place, "Normal", fresnel, "Normal"), wire(fresnel, "Fac", surface, "Metallic")
        ])
    }

    /// Older names, a ramp whose colors come from other nodes and stops outside 0...1.
    static var older: ShaderNodeGraph {
        let place = node(.texCoord), noise = node(.noiseTexture), cells = node(.voronoiTexture)
        let mix = node(.mixColor, ["blendMode": .string("Multiply"), "color2": .color([0.9, 0.5, 0.2, 1])])
        let ramp = node(.colorRamp, ["posA": .float(-0.2), "posB": .float(1.3), "colorB": .color([0.2, 0.7, 0.9, 0.5])])
        let take = node(.math, ["op": .string("sub"), "b": .float(0.2)]), surface = node(.principledOutput)
        return ShaderNodeGraph(name: "Older", nodes: [place, noise, cells, mix, ramp, take, surface], links: [
            wire(place, "uv", noise, "vector"), wire(noise, "Unknown", mix, "Color1"), wire(mix, "Color", ramp, "ColorA"),
            wire(cells, "Fac", ramp, "Fac"), wire(ramp, "Color", surface, "Base Color"), wire(ramp, "Alpha", take, "A"),
            wire(take, "Fac", surface, "Roughness")
        ])
    }
}
