import Foundation
import CoreGraphics
import ImageIO
import PolyCore
import PolyMetal

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
let width = 576, height = 384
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

// Display previews use sRGB on black. Error measurements use all four float channels.
func preview(_ pixels: [Pixel], _ name: String) {
    let bytes = pixels.flatMap { [ColorService.linearToSRGB8($0.x), ColorService.linearToSRGB8($0.y),
                                  ColorService.linearToSRGB8($0.z), UInt8(255)] }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let url = folder.appendingPathComponent(name + ".png")
    let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
}

let input = CompositeTile(region: region, pixels: try read("input"))
preview(input.pixels, "original")
let gpu = try MetalCompositeKernel()
let baseline = CommandLine.arguments.dropFirst(2).first == "baseline"
typealias Tint = SIMD3<Double>
let examples: [(String, Bool, Double, Tint, Tint, Tint)] = [
    ("lift", false, 1, [1.03,1.02,0.96],[1.07,0.98,1.1],[1.2,1.07,0.85]),
    ("gamma", false, 0.65, [0.94,1.04,1.01],[0.85,1.1,0.93],[0.84,1.02,1.2]),
    ("offset", true, 1, [0.022,-0.012,0.013],[1.14,0.91,1.04],[0.7,1.06,1.24]),
    ("power", true, 0.65, [-0.04,0.03,-0.03],[0.84,1.1,0.83],[1.16,0.88,0.88])]
for (name, cdl, amount, a, b, c) in examples {
    var operation: CompositeOperation
    if baseline {
        if cdl {
            // Linear Grade can match slope and offset at this factor but has no power.
            let gain = Tint.one + (c - Tint.one) * amount
            operation = .grade(gain: SIMD3<Float>(gain), offset: SIMD3<Float>(a * amount), saturation: 1)
        } else {
            operation = .effect(.init(.colorBalance, ["shadows": .color(SIMD4(a, 1)),
                "midtones": .color(SIMD4(b, 1)), "highlights": .color(SIMD4(c, 1)), "amount": .float(amount)]))
        }
    } else {
        operation = CompositeOperation.named(cdl ? "offsetPowerSlope" : "liftGammaGain", canvas: canvas)!
        try operation.set(cdl ? "offset" : "lift", .vec3(a))
        try operation.set(cdl ? "power" : "gamma", .vec3(b))
        try operation.set(cdl ? "slope" : "gain", .vec3(c))
        try operation.set("amount", .float(amount))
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
        try output.withUnsafeBytes { try Data($0).write(to: folder.appendingPathComponent(device + (baseline ? "-before-" : "-") + name + ".rgba")) }
        if device == "Metal" { preview(output, (baseline ? "before-" : "") + name) }
        precondition(baseline || maximum < 0.00002)
    }
}
precondition(gpu.statistics.fallbacks == 0)
