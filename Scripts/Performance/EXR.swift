import CryptoKit
import Foundation
import PolyMetal

// The twelve Float channels in a path-traced delivery without custom passes.
let names = ["Combined.R", "Combined.G", "Combined.B", "Combined.A",
             "Albedo.R", "Albedo.G", "Albedo.B", "Normal.X", "Normal.Y",
             "Normal.Z", "Depth.Z", "Mist.Z"].map { "ViewLayer." + $0 }
let width = 3840, height = 2160
let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".exr")
defer { try? FileManager.default.removeItem(at: url) }

func plane(_ channel: Int, x: Int, y: Int, w: Int, h: Int) -> FilmPlane {
    var values = [Float](repeating: 0, count: w * h)
    for row in 0..<h {
        let start = (row + y) * width + x
        for col in 0..<w {
            values[row * w + col] = Float(start + col) * 0x1p-20 - Float(channel)
        }
    }
    return .float(values)
}

func measure(tileSize: Int) throws -> String {
    var tiles = [(Int, Int, FilmTile)]()
    for y in stride(from: 0, to: height, by: tileSize) {
        for x in stride(from: 0, to: width, by: tileSize) {
            let w = min(width - x, tileSize), h = min(height - y, tileSize)
            var tile = FilmTile(width: w, height: h)
            for (i, name) in names.enumerated() {
                tile.channels[name] = plane(i, x: x, y: y, w: w, h: h)
            }
            tiles.append((x, y, tile))
        }
    }
    var timings = [Double]()
    for pass in 0..<4 {
        let start = DispatchTime.now().uptimeNanoseconds
        let writer = try EXRFilmWriter(url: url, width: width, height: height)
        for (x, y, tile) in tiles { try writer.append(x: x, y: y, tile: tile) }
        try writer.finish()
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        if pass > 0 { timings.append(Double(elapsed) / 1e6) }
    }
    let decoded = try EXRFilmReader.read(from: url)
    precondition(decoded.width == width && decoded.height == height && decoded.channels.count == names.count)
    for (i, name) in names.enumerated() {
        precondition(decoded.channels[name] == plane(i, x: 0, y: 0, w: width, h: height))
    }
    let bytes = try Data(contentsOf: url, options: .alwaysMapped)
    let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    print("4K EXR, 12 Float channels, tile size", tileSize, "median ms", timings.sorted()[1], "samples", timings)
    return digest
}

let tiled = try measure(tileSize: 256)
let whole = try measure(tileSize: width)
precondition(tiled == whole)
print("EXR SHA256", tiled)
