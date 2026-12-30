import Foundation
import Metal
import os

/// Identifies which source tier loaded the Metal shader library.
public enum ShaderLibraryOrigin: String, Sendable, Equatable {
    case precompiledMetallib
    case bundleMetalSource
    case embeddedMSLSource
}

/// Loads the MacPoly Metal shader library using the three-tier priority order so
/// `MacPoly.app`, standalone `macpoly` CLI, and all XCTest bundles work everywhere.
public enum ShaderLibraryLoader {
    /// Foundation treats Contents/Helpers as the command-line tool's main
    /// bundle. Only use the parent bundle for the packaged MacPoly helper.
    static func helperResources(executable: URL) -> Bundle? {
        guard executable.lastPathComponent == "macpoly" else { return nil }
        let tool = executable.resolvingSymlinksInPath()
        let helpers = tool.deletingLastPathComponent()
        let contents = helpers.deletingLastPathComponent()
        let app = contents.deletingLastPathComponent()
        guard tool.lastPathComponent == "macpoly", helpers.lastPathComponent == "Helpers",
              contents.lastPathComponent == "Contents", app.pathExtension == "app",
              let bundle = Bundle(url: app), bundle.bundleIdentifier == "com.macpoly.MacPoly",
              bundle.url(forResource: "MacPolyShaders", withExtension: "metallib") != nil else { return nil }
        return bundle
    }

    public static func loadLibrary(
        device: any MTLDevice,
        bundle: Bundle = .main
    ) throws -> (library: any MTLLibrary, origin: ShaderLibraryOrigin) {
        // (a) Precompiled MacPolyShaders.metallib or default.metallib in Bundle.main
        for name in ["MacPolyShaders", "default"] {
            if let url = bundle.url(forResource: name, withExtension: "metallib") {
                if let lib = try? device.makeLibrary(URL: url), hasRequiredFunctions(lib) {
                    return (lib, .precompiledMetallib)
                }
            }
        }
        if let defaultLib = device.makeDefaultLibrary(), hasRequiredFunctions(defaultLib) {
            return (defaultLib, .precompiledMetallib)
        }

        let compileOptions = MTLCompileOptions()
        compileOptions.mathMode = .safe
        compileOptions.languageVersion = .version2_4

        // (b) MacPolyShaders.metal loaded from Bundle.main resources (Shaders/MacPolyShaders.metal)
        let bundleMetalCandidates: [URL?] = [
            bundle.url(forResource: "MacPolyShaders", withExtension: "metal", subdirectory: "Shaders"),
            bundle.url(forResource: "MacPolyShaders", withExtension: "metal")
        ]
        for candidate in bundleMetalCandidates {
            if let url = candidate,
               let source = try? String(contentsOf: url, encoding: .utf8),
               !source.isEmpty {
                if let lib = try? device.makeLibrary(source: source, options: compileOptions),
                   hasRequiredFunctions(lib) {
                    return (lib, .bundleMetalSource)
                }
            }
        }

        // (c) Embedded canonical MSL string constant compiled natively at runtime
        do {
            let lib = try device.makeLibrary(source: ShaderSources.macPolyShadersMSL, options: compileOptions)
            guard hasRequiredFunctions(lib) else {
                throw PolyMetalError.shaderFunctionNotFound("pbr_fragment_instanced")
            }
            return (lib, .embeddedMSLSource)
        } catch let err as PolyMetalError {
            throw err
        } catch {
            throw PolyMetalError.shaderLibraryCompilationFailed(error.localizedDescription)
        }
    }

    private static func hasRequiredFunctions(_ library: any MTLLibrary) -> Bool {
        let required = [
            "shadow_vertex",
            "shadow_fragment",
            "clear_shadow_fragment",
            "studio_vertex",
            "studio_fragment",
            "mesh_vertex_instanced",
            "pbr_fragment_instanced",
            "wireframe_vertex_instanced",
            "wireframe_fragment",
            "sculpt_tint_vertex",
            "sculpt_tint_fragment",
            "overlay_vertex",
            "overlay_fragment",
            "overlay_point_fragment",
            "pick_vertex_instanced",
            "pick_fragment",
            "fullscreen_vertex",
            "skybox_vertex",
            "skybox_fragment",
            "backdrop_fragment",
            "accumulate_linear_fragment",
            "resolve_linear_to_srgb_fragment",
            "sky_gather_kernel",
            "sky_soft_kernel",
            "bright_tiles_kernel",
            "screen_memory_kernel",
            "mirror_depth_kernel",
            "mirror_depth_half_kernel",
            "mirror_search_kernel",
            "mirror_search_clear_kernel",
            "mirror_flat_kernel",
            "sky_light_kernel",
            "post_ssao_kernel",
            "post_bloom_extract_kernel",
            "post_bloom_blur_kernel",
            "post_bloom_composite_kernel",
            "post_fxaa_kernel",
            "shaft_gather_kernel",
            "shaft_soft_kernel",
            "shaft_fragment",
            "ink_guide_vertex",
            "ink_lines_kernel"
        ]
        return Set(required).isSubset(of: library.functionNames)
    }
}

/// Precompiled Metal render pipeline states and depth-stencil states shared by
/// `MetalViewportRenderer` and `OffscreenRenderer`.
public final class PipelineCatalog: @unchecked Sendable {
    public let device: any MTLDevice
    public let library: any MTLLibrary
    let ink: InkPipelines
    let softShade: SoftShade
    let lightShafts: LightShafts
    public let libraryOrigin: ShaderLibraryOrigin

    // Depth / shadow pass
    public let shadowPipeline: any MTLRenderPipelineState
    /// Depth only, for surfaces without cut-outs or blending.
    let shadowOpaquePipeline: any MTLRenderPipelineState

    // Main HDR linear scene pipelines (RGBA16Float + Depth32Float)
    public let skyboxHDRPipeline: any MTLRenderPipelineState
    let backdropPipeline: any MTLRenderPipelineState
    let studioPipeline: any MTLRenderPipelineState
    public let pbrOpaquePipeline: any MTLRenderPipelineState
    let pbrPlainPipeline: any MTLRenderPipelineState
    /// For alpha-masked materials, which discard pixels.
    let pbrCutoutPipeline: any MTLRenderPipelineState
    public let pbrXRayPipeline: any MTLRenderPipelineState
    /// Shared across windows using the same catalog. A failed request can be retried.
    private let stage = OSAllocatedUnfairLock<SurfacePipelines?>(uncheckedState: nil)
    private let makeStage: () throws -> SurfacePipelines

    var stageIsReady: Bool { stage.withLockIfAvailableUnchecked { $0 != nil } ?? false }

    func stagePipelines() throws -> SurfacePipelines {
        try stage.withLockUnchecked { stored in
            if let stored { return stored }
            let made = try makeStage()
            stored = made
            return made
        }
    }

    let surfaceArchive: (any MTLBinaryArchive)?
    let pointColors: PointColorPipelines
    let glass: LiveGlass
    let mirrorShaders = ScreenMirror.Shaders()
    let clearShadows: ClearShadows
    public let wireframeHDRPipeline: any MTLRenderPipelineState

    // Accumulation pass (RGBA32Float additive)
    public let accumulateLinearPipeline: any MTLRenderPipelineState

    // Final resolve pipelines (linear HDR -> sRGB 8-bit)
    public let resolveToRGBA8Pipeline: any MTLRenderPipelineState
    public let resolveToBGRA8Pipeline: any MTLRenderPipelineState

    // Editor overlay pipelines (on resolved BGRA8 target + Depth32Float)
    public let overlayLinesBGRA8Pipeline: any MTLRenderPipelineState
    public let overlayPointsBGRA8Pipeline: any MTLRenderPipelineState
    public let overlayWireframeBGRA8Pipeline: any MTLRenderPipelineState
    let sculptTintPipeline: any MTLRenderPipelineState

    // Offscreen R32Uint pick pass (+ Depth32Float)
    public let pickPipeline: any MTLRenderPipelineState

    // Depth-stencil states
    public let depthLessWrite: any MTLDepthStencilState
    public let depthLessEqualNoWrite: any MTLDepthStencilState
    public let depthAlwaysNoWrite: any MTLDepthStencilState

    // Shadow comparison sampler
    public let shadowCompareSampler: any MTLSamplerState

    // V1.8 Real-Time Post-Processing Compute Pipelines & Linear Clamp Sampler
    let skyGatherPipeline: any MTLComputePipelineState
    let skySoftPipeline: any MTLComputePipelineState
    let brightTilesPipeline: any MTLComputePipelineState
    let screenMemoryPipeline, mirrorDepthPipeline, mirrorDepthHalfPipeline, mirrorSearchPipeline, mirrorSearchClearPipeline, mirrorFlatPipeline: any MTLComputePipelineState
    let skyLightPipeline: any MTLComputePipelineState
    public let postSSAOPipeline: any MTLComputePipelineState
    public let postBloomExtractPipeline: any MTLComputePipelineState
    public let postBloomBlurPipeline: any MTLComputePipelineState
    public let postBloomCompositePipeline: any MTLComputePipelineState
    public let postFXAAPipeline: any MTLComputePipelineState
    public let postLinearSampler: any MTLSamplerState

    public convenience init(device: any MTLDevice, bundle: Bundle = .main) throws {
        try self.init(device: device, bundle: bundle, warmStage: false)
    }

    /// A viewport opening on the stage can overlap its compilation with the ordinary shaders.
    init(device: any MTLDevice, bundle: Bundle = .main, warmStage: Bool) throws {
        self.device = device
        let resources: Bundle
        if bundle == Bundle.main, let executable = bundle.executableURL,
           let app = ShaderLibraryLoader.helperResources(executable: executable) {
            resources = app
        } else {
            resources = bundle
        }
        let loaded = try ShaderLibraryLoader.loadLibrary(device: device, bundle: resources)
        self.library = loaded.library
        self.libraryOrigin = loaded.origin

        func requireFunction(_ name: String) throws -> any MTLFunction {
            guard let fn = loaded.library.makeFunction(name: name) else {
                throw PolyMetalError.shaderFunctionNotFound(name)
            }
            return fn
        }

        let shadowV = try requireFunction("shadow_vertex")
        let shadowF = try requireFunction("shadow_fragment")
        // This archive is a read-only optimization. An absent or incompatible archive
        // leaves normal compilation available, including after an OS update.
        let archive: (any MTLBinaryArchive)?
        if loaded.origin == .precompiledMetallib,
           let url = resources.url(forResource: "MacPolySurfaces", withExtension: "metallib") {
            let descriptor = MTLBinaryArchiveDescriptor()
            descriptor.url = url
            archive = try? device.makeBinaryArchive(descriptor: descriptor)
        } else {
            archive = nil
        }
        surfaceArchive = archive
        let meshVertex = PendingFunction(loaded.library, "mesh_vertex_instanced", SurfacePipeline.meshConstants())
        pointColors = PointColorPipelines(library: loaded.library, archive: archive)
        glass = LiveGlass(library: loaded.library, archive: archive)
        clearShadows = ClearShadows(library: loaded.library)
        ink = InkPipelines(library: loaded.library)
        softShade = SoftShade(library: loaded.library)
        lightShafts = LightShafts(library: loaded.library)
        func surfaceFunction(cutout: Bool, stage: Bool = false, simple: Bool = false) -> PendingFunction {
            let constants = SurfacePipeline.fragmentConstants(stage: stage, cutout: cutout, plain: simple)
            return PendingFunction(loaded.library, "pbr_fragment_instanced", constants)
        }
        typealias Fragments = (base: PendingFunction, simple: PendingFunction, mask: PendingFunction)
        func fragments(stage: Bool) -> Fragments {
            (surfaceFunction(cutout: false, stage: stage),
             surfaceFunction(cutout: false, stage: stage, simple: true),
             surfaceFunction(cutout: true, stage: stage))
        }
        // Queue every requested specialization before looking up the fixed shaders.
        let ordinary = fragments(stage: false)
        let staged = warmStage ? fragments(stage: true) : nil
        let wireV = try requireFunction("wireframe_vertex_instanced")
        let wireF = try requireFunction("wireframe_fragment")
        let sculptTintV = try requireFunction("sculpt_tint_vertex")
        let sculptTintF = try requireFunction("sculpt_tint_fragment")
        let overlayV = try requireFunction("overlay_vertex")
        let overlayF = try requireFunction("overlay_fragment")
        let overlayPtF = try requireFunction("overlay_point_fragment")
        let pickV = try requireFunction("pick_vertex_instanced")
        let pickF = try requireFunction("pick_fragment")
        let fsV = try requireFunction("fullscreen_vertex")
        let skyV = try requireFunction("skybox_vertex")
        let skyF = try requireFunction("skybox_fragment")
        let accumF = try requireFunction("accumulate_linear_fragment")
        let resolveF = try requireFunction("resolve_linear_to_srgb_fragment")

        let meshV = try meshVertex.value()
        func surfacePipeline(_ label: String, _ fragment: any MTLFunction, blended: Bool = false) -> PendingPipeline {
            let desc = SurfacePipeline.descriptor(vertex: meshV, fragment: fragment, blended: blended, archive: archive)
            desc.label = label
            return PendingPipeline(device, desc)
        }
        // Start all four pipelines before waiting. X-ray and blending share the cutout fragment.
        typealias PendingSurfaces = (opaque: PendingPipeline, plain: PendingPipeline, cutout: PendingPipeline, blended: PendingPipeline)
        func start(_ functions: Fragments, stage: Bool) throws -> PendingSurfaces {
            let prefix = stage ? "MacPoly.Stage" : "MacPoly.PBR"
            let opaque = try surfacePipeline(prefix + ".Opaque", functions.base.value())
            let plain = try surfacePipeline(prefix + ".Plain", functions.simple.value())
            let mask = try functions.mask.value()
            let cutout = surfacePipeline(prefix + ".Cutout", mask)
            let blended = surfacePipeline(stage ? "MacPoly.Stage.Blended" : "MacPoly.PBR.XRay", mask, blended: true)
            return (opaque, plain, cutout, blended)
        }
        func collect(_ pending: PendingSurfaces) throws -> SurfacePipelines {
            (try pending.opaque.value(), try pending.plain.value(), try pending.cutout.value(), try pending.blended.value())
        }
        let pbr = try start(ordinary, stage: false)
        let pendingStage = try staged.map { try start($0, stage: true) }
        makeStage = { try collect(start(fragments(stage: true), stage: true)) }

        func buildPipeline(_ label: String, configure: (MTLRenderPipelineDescriptor) -> Void) throws -> any MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.label = label
            configure(desc)
            do {
                return try device.makeRenderPipelineState(descriptor: desc)
            } catch {
                throw PolyMetalError.pipelineCreationFailed("\(label): \(error.localizedDescription)")
            }
        }

        // 1. Shadow depth-only pipeline (with alpha mask fragment discard)
        self.shadowPipeline = try buildPipeline("MacPoly.Shadow") { desc in
            desc.vertexFunction = shadowV
            desc.fragmentFunction = shadowF
            desc.depthAttachmentPixelFormat = .depth32Float
        }
        self.shadowOpaquePipeline = try buildPipeline("MacPoly.Shadow.Opaque") { desc in
            desc.vertexFunction = shadowV
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        // 1b. HDRI skybox background pipeline (RGBA16Float + Depth32Float)
        self.skyboxHDRPipeline = try buildPipeline("MacPoly.Skybox.HDR") { desc in
            desc.vertexFunction = skyV
            desc.fragmentFunction = skyF
            desc.colorAttachments[0].pixelFormat = .rgba16Float
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        let backdropF = try requireFunction("backdrop_fragment")
        self.backdropPipeline = try buildPipeline("MacPoly.Backdrop") { desc in
            desc.vertexFunction = skyV
            desc.fragmentFunction = backdropF
            desc.colorAttachments[0].pixelFormat = .rgba16Float
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        let studioV = try requireFunction("studio_vertex")
        let studioF = try requireFunction("studio_fragment")
        self.studioPipeline = try buildPipeline("MacPoly.Studio") { desc in
            desc.vertexFunction = studioV
            desc.fragmentFunction = studioF
            desc.colorAttachments[0].pixelFormat = .rgba16Float
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        // 4. Wireframe on HDR target
        self.wireframeHDRPipeline = try buildPipeline("MacPoly.Wireframe.HDR") { desc in
            desc.vertexFunction = wireV
            desc.fragmentFunction = wireF
            let att = desc.colorAttachments[0]!
            att.pixelFormat = .rgba16Float
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        // 5. Linear 4x accumulation pass (RGBA32Float additive)
        self.accumulateLinearPipeline = try buildPipeline("MacPoly.AccumulateLinear") { desc in
            desc.vertexFunction = fsV
            desc.fragmentFunction = accumF
            let att = desc.colorAttachments[0]!
            att.pixelFormat = .rgba32Float
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .one
            att.destinationRGBBlendFactor = .one
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .one
        }

        // 6. Final linear -> sRGB resolve (offscreen RGBA8)
        self.resolveToRGBA8Pipeline = try buildPipeline("MacPoly.Resolve.RGBA8") { desc in
            desc.vertexFunction = fsV
            desc.fragmentFunction = resolveF
            desc.colorAttachments[0].pixelFormat = .rgba8Unorm
        }

        // 7. Final linear -> sRGB resolve (viewport BGRA8)
        self.resolveToBGRA8Pipeline = try buildPipeline("MacPoly.Resolve.BGRA8") { desc in
            desc.vertexFunction = fsV
            desc.fragmentFunction = resolveF
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        }

        // 8. Editor overlays on resolved BGRA8 drawable (with depth test against scene depth)
        self.overlayLinesBGRA8Pipeline = try buildPipeline("MacPoly.Overlay.Lines") { desc in
            desc.vertexFunction = overlayV
            desc.fragmentFunction = overlayF
            let att = desc.colorAttachments[0]!
            att.pixelFormat = .bgra8Unorm
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        self.overlayPointsBGRA8Pipeline = try buildPipeline("MacPoly.Overlay.Points") { desc in
            desc.vertexFunction = overlayV
            desc.fragmentFunction = overlayPtF
            let att = desc.colorAttachments[0]!
            att.pixelFormat = .bgra8Unorm
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        self.overlayWireframeBGRA8Pipeline = try buildPipeline("MacPoly.Overlay.Wireframe") { desc in
            desc.vertexFunction = wireV
            desc.fragmentFunction = wireF
            let att = desc.colorAttachments[0]!
            att.pixelFormat = .bgra8Unorm
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        self.sculptTintPipeline = try buildPipeline("MacPoly.Overlay.SculptTint") { desc in
            desc.vertexFunction = sculptTintV
            desc.fragmentFunction = sculptTintF
            let att = desc.colorAttachments[0]!
            att.pixelFormat = .bgra8Unorm
            att.isBlendingEnabled = true
            att.rgbBlendOperation = .add
            att.alphaBlendOperation = .add
            att.sourceRGBBlendFactor = .sourceAlpha
            att.destinationRGBBlendFactor = .oneMinusSourceAlpha
            att.sourceAlphaBlendFactor = .one
            att.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        // 9. Offscreen R32Uint pick pass
        self.pickPipeline = try buildPipeline("MacPoly.Pick.R32Uint") { desc in
            desc.vertexFunction = pickV
            desc.fragmentFunction = pickF
            desc.colorAttachments[0].pixelFormat = .r32Uint
            desc.depthAttachmentPixelFormat = .depth32Float
        }

        // Depth-stencil states
        let dsLessWrite = MTLDepthStencilDescriptor()
        dsLessWrite.depthCompareFunction = .less
        dsLessWrite.isDepthWriteEnabled = true
        guard let d1 = device.makeDepthStencilState(descriptor: dsLessWrite) else {
            throw PolyMetalError.pipelineCreationFailed("DepthStencil(less, write)")
        }
        self.depthLessWrite = d1

        let dsLessEqNoWrite = MTLDepthStencilDescriptor()
        dsLessEqNoWrite.depthCompareFunction = .lessEqual
        dsLessEqNoWrite.isDepthWriteEnabled = false
        guard let d2 = device.makeDepthStencilState(descriptor: dsLessEqNoWrite) else {
            throw PolyMetalError.pipelineCreationFailed("DepthStencil(lessEqual, noWrite)")
        }
        self.depthLessEqualNoWrite = d2

        let dsAlwaysNoWrite = MTLDepthStencilDescriptor()
        dsAlwaysNoWrite.depthCompareFunction = .always
        dsAlwaysNoWrite.isDepthWriteEnabled = false
        guard let d3 = device.makeDepthStencilState(descriptor: dsAlwaysNoWrite) else {
            throw PolyMetalError.pipelineCreationFailed("DepthStencil(always, noWrite)")
        }
        self.depthAlwaysNoWrite = d3

        // Shadow comparison sampler
        let shadowSampDesc = MTLSamplerDescriptor()
        shadowSampDesc.minFilter = .linear
        shadowSampDesc.magFilter = .linear
        shadowSampDesc.mipFilter = .notMipmapped
        shadowSampDesc.sAddressMode = .clampToEdge
        shadowSampDesc.tAddressMode = .clampToEdge
        shadowSampDesc.compareFunction = .lessEqual
        guard let ss = device.makeSamplerState(descriptor: shadowSampDesc) else {
            throw PolyMetalError.pipelineCreationFailed("ShadowCompareSampler")
        }
        self.shadowCompareSampler = ss

        // V1.8 Post-processing compute pipelines
        func buildCompute(_ name: String) throws -> any MTLComputePipelineState {
            let fn = try requireFunction(name)
            do {
                return try device.makeComputePipelineState(function: fn)
            } catch {
                throw PolyMetalError.pipelineCreationFailed("\(name): \(error.localizedDescription)")
            }
        }
        self.skyGatherPipeline = try buildCompute("sky_gather_kernel")
        self.skySoftPipeline = try buildCompute("sky_soft_kernel")
        self.brightTilesPipeline = try buildCompute("bright_tiles_kernel")
        self.screenMemoryPipeline = try buildCompute("screen_memory_kernel")
        self.mirrorDepthPipeline = try buildCompute("mirror_depth_kernel")
        self.mirrorDepthHalfPipeline = try buildCompute("mirror_depth_half_kernel")
        self.mirrorSearchPipeline = try buildCompute("mirror_search_kernel")
        self.mirrorSearchClearPipeline = try buildCompute("mirror_search_clear_kernel")
        self.mirrorFlatPipeline = try buildCompute("mirror_flat_kernel")
        self.skyLightPipeline = try buildCompute("sky_light_kernel")
        let undrawn = MTLFunctionConstantValues()
        var drawnParts = false
        undrawn.setConstantValue(&drawnParts, type: .bool, index: 9)
        undrawn.setConstantValue(&drawnParts, type: .bool, index: 1) // no stage
        undrawn.setConstantValue(&drawnParts, type: .bool, index: 10) // the old way, all light alike
        self.postSSAOPipeline = try device.makeComputePipelineState(function: loaded.library.makeFunction(name: "post_ssao_kernel", constantValues: undrawn))
        self.postBloomExtractPipeline = try buildCompute("post_bloom_extract_kernel")
        self.postBloomBlurPipeline = try buildCompute("post_bloom_blur_kernel")
        self.postBloomCompositePipeline = try buildCompute("post_bloom_composite_kernel")
        self.postFXAAPipeline = try buildCompute("post_fxaa_kernel")

        let postSampDesc = MTLSamplerDescriptor()
        postSampDesc.minFilter = .linear
        postSampDesc.magFilter = .linear
        postSampDesc.mipFilter = .notMipmapped
        postSampDesc.sAddressMode = .clampToEdge
        postSampDesc.tAddressMode = .clampToEdge
        guard let ps = device.makeSamplerState(descriptor: postSampDesc) else {
            throw PolyMetalError.pipelineCreationFailed("PostLinearSampler")
        }
        self.postLinearSampler = ps

        (pbrOpaquePipeline, pbrPlainPipeline, pbrCutoutPipeline, pbrXRayPipeline) = try collect(pbr)
        if let pendingStage {
            let ready = try collect(pendingStage)
            stage.withLockUnchecked { $0 = ready }
        }
    }

    public func resolvePipeline(for pixelFormat: MTLPixelFormat) -> any MTLRenderPipelineState {
        switch pixelFormat {
        case .rgba8Unorm:
            return resolveToRGBA8Pipeline
        default:
            return resolveToBGRA8Pipeline
        }
    }
}
