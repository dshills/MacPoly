import Foundation
import PolyCore
import simd

/// Finished materials to start from. Each is an ordinary graph that can be changed in every detail.
/// Patterns that suit any shape leave Vector free, so they can follow an object.
public enum MaterialNodeStarter: String, CaseIterable, Sendable, Identifiable {
    case marble, oak, bricks, tiles, concrete, rust, hammeredCopper, leather, fabric, lava, ice, camouflage, rippleEnamel, lapisMosaic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .marble: "Marble"
        case .oak: "Oak"
        case .bricks: "Brick Wall"
        case .tiles: "Glazed Tiles"
        case .concrete: "Concrete"
        case .rust: "Rusty Steel"
        case .hammeredCopper: "Hammered Copper"
        case .leather: "Leather"
        case .fabric: "Woven Fabric"
        case .lava: "Lava"
        case .ice: "Cracked Ice"
        case .camouflage: "Camouflage"
        case .rippleEnamel: "Ripple Enamel"
        case .lapisMosaic: "Lapis Mosaic"
        }
    }

    public var summary: String {
        switch self {
        case .marble: "Polished white stone with soft gray veins."
        case .oak: "Warm planks with fine grain and a satin finish."
        case .bricks: "Rough red bricks set back by pale mortar."
        case .tiles: "Shiny blue tiles, each a little different."
        case .concrete: "Matte gray with stains and small pores."
        case .rust: "Bare steel eaten by rough orange rust."
        case .hammeredCopper: "Bright copper with round hammer marks."
        case .leather: "Dark brown hide with fine creases."
        case .fabric: "Threads that cross over and under."
        case .lava: "Dark crust over glowing cracks."
        case .ice: "Pale blue ice with white fractures."
        case .camouflage: "Flat patches in four forest colors."
        case .rippleEnamel: "Raised gold rings on polished teal enamel."
        case .lapisMosaic: "Cobalt tiles with raised golden borders and deep blue centers."
        }
    }

    public func graph() -> ShaderNodeGraph {
        var g = Sketch(title)
        switch self {
        case .marble:
            let veins = g.add(.waveTexture, 0, 0, ["scale": .float(2.4), "distortion": .float(6), "detail": .int(6)])
            let color = g.ramp(1, 0, [(0, [0.13, 0.14, 0.16]), (0.13, [0.42, 0.42, 0.43]), (0.4, [0.8, 0.79, 0.77]), (1, [0.9, 0.89, 0.87])])
            let surface = g.surface(2, ["roughness": .float(0.12)])
            g.wire(veins, "Fac", color, "Fac"); g.wire(color, "Color", surface, "BaseColor")
        case .oak:
            let stretch = g.add(.mapping, 0, 0, ["scale": .vec3([1, 9, 1])])
            let grain = g.add(.noiseTexture, 1, 0, ["scale": .float(3), "detail": .int(7), "roughness": .float(0.62), "distortion": .float(0.35)])
            let color = g.ramp(2, 0, [(0.28, [0.13, 0.055, 0.02]), (0.46, [0.34, 0.17, 0.07]), (0.7, [0.52, 0.3, 0.14])])
            let finish = g.range(2, 1, 0.3, 0.7, 0.55, 0.32)
            let bumps = g.bump(2, 2, 0.002), surface = g.surface(3)
            g.wire(stretch, "Vector", grain, "Vector"); g.wire(grain, "Fac", color, "Fac"); g.wire(grain, "Fac", finish, "Value")
            g.wire(grain, "Fac", bumps, "Height"); g.wire(color, "Color", surface, "BaseColor")
            g.wire(finish, "Value", surface, "Roughness"); g.wire(bumps, "Normal", surface, "Normal")
        case .bricks:
            let wall = g.add(.brickTexture, 0, 0, ["scale": .float(4), "mortarSize": .float(0.018), "mortarSmooth": .float(0.35)])
            let grit = g.add(.noiseTexture, 0, 1, ["scale": .float(40), "detail": .int(5), "roughness": .float(0.6)])
            let color = g.mix(1, 0, "overlay", 0.55), depth = g.math(1, 1, "multiplyAdd", b: -4)
            let bumps = g.bump(2, 1, 0.004), surface = g.surface(3, ["roughness": .float(0.88)])
            g.wire(wall, "Color", color, "ColorA"); g.wire(grit, "Fac", color, "ColorB"); g.wire(wall, "Fac", depth, "ValueA")
            g.wire(grit, "Fac", depth, "ValueC"); g.wire(depth, "Value", bumps, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(bumps, "Normal", surface, "Normal")
        case .tiles:
            let wall = g.add(.brickTexture, 0, 0, [
                "scale": .float(2), "offset": .float(0), "brickWidth": .float(0.25), "rowHeight": .float(0.25), "mortarSize": .float(0.008),
                "mortarSmooth": .float(0.6), "colorA": .color([0.01, 0.10, 0.19, 1]), "colorB": .color([0.03, 0.24, 0.33, 1]), "mortar": .color([0.7, 0.69, 0.66, 1])])
            let finish = g.range(1, 1, 0, 1, 0.08, 0.8), bumps = g.bump(1, 2, 0.004, invert: true), surface = g.surface(2)
            g.wire(wall, "Fac", finish, "Value"); g.wire(wall, "Fac", bumps, "Height"); g.wire(wall, "Color", surface, "BaseColor")
            g.wire(finish, "Value", surface, "Roughness"); g.wire(bumps, "Normal", surface, "Normal")
        case .concrete:
            let stains = g.add(.noiseTexture, 0, 0, ["scale": .float(3), "detail": .int(8), "roughness": .float(0.62)])
            let pores = g.add(.voronoiTexture, 0, 1, ["scale": .float(22)])
            let color = g.ramp(1, 0, [(0.3, [0.2, 0.195, 0.185]), (0.55, [0.36, 0.355, 0.34]), (0.75, [0.46, 0.455, 0.44])])
            let holes = g.range(1, 1, 0.06, 0.16, 0, 1), bumps = g.bump(2, 1, 0.003), surface = g.surface(3, ["roughness": .float(0.85)])
            g.wire(stains, "Fac", color, "Fac"); g.wire(pores, "Distance", holes, "Value"); g.wire(holes, "Value", bumps, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(bumps, "Normal", surface, "Normal")
        case .rust:
            let spread = g.add(.noiseTexture, 0, 0, ["scale": .float(4), "detail": .int(8), "roughness": .float(0.65), "distortion": .float(0.4)])
            let mask = g.range(1, 0, 0.46, 0.56, 0, 1)
            let grain = g.add(.noiseTexture, 0, 1, ["scale": .float(30), "detail": .int(5)])
            let rust = g.ramp(1, 1, [(0.25, [0.07, 0.018, 0.006]), (0.5, [0.28, 0.075, 0.015]), (0.75, [0.5, 0.18, 0.04])])
            let color = g.mix(2, 0, "mix", 1, a: [0.42, 0.43, 0.45]), metal = g.range(2, 1, 0, 1, 1, 0), finish = g.range(2, 2, 0, 1, 0.3, 0.92)
            let depth = g.math(1, 2, "multiply"), bumps = g.bump(3, 2, 0.006), surface = g.surface(4)
            g.wire(spread, "Fac", mask, "Value"); g.wire(grain, "Fac", rust, "Fac"); g.wire(mask, "Value", color, "Fac")
            g.wire(rust, "Color", color, "ColorB"); g.wire(mask, "Value", metal, "Value"); g.wire(mask, "Value", finish, "Value")
            g.wire(mask, "Value", depth, "ValueA"); g.wire(grain, "Fac", depth, "ValueB"); g.wire(depth, "Value", bumps, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(metal, "Value", surface, "Metallic")
            g.wire(finish, "Value", surface, "Roughness"); g.wire(bumps, "Normal", surface, "Normal")
        case .hammeredCopper:
            let marks = g.add(.voronoiTexture, 0, 0, ["scale": .float(9), "feature": .string("smooth"), "smoothness": .float(0.35)])
            let color = g.ramp(1, 0, [(0, [0.93, 0.5, 0.33]), (0.7, [0.62, 0.27, 0.15])]), bumps = g.bump(1, 1, 0.03)
            let surface = g.surface(2, ["metallic": .float(1), "roughness": .float(0.22)])
            g.wire(marks, "Distance", color, "Fac"); g.wire(marks, "Distance", bumps, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(bumps, "Normal", surface, "Normal")
        case .leather:
            let creases = g.add(.voronoiTexture, 0, 0, ["scale": .float(38), "feature": .string("edge")])
            let tone = g.add(.noiseTexture, 0, 1, ["scale": .float(4), "detail": .int(5)])
            let folds = g.range(1, 0, 0, 0.22, 0, 1)
            let color = g.ramp(1, 1, [(0.3, [0.07, 0.026, 0.012]), (0.7, [0.18, 0.075, 0.034])])
            let finish = g.range(2, 1, 0, 1, 0.75, 0.42), bumps = g.bump(2, 0, 0.0025), surface = g.surface(3)
            g.wire(creases, "Distance", folds, "Value"); g.wire(tone, "Fac", color, "Fac"); g.wire(folds, "Value", finish, "Value")
            g.wire(folds, "Value", bumps, "Height"); g.wire(color, "Color", surface, "BaseColor")
            g.wire(finish, "Value", surface, "Roughness"); g.wire(bumps, "Normal", surface, "Normal")
        case .fabric:
            let warp = g.add(.waveTexture, 0, 0, ["scale": .float(28), "distortion": .float(0), "direction": .string("x")])
            let weft = g.add(.waveTexture, 0, 1, ["scale": .float(28), "distortion": .float(0), "direction": .string("y")])
            let over = g.add(.checkerTexture, 0, 2, ["scale": .float(28), "colorA": .color([0, 0, 0, 1]), "colorB": .color([1, 1, 1, 1])])
            let height = g.mix(1, 0, "mix", 0.5)
            let color = g.ramp(2, 0, [(0, [0.03, 0.06, 0.11]), (1, [0.17, 0.29, 0.44])]), bumps = g.bump(2, 1, 0.006)
            let surface = g.surface(3, ["roughness": .float(0.92)])
            g.wire(warp, "Color", height, "ColorA"); g.wire(weft, "Color", height, "ColorB"); g.wire(over, "Fac", height, "Fac")
            g.wire(height, "Color", color, "Fac"); g.wire(height, "Color", bumps, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(bumps, "Normal", surface, "Normal")
        case .lava:
            let cracks = g.add(.voronoiTexture, 0, 0, ["scale": .float(5), "feature": .string("edge")])
            let ash = g.add(.noiseTexture, 0, 1, ["scale": .float(18), "detail": .int(6)])
            let heat = g.range(1, 0, 0, 0.14, 1, 0)
            let glow = g.ramp(2, 0, [(0, [0.5, 0.02, 0]), (0.5, [1, 0.17, 0.01]), (1, [1, 0.62, 0.14])])
            let color = g.ramp(1, 1, [(0.3, [0.008, 0.007, 0.007]), (0.75, [0.06, 0.05, 0.046])])
            let power = g.math(2, 1, "multiply", b: 6), bumps = g.bump(2, 2, 0.03), surface = g.surface(3, ["roughness": .float(0.9)])
            g.wire(cracks, "Distance", heat, "Value"); g.wire(heat, "Value", glow, "Fac"); g.wire(ash, "Fac", color, "Fac")
            g.wire(heat, "Value", power, "ValueA"); g.wire(cracks, "Distance", bumps, "Height"); g.wire(color, "Color", surface, "BaseColor")
            g.wire(glow, "Color", surface, "Emission"); g.wire(power, "Value", surface, "EmissionStrength"); g.wire(bumps, "Normal", surface, "Normal")
        case .ice:
            let cracks = g.add(.voronoiTexture, 0, 0, ["scale": .float(3.5), "feature": .string("edge")])
            let frost = g.add(.noiseTexture, 0, 1, ["scale": .float(6), "detail": .int(6), "distortion": .float(0.6)])
            let lines = g.range(1, 0, 0, 0.035, 1, 0)
            let body = g.ramp(1, 1, [(0.3, [0.16, 0.42, 0.58]), (0.7, [0.55, 0.78, 0.88])])
            let color = g.mix(2, 0, "screen", 1), finish = g.range(2, 1, 0.3, 0.7, 0.05, 0.28), bumps = g.bump(2, 2, 0.004), surface = g.surface(3)
            g.wire(cracks, "Distance", lines, "Value"); g.wire(frost, "Fac", body, "Fac"); g.wire(body, "Color", color, "ColorA")
            g.wire(lines, "Value", color, "ColorB"); g.wire(frost, "Fac", finish, "Value"); g.wire(lines, "Value", bumps, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(finish, "Value", surface, "Roughness"); g.wire(bumps, "Normal", surface, "Normal")
        case .lapisMosaic:
            let uv = g.add(.texCoord, 0, 0)
            let tile = g.add(.voronoiTexture, 1, 0, ["sampling": .string("blender"), "feature": .string("edge"),
                                                    "scale": .float(7), "randomness": .float(0.86)])
            let color = g.ramp(2, 0, [(0, [1, 0.74, 0.32]), (0.013, [0.83, 0.39, 0.08]), (0.021, [0.05, 0.016, 0.012]),
                                      (0.042, [0.02, 0.14, 0.48]), (0.18, [0.006, 0.035, 0.21]), (0.46, [0.006, 0.01, 0.056])])
            let metal = g.range(2, 1, 0.012, 0.022, 0.92, 0.11)
            let relief = g.bump(3, 1, 0.0014), surface = g.surface(4, ["roughness": .float(0.21)])
            g.wire(uv, "UV", tile, "Vector"); g.wire(tile, "Distance", color, "Fac")
            g.wire(tile, "Distance", metal, "Value"); g.wire(metal, "Value", relief, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(metal, "Value", surface, "Metallic")
            g.wire(relief, "Normal", surface, "Normal")
        case .rippleEnamel:
            let uv = g.add(.texCoord, 0, 0)
            let center = g.add(.mapping, 1, 0, ["location": .vec3([-0.5, -0.5, 0])])
            let rings = g.add(.waveTexture, 2, 0, ["spacing": .string("blender"), "type": .string("rings"),
                                                     "direction": .string("z"), "scale": .float(3.4), "distortion": .float(0)])
            let color = g.ramp(3, 0, [(0, [0.005, 0.023, 0.044]), (0.62, [0.008, 0.21, 0.24]),
                                      (0.91, [0.009, 0.11, 0.13]), (0.94, [0.8, 0.35, 0.06]), (1, [1, 0.73, 0.28])])
            let metal = g.range(3, 1, 0.91, 0.96, 0.1, 0.93)
            let relief = g.bump(3, 2, 0.002), surface = g.surface(4, ["roughness": .float(0.23)])
            g.wire(uv, "UV", center, "Vector"); g.wire(center, "Vector", rings, "Vector")
            g.wire(rings, "Fac", color, "Fac"); g.wire(rings, "Fac", metal, "Value"); g.wire(rings, "Fac", relief, "Height")
            g.wire(color, "Color", surface, "BaseColor"); g.wire(metal, "Value", surface, "Metallic"); g.wire(relief, "Normal", surface, "Normal")
        case .camouflage:
            let patches = g.add(.noiseTexture, 0, 0, ["scale": .float(4.5), "detail": .int(3), "distortion": .float(0.8)])
            let color = g.ramp(1, 0, [(0, [0.02, 0.025, 0.015]), (0.4, [0.07, 0.1, 0.035]), (0.5, [0.17, 0.12, 0.06]), (0.6, [0.32, 0.29, 0.17])], blend: "constant")
            let surface = g.surface(2, ["roughness": .float(0.85)])
            g.wire(patches, "Fac", color, "Fac"); g.wire(color, "Color", surface, "BaseColor")
        }
        return g.graph
    }
}

/// Lays nodes out in columns, 300 points apart, and rows that leave room for tall cards.
private struct Sketch {
    var graph: ShaderNodeGraph

    init(_ name: String) { graph = ShaderNodeGraph(name: name, nodes: [], links: []) }

    mutating func add(_ kind: ShaderNodeKind, _ column: Int, _ row: Int, _ changes: [String: NodeValue] = [:]) -> NodeID {
        var node = kind.fresh(at: SIMD2(40 + 300 * Double(column), 40 + 420 * Double(row)))
        node.parameters.merge(changes) { $1 }
        graph.nodes.append(node)
        return node.id
    }

    mutating func ramp(_ column: Int, _ row: Int, _ stops: [(Double, SIMD3<Double>)], blend: String = "linear") -> NodeID {
        let id = add(.colorRamp, column, row, ["interpolation": .string(blend)])
        graph.nodes[graph.nodes.count - 1].ramp = ShaderColorRamp(stops: stops.map { .init($0.0, SIMD4($0.1, 1)) })
        return id
    }

    mutating func range(_ column: Int, _ row: Int, _ a: Double, _ b: Double, _ from: Double, _ to: Double) -> NodeID {
        add(.mapRange, column, row, ["fromMin": .float(a), "fromMax": .float(b), "toMin": .float(from), "toMax": .float(to)])
    }

    mutating func bump(_ column: Int, _ row: Int, _ height: Double, invert: Bool = false) -> NodeID {
        add(.bump, column, row, ["strength": .float(1), "distance": .float(height), "invert": .bool(invert)])
    }

    mutating func math(_ column: Int, _ row: Int, _ operation: String, b: Double = 1) -> NodeID {
        add(.math, column, row, ["operation": .string(operation), "valueB": .float(b), "valueC": .float(0)])
    }

    mutating func mix(_ column: Int, _ row: Int, _ mode: String, _ amount: Double, a: SIMD3<Double> = .zero) -> NodeID {
        add(.mixColor, column, row, ["mode": .string(mode), "fac": .float(amount), "colorA": .color(SIMD4(a, 1))])
    }

    mutating func surface(_ column: Int, _ changes: [String: NodeValue] = [:]) -> NodeID { add(.principledOutput, column, 0, changes) }

    mutating func wire(_ from: NodeID, _ output: String, _ to: NodeID, _ input: String) {
        graph.links.append(NodeLink(fromNodeID: from, fromSocket: output, toNodeID: to, toSocket: input))
    }
}
