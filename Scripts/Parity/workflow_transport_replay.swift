// Run through workflow_transport_replay.sh with testable Debug libraries.
import CryptoKit
import Foundation
import ImageIO
import Metal
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import PolyMetal

private let width = 768
private let height = 432
private enum Failure: Error {
    case arguments, invalidScene, noHardware, noWavefrontPipeline, badPacket, emptyOrIncompleteFrame(String)
    case badControl, mismatch(Int)
}

private struct Difference: Encodable {
    var pixels = 0
    var channels = 0
    var maxChannel = 0
    var firstXY: [Int]?

    init(_ expected: [UInt8], _ actual: [UInt8]) throws {
        guard !expected.isEmpty, expected.count == actual.count, actual.count.isMultiple(of: 4) else {
            throw Failure.badControl
        }
        if expected == actual { return }
        var previous = -1
        for i in actual.indices where expected[i] != actual[i] {
            let pixel = i / 4
            if pixel != previous {
                if pixels == 0 { firstXY = [pixel % width, pixel / width] }
                pixels += 1
                previous = pixel
            }
            channels += 1
            maxChannel = max(maxChannel, abs(Int(expected[i]) - Int(actual[i])))
        }
    }
}

private struct Frame: Encodable {
    let file, reference: String
    let packetID: UUID
    let packetSerial: UInt64
    let hardware: Bool
    let samples: Int
    let renderMS: Double
    let rgbaSHA256: String
    let difference: Difference
}

private struct Report: Encodable {
    let source, sceneHash, device: String
    let width, height, repeats: Int
    let settings: PathTracerSettings
    let frames: [Frame]
    let mismatches: Int
}

@main private enum Replay {
    static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("Transport replay failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let args = CommandLine.arguments
        guard args.count == 5, let repeats = Int(args[3]), (2...100).contains(repeats),
              ["0", "1"].contains(args[4]) else { throw Failure.arguments }
        let out = URL(fileURLWithPath: args[2], isDirectory: true)
        let control = try Difference([0, 0, 0, 255, 3, 4, 5, 255], [0, 0, 0, 255, 3, 5, 5, 253])
        guard control.pixels == 1, control.channels == 2, control.maxChannel == 2,
              control.firstXY == [1, 0] else { throw Failure.badControl }

        let package = try PackageReader().read(at: URL(fileURLWithPath: args[1]))
        var scene = package.snapshot
        let sceneHash = scene.semanticHash()
        // Reproduce the native preview settings in memory. No changes are saved to the input.
        scene.renderSettings.width = width
        scene.renderSettings.height = height
        scene.renderSettings.realistic = .init(samplesPerPixel: 4, maxBounces: 4, enableDenoiser: true)
        let settings = scene.renderSettings
        let tracing = settings.pathTracing()
        guard !package.requiresRepair, let camera = scene.shotCamera(clipID: settings.activeClipID, frame: 0)
        else { throw Failure.invalidScene }
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw Failure.noHardware }
        let tracer = try MetalPathTracer(device: device)
        guard try SharedShaders.tracer(device: device).wavefront != nil else { throw Failure.noWavefrontPipeline }
        let evaluator = SceneEvaluator()
        func read() throws -> RenderPacket {
            let packet = evaluator.evaluate(snapshot: scene, clipID: settings.activeClipID, frame: 0,
                                            quality: .full, cameraObjectID: camera, aspectRatio: settings.aspectRatio)
            guard !packet.hasBlockingErrors, !packet.meshes.isEmpty else { throw Failure.badPacket }
            return packet
        }
        let original = try read()
        var seen: Set<UUID> = [original.packetIdentity]
        var frames: [Frame] = []
        var reference: [UInt8] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Both quick modes share the very first image. The optional row control
        // checks repeatability within its own algorithm, with its own first image.
        let modes = args[4] == "1" ? ["same", "fresh", "row"] : ["same", "fresh"]
        for mode in modes {
            tracer.usesQuickKernels = mode != "row"
            if mode == "row" { reference = [] }
            for i in 0..<repeats {
                try autoreleasepool {
                    let packet = mode == "fresh" ? try read() : original
                    if mode == "fresh", !seen.insert(packet.packetIdentity).inserted { throw Failure.badPacket }
                    let start = DispatchTime.now().uptimeNanoseconds
                    let result = try tracer.renderFrame(packet: packet, width: width, height: height,
                                                        settings: tracing, transparentBackground: settings.transparentBackground)
                    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
                    let file = "\(mode)-\(i).png"
                    try result.pngData.write(to: out.appendingPathComponent(file), options: .withoutOverwriting)
                    let pixels = result.rgba8SRGBBytes
                    guard result.usedHardwareRayTracing, result.samplesRendered == tracing.samplesPerPixel,
                          result.width == width, result.height == height, pixels.count == width * height * 4,
                          let source = CGImageSourceCreateWithData(result.pngData as CFData, nil),
                          CGImageSourceGetStatus(source) == .statusComplete,
                          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                          image.width == width, image.height == height,
                          stride(from: 3, to: pixels.count, by: 4).contains(where: { pixels[$0] != 0 }),
                          stride(from: 4, to: pixels.count, by: 4).contains(where: {
                              pixels[$0] != pixels[0] || pixels[$0 + 1] != pixels[1] || pixels[$0 + 2] != pixels[2]
                          }) else { throw Failure.emptyOrIncompleteFrame(file) }
                    if reference.isEmpty { reference = pixels }
                    let diff = try Difference(reference, pixels)
                    let hash = SHA256.hash(data: Data(pixels)).map { String(format: "%02x", $0) }.joined()
                    frames.append(Frame(file: file, reference: mode == "row" ? "row-0.png" : "same-0.png",
                                        packetID: packet.packetIdentity, packetSerial: packet.packetSerial,
                                        hardware: result.usedHardwareRayTracing, samples: result.samplesRendered,
                                        renderMS: ms, rgbaSHA256: hash, difference: diff))
                    print(file, String(format: "%.2f ms", ms), diff.pixels, "changed pixels, max channel", diff.maxChannel)
                }
            }
        }
        let failures = frames.filter { $0.difference.pixels > 0 }.count
        let report = Report(source: args[1], sceneHash: sceneHash, device: device.name, width: width,
                            height: height, repeats: repeats, settings: tracing, frames: frames, mismatches: failures)
        try encoder.encode(report).write(to: out.appendingPathComponent("report.json"), options: .withoutOverwriting)
        if failures > 0 { throw Failure.mismatch(failures) }
    }
}
