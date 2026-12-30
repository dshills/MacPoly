import Foundation
import PolyMetal

public enum DistributedFilm {
    public static func writeEXR(_ data: Data, package: DistributedPackage, to url: URL, channelPrefix: String = "", metadata: [String:String] = [:]) throws {
        try package.validateFilm(data)
        let width = package.scene.width, height = package.scene.height
        let staging = url.deletingLastPathComponent().appendingPathComponent(".distributed-\(UUID().uuidString).exr")
        defer { try? FileManager.default.removeItem(at: staging) }
        let writer = try EXRFilmWriter(url: staging, width: width, height: height, metadata: metadata)
        try data.withUnsafeBytes { raw in
            for y in stride(from: 0, to: height, by: 32) {
                let rows = min(32, height - y)
                var channels = [String: FilmPlane]()
                for (i, name) in ["R", "G", "B", "A"].enumerated() {
                    var plane = [Float]()
                    plane.reserveCapacity(width * rows)
                    for p in (y * width)..<((y + rows) * width) {
                        plane.append(raw.loadUnaligned(fromByteOffset: p * 16 + i * 4, as: Float.self))
                    }
                    channels[channelPrefix + name] = .float(plane)
                }
                try writer.append(x: 0, y: y, tile: FilmTile(width: width, height: rows, channels: channels))
            }
        }
        try writer.finish()
        // Link into the destination exclusively. Never replace an existing artist file.
        try FileManager.default.linkItem(at: staging, to: url)
    }
}
