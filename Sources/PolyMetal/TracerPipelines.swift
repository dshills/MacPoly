import Foundation
import Metal
import os

/// The kernel that traces a picture's rows, and the versions with more work that only some scenes need.
final class TracingKernel: @unchecked Sendable {
    struct Needs: OptionSet, Hashable, Sendable {
        let rawValue: Int
        /// Surfaces lie in the same place.
        static let settlingTies = Needs(rawValue: 1)
        /// Lights have a size, an outline or a pattern, or there are many.
        static let shapedLights = Needs(rawValue: 2)
        /// The picture records its light groups. Only together with `shapedLights`.
        static let lightGroups = Needs(rawValue: 4)
        /// Parts of the sky are far brighter than the rest.
        static let aimedSky = Needs(rawValue: 8)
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
        var settlingTies = needs.contains(.settlingTies), shapedLights = needs.contains(.shapedLights), lightGroups = needs.contains(.lightGroups)
        var aimedSky = needs.contains(.aimedSky)
        let constants = MTLFunctionConstantValues()
        constants.setConstantValue(&settlingTies, type: .bool, index: 0)
        constants.setConstantValue(&shapedLights, type: .bool, index: 1)
        constants.setConstantValue(&lightGroups, type: .bool, index: 2)
        constants.setConstantValue(&aimedSky, type: .bool, index: 3)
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

/// The path tracer's compiled kernels. They hold no scene data, so any number of tracers can share them.
final class TracerPipelines: @unchecked Sendable {
    let rows: TracingKernel
    let denoise: any MTLComputePipelineState
    let resolve: any MTLComputePipelineState
    let depthProject: any MTLRenderPipelineState
    let depthAlwaysWrite: any MTLDepthStencilState

    /// A supplied library replaces the bundled source, which lets tests inject a changed kernel.
    init(device: any MTLDevice, library supplied: (any MTLLibrary)?) throws {
        // Compile MSL 3.1 path tracer shader library at runtime
        let library = try supplied ?? Self.compileLibrary(device: device)

        rows = try TracingKernel(library: library)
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
