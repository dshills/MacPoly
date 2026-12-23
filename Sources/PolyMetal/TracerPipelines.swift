import Foundation
import Metal

/// The path tracer's compiled kernels. They hold no scene data, so any number of tracers can share them.
final class TracerPipelines: @unchecked Sendable {
    let pathTrace: any MTLComputePipelineState
    let denoise: any MTLComputePipelineState
    let resolve: any MTLComputePipelineState
    let depthProject: any MTLRenderPipelineState
    let depthAlwaysWrite: any MTLDepthStencilState

    /// A supplied library replaces the bundled source, which lets tests inject a changed kernel.
    init(device: any MTLDevice, library supplied: (any MTLLibrary)?) throws {
        // Compile MSL 3.1 path tracer shader library at runtime
        let library = try supplied ?? Self.compileLibrary(device: device)

        guard let ptFn = library.makeFunction(name: "pathtrace_rows_kernel") else {
            throw PolyMetalError.shaderFunctionNotFound("pathtrace_rows_kernel")
        }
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
            pathTrace = try device.makeComputePipelineState(function: ptFn)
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
    static func volumes(device: any MTLDevice) throws -> any MTLComputePipelineState {
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        do {
            let library = try device.makeLibrary(source: VolumeShaderSource.tracer(), options: options)
            guard let function = library.makeFunction(name: "pathtrace_rows_kernel") else {
                throw PolyMetalError.shaderFunctionNotFound("pathtrace_rows_kernel")
            }
            return try device.makeComputePipelineState(function: function)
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
               lib.makeFunction(name: "pathtrace_rows_kernel") != nil,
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
