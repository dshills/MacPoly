import Foundation
import PolyCore
import PolyExchange
import PolyMetal
import PolyJobs

@main enum Whirlpool {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        func url(_ file: String) -> URL { folder.appendingPathComponent(file) }
        let count = Int(CommandLine.arguments[2])!
        precondition(count == 1 || count == 96)
        let cloud = try SPZSource(packed: Data(contentsOf: url("Extracted.spz"))).cloud()
        print(cloud.info.count, "Gaussians")
        func render(_ frame: Int, width: Int) throws -> URL {
            let t = Double(frame)/95
            let u = Float(t*t*(3-2*t))
            let height = width * 5 / 8
            let raster = try SplatPreview(cloud: cloud, width: width, height: height,
                yaw: 24*u-12, pitch: 14+32*u, zoom: 0.84-0.16*u)
            var bytes = Array(raster.rgba)
            let sky = [3, 5, 18]
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let uncovered = 255 - Int(bytes[i+3])
                for c in sky.indices {
                    bytes[i+c] = UInt8(clamping: Int(bytes[i+c]) + (sky[c]*uncovered+127)/255)
                }
                bytes[i+3] = 255
            }
            let base = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: width,
                                                           height: height, transparentBackground: false)
            let pipeline = CompositorPipeline(nodes: [
                .init(kind: .glareBloom(threshold: 0.18, intensity: 0.52, radius: width/280)),
                .init(kind: .glareBloom(threshold: 0.08, intensity: 0.40, radius: width/72))
            ])
            let film = try CompositorProcessor.process(pngData: base, pipeline: pipeline)
            let destination = url(String(format: "Sky-%04d-%04d.png", width, frame))
            try film.pngData.write(to: destination, options: .withoutOverwriting)
            return destination
        }
        _ = try render(48, width: 1664)
        if count > 1 {
            var frames = [URL]()
            for i in 0..<count {
                try autoreleasepool { frames.append(try render(i, width: 1152)) }
            }
            let movie = try MovieEncoder.encodeFrames(frames, request: .init(outputURL: url("Whirlpool.mp4"),
                format: .mp4H264, width: 1152, height: 720, fps: 24))
            print(movie.frameCount, "frames", movie.sha256)
        }
    }
}
