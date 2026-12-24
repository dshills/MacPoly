import AppKit
import Foundation
import Metal
import PolyMetal
import simd

// Scores denoisers on saved pictures against a high-sample picture of the same scene.
// denoise_compare <reference.exr[,more.exr ...]> <halfA.exr> <halfB.exr> <output folder> [name=picture.exr ...]
// Every picture gets the same exposure and display curve before it is compared.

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

func display(_ pixels: [SIMD4<Float>], _ exposure: Float) -> [SIMD3<Float>] {
    pixels.map { pixel in
        let x = simd_max(SIMD3(pixel.x, pixel.y, pixel.z) * exposure, .zero)
        let shown = simd_clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), .zero, .one)
        return SIMD3((0..<3).map { shown[$0] <= 0.0031308 ? 12.92 * shown[$0] : 1.055 * pow(shown[$0], 1 / 2.4) - 0.055 })
    }
}

/// Mean and worst-tile structural similarity of brightness, with the usual 11-pixel Gaussian window.
func similarity(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>], _ width: Int, _ height: Int) -> (mean: Double, worst: Double) {
    let kernel = (-5...5).map { exp(-Float($0 * $0) / 4.5) }
    let total = kernel.reduce(0, +)
    func blur(_ v: [Float]) -> [Float] {
        var middle = v, result = v
        for y in 0..<height { for x in 0..<width {
            var sum: Float = 0
            for k in -5...5 { sum += kernel[k + 5] * v[y * width + min(max(x + k, 0), width - 1)] }
            middle[y * width + x] = sum / total
        } }
        for y in 0..<height { for x in 0..<width {
            var sum: Float = 0
            for k in -5...5 { sum += kernel[k + 5] * middle[min(max(y + k, 0), height - 1) * width + x] }
            result[y * width + x] = sum / total
        } }
        return result
    }
    let weights = SIMD3<Float>(0.2126, 0.7152, 0.0722)
    let x = a.map { simd_dot($0, weights) }, y = b.map { simd_dot($0, weights) }
    let mx = blur(x), my = blur(y)
    let xx = blur(zip(x, x).map(*)), yy = blur(zip(y, y).map(*)), xy = blur(zip(x, y).map(*))
    var tiles = [Int: (Double, Int)](), sum = 0.0
    for i in x.indices {
        let covariance = xy[i] - mx[i] * my[i]
        let spread = max(0, xx[i] - mx[i] * mx[i]) + max(0, yy[i] - my[i] * my[i])
        let value = Double((2 * mx[i] * my[i] + 0.0001) * (2 * covariance + 0.0009)
            / ((mx[i] * mx[i] + my[i] * my[i] + 0.0001) * (spread + 0.0009)))
        sum += value
        let tile = (i / width / 64) * 1000 + (i % width) / 64
        tiles[tile, default: (0, 0)].0 += value
        tiles[tile]!.1 += 1
    }
    return (sum / Double(x.count), tiles.values.map { $0.0 / Double($0.1) }.min() ?? 0)
}

func save(_ pixels: [SIMD3<Float>], _ width: Int, _ height: Int, _ url: URL) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: width * 3, bitsPerPixel: 24)!
    for (i, pixel) in pixels.enumerated() { for c in 0..<3 { bitmap.bitmapData![i * 3 + c] = UInt8(pixel[c] * 255 + 0.5) } }
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
}

let arguments = CommandLine.arguments
guard arguments.count >= 5 else { fatalError("denoise_compare reference halfA halfB output [name=picture ...]") }
let folder = URL(fileURLWithPath: arguments[4], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let parts = try arguments[1].split(separator: ",").map { try color(URL(fileURLWithPath: String($0))) }
let referenceFilm = parts[0].0
var reference = parts[0].1
for part in parts.dropFirst() { for i in reference.indices { reference[i] += part.1[i] } }
for i in reference.indices { reference[i] /= Float(parts.count) }
let (filmA, colorA) = try color(URL(fileURLWithPath: arguments[2]))
let (filmB, colorB) = try color(URL(fileURLWithPath: arguments[3]))
let width = referenceFilm.width, height = referenceFilm.height
guard filmA.width == width, filmB.width == width, filmA.height == height, filmB.height == height else {
    fatalError("The pictures differ in size.")
}
// Middle gray for the average scene, judged from the reference alone.
let logs = reference.map { log(max(simd_dot($0, [0.2126, 0.7152, 0.0722, 0]), 1e-4)) }
let exposure = 0.18 / exp(logs.reduce(0, +) / Float(logs.count))
let shown = display(reference, exposure)

func report(_ name: String, _ pixels: [SIMD4<Float>], _ milliseconds: Double?) throws {
    let picture = display(pixels, exposure)
    let score = similarity(picture, shown, width, height)
    let error = zip(picture, shown).reduce(0.0) { $0 + Double(simd_length_squared($1.0 - $1.1)) / 3 } / Double(shown.count)
    let bias = zip(pixels, reference).reduce(SIMD2<Double>.zero) {
        $0 + SIMD2(Double($1.0.x + $1.0.y + $1.0.z), Double($1.1.x + $1.1.y + $1.1.z))
    }
    print(String(format: "%@\tssim %.4f\tworst tile %.4f\trmse %.5f\tbrightness %.4f\t%@", name, score.mean, score.worst,
        error.squareRoot(), bias.x / bias.y, milliseconds.map { String(format: "%.0f ms", $0) } ?? "-"))
    try save(picture, width, height, folder.appendingPathComponent(name + ".png"))
}

try report("reference", reference, nil)
try report("noisy", zip(colorA, colorB).map { ($0 + $1) / 2 }, nil)
for argument in arguments.dropFirst(5) {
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
        var pixels = reference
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
var settings = FilmDenoiserSettings()
let environment = ProcessInfo.processInfo.environment
if let value = environment["WINDOW"].flatMap(Int.init) { settings.windowRadius = value }
if let value = environment["PATCH"].flatMap(Int.init) { settings.patchRadius = value }
if let value = environment["COLOR"].flatMap(Float.init) { settings.colorStrength = value }
if let value = environment["FEATURE"].flatMap(Float.init) { settings.featureStrength = value }
if let value = environment["RIDGE"].flatMap(Float.init) { settings.ridge = value }
var result = [SIMD4<Float>](), best = Double.infinity
for _ in 0..<3 {
    let start = ProcessInfo.processInfo.systemUptime
    result = try denoiser.denoise(halves.0, halves.1, width: width, height: height, settings: settings)
    best = min(best, (ProcessInfo.processInfo.systemUptime - start) * 1000)
}
try report("macpoly", result, best)
