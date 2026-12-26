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
for (name, x, y) in [("box", 16.0, 16.0), ("round", 16, 16), ("oval", 12.5, 3.25), ("line", 9, 0)] {
    var operation = CompositeOperation.blur(radius: 16, edge: .clamp)
    if name != "box" {
        guard var filter = CompositeOperation.named("gaussianBlur", canvas: canvas) else {
            print("Gaussian Blur unavailable")
            break
        }
        try filter.set("radiusX", .float(x))
        try filter.set("radiusY", .float(y))
        let source = CompositeNode(.input(.init("Light chart"))), blur = CompositeNode(filter)
        let graph = CompositeGraph(canvas: canvas, nodes: [source, blur], links: [source.link(to: blur)],
                                   outputs: [.init("Beauty", node: blur.id)])
        operation = try graph.resolved(for: canvas).nodes.first { $0.id == blur.id }!.operation
        precondition(operation.ports.count == 1)
    }
    let expected = try read(name == "box" ? "round" : name)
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
        try output.withUnsafeBytes { try Data($0).write(to: folder.appendingPathComponent(device + "-" + name + ".rgba")) }
        precondition(name == "box" || maximum < 0.00001)
    }
}
precondition(gpu.statistics.fallbacks == 0)
