import Foundation
import PolyCore
import PolyEvaluation

let root = URL(fileURLWithPath: CommandLine.arguments[1])
let size = 128
func connect(_ from: ShaderNode, _ out: String, _ to: ShaderNode, _ input: String) -> NodeLink {
    NodeLink(fromNodeID: from.id, fromSocket: out, toNodeID: to.id, toSocket: input)
}
let uv = ShaderNodeKind.texCoord.fresh(), surface = ShaderNodeKind.principledOutput.fresh()
var mapping = ShaderNodeKind.mapping.fresh()
mapping.parameters["location"] = .vec3([-0.5, -0.5, 0.17])
let available = ShaderNodeKind.waveTexture.settings.contains { $0.key == "spacing" }
for spacing in available ? ["native", "blender"] : ["native"] {
    var sum = 0, count = 0, maximum = 0
    for kind in ["bands", "rings"] {
        for direction in ["x", "y", "z", "diagonal"] {
            for profile in ["sine", "saw", "triangle"] {
                let name = [kind, direction, profile].joined(separator: "-")
                var wave = ShaderNodeKind.waveTexture.fresh()
                wave.parameters = ["type": .string(kind), "direction": .string(direction), "profile": .string(profile),
                                   "phase": .float(-0.41), "scale": .float(3.7), "distortion": .float(0)]
                if spacing == "blender" { wave.parameters["spacing"] = .string(spacing) }
                let graph = ShaderNodeGraph(name: name, nodes: [uv, mapping, wave, surface], links: [
                    connect(uv, "UV", mapping, "Vector"), connect(mapping, "Vector", wave, "Vector"),
                    connect(wave, "Color", surface, "BaseColor")
                ])
                let maps = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: size, height: size).get()
                try maps.baseColorPNG.write(to: root.appendingPathComponent(spacing + "-" + name + ".png"))
                let pixels = ColorService.decodeRGBA8(data: maps.baseColorPNG, isSRGB: true)!.bytes
                let data = try Data(contentsOf: root.appendingPathComponent(name + ".f32"))
                precondition(data.count == 4 * size * size && pixels.count == data.count)
                var peak = 0, error = 0
                data.withUnsafeBytes { buffer in
                    for i in 0..<(size * size) {
                        let value = buffer.loadUnaligned(fromByteOffset: i * 4, as: Float.self)
                        let delta = abs(Int(ColorService.linearToSRGB8(value)) - Int(pixels[i * 4]))
                        peak = max(peak, delta)
                        error += delta
                    }
                }
                print(spacing, name, "mean", Double(error) / Double(size * size), "max", peak)
                sum += error
                count += size * size
                maximum = max(maximum, peak)
            }
        }
    }
    print(spacing, count, "texels, mean", Double(sum) / Double(count), "max", maximum)
    if spacing == "blender" { precondition(maximum <= 1) }
}
