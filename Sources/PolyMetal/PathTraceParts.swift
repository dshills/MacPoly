import Foundation
import Metal
import PolyCore
import PolyEvaluation

/// A long picture made in parts, so that it can stop and go on later. Parts are averaged as light, before tone and lens effects.
public struct PathTraceParts: Sendable {
    public let width, height: Int
    public private(set) var samples = 0
    /// Red, green, blue and coverage of every pixel, averaged over all samples so far.
    public private(set) var light: [SIMD4<Float>]

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        light = Array(repeating: .zero, count: width * height)
    }

    /// Reads what `data` wrote. Nil when it belongs to another size or was cut short.
    public init?(width: Int, height: Int, data: Data) {
        self.init(width: width, height: height)
        let size = MemoryLayout<SIMD4<Float>>.stride
        guard data.count == light.count * size + 8 else { return nil }
        samples = Int(data.prefix(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) })
        light.withUnsafeMutableBytes { _ = data.dropFirst(8).copyBytes(to: $0) }
    }

    public var data: Data {
        var data = withUnsafeBytes(of: UInt64(samples)) { Data($0) }
        light.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    /// Adds the next samples of the same sequence a single long picture would use.
    public mutating func add(_ count: Int, packet: RenderPacket, tracer: MetalPathTracer, settings: PathTracerSettings) throws {
        let plan = PathTraceTilePlan(width: width, height: height, tileSize: max(width, height), sampleStart: samples,
                                     memoryLimitBytes: 4 << 30)
        var settings = settings
        settings.samplesPerPixel = count
        settings.enableDenoiser = false
        var added: [SIMD4<Float>] = []
        _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { added = $0.beauty }
        guard added.count == light.count else { throw PolyMetalError.commandExecutionFailed("A part of the picture is missing.") }
        let part = Float(count) / Float(samples + count)
        for i in light.indices { light[i] += (added[i] - light[i]) * part }
        samples += count
    }
}

public extension MetalPathTracer {
    /// The finished picture as sRGB bytes, with the tone, lens effects and grain of the project.
    func develop(_ parts: PathTraceParts, packet: RenderPacket) throws -> [UInt8] {
        if let color = packet.filmColor { return color.displayRGBA8(parts.light, premultiplied: true, dither: FineDither(width: parts.width)) }
        func texture(_ format: MTLPixelFormat, _ usage: MTLTextureUsage) throws -> any MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: parts.width, height: parts.height, mipmapped: false)
            descriptor.usage = usage
            descriptor.storageMode = .shared
            guard let texture = device.makeTexture(descriptor: descriptor) else {
                throw PolyMetalError.textureAllocationFailed(width: parts.width, height: parts.height)
            }
            return texture
        }
        let light = try texture(.rgba32Float, .shaderRead), picture = try texture(.rgba8Unorm, .shaderWrite)
        let all = MTLRegionMake2D(0, 0, parts.width, parts.height)
        parts.light.withUnsafeBytes { light.replace(region: all, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: parts.width * 16) }
        guard let commands = commandQueue.makeCommandBuffer() else { throw PolyMetalError.commandQueueCreationFailed }
        let look = packet.environment.postProcess
        try encodeResolveSRGB(commandBuffer: commands, linearBeauty: light, outputSRGB: picture, exposureStops: packet.environment.exposureStops,
                          transparentBackground: packet.environment.preset == .transparent, applyToneMap: true, encodeSRGB: true,
                          toneMapper: look.toneMapper, anamorphicGlare: look.anamorphicGlare, chromaticAberration: look.chromaticAberration,
                          vignetteIntensity: look.vignetteIntensity, colorLook: look.colorLook, filmGrain: look.filmGrain)
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { throw PolyMetalError.commandExecutionFailed("The picture could not be developed.") }
        var bytes = [UInt8](repeating: 0, count: parts.width * parts.height * 4)
        bytes.withUnsafeMutableBytes { picture.getBytes($0.baseAddress!, bytesPerRow: parts.width * 4, from: all, mipmapLevel: 0) }
        return bytes
    }
}
