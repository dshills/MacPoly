import Foundation
import Metal
import PolyCore
import PolyEvaluation

extension SceneGlow {
    /// The glow of a Realistic picture. Nil when the scene has none, or the render leaves it out.
    init?(_ packet: RenderPacket, _ settings: PathTracerSettings) {
        guard settings.sceneGlow else { return nil }
        self.init(packet.environment.postProcess, exposureStops: packet.environment.exposureStops)
    }
}

/// Keeps the rows of a picture until its glow is known, then hands them on with the glow in them.
///
/// Only the small picture of the bright areas stays in memory. The rows of a large picture wait in a file without a name, which the system
/// removes by itself, also after a crash.
final class GlowRows {
    private let plan: LargePicturePlan
    private let isCancelled: @Sendable () -> Bool
    /// The rows with their glow, and as they were.
    private let output: ([SIMD4<Float>], [SIMD4<Float>]) throws -> Void
    private var gatherer: GlowGatherer
    private var waiting: [SIMD4<Float>] = []
    private var file: FileHandle?
    private var rows = 0

    /// `reserve` takes the room for the file, so that a full disk shows before anything is traced.
    init(_ glow: SceneGlow, plan: LargePicturePlan, isCancelled: @escaping @Sendable () -> Bool, reserve: (Int32, Int64) -> Bool = GlowRows.reserve,
         output: @escaping ([SIMD4<Float>], [SIMD4<Float>]) throws -> Void) throws {
        self.plan = plan
        self.isCancelled = isCancelled
        self.output = output
        gatherer = GlowGatherer(glow, width: plan.width, height: plan.height)
        guard !plan.isMeasuredWhole else { return }
        var path = Array(FileManager.default.temporaryDirectory.appendingPathComponent("MacPoly-rows-XXXXXX").path.utf8CString)
        let number = mkstemp(&path)
        guard number >= 0 else { throw Self.noRoom }
        unlink(path)
        file = FileHandle(fileDescriptor: number, closeOnDealloc: true)
        guard reserve(number, Int64(plan.width) * Int64(plan.height) * 16) else { throw Self.noRoom }
    }

    static func reserve(_ file: Int32, _ bytes: Int64) -> Bool {
        var store = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0, fst_length: bytes, fst_bytesalloc: 0)
        // Some disks cannot reserve room. There a full disk shows when the rows are written.
        return fcntl(file, F_PREALLOCATE, &store) != -1 || (errno != ENOSPC && errno != EFBIG)
    }

    static let noRoom = PolyMetalError.commandExecutionFailed(
        "There is not enough free space on the startup disk for the glow of this large picture. Free some space, or turn off Scene glow in Render.")

    func append(_ pixels: [SIMD4<Float>]) throws {
        gatherer.append(pixels)
        rows += pixels.count / plan.width
        if let file {
            do { try file.write(contentsOf: pixels.withUnsafeBytes { Data($0) }) } catch { throw Self.noRoom }
        } else { waiting += pixels }
        guard rows == plan.height else { return }
        let glow = gatherer.finish()
        try file?.seek(toOffset: 0)
        for top in stride(from: 0, to: plan.height, by: plan.rows) {
            guard !isCancelled() else { throw CancellationError() }
            let count = min(plan.rows, plan.height - top) * plan.width
            try autoreleasepool {
                var part = try file.map { try Self.read(count, from: $0) } ?? Array(waiting[top * plan.width..<top * plan.width + count])
                let plain = part
                glow.add(to: &part, from: top)
                try output(part, plain)
            }
        }
        (waiting, file) = ([], nil)
    }

    private static func read(_ count: Int, from file: FileHandle) throws -> [SIMD4<Float>] {
        var data = Data()
        while data.count < count * 16 {
            guard let more = try file.read(upToCount: count * 16 - data.count), !more.isEmpty else {
                throw PolyMetalError.commandExecutionFailed("The rows of a large picture could not be read back.")
            }
            data += more
        }
        return Array(unsafeUninitializedCapacity: count) { buffer, filled in
            _ = data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer))
            filled = count
        }
    }
}

extension MetalPathTracer {
    /// All light of a see-through picture as it looks on black, for `GlowPicture.uncover`.
    func encodeLight(of linear: any MTLTexture, packet: RenderPacket, tileInfo: SIMD4<UInt32>? = nil, commands: any MTLCommandBuffer) throws -> any MTLTexture {
        let output = try makeTexture(pixelFormat: .rgba8Unorm, width: linear.width, height: linear.height, usage: [.shaderRead, .shaderWrite],
                                     storage: .shared, label: "MacPoly.PT.Light")
        let effects = packet.environment.postProcess
        // A see-through picture has no color fringes, darker corners and grain, so its light has none either.
        try encodeResolveSRGB(commandBuffer: commands, linearBeauty: linear, outputSRGB: output, exposureStops: packet.environment.exposureStops,
                          transparentBackground: false, applyToneMap: true, encodeSRGB: true, toneMapper: effects.toneMapper,
                          anamorphicGlare: effects.anamorphicGlare, colorLook: effects.colorLook, tileInfo: tileInfo)
        return output
    }

    func bytes(of texture: any MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        bytes.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        }
        return bytes
    }

    /// A picture in memory that the processor can read, with the glow added to it.
    func glowing(_ source: any MTLTexture, _ glow: SceneGlow) throws -> any MTLTexture {
        let width = source.width, height = source.height, region = MTLRegionMake2D(0, 0, width, height)
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        pixels.withUnsafeMutableBytes { source.getBytes($0.baseAddress!, bytesPerRow: width * 16, from: region, mipmapLevel: 0) }
        glow.add(to: &pixels, width: width, height: height)
        let result = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .shared,
                                     label: "MacPoly.PT.Glow")
        pixels.withUnsafeBytes { result.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 16) }
        return result
    }
}

extension FilmColorConfiguration {
    /// All light of premultiplied pixels as it looks on black.
    func lightRGBA8(_ pixels: [SIMD4<Float>], dither: FineDither? = nil) -> [UInt8] {
        displayRGBA8(pixels.map { SIMD4($0.x, $0.y, $0.z, 1) }, premultiplied: true, dither: dither)
    }
}
