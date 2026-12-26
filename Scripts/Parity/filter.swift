import Foundation
import PolyCore
import PolyMetal

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let width = 576, height = 320
let canvas = CompositeCanvas(width: width, height: height)
let region = FilmRegion(x: 0, y: 0, width: width, height: height)
typealias Pixel = SIMD4<Float>

func read(_ name: String) throws -> [Pixel] {
    let bytes = try Data(contentsOf: folder.appendingPathComponent(name + ".rgba"))
    precondition(bytes.count == width * height * MemoryLayout<Pixel>.stride)
    var pixels = [Pixel](repeating: .zero, count: width * height)
    _ = pixels.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
    return pixels
}

let input = CompositeTile(region: region, pixels: try read("input"))
let gpu = try MetalCompositeKernel()
let baseline = CommandLine.arguments.dropFirst(2).first == "baseline"
for (name, key) in [("Sobel", "sobel"), ("Prewitt", "prewitt"), ("Kirsch", "kirsch"), ("Laplace", "laplace"),
                    ("Soften", "soften"), ("Box Sharpen", "boxSharpen"), ("Diamond Sharpen", "diamondSharpen"), ("Shadow", "shadow")] {
    var operation: CompositeOperation
    if baseline {
        // Existing unsharp mask for sharpening, one-pixel box for soften, source otherwise.
        if key.hasSuffix("Sharpen") { operation = .effect(.init(.sharpen, ["strength": .float(0.75), "radius": .float(1)])) }
        else if key == "soften" { operation = .blur(radius: 1, edge: .clamp) }
        else { operation = .exposure(stops: 0) }
    } else {
        var filter = CompositeOperation.named("filter", canvas: canvas)!
        try filter.set("type", .string(key))
        try filter.set("amount", .float(0.75))
        operation = filter
    }
    let source = CompositeNode(.input(.init("Light chart"))), node = CompositeNode(operation)
    let graph = CompositeGraph(canvas: canvas, nodes: [source, node], links: [source.link(to: node)],
                               outputs: [.init("Beauty", node: node.id)])
    operation = try graph.resolved(for: canvas).nodes.first { $0.id == node.id }!.operation
    precondition(operation.ports.count == 1)
    let expected = try read(name)
    for (device, kernel): (String, any CompositeKernel) in [("CPU", CompositeCPUKernel()), ("Metal", gpu)] {
        let output = try kernel.process(operation: operation, inputs: [input], region: region, canvas: canvas, frame: 1)!
        var maximum = 0.0, sum = 0.0
        for (a, b) in zip(output, expected) {
            for i in 0..<4 {
                let error = abs(Double(a[i]) - Double(b[i]))
                precondition(error.isFinite)
                maximum = max(maximum, error)
                sum += error
            }
        }
        print(device, name, "MAE", sum / Double(output.count * 4), "max", maximum)
        try output.withUnsafeBytes { try Data($0).write(to: folder.appendingPathComponent(device + (baseline ? "-before-" : "-") + key + ".rgba")) }
        precondition(baseline || maximum < 0.00002)
    }
}
precondition(gpu.statistics.fallbacks == 0)
