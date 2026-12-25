import AppKit
import Foundation
import Metal
import PolyCore
import PolyMetal
import PolyStorage
import simd

// Scores denoisers on saved pictures against a high-sample picture of the same scene.
// denoise_compare <scene.macpoly> <reference.png | reference.exr[,more.exr ...]> <halfA.exr> <halfB.exr> <output folder>
//                 [name=picture.exr ...] [set:window=6,patch=2 ...]
// The halves come from render-tiles --passes --no-denoise with the same --spp and different --sample-start.
// The score is ImageSimilarity, the one that speed.py uses, on pictures finished the way the app finishes them.

func color(_ url: URL) throws -> (LinearFilm, [SIMD4<Float>]) {
    let film = try EXRFilmReader.read(from: url)
    var pixels = [SIMD4<Float>](repeating: [0, 0, 0, 1], count: film.width * film.height)
    for (index, part) in "RGBA".enumerated() {
        guard case .float(let values)? = film.channels["ViewLayer.Combined." + String(part)] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for i in pixels.indices { pixels[i][index] = values[i] }
    }
    return (film, pixels)
}

/// The app's own last step, from light to a finished picture: exposure, film look, lens effects and grain.
final class Finish {
    private let device = MTLCreateSystemDefaultDevice()!
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    private let environment: EnvironmentSettings

    init(scene: URL) throws {
        environment = try PackageReader().read(at: scene).snapshot.environment
        queue = device.makeCommandQueue()!
        let library = try device.makeLibrary(source: PathTracerShaderSources.pathTracerMSL, options: nil)
        pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "pathtrace_resolve_srgb_kernel")!)
    }

    /// Mirrors `MetalPathTracer.encodeResolveSRGB` for an opaque frame.
    func callAsFunction(_ pixels: [SIMD4<Float>], _ width: Int, _ height: Int) -> [UInt8] {
        struct Uniforms { var width, height: UInt32; var exposure: Float; var flags: UInt32; var tile: SIMD4<UInt32> }
        let post = environment.postProcess
        func byte(_ value: Double) -> UInt32 { UInt32(max(0, min(1, value)) * 255 + 0.5) }
        var flags: UInt32 = 6 // tone map and sRGB
        flags |= (post.toneMapper.shaderCode & 3) << 3 | (post.colorLook.shaderCode & 7) << 5
        flags |= byte(post.anamorphicGlare) << 8 | byte(post.chromaticAberration) << 16 | byte(post.vignetteIntensity) << 24
        var uniforms = Uniforms(width: UInt32(width) | byte(post.filmGrain) << 24, height: UInt32(height),
            exposure: Float(exp2(environment.exposureStops)), flags: flags, tile: [0, 0, UInt32(width), UInt32(height)])
        func texture(_ format: MTLPixelFormat) -> any MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .shared
            return device.makeTexture(descriptor: descriptor)!
        }
        let input = texture(.rgba32Float), output = texture(.rgba8Unorm), all = MTLRegionMake2D(0, 0, width, height)
        input.replace(region: all, mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 16)
        let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(pipeline)
        encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setTexture(input, index: 0)
        encoder.setTexture(output, index: 1)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        output.getBytes(&bytes, bytesPerRow: width * 4, from: all, mipmapLevel: 0)
        return bytes
    }
}

func save(_ pixels: [UInt8], _ width: Int, _ height: Int, _ url: URL) throws {
    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: pixels, width: width, height: height, transparentBackground: false).write(to: url)
}

/// Lossless 8-bit picture as it is stored, without color conversion.
func bytes(png url: URL) throws -> (pixels: [UInt8], width: Int, height: Int) {
    guard let bitmap = NSBitmapImageRep(data: try Data(contentsOf: url)), let data = bitmap.bitmapData,
          bitmap.bitsPerSample == 8, !bitmap.isPlanar, bitmap.samplesPerPixel >= 3 else { throw CocoaError(.fileReadCorruptFile) }
    let n = bitmap.samplesPerPixel
    var pixels = [UInt8](repeating: 255, count: bitmap.pixelsWide * bitmap.pixelsHigh * 4)
    for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide { for c in 0..<3 {
        pixels[(y * bitmap.pixelsWide + x) * 4 + c] = data[y * bitmap.bytesPerRow + x * n + c]
    } } }
    return (pixels, bitmap.pixelsWide, bitmap.pixelsHigh)
}

let arguments = CommandLine.arguments
guard arguments.count >= 6 else { fatalError("denoise_compare scene reference halfA halfB output [name=picture ...] [set:...]") }
let folder = URL(fileURLWithPath: arguments[5], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let finish = try Finish(scene: URL(fileURLWithPath: arguments[1]))
let (filmA, colorA) = try color(URL(fileURLWithPath: arguments[3]))
let (filmB, colorB) = try color(URL(fileURLWithPath: arguments[4]))
let width = filmA.width, height = filmA.height
let shown: [UInt8]
if arguments[2].hasSuffix(".png") {
    let picture = try bytes(png: URL(fileURLWithPath: arguments[2]))
    guard picture.width == width, picture.height == height else { fatalError("The reference has another size.") }
    shown = picture.pixels
} else {
    let parts = try arguments[2].split(separator: ",").map { try color(URL(fileURLWithPath: String($0))).1 }
    var sum = parts[0]
    for part in parts.dropFirst() { for i in sum.indices { sum[i] += part[i] } }
    shown = finish(sum.map { $0 / Float(parts.count) }, width, height)
}
guard filmB.width == width, filmB.height == height, shown.count == colorA.count * 4 else { fatalError("The pictures differ in size.") }

/// The score for the worst 128 by 128 piece finds a local fault that the whole picture hides.
func worst(_ picture: [UInt8]) -> Double {
    var lowest = 1.0
    for top in stride(from: 0, through: height - 128, by: 128) { for left in stride(from: 0, through: width - 128, by: 128) {
        func piece(_ p: [UInt8]) -> [UInt8] { (0..<128).flatMap { row -> ArraySlice<UInt8> in
            let start = ((top + row) * width + left) * 4
            return p[start..<start + 512]
        } }
        lowest = min(lowest, ImageSimilarity.score(piece(picture), piece(shown), width: 128, height: 128) ?? 0)
    } }
    return lowest
}

func report(_ name: String, _ pixels: [SIMD4<Float>], _ milliseconds: Double?) throws {
    let picture = finish(pixels, width, height)
    let score = ImageSimilarity.score(picture, shown, width: width, height: height) ?? 0
    var error = 0.0, light = 0.0, truth = 0.0
    for i in picture.indices where i % 4 != 3 {
        let a = Double(picture[i]) / 255, b = Double(shown[i]) / 255
        error += (a - b) * (a - b); light += a; truth += b
    }
    print(String(format: "%@\tssim %.4f\tworst piece %.4f\trmse %.5f\tbrightness %.4f\t%@", name, score, worst(picture),
        (error / Double(colorA.count * 3)).squareRoot(), light / truth, milliseconds.map { String(format: "%.0f ms", $0) } ?? "-"))
    try save(picture, width, height, folder.appendingPathComponent(name + ".png"))
}

try save(shown, width, height, folder.appendingPathComponent("reference.png"))
try report("noisy", zip(colorA, colorB).map { ($0 + $1) / 2 }, nil)
for argument in arguments.dropFirst(6) where !argument.hasPrefix("set:") {
    let parts = argument.split(separator: "=", maxSplits: 1).map(String.init)
    try report(parts[0], color(URL(fileURLWithPath: parts[1])).1, nil)
}
// Open Image Denoise, when its folder is given. It is a measuring stick here and not part of MacPoly.
if let tools = ProcessInfo.processInfo.environment["OIDN"] {
    func pfm(_ name: String, _ pixels: [SIMD4<Float>]) throws -> String {
        var data = Data("PF\n\(width) \(height)\n-1.0\n".utf8)
        for y in (0..<height).reversed() { for x in 0..<width {
            let p = pixels[y * width + x]
            withUnsafeBytes(of: (p.x, p.y, p.z)) { data.append(contentsOf: $0) }
        } }
        let url = folder.appendingPathComponent(name + ".pfm")
        try data.write(to: url)
        return url.path
    }
    func mean(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> [SIMD4<Float>] { zip(a, b).map { ($0 + $1) / 2 } }
    let a = try FilmHalf(film: filmA), b = try FilmHalf(film: filmB)
    let inputs = try ["--hdr", pfm("color", mean(a.color, b.color)), "--alb", pfm("albedo", mean(a.albedo, b.albedo)),
                      "--nrm", pfm("normal", mean(a.normal, b.normal))]
    for (name, extra) in [("oidn", ["-q", "high"]), ("oidn-balanced", ["-q", "balanced"]), ("oidn-fast", ["-q", "fast"])] {
        let output = folder.appendingPathComponent(name + ".pfm")
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tools + "/bin/oidnDenoise")
        process.arguments = ["-d", "metal", "-n", "3", "-o", output.path] + inputs + extra
        process.standardOutput = pipe
        try process.run()
        let log = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { print(name, "failed", log); continue }
        let data = try Data(contentsOf: output)
        let body = data.count - width * height * 12
        let values = data.withUnsafeBytes { raw in (0..<width * height * 3).map { raw.loadUnaligned(fromByteOffset: body + $0 * 4, as: Float.self) } }
        var pixels = colorA
        for y in 0..<height { for x in 0..<width {
            let i = ((height - 1 - y) * width + x) * 3
            pixels[y * width + x] = [values[i], values[i + 1], values[i + 2], 1]
        } }
        try report(name, pixels, nil)
        print(log.split(separator: "\n").filter { $0.contains("msec") || $0.contains("ms") }.joined(separator: "\n"))
    }
}
let halves = try (FilmHalf(film: filmA), FilmHalf(film: filmB))
let denoiser = try FilmDenoiser()
// Each "set:window=6,patch=2" argument is one more run with those settings.
for argument in ["set:"] + arguments.dropFirst(6).filter({ $0.hasPrefix("set:") }) {
    var settings = FilmDenoiserSettings()
    for part in argument.dropFirst(4).split(separator: ",") {
        let pair = part.split(separator: "=").map(String.init)
        guard pair.count == 2, let value = Float(pair[1]) else { fatalError("Bad setting \(part)") }
        switch pair[0] {
        case "window": settings.windowRadius = Int(value)
        case "patch": settings.patchRadius = Int(value)
        case "color": settings.colorStrength = value
        case "feature": settings.featureStrength = value
        case "ridge": settings.ridge = value
        default: fatalError("Unknown setting \(pair[0])")
        }
    }
    var result = [SIMD4<Float>](), best = Double.infinity
    for _ in 0..<2 {
        let start = ProcessInfo.processInfo.systemUptime
        result = try denoiser.denoise(halves.0, halves.1, width: width, height: height, settings: settings)
        best = min(best, (ProcessInfo.processInfo.systemUptime - start) * 1000)
    }
    try report("macpoly" + argument.dropFirst(4).map { $0 == "," ? "_" : String($0) }.joined(), result, best)
}
