import Foundation
import Metal
import PolyCore
import simd

/// A picture and its surface layers from one independent set of samples.
public struct FilmHalf: Sendable {
    /// Linear light with alpha.
    public var color: [SIMD4<Float>]
    /// Surface color. The fourth number is ignored.
    public var albedo: [SIMD4<Float>]
    /// World normal, zero where nothing was hit. The fourth number is ignored.
    public var normal: [SIMD4<Float>]
    /// Distance from the camera, zero where nothing was hit.
    public var depth: [Float]

    public init(color: [SIMD4<Float>], albedo: [SIMD4<Float>], normal: [SIMD4<Float>], depth: [Float]) {
        self.color = color
        self.albedo = albedo
        self.normal = normal
        self.depth = depth
    }

    /// Turns the average of all samples into the average of the others, when `first` had this share of them.
    mutating func subtract(_ first: FilmHalf, share: Float) {
        let gain = 1 / (1 - share)
        func rest(_ all: [SIMD4<Float>], _ part: [SIMD4<Float>]) -> [SIMD4<Float>] { zip(all, part).map { $1 + ($0 - $1) * gain } }
        color = rest(color, first.color)
        albedo = rest(albedo, first.albedo)
        normal = rest(normal, first.normal)
        depth = zip(depth, first.depth).map { $1 + ($0 - $1) * gain }
    }

    func scaled(by gain: Float) -> FilmHalf {
        FilmHalf(color: color.map { $0 * gain }, albedo: albedo.map { $0 * gain }, normal: normal.map { $0 * gain }, depth: depth.map { $0 * gain })
    }

    /// A part of this picture, which is `across` pixels wide.
    func cropped(x: Int, y: Int, width: Int, height: Int, across: Int) -> FilmHalf {
        func part<T>(_ values: [T]) -> [T] {
            if x == 0, y == 0, width == across, width * height == values.count { return values }
            var result = [T]()
            result.reserveCapacity(width * height)
            for row in y..<(y + height) { result += values[(row * across + x)..<(row * across + x + width)] }
            return result
        }
        return FilmHalf(color: part(color), albedo: part(albedo), normal: part(normal), depth: part(depth))
    }

    /// Reads the layers that `render-tiles --passes --no-denoise` writes.
    public init(film: LinearFilm, layer: String = "ViewLayer") throws {
        func plane(_ name: String) throws -> [Float] {
            guard case .float(let values)? = film.channels[layer + "." + name] else {
                throw FilmDenoiserError("The film has no \(name) layer. Render it with --passes.")
            }
            return values
        }
        func join(_ name: String, _ parts: String) throws -> [SIMD4<Float>] {
            var result = [SIMD4<Float>](repeating: .zero, count: film.width * film.height)
            for (index, part) in parts.enumerated() {
                let values = try plane(name + "." + String(part))
                for i in result.indices { result[i][index] = values[i] }
            }
            return result
        }
        try self.init(color: join("Combined", "RGBA"), albedo: join("Albedo", "RGB"),
                      normal: join("Normal", "XYZ"), depth: plane("Depth.Z"))
    }
}

public struct FilmDenoiserError: Error, LocalizedError, Sendable {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

public struct FilmDenoiserSettings: Sendable, Equatable {
    /// Pixels to each side that may contribute.
    public var windowRadius = 4
    /// Pixels to each side compared when judging whether two places look alike.
    public var patchRadius = 2
    /// How much difference in color, measured in noise, still counts as alike.
    public var colorStrength: Float = 0.6
    /// How strongly a change of surface separates two places.
    public var featureStrength: Float = 4
    /// Keeps the fit steady where the surface layers say nothing.
    public var ridge: Float = 0.0003
    public init() {}

    /// Pixels to each side that can change a result. A part of a picture with this much around it comes out as in the whole picture.
    public var reach: Int { max(14, windowRadius + patchRadius + 10) }
}

/// Typical brightness and distance of a picture. All parts of one picture need the same scale, or their edges would show.
public struct FilmScale: Sendable, Equatable {
    /// Brings the typical brightness to one.
    public var gain: Float
    /// Flat surfaces are straight lines in one over distance. This distance maps to one half.
    public var distance: Float

    public init(gain: Float, distance: Float) {
        self.gain = gain
        self.distance = distance
    }

    /// Measures a whole picture, or a small version of it.
    public init(_ first: FilmHalf, _ second: FilmHalf) {
        gain = Self.gain(first.color, second.color)
        distance = Self.distance(first.depth, second.depth)
    }

    private static func gain(_ a: [SIMD4<Float>], _ b: [SIMD4<Float>]) -> Float {
        gain(of: stride(from: 0, to: a.count, by: max(1, a.count / 16384)).lazy.map { a[$0] + b[$0] })
    }

    /// The gain for the summed colors of both halves. Whoever adds them up, the rest is worked out here, so that a picture doesn't
    /// depend on it by a single digit.
    static func gain(of sums: some Sequence<SIMD4<Float>>) -> Float {
        var sum: Float = 0, count: Float = 0
        for color in sums {
            let value = simd_dot(color, [0.1063, 0.3576, 0.0361, 0])
            if value > 1e-6, value.isFinite { sum += log(value); count += 1 }
        }
        return count == 0 ? 1 : min(max(exp(-sum / count), 1e-4), 1e4)
    }

    private static func distance(_ a: [Float], _ b: [Float]) -> Float {
        let step = max(1, a.count / 4096)
        var hits = stride(from: 0, to: a.count, by: step).map { (a[$0] + b[$0]) / 2 }.filter { $0 > 0 && $0.isFinite }
        hits.sort()
        return hits.isEmpty ? 1 : hits[hits.count / 2]
    }
}

/// The compiled steps of the denoiser.
final class FilmPipelines: @unchecked Sendable {
    let steps: [String: any MTLComputePipelineState]

    init(device: any MTLDevice) throws {
        let library = try device.makeLibrary(source: FilmDenoiserSource.kernels, options: nil)
        let names = [
            "film_pack_inputs", "film_combine_aovs", "film_sample_scale",
            "film_prepare_hmax", "film_prepare",
            "film_smooth_variance_h", "film_smooth_variance_v",
            "film_clean_features", "film_regress_fast", "film_regress",
            "film_despeckle", "film_restore", "film_finish"
        ]
        var pending = [(String, PendingComputePipeline)]()
        pending.reserveCapacity(names.count)
        for name in names {
            guard let function = library.makeFunction(name: name) else {
                throw FilmDenoiserError("The denoiser has no \(name) step.")
            }
            pending.append((name, PendingComputePipeline(device, function, label: "FilmDenoiser.\(name)")))
        }
        var steps = [String: any MTLComputePipelineState]()
        steps.reserveCapacity(names.count)
        for (name, p) in pending {
            steps[name] = try p.value()
        }
        self.steps = steps
    }
}

/// GPU-resident traced textures for one independent half of samples.
struct FilmHalfTextures {
    let color: any MTLTexture
    let albedo: any MTLTexture
    let normal: any MTLTexture
    let depth: any MTLTexture
}

/// Removes noise from a finished path traced picture.
///
/// It works on two halves of the samples. Their difference shows how much noise
/// each place has, so clean areas are left alone and noisy ones get more help.
/// Each pixel becomes a straight-line fit of nearby color against surface color,
/// direction, distance and position. A fit keeps texture and shading that a plain
/// average would wash out. Based on nonlinearly weighted first-order regression
/// (Bitterli and others, 2016), written for one pass per pixel on the graphics chip.
public final class FilmDenoiser: @unchecked Sendable {
    private struct Uniforms {
        var width, height, windowRadius, patchRadius: Int32
        var colorStrength, featureStrength, ridge: Float
        var padding: Float = 0
    }

    private struct ScaleUniforms {
        var width, height: Int32
        var gain, distance: Float
    }

    /// Rows of the first regression command. The next ones grow while they stay short, see `TraceWork`. Always whole groups of 8.
    private static let regressRows = 32
    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipelines: [String: any MTLComputePipelineState]
    /// The attempts of the picture this belongs to. Without one, each call counts its own.
    private let recovery: TraceRecovery?
    private let simulatedFailure: ((any MTLCommandBuffer) -> NSError?)?

    public convenience init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) throws {
        try self.init(device: device, recovery: nil)
    }

    init(device: (any MTLDevice)?, queue: (any MTLCommandQueue)? = nil, recovery: TraceRecovery?, simulatedFailure: ((any MTLCommandBuffer) -> NSError?)? = nil) throws {
        guard let device, let resolvedQueue = queue ?? device.makeCommandQueue() else {
            throw FilmDenoiserError("Denoising needs a graphics device.")
        }
        self.device = device
        self.queue = resolvedQueue
        self.pipelines = try SharedShaders.film(device: device).steps
        self.recovery = recovery
        self.simulatedFailure = simulatedFailure
    }

    /// Measures `FilmScale` directly from GPU-resident half textures with minimal readback (about 600 KB at most).
    func measureScale(first: FilmHalfTextures, second: FilmHalfTextures, width: Int, height: Int) throws -> FilmScale {
        let total = width * height
        let colorStep = max(1, total / 16384)
        let depthStep = max(1, total / 4096)
        let colorCount = (total + colorStep - 1) / colorStep
        let depthCount = (total + depthStep - 1) / depthStep
        let threads = max(colorCount, depthCount)

        guard let sumBuf = device.makeBuffer(length: max(1, colorCount) * 16, options: .storageModeShared),
              let depBuf = device.makeBuffer(length: max(4, depthCount * 4), options: .storageModeShared),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else {
            throw FilmDenoiserError("There is not enough memory to measure film scale.")
        }
        commands.label = "MacPoly.Denoise.film_sample_scale"
        var info = SIMD4<UInt32>(UInt32(width), UInt32(height), UInt32(colorStep), UInt32(depthStep))
        encoder.setComputePipelineState(pipelines["film_sample_scale"]!)
        encoder.setBytes(&info, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 0)
        encoder.setBuffer(sumBuf, offset: 0, index: 1)
        encoder.setBuffer(depBuf, offset: 0, index: 2)
        encoder.setTexture(first.color, index: 0)
        encoder.setTexture(second.color, index: 1)
        encoder.setTexture(first.depth, index: 2)
        encoder.setTexture(second.depth, index: 3)
        encoder.dispatchThreads(MTLSize(width: threads, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: min(256, max(1, threads)), height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if commands.status != .completed {
            let error = commands.error as NSError?
            throw TraceBatchFailure(cause: error, message: "Denoising scale: " + (error?.localizedDescription ?? "The command did not complete"))
        }

        let gain = FilmScale.gain(of: UnsafeBufferPointer(start: sumBuf.contents().bindMemory(to: SIMD4<Float>.self, capacity: colorCount), count: colorCount))

        let deps = depBuf.contents().bindMemory(to: Float.self, capacity: depthCount)
        var hits: [Float] = []
        hits.reserveCapacity(depthCount)
        for i in 0..<depthCount {
            let d = deps[i]
            if d > 0, d.isFinite { hits.append(d) }
        }
        hits.sort()
        let distance: Float = hits.isEmpty ? 1 : hits[hits.count / 2]
        return FilmScale(gain: gain, distance: distance)
    }

    /// Combines the AOV textures (albedo, normal, depth) of two halves on GPU.
    func encodeCombineAOVs(commandBuffer: any MTLCommandBuffer,
                           first: FilmHalfTextures, second: FilmHalfTextures,
                           outAlbedo: any MTLTexture, outNormal: any MTLTexture, outDepth: any MTLTexture,
                           width: Int, height: Int, share: Float) throws {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw FilmDenoiserError("The graphics chip took no more work.")
        }
        var s = ScaleUniforms(width: Int32(width), height: Int32(height), gain: share, distance: 1)
        encoder.setComputePipelineState(pipelines["film_combine_aovs"]!)
        encoder.setBytes(&s, length: MemoryLayout<ScaleUniforms>.stride, index: 0)
        encoder.setTexture(first.albedo, index: 0)
        encoder.setTexture(second.albedo, index: 1)
        encoder.setTexture(first.normal, index: 2)
        encoder.setTexture(second.normal, index: 3)
        encoder.setTexture(first.depth, index: 4)
        encoder.setTexture(second.depth, index: 5)
        encoder.setTexture(outAlbedo, index: 6)
        encoder.setTexture(outNormal, index: 7)
        encoder.setTexture(outDepth, index: 8)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        encoder.endEncoding()
    }

    /// The halves need no samples in common, and sample counts that differ by one at most.
    /// Give a `scale` when this is only a part of a picture. See `FilmStrips` for a picture in parts.
    public func denoise(_ first: FilmHalf, _ second: FilmHalf, width: Int, height: Int,
                        settings: FilmDenoiserSettings = .init(), scale: FilmScale? = nil,
                        isCancelled: () -> Bool = { false }) throws -> [SIMD4<Float>] {
        let count = width * height
        guard (1...16384).contains(width), (1...16384).contains(height),
              [first, second].allSatisfy({ $0.color.count == count && $0.albedo.count == count
                  && $0.normal.count == count && $0.depth.count == count }) else {
            throw FilmDenoiserError("Both halves need the same size, up to 16,384 pixels a side.")
        }
        try validate(settings: settings, scale: scale)

        let measured = scale ?? FilmScale(first, second)
        let firstTex = try uploadRawHalf(first, width: width, height: height)
        let secondTex = try uploadRawHalf(second, width: width, height: height)
        let result = try texture(nil, width, height, .rgba32Float, storage: .shared)

        try denoiseGPU(first: firstTex, second: secondTex, width: width, height: height,
                       settings: settings, scale: measured, output: result, isCancelled: isCancelled)

        var output = [SIMD4<Float>](repeating: .zero, count: count)
        output.withUnsafeMutableBytes {
            result.getBytes($0.baseAddress!, bytesPerRow: width * 16,
                            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        return output
    }

    /// Zero-copy GPU denoise from traced half textures directly into `output` (`.rgba32Float`).
    func denoiseGPU(first: FilmHalfTextures, second: FilmHalfTextures,
                    width: Int, height: Int,
                    settings: FilmDenoiserSettings = .init(),
                    scale: FilmScale,
                    output: any MTLTexture,
                    isCancelled: () -> Bool = { false }) throws {
        guard (1...16384).contains(width), (1...16384).contains(height) else {
            throw FilmDenoiserError("Both halves need the same size, up to 16,384 pixels a side.")
        }
        try validate(settings: settings, scale: scale)

        var uniforms = Uniforms(
            width: Int32(width), height: Int32(height),
            windowRadius: Int32(settings.windowRadius), patchRadius: Int32(settings.patchRadius),
            colorStrength: settings.colorStrength, featureStrength: settings.featureStrength,
            ridge: settings.ridge, padding: scale.gain
        )
        var scaleUniforms = ScaleUniforms(width: Int32(width), height: Int32(height),
                                          gain: scale.gain, distance: scale.distance)

        func blank(_ format: MTLPixelFormat = .rgba16Float) throws -> any MTLTexture {
            try texture(nil, width, height, format, storage: .private)
        }
        let colorA = try blank(.rgba32Float), colorB = try blank(.rgba32Float)
        let surfA = try blank(.rgba16Float), dirA = try blank(.rgba16Float)
        let surfB = try blank(.rgba16Float), dirB = try blank(.rgba16Float)
        let a = try blank(), b = try blank(), rough = try blank(), variance = try blank()
        let f0 = try blank(), f1 = try blank(), fitA = try blank(), fitB = try blank(), removed = try blank()

        let tilesX = (width + 15) / 16
        let tilesY = (height + 15) / 16
        let tileFlagBytes = max(4, tilesX * tilesY * 4)
        guard let tileFlags = device.makeBuffer(length: tileFlagBytes, options: .storageModePrivate) else {
            throw FilmDenoiserError("There is not enough memory to denoise this picture.")
        }

        let recovery = self.recovery ?? TraceRecovery()
        let tg = MTLSize(width: 16, height: 8, depth: 1)
        let fullGrid = MTLSize(width: width, height: height, depth: 1)
        let fullGroups = MTLSize(width: tilesX, height: (height + 7) / 8, depth: 1)

        func commitAndCheck(_ commands: any MTLCommandBuffer) throws {
            commands.commit()
            commands.waitUntilCompleted()
            let simulated = simulatedFailure?(commands)
            guard commands.status != .completed || simulated != nil else { return }
            let error = commands.error as NSError? ?? simulated
            let failure = TraceBatchFailure(cause: error, message: "Denoising: " + (error?.localizedDescription ?? "The command did not complete"))
            TraceBatchFailure.report(failure)
            throw failure
        }

        // Phase 1: Pack inputs + Prepare (separable 9x9 max + tile flags) + Separable Variance Smooth + Clean Features.
        try recovery.run(cancelled: isCancelled) {
            guard let commands = queue.makeCommandBuffer() else {
                throw FilmDenoiserError("The graphics chip took no more work.")
            }
            commands.label = "MacPoly.Denoise.film_prepare"

            if let blit = commands.makeBlitCommandEncoder() {
                blit.fill(buffer: tileFlags, range: 0..<tileFlagBytes, value: 0)
                blit.endEncoding()
            }

            guard let enc = commands.makeComputeCommandEncoder() else {
                throw FilmDenoiserError("The graphics chip took no more work.")
            }

            // Pack both halves on GPU
            enc.setComputePipelineState(pipelines["film_pack_inputs"]!)
            enc.setBytes(&scaleUniforms, length: MemoryLayout<ScaleUniforms>.stride, index: 0)
            enc.setTexture(first.color, index: 0)
            enc.setTexture(first.albedo, index: 1)
            enc.setTexture(first.normal, index: 2)
            enc.setTexture(first.depth, index: 3)
            enc.setTexture(colorA, index: 4)
            enc.setTexture(surfA, index: 5)
            enc.setTexture(dirA, index: 6)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            enc.setTexture(second.color, index: 0)
            enc.setTexture(second.albedo, index: 1)
            enc.setTexture(second.normal, index: 2)
            enc.setTexture(second.depth, index: 3)
            enc.setTexture(colorB, index: 4)
            enc.setTexture(surfB, index: 5)
            enc.setTexture(dirB, index: 6)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            // Prepare (using fitA temporarily as hmax, fitB temporarily as smooth_h)
            enc.setComputePipelineState(pipelines["film_prepare_hmax"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setTexture(colorA, index: 0)
            enc.setTexture(colorB, index: 1)
            enc.setTexture(fitA, index: 2)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            enc.setComputePipelineState(pipelines["film_prepare"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setBuffer(tileFlags, offset: 0, index: 2)
            enc.setTexture(colorA, index: 0)
            enc.setTexture(colorB, index: 1)
            enc.setTexture(a, index: 2)
            enc.setTexture(b, index: 3)
            enc.setTexture(rough, index: 4)
            enc.setTexture(removed, index: 5)
            enc.setTexture(fitA, index: 6)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            // Separable 7-tap Gaussian variance smoothing
            enc.setComputePipelineState(pipelines["film_smooth_variance_h"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setTexture(rough, index: 0)
            enc.setTexture(fitB, index: 1)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            enc.setComputePipelineState(pipelines["film_smooth_variance_v"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setTexture(fitB, index: 0)
            enc.setTexture(variance, index: 1)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            // Threadgroup-cached feature cleaning (MUST use dispatchThreadgroups because of threadgroup_barrier!)
            enc.setComputePipelineState(pipelines["film_clean_features"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setTexture(surfA, index: 0)
            enc.setTexture(surfB, index: 1)
            enc.setTexture(dirA, index: 2)
            enc.setTexture(dirB, index: 3)
            enc.setTexture(f0, index: 4)
            enc.setTexture(f1, index: 5)
            enc.dispatchThreadgroups(fullGroups, threadsPerThreadgroup: tg)

            enc.endEncoding()
            try commitAndCheck(commands)
        }
        recovery.progress()

        // Phase 2: Regression (fast threadgroup-cooperative separable patch path for standard R<=4, P<=2).
        let useFastRegress = settings.windowRadius <= 4 && settings.patchRadius <= 2
        let regressPipeline = pipelines[useFastRegress ? "film_regress_fast" : "film_regress"]!
        let work = TraceWork(start: width * Self.regressRows)
        var row = 0
        while row < height {
            let lines = min(height - row, max(8, work.rows(width: width, samples: 1, left: height) / 8 * 8))
            var seconds = 0.0
            try recovery.run(cancelled: isCancelled) {
                guard let commands = queue.makeCommandBuffer(),
                      let enc = commands.makeComputeCommandEncoder() else {
                    throw FilmDenoiserError("The graphics chip took no more work.")
                }
                commands.label = "MacPoly.Denoise.film_regress"
                enc.setComputePipelineState(regressPipeline)
                enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
                var start = Int32(row)
                enc.setBytes(&start, length: 4, index: 1)
                enc.setTexture(a, index: 0)
                enc.setTexture(b, index: 1)
                enc.setTexture(variance, index: 2)
                enc.setTexture(f0, index: 3)
                enc.setTexture(f1, index: 4)
                enc.setTexture(fitA, index: 5)
                enc.setTexture(fitB, index: 6)
                if useFastRegress {
                    // MUST use dispatchThreadgroups with 16x8 TG because film_regress_fast uses threadgroup_barrier!
                    let groups = MTLSize(width: tilesX, height: (lines + 7) / 8, depth: 1)
                    enc.dispatchThreadgroups(groups, threadsPerThreadgroup: tg)
                } else {
                    enc.dispatchThreads(MTLSize(width: width, height: lines, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: 8, height: 4, depth: 1))
                }
                enc.endEncoding()
                try commitAndCheck(commands)
                seconds = commands.gpuEndTime - commands.gpuStartTime
            }
            recovery.progress()
            work.measured(seconds: seconds, amount: width * lines)
            row += lines
        }

        // Phase 3: Despeckle + Tile-skipped Restore + Finish (including GPU /gain).
        try recovery.run(cancelled: isCancelled) {
            guard let commands = queue.makeCommandBuffer(),
                  let enc = commands.makeComputeCommandEncoder() else {
                throw FilmDenoiserError("The graphics chip took no more work.")
            }
            commands.label = "MacPoly.Denoise.film_finish"

            enc.setComputePipelineState(pipelines["film_despeckle"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setTexture(fitA, index: 0)
            enc.setTexture(fitB, index: 1)
            enc.setTexture(a, index: 2)
            enc.setTexture(b, index: 3)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            enc.setComputePipelineState(pipelines["film_restore"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setBuffer(tileFlags, offset: 0, index: 2)
            enc.setTexture(removed, index: 0)
            enc.setTexture(f0, index: 1)
            enc.setTexture(f1, index: 2)
            enc.setTexture(rough, index: 3)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            enc.setComputePipelineState(pipelines["film_finish"]!)
            enc.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            enc.setTexture(a, index: 0)
            enc.setTexture(b, index: 1)
            enc.setTexture(f0, index: 2)
            enc.setTexture(f1, index: 3)
            enc.setTexture(rough, index: 4)
            enc.setTexture(output, index: 5)
            enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)

            enc.endEncoding()
            try commitAndCheck(commands)
        }
        recovery.progress()
    }

    private func validate(settings: FilmDenoiserSettings, scale: FilmScale?) throws {
        guard (0...16).contains(settings.windowRadius), (0...4).contains(settings.patchRadius),
              settings.colorStrength > 0, settings.featureStrength >= 0, settings.ridge > 0,
              scale.map({ $0.gain > 0 && $0.gain.isFinite && $0.distance > 0 && $0.distance.isFinite }) ?? true else {
            throw FilmDenoiserError("Denoiser settings are out of range.")
        }
    }

    func uploadRawHalf(_ half: FilmHalf, width: Int, height: Int) throws -> FilmHalfTextures {
        let color = try texture(half.color, width, height, .rgba32Float, storage: .shared)
        let albedo = try texture(half.albedo, width, height, .rgba32Float, storage: .shared)
        let normal = try texture(half.normal, width, height, .rgba32Float, storage: .shared)
        let depth = try floatTexture(half.depth, width, height)
        return FilmHalfTextures(color: color, albedo: albedo, normal: normal, depth: depth)
    }

    private func floatTexture(_ values: [Float], _ width: Int, _ height: Int) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw FilmDenoiserError("There is not enough memory to denoise this picture.")
        }
        values.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: width * 4)
        }
        return texture
    }

    private func texture(_ values: [SIMD4<Float>]?, _ width: Int, _ height: Int,
                         _ format: MTLPixelFormat = .rgba32Float,
                         storage: MTLStorageMode = .shared) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = values == nil ? [.shaderRead, .shaderWrite] : [.shaderRead]
        descriptor.storageMode = storage
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw FilmDenoiserError("There is not enough memory to denoise this picture.")
        }
        values?.withUnsafeBytes {
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                            withBytes: $0.baseAddress!, bytesPerRow: width * 16)
        }
        return texture
    }
}
