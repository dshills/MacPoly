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
let available = ShaderNodeKind.voronoiTexture.settings.contains { $0.key == "sampling" }
for sampling in available ? ["native", "blender"] : ["native"] {
    var sum = 0, count = 0, maximum = 0
    for feature in ["f1", "f2", "edge", "smooth"] {
        for metric in feature == "edge" ? ["euclidean"] : ["euclidean", "manhattan", "chebychev"] {
            for amount in [100, 65] {
                for socket in metric == "euclidean" && feature != "edge" ? ["Distance", "Color"] : ["Distance"] {
                    let name = [feature, metric, String(amount), socket].joined(separator: "-")
                    var cells = ShaderNodeKind.voronoiTexture.fresh()
                    cells.parameters = ["feature": .string(feature), "metric": .string(metric), "scale": .float(3.7),
                                        "smoothness": .float(0.5), "randomness": .float(Double(amount) / 100)]
                    if sampling == "blender" { cells.parameters["sampling"] = .string(sampling) }
                    let graph = ShaderNodeGraph(name: name, nodes: [uv, mapping, cells, surface], links: [
                        connect(uv, "UV", mapping, "Vector"), connect(mapping, "Vector", cells, "Vector"),
                        connect(cells, socket, surface, "BaseColor")
                    ])
                    let maps = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: size, height: size).get()
                    try maps.baseColorPNG.write(to: root.appendingPathComponent(sampling + "-" + name + ".png"))
                    let pixels = ColorService.decodeRGBA8(data: maps.baseColorPNG, isSRGB: true)!.bytes
                    let data = try Data(contentsOf: root.appendingPathComponent(name + ".f32"))
                    precondition(data.count == 12 * size * size && pixels.count == 4 * size * size)
                    var peak = 0, error = 0
                    data.withUnsafeBytes { buffer in
                        for i in 0..<(size * size) {
                            for channel in 0..<3 {
                                let value = buffer.loadUnaligned(fromByteOffset: (i * 3 + channel) * 4, as: Float.self)
                                let delta = abs(Int(ColorService.linearToSRGB8(value)) - Int(pixels[i * 4 + channel]))
                                peak = max(peak, delta)
                                error += delta
                            }
                        }
                    }
                    print(sampling, name, "mean", Double(error) / Double(3 * size * size), "max", peak)
                    sum += error
                    count += size * size
                    maximum = max(maximum, peak)
                }
            }
        }
    }
    print(sampling, count, "texels, mean", Double(sum) / Double(count * 3), "max", maximum)
    if sampling == "blender" { precondition(maximum <= 1) }
}
