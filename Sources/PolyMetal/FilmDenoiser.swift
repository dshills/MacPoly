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
        let step = max(1, a.count / 16384)
        var sum: Float = 0, count: Float = 0
        for i in stride(from: 0, to: a.count, by: step) {
            let value = simd_dot(a[i] + b[i], [0.1063, 0.3576, 0.0361, 0])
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
        var steps = [String: any MTLComputePipelineState]()
        for name in ["film_prepare", "film_smooth_variance", "film_clean_features", "film_regress",
                     "film_despeckle", "film_restore", "film_finish"] {
            guard let function = library.makeFunction(name: name) else {
                throw FilmDenoiserError("The denoiser has no \(name) step.")
            }
            steps[name] = try device.makeComputePipelineState(function: function)
        }
        self.steps = steps
    }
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

    /// Rows per command buffer. Short buffers keep the screen responsive.
    private static let rows = 32
    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipelines: [String: any MTLComputePipelineState]
    /// The attempts of the picture this belongs to. Without one, each call counts its own.
    private let recovery: TraceRecovery?
    private let simulatedFailure: ((any MTLCommandBuffer) -> NSError?)?

    public convenience init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) throws {
        try self.init(device: device, recovery: nil)
    }

    init(device: (any MTLDevice)?, recovery: TraceRecovery?, simulatedFailure: ((any MTLCommandBuffer) -> NSError?)? = nil) throws {
        guard let device, let queue = device.makeCommandQueue() else {
            throw FilmDenoiserError("Denoising needs a graphics device.")
        }
        self.device = device
        self.queue = queue
        self.pipelines = try SharedShaders.film(device: device).steps
        self.recovery = recovery
        self.simulatedFailure = simulatedFailure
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
        guard (0...16).contains(settings.windowRadius), (0...4).contains(settings.patchRadius),
              settings.colorStrength > 0, settings.featureStrength >= 0, settings.ridge > 0,
              scale.map({ $0.gain > 0 && $0.gain.isFinite && $0.distance > 0 && $0.distance.isFinite }) ?? true else {
            throw FilmDenoiserError("Denoiser settings are out of range.")
        }
        var uniforms = Uniforms(width: Int32(width), height: Int32(height),
            windowRadius: Int32(settings.windowRadius), patchRadius: Int32(settings.patchRadius),
            colorStrength: settings.colorStrength, featureStrength: settings.featureStrength, ridge: settings.ridge)

        // Work at one brightness, so a dim room and a bright beach are treated alike.
        let measured = scale ?? FilmScale(first, second)
        let gain = measured.gain
        let lift = SIMD4<Float>(gain, gain, gain, 1)
        let colors = try [first, second].map { half in
            try texture(half.color.map {
                $0.x.isFinite && $0.y.isFinite && $0.z.isFinite ? $0 * lift : [0, 0, 0, $0.w]
            }, width, height)
        }
        let surfaces = try [first, second].map { half in
            try (texture(Self.surface(half, measured.distance), width, height), texture(Self.direction(half), width, height))
        }
        func blank() throws -> any MTLTexture { try texture(nil, width, height, .rgba16Float) }
        let a = try blank(), b = try blank(), rough = try blank(), variance = try blank()
        let f0 = try blank(), f1 = try blank(), fitA = try blank(), fitB = try blank(), removed = try blank()
        let result = try texture(nil, width, height)

        let recovery = recovery ?? TraceRecovery()
        func run(_ name: String, _ textures: [any MTLTexture], strips: Bool = false) throws {
            let pipeline = pipelines[name]!
            var row = 0
            while row < height {
                let lines = strips ? min(Self.rows, height - row) : height
                // No step writes to what it reads, so one that a graphics reset took can simply run again.
                try recovery.run(cancelled: isCancelled) { try step(name, pipeline, textures, row, lines) }
                recovery.progress()
                row += lines
            }
        }
        func step(_ name: String, _ pipeline: any MTLComputePipelineState, _ textures: [any MTLTexture], _ row: Int, _ lines: Int) throws {
            guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
                throw FilmDenoiserError("The graphics chip took no more work.")
            }
            commands.label = "MacPoly.Denoise." + name
            encoder.setComputePipelineState(pipeline)
            encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            var start = Int32(row)
            encoder.setBytes(&start, length: 4, index: 1)
            for (index, texture) in textures.enumerated() { encoder.setTexture(texture, index: index) }
            encoder.dispatchThreads(MTLSize(width: width, height: lines, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 8, height: 4, depth: 1))
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            let simulated = simulatedFailure?(commands)
            guard commands.status != .completed || simulated != nil else { return }
            let error = commands.error as NSError? ?? simulated
            let failure = TraceBatchFailure(cause: error, message: "Denoising: " + (error?.localizedDescription ?? "The command did not complete"))
            TraceBatchFailure.report(failure)
            throw failure
        }
        try run("film_prepare", [colors[0], colors[1], a, b, rough, removed])
        try run("film_smooth_variance", [rough, variance])
        try run("film_clean_features", [surfaces[0].0, surfaces[1].0, surfaces[0].1, surfaces[1].1, f0, f1])
        try run("film_regress", [a, b, variance, f0, f1, fitA, fitB], strips: true)
        try run("film_despeckle", [fitA, fitB, a, b])
        try run("film_restore", [removed, f0, f1, rough])
        try run("film_finish", [a, b, f0, f1, rough, result])

        var output = [SIMD4<Float>](repeating: .zero, count: count)
        output.withUnsafeMutableBytes {
            result.getBytes($0.baseAddress!, bytesPerRow: width * 16,
                            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        }
        let restore = SIMD4<Float>(1 / gain, 1 / gain, 1 / gain, 1)
        for i in output.indices { output[i] *= restore }
        return output
    }

    private static func surface(_ half: FilmHalf, _ scale: Float) -> [SIMD4<Float>] {
        half.albedo.indices.map { i in
            let depth = half.depth[i]
            let color = half.albedo[i]
            return [color.x, color.y, color.z, depth > 0 && depth.isFinite ? scale / (scale + depth) : 0]
        }
    }

    private static func direction(_ half: FilmHalf) -> [SIMD4<Float>] {
        half.normal.map { n in
            let v = SIMD3(n.x, n.y, n.z)
            // The length tells how much of the pixel is covered.
            return SIMD4(v * 0.5, min(1, simd_length(v)))
        }
    }

    private func texture(_ values: [SIMD4<Float>]?, _ width: Int, _ height: Int,
                         _ format: MTLPixelFormat = .rgba32Float) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width,
                                                                  height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .shared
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
