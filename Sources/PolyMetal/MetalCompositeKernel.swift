import Foundation
import Metal
import os
import PolyCore
import simd

public struct CompositeGPUStatistics: Sendable, Equatable {
    public fileprivate(set) var operations = 0
    public fileprivate(set) var dispatches = 0
    public fileprivate(set) var fallbacks = 0
    public fileprivate(set) var pixels = 0
    public fileprivate(set) var maximumResidentBytes = 0
    public fileprivate(set) var milliseconds = 0.0
}

/// Dispatches scene-linear tiles on a shared Metal queue. Only completed,
/// CPU-readable tiles cross the graph boundary. Unsupported operations return nil
/// for the reference evaluator. Device and validation failures remain explicit.
public final class MetalCompositeKernel: CompositeKernel, @unchecked Sendable {
    private let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLComputePipelineState
    private let broker: ResourceBroker
    /// Compiled when a graph first uses one of the newer effects.
    private let effects = OSAllocatedUnfairLock<CompositeEffectsMetal?>(uncheckedState: nil)
    private let counters = OSAllocatedUnfairLock(initialState: CompositeGPUStatistics())
    public var statistics: CompositeGPUStatistics { counters.withLock { $0 } }

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(),
                resourceBroker: ResourceBroker = .shared) throws {
        guard let device, let queue = device.makeCommandQueue() else {
            throw CompositeError("Metal compositor requires a device and command queue.")
        }
        let options = MTLCompileOptions()
        options.languageVersion = .version2_4
        options.mathMode = .safe
        let library = try device.makeLibrary(source: CompositeMetalSource.kernel, options: options)
        guard let function = library.makeFunction(name: "composite_tile") else {
            throw CompositeError("Missing Metal compositor kernel.")
        }
        self.device = device
        self.queue = queue
        self.pipeline = try device.makeComputePipelineState(function: function)
        self.broker = resourceBroker
    }

    // Explicit UInt32/Float lanes mirror the twelve 16-byte fields in MSL.
    private struct Parameters {
        var output = SIMD4<Int32>.zero
        var canvas = SIMD4<Int32>.zero
        var windows0 = SIMD4<Int32>.zero
        var windows1 = SIMD4<Int32>.zero
        var windows2 = SIMD4<Int32>.zero
        var windows3 = SIMD4<Int32>.zero
        var offsets = SIMD4<UInt32>.zero
        var mode = SIMD4<UInt32>.zero
        var a = SIMD4<Float>.zero
        var b = SIMD4<Float>.zero
        var c = SIMD4<Float>.zero
        var d = SIMD4<Float>.zero

        init?(_ operation: CompositeOperation, frame: Int) throws {
            switch operation {
            case .solid(let color):
                mode.x = 1
                a = color
            case .ellipse(let center, let radii, let feather, let velocity):
                guard radii.x > 0, radii.y > 0 else { throw CompositeError("Ellipse needs positive radii.") }
                mode.x = 2
                let location = center + velocity * Float(frame)
                a = [location.x, location.y, radii.x, radii.y]
                b.w = feather
            case .alpha: mode.x = 3
            case .matte(let id): mode.x = 4; mode.y = id
            case .mask: mode.x = 5
            case .invert: mode.x = 6
            case .over: mode.x = 7
            case .depthCombine: mode.x = 8
            case .mix(let factor): mode.x = 9; a.x = factor
            case .exposure(let stops): mode.x = 10; a.x = exp2f(stops)
            case .grade(let gain, let offset, let saturation):
                mode.x = 11
                a = SIMD4(gain, saturation)
                b = SIMD4(offset, 0)
            case .unpremultiply: mode.x = 12
            case .premultiply: mode.x = 13
            case .straightGrade(let gain, let offset):
                mode.x = 14
                a = SIMD4(gain, 0)
                b = SIMD4(offset, 0)
            case .blur(let radius, let edge):
                guard (0...256).contains(radius) else { throw CompositeError("Invalid blur radius.") }
                mode = [15, UInt32(radius), edge == .clamp ? 1 : 0, 0]
            case .key(let color, let tolerance, let softness):
                mode.x = 16
                a = SIMD4(color, tolerance)
                b.x = softness
            case .despill(let strength):
                mode.x = 17
                a.x = strength
            case .glare(let radius, let threshold, let intensity):
                guard (0...256).contains(radius) else { throw CompositeError("Invalid glare radius.") }
                mode = [18, UInt32(radius), 1, 0]
                a = [threshold, intensity, 0, 0]
            case .defocus(let focus, let aperture, let radius):
                guard (0...32).contains(radius), aperture >= 0 else { throw CompositeError("Invalid defocus settings.") }
                mode = [19, UInt32(radius), 0, 0]
                a = [focus, aperture, 0, 0]
            case .vectorBlur(let samples, let shutter, let radius):
                guard (1...128).contains(samples), (0...256).contains(radius) else { throw CompositeError("Invalid motion blur settings.") }
                mode = [20, UInt32(radius), UInt32(samples), 0]
                a.x = shutter
            case .transform(let translation, let rotation, let scale, let edge):
                guard abs(scale) >= 0.0001 else { throw CompositeError("Invalid transform scale.") }
                mode = [21, 0, edge == .clamp ? 1 : 0, 0]
                a = [translation.x, translation.y, cosf(rotation), sinf(rotation)]
                b.x = scale
            case .track(let origin, let velocity):
                mode.x = 22
                let move = origin + velocity * Float(frame)
                a = [move.x, move.y, 0, 0]
            case .distortion(let radial):
                mode.x = 23
                a.x = radial
            case .crypto(let name):
                var bits = FilmMatteManifest.identifier(name)
                let exponent = (bits >> 23) & 255
                if exponent == 0 || exponent == 255 { bits ^= 1 << 23 }
                mode = [24, bits, 0, 0]
            case .denoise(let radius, let strength, let guidance):
                try operation.validate()
                // Zero disables a guide. Otherwise the lane addresses its input slot.
                mode = [25, UInt32(radius), guidance.usesAlbedo ? 1 : 0,
                        guidance.usesNormal ? (guidance.usesAlbedo ? 2 : 1) : 0]
                a.x = strength
                a.y = guidance == .suppressOutliers ? 1 : 0
            case .input, .group, .toDisplay8, .fromDisplay8, .legacyGrade, .effect: return nil
            }
            guard (0..<4).allSatisfy({ a[$0].isFinite && b[$0].isFinite && c[$0].isFinite && d[$0].isFinite }) else {
                throw CompositeError("Non-finite Metal compositor settings.")
            }
        }
    }

    public func process(operation: CompositeOperation, inputs: [CompositeTile], region: FilmRegion,
                        canvas: CompositeCanvas, frame: Int) throws -> [SIMD4<Float>]? {
        if case .effect(let effect) = operation {
            try operation.validate()
            guard !Task.isCancelled else { throw CancellationError() }
            let started = ProcessInfo.processInfo.systemUptime
            let made = try autoreleasepool { try readyEffects().render(effect, inputs: inputs, region: region, canvas: canvas, frame: frame) }
            counters.withLock {
                $0.operations += 1
                $0.dispatches += made.dispatches
                $0.pixels += made.pixels.count
                $0.maximumResidentBytes = max($0.maximumResidentBytes, made.bytes)
                $0.milliseconds += (ProcessInfo.processInfo.systemUptime - started) * 1000
            }
            return made.pixels
        }
        guard let params = try Parameters(operation, frame: frame) else {
            counters.withLock { $0.fallbacks += 1 }
            return nil
        }
        guard (1...16384).contains(canvas.width), (1...16384).contains(canvas.height),
              (0.01...100).contains(canvas.pixelAspect),
              region.fits(canvas.width,canvas.height), inputs.count == operation.ports.count, inputs.count <= 4 else {
            throw CompositeError("Unexpected Metal compositor region or input count.")
        }
        let halo = operation.requiresFullFrame ? max(canvas.width, canvas.height) : operation.halo
        let support = FilmRegion(x: max(0,region.x - halo), y: max(0,region.y - halo),
            width: min(canvas.width, region.x + region.width + halo) - max(0, region.x - halo),
            height: min(canvas.height, region.y + region.height + halo) - max(0, region.y - halo))
        for (index,input) in inputs.enumerated() {
            let needed = index == 0 || params.mode.x == 25 ? support : region
            let r = input.region
            guard r.fits(canvas.width,canvas.height), input.pixels.count == r.width * r.height,
                  r.x <= needed.x, r.y <= needed.y,
                  r.x + r.width >= needed.x + needed.width, r.y + r.height >= needed.y + needed.height else {
                throw CompositeError("A compositor input is truncated or lacks its required halo.")
            }
        }
        guard !Task.isCancelled else { throw CancellationError() }
        return try autoreleasepool {
            try processTile(params, inputs: inputs, region: region, support: support, canvas: canvas)
        }
    }

    private func readyEffects() throws -> CompositeEffectsMetal {
        try effects.withLockUnchecked { ready in
            if let ready { return ready }
            let made = try CompositeEffectsMetal(device: device, queue: queue, broker: broker)
            ready = made
            return made
        }
    }

    private func processTile(_ parameters: Parameters, inputs: [CompositeTile], region: FilmRegion,
                             support: FilmRegion, canvas: CompositeCanvas) throws -> [SIMD4<Float>] {
        let started = ProcessInfo.processInfo.systemUptime
        let pixels = region.width * region.height
        let separable = parameters.mode.x == 15 || parameters.mode.x == 18
        let temporary = FilmRegion(x: region.x, y: support.y, width: region.width, height: support.height)
        let scratch = separable ? temporary.width * temporary.height : 0
        let inputCount = max(1,inputs.reduce(0) { $0 + $1.pixels.count })
        let stride = MemoryLayout<SIMD4<Float>>.stride
        let maximum = min(Int(UInt32.max), device.maxBufferLength / stride)
        guard max(pixels,inputCount,scratch) <= maximum else {
            throw CompositeError("Compositor buffer too large. Reduce the tile dimensions.")
        }
        let bytes = (pixels + inputCount + scratch) * stride
        let lease = try broker.acquire(.init(cpuScratchBytes: pixels * stride, gpuResidencyBytes: bytes))
        defer { lease.release() }
        guard let source = device.makeBuffer(length: inputCount * stride, options: .storageModeShared),
              let destination = device.makeBuffer(length: pixels * stride, options: .storageModeShared),
              var command = queue.makeCommandBuffer() else { throw CompositeError("Unable to allocate compositor tile.") }
        let intermediate = separable ? device.makeBuffer(length: scratch * stride, options: .storageModePrivate) : nil
        if separable && intermediate == nil { throw CompositeError("Unable to allocate separable blur scratch.") }
        command.label = "MacPoly.Composite"
        func window(_ r: FilmRegion) -> SIMD4<Int32> {
            [Int32(r.x), Int32(r.y), Int32(r.width), Int32(r.height)]
        }
        var params = parameters
        params.canvas = [Int32(canvas.width), Int32(canvas.height), 0, 0]
        params.d.w = Float(canvas.pixelAspect)
        var offset = 0
        for (i,input) in inputs.enumerated() {
            switch i {
            case 0: params.windows0 = window(input.region)
            case 1: params.windows1 = window(input.region)
            case 2: params.windows2 = window(input.region)
            default: params.windows3 = window(input.region)
            }
            params.offsets[i] = UInt32(offset)
            input.pixels.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress { source.contents().advanced(by: offset * stride).copyMemory(from: base, byteCount: bytes.count) }
            }
            offset += input.pixels.count
        }

        func finish() throws {
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else {
                throw CompositeError(command.error?.localizedDescription ?? "Metal compositor command failed.")
            }
            guard !Task.isCancelled else { throw CancellationError() }
        }
        func encode(_ from: any MTLBuffer, _ to: any MTLBuffer, _ region: FilmRegion, first row: Int = 0) throws {
            guard let encoder = command.makeComputeCommandEncoder() else { throw CompositeError("Cannot encode compositor tile.") }
            defer { encoder.endEncoding() }
            params.output = window(region)
            encoder.setComputePipelineState(pipeline)
            encoder.setBytes(&params, length: MemoryLayout<Parameters>.stride, index: 0)
            encoder.setBuffer(from, offset: 0, index: 1)
            encoder.setBuffer(to, offset: row * region.width * stride, index: 2)
            encoder.setBuffer(source, offset: 0, index: 3)
            let width = pipeline.threadExecutionWidth
            let height = max(1,min(8,pipeline.maxTotalThreadsPerThreadgroup / width))
            encoder.dispatchThreadgroups(MTLSize(width: (region.width + width - 1) / width,
                height: (region.height + height - 1) / height, depth: 1),
                threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
        }
        // Work goes out in portions, so that a wide filter never holds the graphics processor for long.
        var begun = false
        func portions(_ from: any MTLBuffer, _ to: any MTLBuffer, _ area: FilmRegion) throws {
            let side = Int(parameters.mode.y) * 2 + 1
            // One step of the denoiser or of the motion blur costs as much as several plain reads.
            let reads = switch parameters.mode.x {
            case 15, 18: side
            case 19: side * side
            case 20: Int(parameters.mode.z) * 4
            case 25: side * side * 8
            default: 1
            }
            let rows = max(8, min(area.height, 200_000_000 / (area.width * reads)))
            for row in Swift.stride(from: 0, to: area.height, by: rows) {
                if begun {
                    try finish()
                    guard let next = queue.makeCommandBuffer() else { throw CompositeError("Unable to start the compositor.") }
                    command = next
                    command.label = "MacPoly.Composite"
                }
                begun = true
                try encode(from, to, FilmRegion(x: area.x, y: area.y + row, width: area.width, height: min(rows, area.height - row)), first: row)
            }
        }
        if let intermediate {
            try portions(source, intermediate, temporary)
            params.windows1 = params.windows0
            params.windows0 = window(temporary)
            params.mode.w = 1
            try portions(intermediate, destination, region)
        } else {
            try portions(source, destination, region)
        }
        try finish()
        let ptr = destination.contents().assumingMemoryBound(to: SIMD4<Float>.self)
        let result = Array(UnsafeBufferPointer(start: ptr, count: pixels))
        let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
        counters.withLock {
            $0.operations += 1
            $0.dispatches += separable ? 2 : 1
            $0.pixels += pixels
            $0.maximumResidentBytes = max($0.maximumResidentBytes,bytes)
            $0.milliseconds += elapsed
        }
        return result
    }
}
