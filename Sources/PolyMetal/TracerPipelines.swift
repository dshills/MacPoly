import Foundation
import Metal
import os

/// The kernel that traces a picture's rows, and the versions with more work that only some scenes need.
final class TracingKernel: @unchecked Sendable {
    struct Needs: OptionSet, Hashable, Sendable {
        let rawValue: Int
        /// Surfaces lie in the same place.
        static let settlingTies = Needs(rawValue: 1 << 0)
        /// Lights have a size, an outline or a pattern, or there are many.
        static let shapedLights = Needs(rawValue: 1 << 1)
        /// The picture records its light groups. Only together with `shapedLights`.
        static let lightGroups = Needs(rawValue: 1 << 2)
        /// At least one material uses a procedural surface pattern.
        static let patterns = Needs(rawValue: 1 << 3)
        /// At least one material uses real-world tiled surface relief.
        static let realSize = Needs(rawValue: 1 << 4)
        /// At least one material uses the anime / drawn look.
        static let drawn = Needs(rawValue: 1 << 5)
        /// Transport / shader AOV planes are being recorded.
        static let passes = Needs(rawValue: 1 << 6)
        /// Scene has alpha-masked, alpha-blended, or legacy stained-glass shadow surfaces.
        static let alphaShadow = Needs(rawValue: 1 << 7)
        /// Scene uses clearcoat, transmission, sheen, iridescence, subsurface, dispersion, anisotropy, or portals.
        static let extendedBSDF = Needs(rawValue: 1 << 8)
        /// Scene uses fog, night stars, motion blur shutter, panoramic/stereo camera, or thin-lens DoF.
        static let envEffects = Needs(rawValue: 1 << 9)
        /// Primary visibility audit is active.
        static let audit = Needs(rawValue: 1 << 10)
        /// Verification dispatches only. Transport and masks use the standard kernel.
        static let replay = Needs(rawValue: 1 << 13)
        /// Parts of the sky are far brighter than the rest.
        static let aimedSky = Needs(rawValue: 1 << 11)
        /// Rain makes the ground wet.
        static let wetGround = Needs(rawValue: 1 << 12)
        /// Only display color and visibility are needed before adaptive sampling.
        static let beautyOnly = Needs(rawValue: 1 << 14)
    }

    let plain: any MTLComputePipelineState
    private let library: any MTLLibrary
    private let others = OSAllocatedUnfairLock<[Needs: any MTLComputePipelineState]>(uncheckedState: [:])

    init(library: any MTLLibrary) throws {
        self.library = library
        plain = try Self.make(in: library, for: [])
    }

    /// Compiled when the first scene that needs it is rendered.
    func pipeline(for needs: Needs) throws -> any MTLComputePipelineState {
        if needs.isEmpty { return plain }
        return try others.withLockUnchecked { ready in
            if let known = ready[needs] { return known }
            let made = try Self.make(in: library, for: needs)
            ready[needs] = made
            return made
        }
    }

    private static func make(in library: any MTLLibrary, for needs: Needs) throws -> any MTLComputePipelineState {
        var settlingTies = needs.contains(.settlingTies)
        var shapedLights = needs.contains(.shapedLights)
        var lightGroups = needs.contains(.lightGroups)
        var patterns = needs.contains(.patterns)
        var realSize = needs.contains(.realSize)
        var drawn = needs.contains(.drawn)
        var passes = needs.contains(.passes)
        var alphaShadow = needs.contains(.alphaShadow)
        var extendedBSDF = needs.contains(.extendedBSDF)
        var envEffects = needs.contains(.envEffects)
        var audit = needs.contains(.audit)
        var replay = needs.contains(.replay)
        var aimedSky = needs.contains(.aimedSky), wetGround = needs.contains(.wetGround)
        let constants = MTLFunctionConstantValues()
        constants.setConstantValue(&settlingTies, type: .bool, index: 0)
        constants.setConstantValue(&shapedLights, type: .bool, index: 1)
        constants.setConstantValue(&lightGroups, type: .bool, index: 2)
        constants.setConstantValue(&aimedSky, type: .bool, index: 3)
        constants.setConstantValue(&realSize, type: .bool, index: 4)
        constants.setConstantValue(&drawn, type: .bool, index: 5)
        constants.setConstantValue(&passes, type: .bool, index: 6)
        constants.setConstantValue(&alphaShadow, type: .bool, index: 7)
        constants.setConstantValue(&extendedBSDF, type: .bool, index: 8)
        constants.setConstantValue(&envEffects, type: .bool, index: 9)
        constants.setConstantValue(&audit, type: .bool, index: 10)
        constants.setConstantValue(&replay, type: .bool, index: 21)
        var beautyOnly = needs.contains(.beautyOnly)
        constants.setConstantValue(&beautyOnly, type: .bool, index: 22)
        constants.setConstantValue(&patterns, type: .bool, index: 20)
        constants.setConstantValue(&wetGround, type: .bool, index: 12)
        guard let function = try? library.makeFunction(name: "pathtrace_rows_kernel", constantValues: constants) else {
            throw PolyMetalError.shaderFunctionNotFound("pathtrace_rows_kernel")
        }
        do {
            return try library.device.makeComputePipelineState(function: function)
        } catch {
            throw PolyMetalError.pipelineCreationFailed("PathTracer compute pipeline: \(error.localizedDescription)")
        }
    }
}

/// Compiled wavefront path-tracing pipelines, specialized per active feature set.
final class WavefrontPipelines: @unchecked Sendable {
    let initStrip: any MTLComputePipelineState
    let prepTies: any MTLComputePipelineState
    let prepNext: any MTLComputePipelineState
    let scatter: any MTLComputePipelineState
    let accumulate: any MTLComputePipelineState

    private let library: any MTLLibrary
    private let bounce0Cache = OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>(uncheckedState: [:])
    private let intersectCache = OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>(uncheckedState: [:])
    private let settleTiesCache = OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>(uncheckedState: [:])
    private let shadeCache = OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>(uncheckedState: [:])
    private let shadowCache = OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>(uncheckedState: [:])

    init?(library: any MTLLibrary) throws {
        guard let fInit = library.makeFunction(name: "wf_init_strip"),
              let fPrepTies = library.makeFunction(name: "wf_prep_ties"),
              let fPrepNext = library.makeFunction(name: "wf_prep_next"),
              let fScatter = library.makeFunction(name: "wf_scatter"),
              let fAccum = library.makeFunction(name: "wf_accumulate") else {
            return nil
        }
        self.library = library
        let dev = library.device
        let pInit = PendingComputePipeline(dev, fInit, label: "Wavefront wf_init_strip")
        let pPrepTies = PendingComputePipeline(dev, fPrepTies, label: "Wavefront wf_prep_ties")
        let pPrepNext = PendingComputePipeline(dev, fPrepNext, label: "Wavefront wf_prep_next")
        let pScatter = PendingComputePipeline(dev, fScatter, label: "Wavefront wf_scatter")
        let pAccum = PendingComputePipeline(dev, fAccum, label: "Wavefront wf_accumulate")
        initStrip = try pInit.value()
        prepTies = try pPrepTies.value()
        prepNext = try pPrepNext.value()
        scatter = try pScatter.value()
        accumulate = try pAccum.value()
    }

    /// Compiles all uncached specialized wavefront kernels for `needs` concurrently.
    func specialized(for needs: TracingKernel.Needs) throws -> (
        bounce0: any MTLComputePipelineState,
        intersect: any MTLComputePipelineState,
        settleTies: any MTLComputePipelineState,
        shade: any MTLComputePipelineState,
        shadow: any MTLComputePipelineState
    ) {
        let kB0 = needs.intersection([.settlingTies, .shapedLights, .patterns, .alphaShadow, .extendedBSDF, .envEffects, .aimedSky])
        let kInt = needs.intersection([.settlingTies, .alphaShadow])
        let kTie = needs.intersection([.alphaShadow])
        let kShade = needs.intersection([.shapedLights, .patterns, .extendedBSDF, .envEffects, .aimedSky])
        let kShad = needs.intersection([.settlingTies, .alphaShadow, .patterns])

        func start(_ name: String, _ key: TracingKernel.Needs, _ cache: OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>) throws -> ((any MTLComputePipelineState)?, PendingComputePipeline?) {
            if let known = cache.withLockUnchecked({ $0[key] }) { return (known, nil) }
            let constants = Self.functionConstants(for: key)
            guard let fn = try? library.makeFunction(name: name, constantValues: constants) else {
                throw PolyMetalError.shaderFunctionNotFound(name)
            }
            return (nil, PendingComputePipeline(library.device, fn, label: "Wavefront \(name)"))
        }

        let rB0 = try start("wf_bounce0", kB0, bounce0Cache)
        let rInt = try start("wf_intersect", kInt, intersectCache)
        // A shared edge can tie even in scenes without overlapping surfaces.
        let rTie = try start("wf_settle_ties", kTie, settleTiesCache)
        let rShade = try start("wf_shade", kShade, shadeCache)
        let rShad = try start("wf_shadow", kShad, shadowCache)

        func finish(_ res: ((any MTLComputePipelineState)?, PendingComputePipeline?), _ key: TracingKernel.Needs, _ cache: OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>) throws -> any MTLComputePipelineState {
            if let existing = res.0 { return existing }
            let made = try res.1!.value()
            cache.withLockUnchecked { if $0[key] == nil { $0[key] = made } }
            return made
        }

        let b0 = try finish(rB0, kB0, bounce0Cache)
        let inter = try finish(rInt, kInt, intersectCache)
        let tie = try finish(rTie, kTie, settleTiesCache)
        let sh = try finish(rShade, kShade, shadeCache)
        let shd = try finish(rShad, kShad, shadowCache)
        return (b0, inter, tie, sh, shd)
    }

    func bounce0(for needs: TracingKernel.Needs) throws -> any MTLComputePipelineState {
        let key = needs.intersection([.settlingTies, .shapedLights, .patterns, .alphaShadow, .extendedBSDF, .envEffects, .aimedSky])
        return try lookup(name: "wf_bounce0", key: key, cache: bounce0Cache)
    }

    func intersect(for needs: TracingKernel.Needs) throws -> any MTLComputePipelineState {
        let key = needs.intersection([.settlingTies, .alphaShadow])
        return try lookup(name: "wf_intersect", key: key, cache: intersectCache)
    }

    func settleTies(for needs: TracingKernel.Needs) throws -> any MTLComputePipelineState {
        let key = needs.intersection([.alphaShadow])
        return try lookup(name: "wf_settle_ties", key: key, cache: settleTiesCache)
    }

    func shade(for needs: TracingKernel.Needs) throws -> any MTLComputePipelineState {
        let key = needs.intersection([.shapedLights, .patterns, .extendedBSDF, .envEffects, .aimedSky])
        return try lookup(name: "wf_shade", key: key, cache: shadeCache)
    }

    func shadow(for needs: TracingKernel.Needs) throws -> any MTLComputePipelineState {
        let key = needs.intersection([.settlingTies, .alphaShadow, .patterns])
        return try lookup(name: "wf_shadow", key: key, cache: shadowCache)
    }

    private func lookup(
        name: String,
        key: TracingKernel.Needs,
        cache: OSAllocatedUnfairLock<[TracingKernel.Needs: any MTLComputePipelineState]>
    ) throws -> any MTLComputePipelineState {
        try cache.withLockUnchecked { ready in
            if let known = ready[key] { return known }
            let constants = Self.functionConstants(for: key)
            guard let fn = try? library.makeFunction(name: name, constantValues: constants) else {
                throw PolyMetalError.shaderFunctionNotFound(name)
            }
            let pso: any MTLComputePipelineState
            do {
                pso = try library.device.makeComputePipelineState(function: fn)
            } catch {
                throw PolyMetalError.pipelineCreationFailed("Wavefront \(name): \(error.localizedDescription)")
            }
            ready[key] = pso
            return pso
        }
    }

    private static func functionConstants(for needs: TracingKernel.Needs) -> MTLFunctionConstantValues {
        var settlingTies = needs.contains(.settlingTies)
        var shapedLights = needs.contains(.shapedLights)
        var lightGroups = needs.contains(.lightGroups)
        var patterns = needs.contains(.patterns)
        var realSize = needs.contains(.realSize)
        var drawn = needs.contains(.drawn)
        var passes = needs.contains(.passes)
        var alphaShadow = needs.contains(.alphaShadow)
        var extendedBSDF = needs.contains(.extendedBSDF)
        var envEffects = needs.contains(.envEffects)
        var audit = needs.contains(.audit)
        var aimedSky = needs.contains(.aimedSky)
        let constants = MTLFunctionConstantValues()
        constants.setConstantValue(&settlingTies, type: .bool, index: 0)
        constants.setConstantValue(&shapedLights, type: .bool, index: 1)
        constants.setConstantValue(&lightGroups, type: .bool, index: 2)
        constants.setConstantValue(&aimedSky, type: .bool, index: 3)
        constants.setConstantValue(&realSize, type: .bool, index: 4)
        constants.setConstantValue(&drawn, type: .bool, index: 5)
        constants.setConstantValue(&passes, type: .bool, index: 6)
        constants.setConstantValue(&alphaShadow, type: .bool, index: 7)
        constants.setConstantValue(&extendedBSDF, type: .bool, index: 8)
        constants.setConstantValue(&envEffects, type: .bool, index: 9)
        constants.setConstantValue(&audit, type: .bool, index: 10)
        constants.setConstantValue(&patterns, type: .bool, index: 20)
        return constants
    }
}

/// The path tracer's compiled kernels. They hold no scene data, so any number of tracers can share them.
final class TracerPipelines: @unchecked Sendable {
    let rows: TracingKernel
    let wavefront: WavefrontPipelines?
    let denoise: any MTLComputePipelineState
    let resolve: any MTLComputePipelineState
    let depthProject: any MTLRenderPipelineState
    let depthAlwaysWrite: any MTLDepthStencilState

    /// A supplied library replaces the bundled source, which lets tests inject a changed kernel.
    init(device: any MTLDevice, library supplied: (any MTLLibrary)?) throws {
        // Compile MSL 3.1 path tracer shader library at runtime
        let library = try supplied ?? Self.compileLibrary(device: device)

        rows = try TracingKernel(library: library)
        wavefront = try WavefrontPipelines(library: library)
        guard let denoiseFn = library.makeFunction(name: "atrous_denoise_kernel") else {
            throw PolyMetalError.shaderFunctionNotFound("atrous_denoise_kernel")
        }
        guard let resolveFn = library.makeFunction(name: "pathtrace_resolve_srgb_kernel") else {
            throw PolyMetalError.shaderFunctionNotFound("pathtrace_resolve_srgb_kernel")
        }
        guard let depthVFn = library.makeFunction(name: "pathtrace_depth_vertex") else {
            throw PolyMetalError.shaderFunctionNotFound("pathtrace_depth_vertex")
        }
        guard let depthFFn = library.makeFunction(name: "pathtrace_depth_fragment") else {
            throw PolyMetalError.shaderFunctionNotFound("pathtrace_depth_fragment")
        }

        do {
            denoise = try device.makeComputePipelineState(function: denoiseFn)
            resolve = try device.makeComputePipelineState(function: resolveFn)
        } catch {
            throw PolyMetalError.pipelineCreationFailed("PathTracer compute pipeline: \(error.localizedDescription)")
        }

        let depthPipeDesc = MTLRenderPipelineDescriptor()
        depthPipeDesc.label = "MacPoly.PathTracer.DepthProject"
        depthPipeDesc.vertexFunction = depthVFn
        depthPipeDesc.fragmentFunction = depthFFn
        depthPipeDesc.depthAttachmentPixelFormat = .depth32Float
        do {
            depthProject = try device.makeRenderPipelineState(descriptor: depthPipeDesc)
        } catch {
            throw PolyMetalError.pipelineCreationFailed("PathTracer depth projection pipeline: \(error.localizedDescription)")
        }

        let dsDesc = MTLDepthStencilDescriptor()
        dsDesc.depthCompareFunction = .always
        dsDesc.isDepthWriteEnabled = true
        guard let dsState = device.makeDepthStencilState(descriptor: dsDesc) else {
            throw PolyMetalError.pipelineCreationFailed("PathTracer DepthStencil")
        }
        depthAlwaysWrite = dsState
    }

    /// The tracing kernel with smoke, fire and fog.
    static func volumes(device: any MTLDevice) throws -> TracingKernel {
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        do {
            return try TracingKernel(library: device.makeLibrary(source: VolumeShaderSource.tracer(), options: options))
        } catch let error as PolyMetalError { throw error } catch {
            throw PolyMetalError.shaderLibraryCompilationFailed("Path traced smoke and fog: \(error.localizedDescription)")
        }
    }

    private static func compileLibrary(device: any MTLDevice) throws -> any MTLLibrary {
        let opts = MTLCompileOptions()
        opts.languageVersion = .version3_1
        opts.mathMode = .safe

        // Try Bundle.main shader file first, falling back to canonical embedded MSL 3.1 source
        let bundleCandidates: [URL?] = [
            Bundle.main.url(forResource: "MacPolyPathTracer", withExtension: "metal", subdirectory: "Shaders"),
            Bundle.main.url(forResource: "MacPolyPathTracer", withExtension: "metal")
        ]
        for candidate in bundleCandidates {
            if let url = candidate,
               let source = try? String(contentsOf: url, encoding: .utf8),
               !source.isEmpty,
               let lib = try? device.makeLibrary(source: source, options: opts),
               lib.functionNames.contains("pathtrace_rows_kernel"),
               lib.makeFunction(name: "atrous_denoise_kernel") != nil,
               lib.makeFunction(name: "pathtrace_resolve_srgb_kernel") != nil {
                return lib
            }
        }

        do {
            return try device.makeLibrary(source: PathTracerShaderSources.pathTracerMSL, options: opts)
        } catch {
            throw PolyMetalError.shaderLibraryCompilationFailed("MacPolyPathTracer: \(error.localizedDescription)")
        }
    }
}
