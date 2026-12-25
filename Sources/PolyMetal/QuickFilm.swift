import Accelerate
import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

extension OffscreenRenderer {
    /// Holds the raw depth buffer that screen effects read after the graph.
    static let screenDepthChannel = "Quick.ScreenDepth.Z"

    /// The Quick picture in linear light, before screen effects, exposure and tone mapping.
    func film(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, isTransparent: Bool, withDepth: Bool,
              isCancelled: @Sendable () -> Bool) throws -> LinearFilm {
        let count = width * height
        let needsScreenDepth = packet.environment.postProcess.isActive && packet.environment.postProcess.ssaoEnabled
        return try recoverFrame(forRender: true, isCancelled: isCancelled) {
            try GPUResourceCache.checkingUploads(for: packet.documentID, priority: .background) {
                let commands = try RasterCommands(queue: commandQueue)
                var depths = [any MTLBuffer]()
                let scene = try encodeLinearScene(commands, packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                                                  transparentBackground: isTransparent, shadingMode: .sceneLit, forRender: true) { index, texture in
                    guard withDepth || (needsScreenDepth && index == samplesPerPixel - 1) else { return }
                    depths.append(try copy(texture, bytesPerPixel: 4, commands))
                }
                // Lines belong to the picture that a graph moves, blurs and mixes, so they are drawn before it.
                let ink = InkRenderer(), part = InkPart(scene.color)
                _ = try ink.prepare(part, packet: packet, encoder: sceneEncoder, commandBuffer: commands.buffer, forRender: true)
                let lined = try ink.draw(over: scene.color, part: part, packet: packet, encoder: sceneEncoder, commandBuffer: commands.buffer, forRender: true)
                let half = lined.pixelFormat == .rgba16Float
                let color = try copy(lined, bytesPerPixel: half ? 8 : 16, commands)
                try commands.finish("Unknown GPU execution error")
                var pixels = [SIMD4<Float>](repeating: .zero, count: count)
                pixels.withUnsafeMutableBytes { target in
                    rows(of: color, width: width, height: height, bytesPerPixel: half ? 8 : 16) { row, i in
                        let to = target.baseAddress! + i * 16
                        if half { PixelCopy.floats(row, to: to, count: width * 4) } else { to.copyMemory(from: row, byteCount: width * 16) }
                    }
                    // An opaque picture ignores what blending left in the alpha channel. A film view divides by it, so there it stays.
                    if !scene.isTransparent && packet.filmColor == nil {
                        var one: Float = 1
                        vDSP_vfill(&one, target.baseAddress!.assumingMemoryBound(to: Float.self) + 3, 4, vDSP_Length(count))
                    }
                }
                var film = CompositeIO.film(width: width, height: height, pixels: pixels)
                let screens = depths.map { buffer in
                    var values = [Float](repeating: 1, count: count)
                    values.withUnsafeMutableBytes { target in
                        rows(of: buffer, width: width, height: height, bytesPerPixel: 4) { row, i in (target.baseAddress! + i * 4).copyMemory(from: row, byteCount: width * 4) }
                    }
                    return values
                }
                if needsScreenDepth, let last = screens.last { film.channels[Self.screenDepthChannel] = .float(last) }
                if withDepth { film.channels["ViewLayer.Depth.Z"] = .float(distances(screens, camera: packet.activeCamera, width: width, height: height)) }
                return film
            }
        }
    }

    /// Screen effects and the display conversion for a film, as a normal render has them.
    func displayRGBA8(film: LinearFilm, packet: RenderPacket, isTransparent: Bool, isCancelled: @Sendable () -> Bool = { false }) throws -> [UInt8] {
        let width = film.width, height = film.height
        let region = FilmRegion(x: 0, y: 0, width: width, height: height)
        let pixels = try CompositePlanes(film, .init("Film")).tile(region).pixels
        var depth = [Float](repeating: 1, count: width * height)
        if case .float(let values)? = film.channels[Self.screenDepthChannel], values.count == depth.count { depth = values }
        return try recoverFrame(forRender: true, isCancelled: isCancelled) {
            let color = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead], storage: .private, label: "MacPoly.Offscreen.Film")
            let depths = try makeTexture(pixelFormat: .depth32Float, width: width, height: height, usage: [.renderTarget, .shaderRead], storage: .private, label: "MacPoly.Offscreen.FilmDepth")
            let commands = try RasterCommands(queue: commandQueue)
            try fill(color, pixels, commands)
            try fill(depths, depth, commands)
            let transparent = isTransparent || packet.environment.preset == .transparent
            let effects = packet.environment.postProcess
            return try GPUResourceCache.checkingUploads(for: packet.documentID, priority: .background) {
                // Soft corner shading leaves direct light alone, so it needs the lights again.
                let lighting = effects.isActive && effects.ssaoEnabled
                    ? try encodeLighting(commands, packet: packet, width: width, height: height, transparentBackground: isTransparent, shadingMode: .sceneLit, forRender: true) : nil
                return try encodeDisplay(commands, scene: LinearScene(color: color, depth: depths, isTransparent: transparent, lighting: lighting, hasLines: true),
                                         packet: packet, shadingMode: .sceneLit, forRender: true)
            }
        }
    }

    private func stride(_ width: Int, _ bytesPerPixel: Int) -> Int { (width * bytesPerPixel + 255) & ~255 }

    private func copy(_ texture: any MTLTexture, bytesPerPixel: Int, _ commands: RasterCommands) throws -> any MTLBuffer {
        let row = stride(texture.width, bytesPerPixel)
        guard let buffer = device.makeBuffer(length: row * texture.height, options: .storageModeShared), let blit = commands.buffer.makeBlitCommandEncoder() else {
            throw PolyMetalError.commandExecutionFailed("Cannot allocate linear film readback.")
        }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * texture.height)
        blit.endEncoding()
        return buffer
    }

    private func fill<T>(_ texture: any MTLTexture, _ values: [T], _ commands: RasterCommands) throws {
        let size = MemoryLayout<T>.stride, row = stride(texture.width, size)
        guard let buffer = device.makeBuffer(length: row * texture.height, options: .storageModeShared), let blit = commands.buffer.makeBlitCommandEncoder() else {
            throw PolyMetalError.commandExecutionFailed("Cannot allocate linear film upload.")
        }
        values.withUnsafeBytes { bytes in
            for y in 0..<texture.height {
                (buffer.contents() + y * row).copyMemory(from: bytes.baseAddress! + y * texture.width * size, byteCount: texture.width * size)
            }
        }
        blit.copy(from: buffer, sourceOffset: 0, sourceBytesPerRow: row, sourceBytesPerImage: row * texture.height,
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1), to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.endEncoding()
    }

    /// Calls `body` with each row and the index of its first pixel.
    private func rows(of buffer: any MTLBuffer, width: Int, height: Int, bytesPerPixel: Int, _ body: (UnsafeRawPointer, Int) -> Void) {
        let row = stride(width, bytesPerPixel)
        withExtendedLifetime(buffer) {
            for y in 0..<height { body(UnsafeRawPointer(buffer.contents() + y * row), y * width) }
        }
    }

    /// Meters from the camera, averaged over the samples that hit something. 0 where none did.
    private func distances(_ screens: [[Float]], camera: EvaluatedCamera, width: Int, height: Int) -> [Float] {
        let inverse = camera.projMatrix.inverse
        let offsets = screens.count == 1 ? [.zero] : Self.rotatedGrid4xOffsets
        let size = SIMD2<Double>(Double(width), Double(height))
        var result = [Float](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0.0, hits = 0.0
                for (values, offset) in zip(screens, offsets) where values[y * width + x] < 1 {
                    let at = (SIMD2(Double(x), Double(y)) + 0.5 - SIMD2<Double>(offset)) / size * 2 - 1
                    let point = inverse * SIMD4(at.x, -at.y, Double(values[y * width + x]), 1)
                    sum += length(SIMD3(point.x, point.y, point.z) / point.w)
                    hits += 1
                }
                if hits > 0 { result[y * width + x] = Float(sum / hits) }
            }
        }
        return result
    }
}
