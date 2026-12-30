import Foundation
import Metal
import simd
import os
import PolyCore
import PolyEvaluation
import PolyGeometry

/// Immutable per-frame tables. A command buffer may retain an older page while the
/// next frame uploads a replacement. Pick IDs are view-local, never document IDs.
public struct ViewportDrawTable: @unchecked Sendable {
    let packetIdentity: UUID
    let sceneIdentity: UUID
    let documentID: DocumentID
    let visible: [RenderInstance]
    let pickIDs: [ObjectID: UInt32]
    let packetIDs: [UInt32: UInt32]
    let meshHashes: [ObjectID: String]
    let previousHashes: [ObjectID: String]
    let xRay: Bool
    /// False on the stage, where a rim shows the selection and the material keeps its own color.
    let tinted: Bool
    private let pages: [(any MTLBuffer)?]
    private let nextID: UInt32
    private let directPicking: Bool
    fileprivate var pending: [String: GPUMeshBuffers] = [:]
    // Assigned only on a local copy for this frame's raster passes.
    var paintMaps: SurfaceMaps?
    private static let pageSize = 128

    static func prepare(packet: RenderPacket, xRay: Bool, tinted: Bool = true, previous: Self?, cache: GPUResourceCache) -> Self {
        if let previous, previous.packetIdentity == packet.packetIdentity, previous.xRay == xRay, previous.tinted == tinted {
            return previous
        }
        let prior = previous?.documentID == packet.documentID ? previous : nil
        let visible = packet.frustumCulledInstances(forRender: false)
        var pickIDs: [ObjectID: UInt32] = [:]
        var packetIDs: [UInt32: UInt32] = [:]
        var hashes: [ObjectID: String] = [:]
        var next = prior?.nextID ?? 1
        // Retire removed IDs without retaining tombstones. A wrap starts a fresh table.
        // Procedural batches use contiguous packet IDs. Use that namespace
        // for regular draws too, avoiding a per-placement GPU ID remap.
        let direct = !packet.instanceBatches.isEmpty
        let reset = direct || prior?.directPicking == true || packet.instances.count >= Int(UInt32.max - next)
        if reset { next = 1 }
        let cameraOnly = prior?.sceneIdentity == packet.sceneIdentity
        if cameraOnly, let prior {
            pickIDs = prior.pickIDs
            packetIDs = prior.packetIDs
            hashes = prior.meshHashes
            next = prior.nextID
        } else {
            pickIDs.reserveCapacity(packet.instances.count)
            packetIDs.reserveCapacity(packet.instances.count)
            hashes.reserveCapacity(packet.instances.count)
            for instance in packet.instances {
                let id = instance.objectID
                let pick: UInt32
                if direct {
                    pick = instance.pickID
                } else if !reset, let stable = prior?.pickIDs[id] {
                    pick = stable
                } else {
                    pick = next
                    next += 1
                }
                pickIDs[id] = pick
                packetIDs[pick] = instance.pickID
                hashes[id] = packet.meshes[instance.contentKey]?.renderCacheKey
            }
        }

        // Camera-only passes retain byte-identical transform pages. If optional residency
        // is denied we use the same inline uniforms used by the offscreen renderer.
        var pages: [(any MTLBuffer)?] = []
        for start in stride(from: 0, to: visible.count, by: pageSize) {
            let end = min(start + pageSize, visible.count)
            let uniforms = visible[start..<end].map {
                var uniform = SceneRenderEncoder.makeInstanceUniforms(instance: $0, includeSelectionTint: tinted,
                                                                      xRay: xRay, pickMode: 0)
                uniform.pickID = pickIDs[$0.objectID] ?? $0.pickID
                return uniform
            }
            let page = uniforms.withUnsafeBytes { raw -> (any MTLBuffer)? in
                if let prior, pages.count < prior.pages.count, let old = prior.pages[pages.count],
                   old.length == raw.count, let source = raw.baseAddress,
                   memcmp(source, old.contents(), raw.count) == 0 { return old }
                return cache.makeInstancePage(raw)
            }
            pages.append(page)
        }
        return Self(packetIdentity: packet.packetIdentity, sceneIdentity: packet.sceneIdentity, documentID: packet.documentID,
                    visible: visible, pickIDs: pickIDs, packetIDs: packetIDs, meshHashes: hashes,
                    previousHashes: cameraOnly ? [:] : (prior?.meshHashes ?? [:]), xRay: xRay, tinted: tinted, pages: pages, nextID: next, directPicking: direct)
    }

    /// Keep speculative buffers local to this draw. Other views and pick passes
    /// can only see completed buffers in the shared cache.
    mutating func encodeSparseUpdates(packet: RenderPacket, cache: GPUResourceCache,
                                      commandBuffer: any MTLCommandBuffer) {
        guard packet.packetIdentity == packetIdentity, !previousHashes.isEmpty else { return }
        var visited = Set<String>()
        for instance in visible {
            let id = instance.objectID
            guard let previous = previousHashes[id], let hash = meshHashes[id], previous != hash,
                  visited.insert(hash).inserted, let mesh = packet.meshes[instance.contentKey],
                  let update = cache.encodeSparseUpdate(mesh, previousHash: previous, commandBuffer: commandBuffer)
            else { continue }
            pending[hash] = update
        }
    }

    /// Only combine adjacent draws with identical geometry and fixed-function state.
    /// Preserve the order of overlapping surfaces, especially for multi-material meshes.
    fileprivate func runLength(from start: Int, mesh: GPUMeshBuffers,
                               wire: Bool = false, skipLocked: Bool = false) -> Int {
        guard pages[start / Self.pageSize] != nil, wire || mesh.submeshes.count == 1 else { return 1 }
        let end = min(visible.count, start + Self.pageSize - start % Self.pageSize)
        let first = visible[start]
        var next = start + 1
        while next < end {
            let candidate = visible[next]
            if candidate.contentKey != first.contentKey || (skipLocked && candidate.locked) { break }
            if !wire && (candidate.hasNegativeScale != first.hasNegativeScale ||
                         candidate.materialSlots != first.materialSlots) { break }
            next += 1
        }
        return next - start
    }

    fileprivate func bind(_ index: Int, encoder: any MTLRenderCommandEncoder, fragment: Bool) -> Bool {
        guard let page = pages[index / Self.pageSize] else { return false }
        let offset = (index % Self.pageSize) * MemoryLayout<InstanceUniforms>.stride
        encoder.setVertexBuffer(page, offset: offset, index: ShaderBufferIndex.instanceUniforms)
        if fragment { encoder.setFragmentBuffer(page, offset: offset, index: ShaderBufferIndex.instanceUniforms) }
        return true
    }
}

/// Unified Metal scene rendering encoder shared identically by `MetalViewportRenderer`
/// and `OffscreenRenderer` (`REND-01` / `REND-02`).
public final class SceneRenderEncoder: @unchecked Sendable {
    public let device: any MTLDevice
    public let pipelines: PipelineCatalog
    public let cache: GPUResourceCache
    private let fallbackShadowTexture: any MTLTexture
    private let fallbackSkyLight: any MTLTexture
    /// Mirrors nothing. For clear surfaces that are too rough for a search.
    private let nothingFound: any MTLTexture
    private let skyLight = SkyLight()
    let shaftTargets = LightShafts.Targets()
    let clearOrder = ClearOrder()
    private let keptBrightTiles = OSAllocatedUnfairLock<(any MTLTexture)?>(uncheckedState: nil)
    private enum OverlayBatch { case depthLines, axisRibbons, editTriangles, editLines, editRibbons, editPoints, sketchTriangles, sketchLines, sketchPoints, topTriangles, topLines, topPoints }
    private struct OverlayBuffers: @unchecked Sendable {
        var batches: [OverlayBatch: any MTLBuffer] = [:]
    }
    let volumes: VolumeRasterPass
    let weather = WeatherPass()
    private let overlayBuffers = OSAllocatedUnfairLock(initialState: OverlayBuffers())

    func discardOverlays() {
        overlayBuffers.withLock { $0 = OverlayBuffers() }
    }

    private func buffers(for mesh: EvaluatedRenderMesh, object: ObjectID,
                         table: ViewportDrawTable?) -> GPUMeshBuffers? {
        table?.pending[mesh.renderCacheKey] ??
            cache.meshBuffers(for: mesh, previousMeshHash: table?.previousHashes[object])
    }

    /// One mesh as seen by one pass. Scenes repeat a few meshes across many
    /// objects, so each pass looks a mesh up once instead of once per object.
    private final class PassMesh {
        let hash: String
        let gpu: GPUMeshBuffers
        init(hash: String, gpu: GPUMeshBuffers) { self.hash = hash; self.gpu = gpu }
    }

    private func passMesh(_ key: String, object: ObjectID, packet: RenderPacket, table: ViewportDrawTable?,
                          known: inout [String: PassMesh]) -> PassMesh? {
        if let mesh = known[key] { return mesh }
        guard let mesh = packet.meshes[key], let gpu = buffers(for: mesh, object: object, table: table) else { return nil }
        let found = PassMesh(hash: mesh.renderCacheKey, gpu: gpu)
        known[key] = found
        return found
    }

    public struct PassMetrics: Sendable, Equatable {
        public var drawCalls: Int = 0
        public var triangleCount: Int = 0
        /// Whether shiny surfaces were drawn, and whether the pictures of some are still being read.
        var foundShine = false, awaitsShine = false
        /// Whether there was smooth glass or water.
        var foundClearShine = false
    }

    public init(
        device: any MTLDevice,
        pipelines: PipelineCatalog,
        cache: GPUResourceCache
    ) throws {
        self.device = device
        self.pipelines = pipelines
        self.cache = cache
        volumes = VolumeRasterPass(cache: cache)

        let shadowDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: 1,
            height: 1,
            mipmapped: false
        )
        shadowDesc.usage = [.renderTarget, .shaderRead]
        shadowDesc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: shadowDesc) else {
            throw PolyMetalError.textureAllocationFailed(width: 1, height: 1)
        }
        tex.label = "MacPoly.FallbackShadow1x1"
        self.fallbackShadowTexture = tex

        let skyDesc = MTLTextureDescriptor()
        skyDesc.textureType = .type2DArray
        skyDesc.pixelFormat = .rgba16Float
        skyDesc.width = 1
        skyDesc.height = 1
        skyDesc.arrayLength = 1
        skyDesc.usage = .shaderRead
        skyDesc.storageMode = .private
        guard let noSkyLight = device.makeTexture(descriptor: skyDesc) else {
            throw PolyMetalError.textureAllocationFailed(width: 1, height: 1)
        }
        noSkyLight.label = "MacPoly.NoSkyLight1x1"
        self.fallbackSkyLight = noSkyLight

        let emptyDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false)
        emptyDesc.usage = .shaderRead
        emptyDesc.storageMode = .shared
        guard let empty = device.makeTexture(descriptor: emptyDesc) else { throw PolyMetalError.textureAllocationFailed(width: 1, height: 1) }
        empty.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [Float16](repeating: 0, count: 4), bytesPerRow: 8)
        empty.label = "MacPoly.NothingFound1x1"
        nothingFound = empty
    }

    // MARK: - Frame Uniforms & Lighting Setup

    public func buildLightingAndFrame(
        packet: RenderPacket,
        width: Int,
        height: Int,
        shadingMode: ShadingMode,
        diagnosticMode: DiagnosticRenderMode = .none,
        bakedLight: Bool = false,
        transparentBackground: Bool = false,
        xRay: Bool = false,
        jitterPixels: SIMD2<Float> = .zero,
        forRender: Bool = false,
        highContrast: Bool = false,
        keptShadows: KeptShadows? = nil,
        turn: Float = 0,
        fewerSamples: Bool = false
    ) -> (frame: FrameUniforms, lights: [LightUniform], hasShadowLight: Bool) {
        let env = packet.environment
        let useStudioRig = (shadingMode == .materialPreview) || env.studioPreviewOverride

        var gpuLights: [LightUniform] = []
        gpuLights.reserveCapacity(ShaderConstants.maxLights)

        var shadowLightDir: SIMD3<Double>? = nil, sunWidth = 0.0

        if useStudioRig {
            // Deterministic 3-point studio preview lighting rig (SURF-03)
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(-0.45, -0.75, -0.48)),
                range: 0,
                color: SIMD3<Float>(1.0, 0.98, 0.96),
                intensity: 4.5,
                castsShadows: false
            ))
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(0.75, -0.30, -0.40)),
                range: 0,
                color: SIMD3<Float>(0.85, 0.92, 1.0),
                intensity: 1.6,
                castsShadows: false
            ))
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(0.10, -0.35, 0.93)),
                range: 0,
                color: SIMD3<Float>(0.95, 0.97, 1.0),
                intensity: 1.8,
                castsShadows: false
            ))
        } else {
            for light in packet.lights {
                let visible = forRender ? light.renderVisible : light.viewportVisible
                guard visible, light.intensity > 0.0 else { continue }
                guard gpuLights.count < ShaderConstants.maxLights else { break }

                let kindCode: UInt32
                var innerOrWidth = Float(light.innerCosine)
                var outerOrHeight = Float(light.outerCosine)
                var rollRad: Float = 0.0
                let dir = SIMD3<Float>(
                    Float(light.worldDirection.x),
                    Float(light.worldDirection.y),
                    Float(light.worldDirection.z)
                )
                switch light.kind {
                case .directional: kindCode = 0
                case .point: kindCode = 1
                case .spot: kindCode = 2
                case .area(let width, let height):
                    kindCode = 3
                    innerOrWidth = Float(max(width, 1e-3))
                    outerOrHeight = Float(max(height, 1e-3))
                    let rightF = SIMD3<Float>(Float(light.worldRight.x), Float(light.worldRight.y), Float(light.worldRight.z))
                    rollRad = LightUniform.computeAreaRollRadians(direction: dir, right: rightF)
                }

                let color = SIMD3<Float>(
                    Float(light.linearColor.x),
                    Float(light.linearColor.y),
                    Float(light.linearColor.z)
                )
                let castsShadow = (kindCode == 0) && light.castsShadows && (shadowLightDir == nil)
                if castsShadow {
                    shadowLightDir = light.worldDirection
                    sunWidth = light.shaping.sunAngleDegrees
                }

                gpuLights.append(LightUniform(
                    position: light.cameraRelativePosition,
                    kind: kindCode,
                    direction: dir,
                    range: Float(light.range ?? 0.0),
                    color: color,
                    intensity: Float(light.intensity),
                    innerCos: innerOrWidth,
                    outerCos: outerOrHeight,
                    castsShadows: castsShadow,
                    areaRollRadians: rollRad
                ))
            }

            // Key/fill/rim preset provides studio lighting when the scene defines no lights
            if gpuLights.isEmpty && env.preset == .keyFillRim && (shadingMode == .sceneLit || shadingMode == .pathTraced) {
                gpuLights.append(LightUniform(
                    position: .zero,
                    kind: 0,
                    direction: simd_normalize(SIMD3<Float>(-0.5, -0.75, -0.45)),
                    range: 0,
                    color: SIMD3<Float>(1.0, 0.97, 0.93),
                    intensity: 4.5
                ))
                gpuLights.append(LightUniform(
                    position: .zero,
                    kind: 0,
                    direction: simd_normalize(SIMD3<Float>(0.7, -0.25, -0.5)),
                    range: 0,
                    color: SIMD3<Float>(0.80, 0.88, 1.0),
                    intensity: 1.4
                ))
                gpuLights.append(LightUniform(
                    position: .zero,
                    kind: 0,
                    direction: simd_normalize(SIMD3<Float>(0.0, -0.4, 0.92)),
                    range: 0,
                    color: SIMD3<Float>(1.0, 0.99, 0.96),
                    intensity: 1.6
                ))
            }
        }

        if diagnosticMode == .none, shadingMode != .wireframe { FireLight.add(to: &gpuLights, packet: packet, forRender: forRender) }

        let lightCount = UInt32(gpuLights.count)
        while gpuLights.count < ShaderConstants.maxLights {
            gpuLights.append(LightUniform())
        }

        // Environment sky/ground colors by preset
        let (skyRGB, groundRGB): (SIMD3<Float>, SIMD3<Float>) = {
            if useStudioRig {
                return (SIMD3<Float>(0.92, 0.94, 0.98), SIMD3<Float>(0.24, 0.24, 0.25))
            }
            switch env.preset {
            case .studio:
                return (SIMD3<Float>(0.90, 0.93, 0.97), SIMD3<Float>(0.22, 0.22, 0.23))
            case .daylight:
                return (SIMD3<Float>(0.68, 0.86, 1.18), SIMD3<Float>(0.26, 0.23, 0.19))
            case .sunset:
                return (SIMD3<Float>(1.15, 0.58, 0.34), SIMD3<Float>(0.22, 0.14, 0.11))
            case .courtyard:
                return (SIMD3<Float>(0.76, 0.86, 1.02), SIMD3<Float>(0.34, 0.28, 0.22))
            case .auroraNight:
                return (SIMD3<Float>(0.12, 0.56, 0.44), SIMD3<Float>(0.04, 0.08, 0.12))
            case .cosmicNebula:
                return (SIMD3<Float>(0.48, 0.24, 0.58), SIMD3<Float>(0.08, 0.14, 0.28))
            case .marsDustSky:
                return (SIMD3<Float>(0.92, 0.48, 0.26), SIMD3<Float>(0.34, 0.16, 0.09))
            case .emeraldForest:
                return (SIMD3<Float>(0.42, 0.68, 0.34), SIMD3<Float>(0.14, 0.24, 0.10))
            case .alpineDawn:
                return (SIMD3<Float>(1.18, 0.68, 0.58), SIMD3<Float>(0.36, 0.24, 0.32))
            case .imperialTwilight:
                return (SIMD3<Float>(0.34, 0.28, 0.64), SIMD3<Float>(0.18, 0.10, 0.14))
            case .tropicalLagoon:
                return (SIMD3<Float>(0.68, 0.94, 1.18), SIMD3<Float>(0.14, 0.44, 0.48))
            case .cyberRainStorm:
                return (SIMD3<Float>(0.24, 0.26, 0.56), SIMD3<Float>(0.08, 0.10, 0.20))
            case .andeanCloudSea:
                return (SIMD3<Float>(0.82, 0.92, 1.16), SIMD3<Float>(0.42, 0.36, 0.30))
            case .goldenSaharaDunes:
                return (SIMD3<Float>(1.28, 0.72, 0.38), SIMD3<Float>(0.46, 0.24, 0.12))
            case .bioluminescentTwilight:
                return (SIMD3<Float>(0.18, 0.42, 0.72), SIMD3<Float>(0.05, 0.18, 0.24))
            case .sunlitCoralAtoll:
                return (SIMD3<Float>(0.52, 0.94, 1.24), SIMD3<Float>(0.12, 0.52, 0.58))
            case .snowyMountainPeak:
                return (SIMD3<Float>(0.76, 0.92, 1.28), SIMD3<Float>(0.68, 0.74, 0.84))
            case .enchantedBiolumForest:
                return (SIMD3<Float>(0.10, 0.36, 0.42), SIMD3<Float>(0.04, 0.14, 0.12))
            case .keyFillRim:
                return (SIMD3<Float>(0.80, 0.84, 0.90), SIMD3<Float>(0.16, 0.16, 0.18))
            case .transparent:
                return (SIMD3<Float>(0.88, 0.90, 0.94), SIMD3<Float>(0.20, 0.20, 0.22))
            }
        }()

        let effectiveTransparent = transparentBackground || (env.preset == .transparent && forRender)
        let bgRGB: SIMD3<Float> = {
            if effectiveTransparent {
                return .zero
            }
            if useStudioRig {
                return SIMD3<Float>(0.14, 0.145, 0.155)
            }
            return SIMD3<Float>(
                Float(env.backgroundColor.x),
                Float(env.backgroundColor.y),
                Float(env.backgroundColor.z)
            )
        }()

        let ambientIntensity: Float = useStudioRig ? 0.45 : Float(max(0.0, env.ambientIntensity))
        let exposureLinear = Float(exp2(env.exposureStops))

        // NDC jitter offset: pixel offset in [-0.5, 0.5] mapped to NDC [-1, 1]
        let jitterNdcX = (jitterPixels.x * 2.0) / Float(max(width, 1))
        let jitterNdcY = (-jitterPixels.y * 2.0) / Float(max(height, 1))

        let enableShadows = (shadingMode == .sceneLit || shadingMode == .pathTraced) && (diagnosticMode == .none) && (shadowLightDir != nil)
        let shadingCode: UInt32
        switch shadingMode {
        case .wireframe: shadingCode = 0
        case .solid: shadingCode = 1
        case .materialPreview: shadingCode = 2
        case .sceneLit, .pathTraced: shadingCode = 3
        }

        var frameFlags: UInt32 = 0
        if xRay { frameFlags |= FrameUniforms.flagXRay }
        if bakedLight { frameFlags |= FrameUniforms.flagBakedLight }
        if useStudioRig { frameFlags |= FrameUniforms.flagStudioOverride }
        if Self.showsFullSky(packet, studio: useStudioRig) {
            frameFlags |= FrameUniforms.flagSurfaceSky
        }
        if highContrast { frameFlags |= FrameUniforms.flagHighContrast }
        if packet.calibratedLighting && !useStudioRig { frameFlags |= FrameUniforms.flagCalibrated }

        // Double-precision inverse of camera-relative viewProjMatrix for exact skybox ray reconstruction
        var shiftToWorld = matrix_identity_double4x4
        let camPos = packet.cameraPositionWorld
        shiftToWorld.columns.3 = SIMD4<Double>(camPos.x, camPos.y, camPos.z, 1.0)
        let crViewProjDouble = packet.activeCamera.projMatrix * (packet.activeCamera.viewMatrix * shiftToWorld)
        let crInvVPDouble = crViewProjDouble.inverse
        let invViewProjFloat: simd_float4x4 = crInvVPDouble.isFinite
            ? simd_float4x4(columns: (
                SIMD4<Float>(Float(crInvVPDouble.columns.0.x), Float(crInvVPDouble.columns.0.y), Float(crInvVPDouble.columns.0.z), Float(crInvVPDouble.columns.0.w)),
                SIMD4<Float>(Float(crInvVPDouble.columns.1.x), Float(crInvVPDouble.columns.1.y), Float(crInvVPDouble.columns.1.z), Float(crInvVPDouble.columns.1.w)),
                SIMD4<Float>(Float(crInvVPDouble.columns.2.x), Float(crInvVPDouble.columns.2.y), Float(crInvVPDouble.columns.2.z), Float(crInvVPDouble.columns.2.w)),
                SIMD4<Float>(Float(crInvVPDouble.columns.3.x), Float(crInvVPDouble.columns.3.y), Float(crInvVPDouble.columns.3.z), Float(crInvVPDouble.columns.3.w))
            ))
            : matrix_identity_float4x4

        let hdriRotationRadians = Float(env.hdriRotationDegrees * .pi / 180.0)
        let hdriBackgroundBlur = Float(min(max(env.hdriBackgroundBlur, 0.0), 1.0))
        let hdriVisibleInBackground = NightStars.visible(!effectiveTransparent && env.hdriVisibleInBackground && diagnosticMode == .none, env, images: packet.images)

        let clear = diagnosticMode != .none || shadingCode < 2, air = Self.air(packet)
        let fogColorAndDensity = SIMD4(air.color.x, air.color.y, air.color.z, clear ? 0 : air.color.w), fogHeightParams = air.height

        var frame = FrameUniforms(
            viewProjMatrix: packet.activeCamera.cameraRelativeViewProjMatrix,
            viewMatrix: packet.activeCamera.cameraRelativeViewMatrix,
            invViewProjMatrix: invViewProjFloat,
            backgroundColor: SIMD4<Float>(bgRGB, effectiveTransparent ? 1.0 : 0.0),
            envSkyColor: SIMD4<Float>(useStudioRig ? 1 : Float(env.nightLift), skyRGB.y, skyRGB.z, ambientIntensity),
            envGroundColor: SIMD4<Float>(groundRGB, exposureLinear),
            viewportParams: SIMD4<Float>(Float(width), Float(height), jitterNdcX, jitterNdcY),
            shadowParams: SIMD4<Float>(
                enableShadows ? 1.0 : 0.0,
                1.0 / Float(ShaderConstants.shadowMapSize),
                0.0018,
                0.015
            ),
            hdriRotationRadians: hdriRotationRadians,
            hdriBackgroundBlur: hdriBackgroundBlur,
            hdriVisibleInBackground: hdriVisibleInBackground,
            ambientIntensity: ambientIntensity,
            fogColorAndDensity: fogColorAndDensity,
            fogHeightParams: fogHeightParams,
            lightCount: lightCount,
            shadingMode: shadingCode,
            diagnosticMode: diagnosticMode.rawValue,
            flags: frameFlags
        )

        if let dir = shadowLightDir, enableShadows {
            let space = ShadowSpace(direction: dir, bounds: packet.sceneBounds)
            frame.placeShadows(space, packet: packet, forRender: forRender, kept: keptShadows)
            if sunWidth > 0, packet.sceneBounds.isValid {
                frame.shadowUse.w = Float(tan(min(sunWidth, 90) * .pi / 360) * space.depth / space.width)
                frame.shadowParams.w = Float(packet.sceneBounds.max.y - packet.cameraPositionWorld.y)
                // As on the stage: 3 asks for fewer samples, and the rest turns their pattern.
                frame.shadowParams.x = (fewerSamples ? 3 : 2) + turn
            }
        }
        frame.shadowUse.z = packet.materials.values.contains(where: ClearShadows.lets) ? 1 : 0
        let water = FrameUniforms.waterLight(packet)
        frame.waterLight = SIMD4(Float(packet.cameraPositionWorld.x), Float(packet.cameraPositionWorld.z), water.seconds, water.strength)

        return (frame, gpuLights, enableShadows)
    }

    /// Whether polished surfaces reflect the sky as brightly as in final pictures, however faint the ambient light is.
    /// A built-in or calculated sky has no picture, so it counts while it can be seen.
    static func showsFullSky(_ packet: RenderPacket, studio: Bool) -> Bool {
        let environment = packet.environment
        return packet.realisticSurfaces && !packet.calibratedLighting && !studio
            && (environment.hdriImageID != nil || environment.hdriVisibleInBackground)
    }

    /// The color and density of the air, and how it thins out with height, as the shaders want them.
    static func air(_ packet: RenderPacket) -> (color: SIMD4<Float>, height: SIMD4<Float>) {
        let air = packet.environment.atmosphere
        return (SIMD4(SIMD3<Float>(simd_max(air.fogColor, .zero)), Float(max(0, air.fogDensity))),
                SIMD4(Float(max(0, air.fogHeightFalloff)), Float(air.fogBaseHeight - packet.cameraPositionWorld.y),
                      Float(max(0, air.fogStartDistance)), Float(min(max(air.fogMaxOpacity, 0), 1))))
    }

    // MSL also accepts ordinary instance pages. Bind a dummy resource for
    // the unused placement argument so Metal validation remains enabled.
    private static func bindOrdinary(_ encoder: any MTLRenderCommandEncoder, fragment: Bool = false) {
        var dummy = GPUPlacement(RenderPlacement(localMatrix: matrix_identity_float4x4, stableID: 0))
        encoder.setVertexBytes(&dummy, length: MemoryLayout<GPUPlacement>.stride, index: ShaderBufferIndex.placements)
        if fragment {
            encoder.setFragmentBytes(&dummy, length: MemoryLayout<GPUPlacement>.stride, index: ShaderBufferIndex.placements)
        }
    }

    /// Final pictures always show both sides. For a closed shape that makes no difference, so its backs are left out.
    private func showsBacks(_ surface: SurfaceBinding, _ mesh: GPUMeshBuffers, _ slot: UInt32) -> Bool {
        surface.doubleSided || mesh.isOpen(slot)
    }

    private enum BatchPass { case shaded, shadow, wire, pick, overlay }

    @discardableResult
    private func drawBatches(
        _ pass: BatchPass, _ encoder: any MTLRenderCommandEncoder, packet: RenderPacket, table: ViewportDrawTable?,
        forRender: Bool = false, includeSelectionTint: Bool = false, xRay: Bool = false,
        skipLocked: Bool = false, only: ObjectID? = nil, outlinesOnly: Bool = false,
        part: SurfacePart = .solid, glassApart: Bool = false, exits: Bool = false, clearShadow: Bool = false, binder: MaterialBinder? = nil,
        takes: ((SurfaceBinding) -> Bool)? = nil
    ) -> PassMetrics {
        guard !packet.instanceBatches.isEmpty else { return PassMetrics() }
        let wire = pass == .wire || pass == .overlay
        var metrics = PassMetrics()
        for batch in packet.instanceBatches {
            let host = batch.prototype
            guard forRender ? host.renderVisible : host.viewportVisible,
                  !skipLocked || !host.locked, only == nil || only == host.objectID,
                  let mesh = packet.meshes[host.contentKey],
                  let gpu = buffers(for: mesh, object: host.objectID, table: table),
                  let indexBuffer = wire ? gpu.wireIndexBuffer : gpu.indexBuffer,
                  let page = cache.placementPage(batch, documentID: packet.documentID) else { continue }
            if outlinesOnly && !host.isSelected && !host.hasInvalidModifier && page.selectedPlacement == nil { continue }
            var inst = Self.makeInstanceUniforms(instance: host, includeSelectionTint: includeSelectionTint,
                                                 xRay: xRay, pickMode: 0)
            // A host can be the active object while only one placement is selected.
            if !host.isSelected && host.isActive && !host.hasInvalidModifier {
                inst.flags &= ~InstanceUniforms.flagActive
                inst.selectionTint = .zero
            }
            inst.flags |= InstanceUniforms.flagProcedural
            // Pick IDs survive the split by winding. Zero means no focused placement.
            if let index = batch.sharedPlacements?.selectedIndex {
                inst.pad0 = batch.placements[index].pickID
            }
            if includeSelectionTint { inst.flags |= InstanceUniforms.flagSelectionTint }
            if outlinesOnly { inst.flags |= InstanceUniforms.flagOutlineOnly }
            if pass == .overlay && !outlinesOnly && inst.selectionTint.w == 0 {
                inst.selectionTint = SIMD4<Float>(0.12, 0.14, 0.18, 0.45)
            }
            encoder.setVertexBuffer(gpu.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
            encoder.setVertexBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
            if pass == .shaded {
                encoder.setFragmentBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
            }
            for mirrored in [false, true] {
                let count = mirrored ? page.negativeCount : page.positiveCount
                guard count > 0 else { continue }
                let offset = mirrored ? page.positiveCount * MemoryLayout<GPUPlacement>.stride : 0
                encoder.setVertexBuffer(page.buffer, offset: offset, index: ShaderBufferIndex.placements)
                if wire {
                    guard gpu.wireIndexCount > 0 else { continue }
                    encoder.drawIndexedPrimitives(type: .line, indexCount: gpu.wireIndexCount, indexType: .uint32,
                                                  indexBuffer: indexBuffer, indexBufferOffset: 0, instanceCount: count)
                    metrics.drawCalls += 1
                    metrics.triangleCount += mesh.triangleCount * count
                    continue
                }
                if pass == .shaded {
                    encoder.setFragmentBuffer(page.buffer, offset: offset, index: ShaderBufferIndex.placements)
                }
                guard let binder else { continue }
                encoder.setFrontFacing(host.hasNegativeScale != mirrored ? .clockwise : .counterClockwise)
                for range in gpu.submeshes where range.indexCount > 0 {
                    let surface = binder.surface(host, slot: range.materialSlot, hash: mesh.renderCacheKey)
                    if pass == .shaded && surface.part(glassApart: glassApart) != part || takes?(surface) == false { continue }
                    if pass == .shadow && surface.letsLight != clearShadow { continue }
                    binder.bind(surface)
                    encoder.setCullMode(exits ? .front : clearShadow || xRay || showsBacks(surface, gpu, range.materialSlot) ? .none : .back)
                    encoder.drawIndexedPrimitives(type: .triangle, indexCount: range.indexCount, indexType: .uint32,
                                                  indexBuffer: indexBuffer,
                                                  indexBufferOffset: range.indexOffset * MemoryLayout<UInt32>.stride,
                                                  instanceCount: count)
                    metrics.drawCalls += 1
                    metrics.triangleCount += (range.indexCount / 3) * count
                }
            }
        }
        return metrics
    }

    // MARK: - Pass 1: Directional Shadow Map Pass

    /// Returns false when something could not be drawn, such as a mesh still waiting for memory.
    /// `layers` limits the work to some of the pictures: 0 is the whole scene, 1 and 2 are the sharper ones of `ShadowWindows`.
    @discardableResult
    public func encodeShadowPass(
        commandBuffer: any MTLCommandBuffer,
        packet: RenderPacket,
        frameUniforms: FrameUniforms,
        shadowMap: any MTLTexture,
        forRender: Bool,
        viewportTable: ViewportDrawTable? = nil,
        layers: [Int]? = nil
    ) -> Bool {
        let table = viewportTable?.packetIdentity == packet.packetIdentity ? viewportTable : nil
        guard let maps = table?.paintMaps ?? cache.maps(packet) else { return false }
        let windows = frameUniforms.shadowWindows.prefix(shadowMap.arrayLength - 1)
        let clear = frameUniforms.shadowUse.z > 0.5 ? pipelines.clearShadows : nil
        let clearPipeline = try? clear?.pipeline(), clearPictures = clearPipeline == nil ? nil : clear?.pictures(layers: 1 + windows.count)
        var meshes: [String: PassMesh] = [:]
        var complete = clear == nil || clearPictures != nil
        for layer in layers ?? Array(0...windows.count) where layer <= windows.count {
            var frame = frameUniforms
            if layer > 0 { frame.lightViewProjMatrix = ShadowWindows.matrix(windows[layer - 1], frameUniforms.lightViewProjMatrix) }
            let passDesc = MTLRenderPassDescriptor()
            passDesc.depthAttachment.texture = shadowMap
            passDesc.depthAttachment.slice = layer
            passDesc.depthAttachment.loadAction = .clear
            passDesc.depthAttachment.storeAction = .store
            passDesc.depthAttachment.clearDepth = 1.0
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return false }
            encoder.label = "MacPoly.ShadowPass"
            encoder.setRenderPipelineState(pipelines.shadowPipeline)
            encoder.setDepthStencilState(pipelines.depthLessWrite)
            // The lookup lifts each place off its surface, so casters need only a little.
            let pixel = layer == 0 ? frame.shadowUse.y : windows[layer - 1].w
            encoder.setDepthBias(1.5, slopeScale: 0.5, clamp: 2 * pixel * frame.shadowUse.x)
            let binder = MaterialBinder(encoder: encoder, maps: maps, cache: cache)
            binder.pipelines = (pipelines.shadowOpaquePipeline, pipelines.shadowOpaquePipeline, pipelines.shadowPipeline)
            complete = drawCasters(encoder, packet: packet, frame: frame, clear: false, windowed: layer > 0, forRender: forRender, table: table,
                                   binder: binder, meshes: &meshes) && complete
            encoder.endEncoding()

            guard let clear, let clearPipeline, let clearPictures,
                  let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: clear.pass(clearPictures, layer: layer)) else { continue }
            encoder.label = "MacPoly.ClearShadowPass"
            encoder.setRenderPipelineState(clearPipeline)
            let clearBinder = MaterialBinder(encoder: encoder, maps: maps, cache: cache)
            clearBinder.pipelines = (clearPipeline, clearPipeline, clearPipeline)
            complete = drawCasters(encoder, packet: packet, frame: frame, clear: true, windowed: layer > 0, forRender: forRender, table: table,
                                   binder: clearBinder, meshes: &meshes) && complete
            encoder.endEncoding()
        }
        for batch in packet.instanceBatches where forRender ? batch.prototype.renderVisible : batch.prototype.viewportVisible {
            if passMesh(batch.prototype.contentKey, object: batch.prototype.objectID, packet: packet, table: table,
                        known: &meshes)?.gpu.indexBuffer == nil
                || cache.placementPage(batch, documentID: packet.documentID) == nil { complete = false }
        }
        return complete
    }

    /// Draws everything that stops light, or with `clear` everything that takes only some of it.
    private func drawCasters(_ encoder: any MTLRenderCommandEncoder, packet: RenderPacket, frame: FrameUniforms, clear: Bool, windowed: Bool, bothSides: Bool = false,
                             forRender: Bool, table: ViewportDrawTable?, binder: MaterialBinder, meshes: inout [String: PassMesh],
                             reaches: ((RenderInstance) -> Bool)? = nil) -> Bool {
        var complete = true, frame = frame
        Self.bindOrdinary(encoder)
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
        let light = frame.lightViewProjMatrix
        let reach = simd_length(SIMD3(light[0][0], light[1][0], light[2][0]))
        for instance in packet.instances {
            guard forRender ? instance.renderVisible : instance.viewportVisible else { continue }
            if let reaches, !reaches(instance) { continue }
            if windowed {
                // A sharper picture needs only what throws a shadow into it.
                let at = light * SIMD4(SIMD3<Float>(instance.worldBounds.center - packet.cameraPositionWorld), 1)
                let edge = 1 + Float(instance.worldBounds.diagonal / 2) * reach
                if abs(at.x) > edge || abs(at.y) > edge { continue }
            }
            guard let mesh = passMesh(instance.contentKey, object: instance.objectID, packet: packet, table: table, known: &meshes),
                  let indexBuffer = mesh.gpu.indexBuffer else {
                complete = false
                continue
            }
            let gpuMesh = mesh.gpu

            var inst = Self.makeInstanceUniforms(instance: instance, includeSelectionTint: false, xRay: false, pickMode: 0)
            encoder.setVertexBuffer(gpuMesh.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
            encoder.setVertexBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
            encoder.setFrontFacing(instance.hasNegativeScale ? .clockwise : .counterClockwise)

            for submesh in gpuMesh.submeshes where submesh.indexCount > 0 {
                let surface = binder.surface(instance, slot: submesh.materialSlot, hash: mesh.hash)
                guard surface.letsLight == clear else { continue }
                binder.bind(surface)
                encoder.setCullMode(bothSides || clear || showsBacks(surface, gpuMesh, submesh.materialSlot) ? .none : .back)

                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: submesh.indexCount,
                    indexType: .uint32,
                    indexBuffer: indexBuffer,
                    indexBufferOffset: submesh.indexOffset * MemoryLayout<UInt32>.stride
                )
            }
        }
        drawBatches(.shadow, encoder, packet: packet, table: table, forRender: forRender, clearShadow: clear, binder: binder)
        return complete
    }

    /// The depth of everything seen along `frame.lightViewProjMatrix`. With `clear` it holds glass, water and thin leaves too.
    func encodeDepth(commandBuffer: any MTLCommandBuffer, packet: RenderPacket, frame: FrameUniforms, texture: any MTLTexture, clear: Bool, windowed: Bool,
                     forRender: Bool, table: ViewportDrawTable?) -> Bool {
        let table = table?.packetIdentity == packet.packetIdentity ? table : nil
        guard let maps = table?.paintMaps ?? cache.maps(packet) else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = texture
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store
        pass.depthAttachment.clearDepth = 1
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        defer { encoder.endEncoding() }
        encoder.label = "MacPoly.Depth"
        encoder.setRenderPipelineState(pipelines.shadowPipeline)
        encoder.setDepthStencilState(pipelines.depthLessWrite)
        let binder = MaterialBinder(encoder: encoder, maps: maps, cache: cache)
        binder.pipelines = (pipelines.shadowOpaquePipeline, pipelines.shadowOpaquePipeline, pipelines.shadowPipeline)
        var meshes: [String: PassMesh] = [:], complete = true
        for part in clear ? [false, true] : [false] {
            complete = drawCasters(encoder, packet: packet, frame: frame, clear: part, windowed: windowed, bothSides: true, forRender: forRender, table: table,
                                   binder: binder, meshes: &meshes) && complete
        }
        return complete
    }

    // MARK: - Shadows of Lamps

    /// Draws what each lamp of the plan sees. Clear and see-through things throw no shadow here. Returns false when something was missing.
    @discardableResult
    func encodeLampShadows(_ plan: LampShadowPlan, only: [Int]? = nil, texture: any MTLTexture, commandBuffer: any MTLCommandBuffer, packet: RenderPacket,
                           frameUniforms: FrameUniforms, viewportTable: ViewportDrawTable? = nil) -> Bool {
        let table = viewportTable?.packetIdentity == packet.packetIdentity ? viewportTable : nil
        guard let maps = table?.paintMaps ?? cache.maps(packet) else { return false }
        var meshes: [String: PassMesh] = [:], complete = true
        for index in only ?? Array(plan.lamps.indices) {
            let lamp = plan.lamps[index]
            for side in lamp.pictures.indices where lamp.pictures[side] != LampShadowPlan.empty {
                let pass = MTLRenderPassDescriptor()
                pass.depthAttachment.texture = texture
                pass.depthAttachment.slice = Int(lamp.pictures[side])
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.storeAction = .store
                pass.depthAttachment.clearDepth = 1
                guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
                encoder.label = "MacPoly.LampShadow"
                encoder.setRenderPipelineState(pipelines.shadowPipeline)
                encoder.setDepthStencilState(pipelines.depthLessWrite)
                encoder.setDepthBias(1, slopeScale: 1, clamp: 0.002)
                let binder = MaterialBinder(encoder: encoder, maps: maps, cache: cache)
                binder.pipelines = (pipelines.shadowOpaquePipeline, pipelines.shadowOpaquePipeline, pipelines.shadowPipeline)
                var frame = frameUniforms
                frame.lightViewProjMatrix = lamp.matrix(side, from: packet.cameraPositionWorld)
                complete = drawCasters(encoder, packet: packet, frame: frame, clear: false, windowed: false, forRender: plan.forRender, table: table,
                                       binder: binder, meshes: &meshes, reaches: { lamp.sees($0.worldBounds, side: side) }) && complete
                encoder.endEncoding()
            }
        }
        return complete
    }

    /// Fills the close map with the part of the scene that throws shadows into `area`.
    @discardableResult
    func encodeCloseShadow(_ area: CloseShadow.Area, commandBuffer: any MTLCommandBuffer, packet: RenderPacket, frameUniforms: FrameUniforms,
                           texture: any MTLTexture, forRender: Bool, viewportTable: ViewportDrawTable? = nil) -> Bool {
        var frame = frameUniforms
        frame.lightViewProjMatrix = area.crop * frame.lightViewProjMatrix
        // Its pixels are smaller, and the pictures of what clear things let through belong to the large map.
        frame.shadowUse.y *= area.half
        frame.shadowUse.z = 0
        return encodeShadowPass(commandBuffer: commandBuffer, packet: packet, frameUniforms: frame, shadowMap: texture,
                                forRender: forRender, viewportTable: viewportTable)
    }

    // MARK: - Pass 2: Main Linear HDR Scene Pass

    @discardableResult
    public func encodeScenePass(
        commandBuffer: any MTLCommandBuffer,
        packet: RenderPacket,
        frameUniforms: FrameUniforms,
        lights: [LightUniform],
        colorTarget: any MTLTexture,
        depthTarget: any MTLTexture,
        shadowMap: (any MTLTexture)?,
        shadingMode: ShadingMode,
        xRay: Bool,
        forRender: Bool,
        includeSelectionTint: Bool,
        backdrop: ViewportBackdrop? = nil,
        stage: StageFrame? = nil,
        preparesSkyLight: Bool = true,
        viewportTable: ViewportDrawTable? = nil,
        volumes: VolumeScene? = nil,
        showsVolumes: Bool = true,
        volumePicture: Int? = nil,
        volumeRest: VolumeRest? = nil,
        closeShadow: CloseShadow? = nil,
        quickVolumes: Bool = false,
        ordersGlassLater: Bool = false,
        reflections: ScreenMirror.Frame? = nil,
        clearMirrors: Bool = false,
        turns: Bool = false,
        flat: FlatMirror? = nil,
        showsGlass: Bool = true,
        shows: ((RenderInstance) -> Bool)? = nil,
        lampShadows: LampShadows? = nil,
        turn: Float = 0
    ) -> PassMetrics {
        let table = viewportTable?.packetIdentity == packet.packetIdentity ? viewportTable : nil
        guard let maps = table?.paintMaps ?? cache.maps(packet) else { return PassMetrics() }
        var metrics = PassMetrics()
        // Callers that split the work over several command buffers prepare the volumes and draw them on their own.
        let smoke = !showsVolumes ? nil : volumes ?? self.volumes.prepare(commandBuffer: commandBuffer, packet: packet, frame: frameUniforms, lights: lights, forRender: forRender, shadingMode: shadingMode)
        // Rain and snow need the light of the finished scene, so views that only show shapes go without.
        let showsWeather = packet.environment.weather != nil && !xRay && frameUniforms.diagnosticMode == 0
            && (shadingMode == .sceneLit || shadingMode == .materialPreview || shadingMode == .pathTraced)
        let falling = !showsWeather ? nil : weather.prepare(packet, encoder: self, commandBuffer: commandBuffer, frame: frameUniforms, forRender: forRender, table: table)

        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = colorTarget
        passDesc.colorAttachments[0].loadAction = .clear
        passDesc.colorAttachments[0].storeAction = .store
        let transparentBg = frameUniforms.backgroundColor.w > 0.5
        if transparentBg {
            passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        } else {
            passDesc.colorAttachments[0].clearColor = MTLClearColor(
                red: Double(frameUniforms.backgroundColor.x),
                green: Double(frameUniforms.backgroundColor.y),
                blue: Double(frameUniforms.backgroundColor.z),
                alpha: 1.0
            )
        }

        passDesc.depthAttachment.texture = depthTarget
        passDesc.depthAttachment.loadAction = .clear
        passDesc.depthAttachment.storeAction = .store
        passDesc.depthAttachment.clearDepth = 1.0

        let hdriTex = stage?.panorama ?? cache.hdriTexture(for: packet.environment, images: packet.images)
        let light = preparesSkyLight ? skyLight.texture(for: hdriTex, queue: commandBuffer.commandQueue, pipelines: pipelines, cache: cache) : nil

        let prepared = !forRender && includeSelectionTint && table?.xRay == xRay ? table : nil
        var visibleInstances = prepared?.visible ?? packet.frustumCulledInstances(forRender: forRender)
        if let shows { visibleInstances = visibleInstances.filter(shows) }
        var frame = frameUniforms
        let boundShadow = (shadowMap ?? fallbackShadowTexture).asShadows(layered: true)
        let clearShadows = shadowMap != nil && frame.shadowUse.z > 0.5
        // Surfaces near smoke do not mirror their neighbors yet.
        let supportsMirrors = smoke == nil && !xRay && frame.diagnosticMode == 0 && (shadingMode == .sceneLit || shadingMode == .materialPreview)
        let look = supportsMirrors ? reflections : nil
        let clearMirrors = clearMirrors && supportsMirrors
        // The largest flat mirror gets a picture of its own. The stage has a ground that does not know about it yet.
        var flatPicture: FlatMirror.Picture?
        // Skip a second traversal of the visible meshes when there is no mirror to draw.
        if let flat, stage == nil, look != nil || (maps.hasClear && clearMirrors),
           let plane = flat.plane(in: packet, instances: visibleInstances, shiny: { instance, mesh in
               guard let gpu = buffers(for: mesh, object: instance.objectID, table: table) else { return [] }
               return gpu.submeshes.compactMap { part -> (slot: UInt32, light: Double)? in
                   let slot = Int(part.materialSlot), id = slot < instance.materialSlots.count ? instance.materialSlots[slot] : nil
                   let surface = maps.surface(id, hash: mesh.renderCacheKey, cache: cache)
                   guard (look != nil && surface.isShiny == true) || (clearMirrors && surface.isClear && surface.isSmooth) else { return nil }
                   let ior = Double(max(surface.uniforms.clearcoatTransmissionParams.w, 1)), glass = pow((ior - 1) / (ior + 1), 2), metal = Double(surface.uniforms.pbrParams.x)
                   return (part.materialSlot, max(surface.uniforms.clearcoatTransmissionParams.x > 0.05 ? 0.04 : 0, glass + (1 - glass) * metal))
               }
           }) {
            let divisor = turns ? 2 : 1
            flatPicture = flat.picture(plane, packet: packet, frame: frame, lights: lights, width: (colorTarget.width + divisor - 1) / divisor, height: (colorTarget.height + divisor - 1) / divisor,
                                       cache: cache, catalog: pipelines, on: commandBuffer) { packet, frame, lights, color, depth in
                _ = encodeScenePass(commandBuffer: commandBuffer, packet: packet, frameUniforms: frame, lights: lights, colorTarget: color, depthTarget: depth, shadowMap: shadowMap,
                                    shadingMode: shadingMode, xRay: false, forRender: forRender, includeSelectionTint: false, preparesSkyLight: preparesSkyLight, showsVolumes: false, showsGlass: false,
                                    shows: { instance in packet.meshes[instance.contentKey].map { !plane.hides(instance, $0.localBounds) } ?? true })
            }
        }
        let solidMirror = look.flatMap { look in
            mirrorSearch(look.mirror.search, for: visibleInstances, .solid, in: look.source, look.uniforms, flat: flatPicture, divisor: look.divisor, commandBuffer: commandBuffer, like: colorTarget,
                         packet: packet, frame: frame, maps: maps, table: table, prepared: prepared, forRender: forRender, shadow: boundShadow,
                         finish: stage.map { ($0.finish, packet.instances.count) })
        }

        guard var encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else {
            return metrics
        }
        encoder.label = "MacPoly.MainSceneHDR"

        // Haze lies over an empty background too, as in final pictures.
        // Optional fullscreen HDRI skybox background (sceneLit / materialPreview, non-transparent, non-diagnostic)
        if let stage {
            stage.drawBackground(encoder, pipelines: pipelines, shadow: boundShadow, clear: pipelines.clearShadows)
        } else if !transparentBg &&
            (frame.hdriVisibleInBackground > 0.5 || frame.fogColorAndDensity.w > 1e-6) &&
            frame.diagnosticMode == 0 &&
            (shadingMode == .sceneLit || shadingMode == .materialPreview || shadingMode == .pathTraced) {
            encoder.setRenderPipelineState(pipelines.skyboxHDRPipeline)
            encoder.setDepthStencilState(pipelines.depthAlwaysNoWrite)
            encoder.setCullMode(.none)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            encoder.setFragmentTexture(hdriTex, index: ShaderTextureIndex.hdriEnv)
            encoder.setFragmentSamplerState(cache.hdriSampler, index: ShaderTextureIndex.hdriEnv)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        } else if var backdrop, !transparentBg, !forRender, frame.diagnosticMode == 0 {
            encoder.setRenderPipelineState(pipelines.backdropPipeline)
            encoder.setDepthStencilState(pipelines.depthAlwaysNoWrite)
            encoder.setCullMode(.none)
            encoder.setFragmentBytes(&backdrop, length: MemoryLayout<ViewportBackdrop>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        if shadingMode == .wireframe {
            encoder.setRenderPipelineState(pipelines.wireframeHDRPipeline)
            Self.bindOrdinary(encoder)
            encoder.setDepthStencilState(xRay ? pipelines.depthAlwaysNoWrite : pipelines.depthLessWrite)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)

            var cursor = 0
            while cursor < visibleInstances.count {
                let index = cursor
                let instance = visibleInstances[index]
                cursor += 1
                guard let evalMesh = packet.meshes[instance.contentKey],
                      let gpuMesh = buffers(for: evalMesh, object: instance.objectID, table: table),
                      let wireBuf = gpuMesh.wireIndexBuffer,
                      gpuMesh.wireIndexCount > 0 else {
                    continue
                }
                encoder.setVertexBuffer(gpuMesh.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
                let count = prepared?.runLength(from: index, mesh: gpuMesh, wire: true) ?? 1
                cursor += count - 1
                if prepared?.bind(index, encoder: encoder, fragment: false) != true {
                    var inst = Self.makeInstanceUniforms(
                        instance: instance,
                        includeSelectionTint: includeSelectionTint,
                        xRay: xRay,
                        pickMode: 0
                    )
                    encoder.setVertexBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
                }
                encoder.drawIndexedPrimitives(
                    type: .line,
                    indexCount: gpuMesh.wireIndexCount,
                    indexType: .uint32,
                    indexBuffer: wireBuf,
                    indexBufferOffset: 0,
                    instanceCount: count
                )
                metrics.drawCalls += 1
                metrics.triangleCount += evalMesh.triangleCount * count
            }

            let extra = drawBatches(.wire, encoder, packet: packet, table: table, forRender: forRender,
                                    includeSelectionTint: includeSelectionTint, xRay: xRay)
            metrics.drawCalls += extra.drawCalls
            metrics.triangleCount += extra.triangleCount
            encoder.endEncoding()
            return metrics
        }

        let studio = shadingMode == .solid && frame.diagnosticMode == 0 && !xRay && maps.supportsStudioLighting && maps.pointColors.isEmpty
        // Near smoke, surfaces also look up its shadow.
        var surface: SurfacePipelines
        if let smoke {
            surface = stage == nil ? smoke.pipelines.surfaces : smoke.pipelines.stage
        } else if stage == nil {
            surface = (pipelines.pbrOpaquePipeline, pipelines.pbrPlainPipeline, pipelines.pbrCutoutPipeline, pipelines.pbrXRayPipeline)
        } else {
            do {
                surface = try pipelines.stagePipelines()
            } catch {
                cache.recordFailure("Stage surfaces cannot be drawn: \(error.localizedDescription)")
                encoder.endEncoding()
                return metrics
            }
        }
        let soft = maps.hasSoftEdges && !studio
        let softSun = stage == nil && !studio && shadowMap != nil && frame.shadowUse.w > 0
        // Lamps throw shadows only in the light of the project itself.
        let castLamps = stage == nil && !studio && frame.diagnosticMode == 0 ? lampShadows : nil
        let lights = castLamps?.mark(lights) ?? lights
        let rippled = !studio && frame.waterLight.w > 0
        let wet = !studio && falling?.isWet == true
        let variants = smoke?.pipelines.pointColors ?? pipelines.pointColors
        // The combined variant supplies all four surfaces. Avoid compiling
        // soft edges and ink separately when those results would be discarded.
        if rippled || wet || softSun || castLamps != nil,
           let made = try? variants.pipelines(stage: stage != nil, colors: false, drawn: maps.hasInk, soft: soft,
                                              rippled: rippled, wet: wet, softSun: softSun, lamps: castLamps != nil) {
            surface = made
        } else {
            // Also the fallback if the combined shader fails. Ink keeps the
            // plain material from the soft-edge variant or the original set.
            if soft, let softer = try? variants.pipelines(stage: stage != nil, colors: false, soft: true) {
                surface = softer
            }
            if maps.hasInk, let drawn = try? variants.pipelines(stage: stage != nil, colors: false, drawn: true, soft: soft) {
                surface = (drawn.opaque, surface.plain, drawn.cutout, drawn.blended)
            }
        }
        // And for copies that differ. If that fails, they look alike.
        let varied = studio || !maps.hasVariedCopies ? nil
            : try? (smoke?.pipelines.pointColors ?? pipelines.pointColors).pipelines(stage: stage != nil, colors: false, drawn: maps.hasInk, soft: soft, varied: true, rippled: rippled, wet: wet, softSun: softSun, lamps: castLamps != nil)
        if let varied { surface.blended = varied.blended }
        encoder.setRenderPipelineState(studio ? pipelines.studioPipeline : (xRay ? surface.blended : surface.opaque))
        encoder.setDepthStencilState(xRay ? pipelines.depthLessEqualNoWrite : pipelines.depthLessWrite)
        func bindScene() -> MaterialBinder {
            if let smoke { self.volumes.bindShade(smoke, encoder: encoder) }
            Self.bindOrdinary(encoder, fragment: true)
            solidMirror?.bind(encoder)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            encoder.setFragmentTexture(hdriTex, index: ShaderTextureIndex.hdriEnv)
            encoder.setFragmentTexture(light ?? fallbackSkyLight, index: ShaderTextureIndex.skyLight)
            pipelines.clearShadows.bind(clearShadows, to: encoder, light: ShaderTextureIndex.clearShadow, depth: ShaderTextureIndex.clearShadowDepth)
            var close = closeShadow?.area.uniforms(light: frame.lightViewProjMatrix) ?? CloseShadowUniforms()
            encoder.setFragmentBytes(&close, length: MemoryLayout<CloseShadowUniforms>.stride, index: 19)
            encoder.setFragmentTexture(closeShadow?.texture ?? fallbackShadowTexture, index: 18)
            if wet, let falling { falling.bindCover(to: encoder) }
            if let castLamps {
                var shadows = castLamps.uniforms(from: packet.cameraPositionWorld, turn: turn)
                encoder.setFragmentBytes(&shadows, length: MemoryLayout<LampShadowUniforms>.stride, index: 21)
                encoder.setFragmentTexture(castLamps.texture, index: 20)
            }
            encoder.setFragmentSamplerState(cache.hdriSampler, index: ShaderTextureIndex.hdriEnv)
            lights.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    encoder.setFragmentBytes(base, length: raw.count, index: ShaderBufferIndex.lights)
                }
            }

            let binder = MaterialBinder(encoder: encoder, maps: maps, cache: cache,
                                        shadow: (texture: boundShadow, sampler: pipelines.shadowCompareSampler))
            binder.finish = stage.map { ($0.finish, packet.instances.count) }
            return binder
        }
        var binder = bindScene()
        // Compiled the first time a scene has painted points. If that fails, the shapes appear without their colors.
        let showsPointLight = frame.flags & FrameUniforms.flagBakedLight != 0 && !maps.pointLights.isEmpty
        let painted = studio || maps.pointColors.isEmpty && !showsPointLight ? nil
            : try? (smoke?.pipelines.pointColors ?? pipelines.pointColors).pipelines(stage: stage != nil, drawn: maps.hasInk, soft: soft, varied: maps.hasVariedCopies, rippled: rippled, wet: wet, softSun: softSun, lamps: castLamps != nil)
        if !xRay && !studio {
            binder.pipelines = (surface.opaque, surface.plain, surface.cutout)
            binder.varied = varied.map { ($0.opaque, $0.plain, $0.cutout) }
            binder.painted = painted.map { ($0.opaque, $0.plain, $0.cutout) }
            binder.looksForShine = smoke == nil && (look != nil || clearMirrors)
            if solidMirror != nil, let look {
                let onStage = stage != nil, variedCopies = maps.hasVariedCopies, lamps = castLamps != nil
                binder.mirrors = .init(canPaint: painted != nil) { hasColors in
                    guard let variant = look.pipelines(stage: onStage, painted: hasColors, soft: soft, varied: variedCopies,
                                                       rippled: rippled, wet: wet, softSun: softSun, lamps: lamps) else { return nil }
                    return (variant.opaque, variant.plain, variant.cutout)
                }
            }
        } else if let painted {
            binder.pipelines = (surface.blended, surface.blended, surface.blended)
            binder.painted = (painted.blended, painted.blended, painted.blended)
        }
        // Glass and water wait until everything they may show is drawn.
        let glass = showsGlass && maps.hasClear && !xRay && !studio && frame.diagnosticMode == 0
            && (shadingMode == .sceneLit || shadingMode == .materialPreview || shadingMode == .pathTraced)
            ? LiveGlass.Pass(smoke?.pipelines.glass ?? pipelines.glass, like: colorTarget, stage: stage != nil, colors: painted != nil, soft: soft, varied: maps.hasVariedCopies, rippled: rippled, mirrors: clearMirrors && smoke == nil, softSun: softSun, lamps: castLamps != nil) : nil
        var meshes: [String: PassMesh] = [:]
        func draw(_ list: [RenderInstance], _ part: SurfacePart, exits: Bool = false, batches: Bool = true) {
            var cursor = 0
            while cursor < list.count {
                let index = cursor
                let instance = list[index]
                cursor += 1
                guard let mesh = passMesh(instance.contentKey, object: instance.objectID, packet: packet, table: table, known: &meshes),
                      let indexBuffer = mesh.gpu.indexBuffer else {
                    continue
                }
                let gpuMesh = mesh.gpu

                encoder.setVertexBuffer(gpuMesh.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
                let count = part != .solid || binder.isFinished(instance) ? 1 : prepared?.runLength(from: index, mesh: gpuMesh, wire: false) ?? 1
                cursor += count - 1
                if part != .solid || prepared?.bind(index, encoder: encoder, fragment: true) != true {
                    var inst = Self.makeInstanceUniforms(
                        instance: instance,
                        includeSelectionTint: includeSelectionTint && stage == nil,
                        xRay: xRay,
                        pickMode: 0
                    )
                    encoder.setVertexBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
                    encoder.setFragmentBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
                }
                encoder.setFrontFacing(instance.hasNegativeScale ? .clockwise : .counterClockwise)

                for submesh in gpuMesh.submeshes where submesh.indexCount > 0 {
                    let surface = binder.surface(instance, slot: submesh.materialSlot, hash: mesh.hash)
                    if surface.part(glassApart: glass != nil) != part { continue }
                    if !studio { binder.bind(surface) }
                    encoder.setCullMode(exits ? .front : xRay || showsBacks(surface, gpuMesh, submesh.materialSlot) ? .none : .back)

                    encoder.drawIndexedPrimitives(
                        type: .triangle,
                        indexCount: submesh.indexCount,
                        indexType: .uint32,
                        indexBuffer: indexBuffer,
                        indexBufferOffset: submesh.indexOffset * MemoryLayout<UInt32>.stride,
                        instanceCount: count
                    )
                    metrics.drawCalls += 1
                    metrics.triangleCount += (submesh.indexCount / 3) * count
                }
            }

            guard batches else { return }
            let extra = drawBatches(.shaded, encoder, packet: packet, table: table, forRender: forRender,
                                    includeSelectionTint: includeSelectionTint, xRay: xRay, part: part, glassApart: glass != nil,
                                    exits: exits, binder: binder)
            metrics.drawCalls += extra.drawCalls
            metrics.triangleCount += extra.triangleCount
        }
        draw(visibleInstances, .solid)
        (metrics.foundShine, metrics.awaitsShine) = (binder.foundShine, binder.awaitsShine)
        (binder.mirrors, binder.looksForShine) = (nil, false)
        if let falling {
            // Before glass, so that it can be seen through a window.
            encoder.endEncoding()
            weather.draw(falling, over: colorTarget, depth: depthTarget, packet: packet, frame: frame, lights: lights, sky: hdriTex, sampler: cache.hdriSampler,
                         height: colorTarget.height, depthState: pipelines.depthLessEqualNoWrite, commandBuffer: commandBuffer)
            passDesc.colorAttachments[0].loadAction = .load
            passDesc.depthAttachment.loadAction = .load
            guard let next = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return metrics }
            next.label = "MacPoly.MainSceneHDR"
            encoder = next
            encoder.setDepthStencilState(pipelines.depthLessWrite)
            let before = (binder.pipelines, binder.painted, binder.varied)
            binder = bindScene()
            (binder.pipelines, binder.painted, binder.varied) = before
        }
        if let glass {
            var frosted = !packet.instanceBatches.isEmpty
            let clear = visibleInstances.filter { instance in
                guard let mesh = passMesh(instance.contentKey, object: instance.objectID, packet: packet, table: table, known: &meshes) else { return false }
                var found = false
                for submesh in mesh.gpu.submeshes where submesh.indexCount > 0 {
                    let surface = binder.surface(instance, slot: submesh.materialSlot, hash: mesh.hash)
                    if surface.part(glassApart: true) == .clear { found = true; frosted = frosted || surface.isFrosted; metrics.foundClearShine = metrics.foundClearShine || surface.isSmooth }
                }
                return found
            }
            if !packet.instanceBatches.isEmpty { metrics.foundClearShine = true }
            var behind = ClearScene()
            if let stage { behind.ground = SIMD4(stage.uniforms.ground.w, 1, 1, 0) } else if backdrop != nil && !transparentBg && !forRender { behind.ground.z = 1 }
            behind.ground.w = frosted ? 1 : 0
            let mirrorsClear = clearMirrors
            // Placed copies are not sorted, so they are drawn first and show only solid things.
            let hasBatches = !packet.instanceBatches.isEmpty
            var rounds = clearOrder.rounds(clear, packet: packet, later: ordersGlassLater)
            if rounds.isEmpty, hasBatches { rounds = [.init()] }
            for (step, round) in rounds.enumerated() {
                let group = round.instances
                encoder.endEncoding()
                let copied = glass.kind.copy(colorTarget, depthTarget, to: glass.pictures, after: step == 0 || (step == 1 && hasBatches) ? nil : rounds[step - 1],
                                             blurred: frosted, on: commandBuffer)
                var clearMirror: MirrorSearch.Pictures?
                if copied, mirrorsClear, metrics.foundClearShine, let distances = glass.kind.mirrorDepth.make(glass.pictures.depth, catalog: pipelines, cache: cache, on: commandBuffer) {
                    let size = SIMD2(frame.viewportParams.x, frame.viewportParams.y) / 2, jitter = SIMD2(frame.viewportParams.z, frame.viewportParams.w)
                    // The copy is shifted as this picture is. The same again makes up for the half size of the distances.
                    let shift = jitter * SIMD2(1, -1) * size
                    // At full size also while the view turns, because ripples at half size flicker.
                    clearMirror = mirrorSearch(
                        glass.kind.mirrorSearch, for: group, .clear, in: MirrorSearch.Source(color: glass.pictures.color, distances: distances, depth: glass.pictures.depth),
                        MirrorSearch.Uniforms(fromClip: frame.invViewProjMatrix, toClip: frame.viewProjMatrix, toThen: SIMD4(0, 0, 0, 1), size: SIMD4(size.x, size.y, turns ? 48 : 64, 2),
                                              lens: MirrorDepth.lens(packet.activeCamera.projMatrix), shift: SIMD4(0, 0, shift.x, shift.y)),
                        flat: flatPicture, divisor: 1, commandBuffer: commandBuffer, like: colorTarget, packet: packet, frame: frame, maps: maps, table: table, prepared: nil,
                        forRender: forRender, shadow: boundShadow, finish: stage.map { ($0.finish, packet.instances.count) }, batches: step == 0)
                }
                let exits = MTLRenderPassDescriptor()
                exits.colorAttachments[0].texture = glass.pictures.exitNormal
                exits.colorAttachments[0].loadAction = .clear
                exits.colorAttachments[0].storeAction = .store
                exits.depthAttachment.texture = glass.pictures.exitDepth
                exits.depthAttachment.loadAction = .clear
                exits.depthAttachment.storeAction = .store
                exits.depthAttachment.clearDepth = 1
                if copied, let back = commandBuffer.makeRenderCommandEncoder(descriptor: exits) {
                    back.label = "MacPoly.GlassExit"
                    encoder = back
                    encoder.setDepthStencilState(pipelines.depthLessWrite)
                    binder = bindScene()
                    binder.pipelines = (glass.exit, glass.exit, glass.exit)
                    draw(group, .clear, exits: true, batches: step == 0)
                    encoder.endEncoding()
                }
                passDesc.colorAttachments[0].loadAction = .load
                passDesc.depthAttachment.loadAction = .load
                guard let front = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return metrics }
                front.label = "MacPoly.Glass"
                encoder = front
                encoder.setDepthStencilState(pipelines.depthLessWrite)
                binder = bindScene()
                binder.pipelines = copied ? (glass.surface, glass.plain, glass.surface) : (surface.opaque, surface.plain, surface.cutout)
                if copied {
                    binder.painted = glass.painted.map { ($0, $0, $0) }
                    glass.kind.bind(glass.pictures, scene: behind, to: encoder)
                    // Without a find, an empty picture stands in, and the sky shows.
                    if let clearMirror { clearMirror.bind(encoder) } else if mirrorsClear {
                        encoder.setFragmentTexture(nothingFound, index: ShaderTextureIndex.mirrorFound)
                        encoder.setFragmentTexture(glass.pictures.depth, index: ShaderTextureIndex.mirrorDepth)
                    }
                } else {
                    binder.painted = painted.map { ($0.opaque, $0.plain, $0.cutout) }
                }
                draw(group, .clear, batches: step == 0)
            }
        }
        if maps.hasBlend {
            // Premultiplied source-over after opaque depth, with ordinary
            // objects sorted back to front. Placement batches stay compact.
            binder.pipelines = painted == nil ? nil : (surface.blended, surface.blended, surface.blended)
            binder.painted = painted.map { ($0.blended, $0.blended, $0.blended) }
            encoder.setRenderPipelineState(surface.blended)
            encoder.setDepthStencilState(pipelines.depthLessEqualNoWrite)
            Self.bindOrdinary(encoder, fragment: true)
            let forward = packet.activeCamera.forward
            draw(visibleInstances.sorted {
                simd_dot($0.worldBounds.center, forward) > simd_dot($1.worldBounds.center, forward)
            }, .blended)
        }
        encoder.endEncoding()
        if volumes == nil, let smoke {
            encodeVolumes(smoke, commandBuffer: commandBuffer, packet: packet, frameUniforms: frameUniforms, lights: lights,
                          colorTarget: colorTarget, depthTarget: depthTarget, shadowMap: shadowMap, sky: hdriTex, forRender: forRender,
                          picture: volumePicture, rest: volumeRest, quick: quickVolumes)
        }
        return metrics
    }

    /// Searches what shiny surfaces of one kind mirror. Nil when there are none, or when it cannot be done, and then they show the sky.
    private func mirrorSearch(
        _ search: MirrorSearch, for instances: [RenderInstance], _ part: SurfacePart, in source: MirrorSearch.Source, _ uniforms: MirrorSearch.Uniforms, flat: FlatMirror.Picture?, divisor: Int,
        commandBuffer: any MTLCommandBuffer, like target: any MTLTexture, packet: RenderPacket, frame: FrameUniforms, maps: SurfaceMaps, table: ViewportDrawTable?,
        prepared: ViewportDrawTable?, forRender: Bool, shadow: any MTLTexture, finish: (palette: StageFinish, count: Int)?, batches: Bool = true
    ) -> MirrorSearch.Pictures? {
        guard let shaders = try? pipelines.mirrorShaders.shine(pipelines, soft: maps.hasSoftEdges, varied: maps.hasVariedCopies,
                                                                      rippled: frame.waterLight.w > 0, wet: false),
              let pictures = search.pictures(width: (target.width + divisor - 1) / divisor, height: (target.height + divisor - 1) / divisor, cache: cache),
              let encoder = MirrorSearch.directions(pictures, on: commandBuffer) else { return nil }
        var frame = frame, drawn = 0, meshes: [String: PassMesh] = [:]
        encoder.setDepthStencilState(pipelines.depthLessWrite)
        Self.bindOrdinary(encoder, fragment: true)
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
        let binder = MaterialBinder(encoder: encoder, maps: maps, cache: cache, shadow: (texture: shadow, sampler: pipelines.shadowCompareSampler))
        (binder.finish, binder.pipelines) = (finish, shaders)
        let takes: (SurfaceBinding) -> Bool = { part == .clear ? $0.isSmooth : $0.isShiny == true }
        var cursor = 0
        while cursor < instances.count {
            let index = cursor, instance = instances[index]
            cursor += 1
            guard let mesh = passMesh(instance.contentKey, object: instance.objectID, packet: packet, table: table, known: &meshes), let indexBuffer = mesh.gpu.indexBuffer else { continue }
            let count = binder.isFinished(instance) ? 1 : prepared?.runLength(from: index, mesh: mesh.gpu, wire: false) ?? 1
            cursor += count - 1
            var isReady = false
            for submesh in mesh.gpu.submeshes where submesh.indexCount > 0 {
                let surface = binder.surface(instance, slot: submesh.materialSlot, hash: mesh.hash)
                guard surface.part(glassApart: true) == part, takes(surface) else { continue }
                if !isReady {
                    isReady = true
                    encoder.setVertexBuffer(mesh.gpu.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
                    if prepared?.bind(index, encoder: encoder, fragment: true) != true {
                        var inst = Self.makeInstanceUniforms(instance: instance, includeSelectionTint: false, xRay: false, pickMode: 0)
                        encoder.setVertexBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
                        encoder.setFragmentBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
                    }
                    encoder.setFrontFacing(instance.hasNegativeScale ? .clockwise : .counterClockwise)
                }
                binder.bind(surface)
                encoder.setCullMode(showsBacks(surface, mesh.gpu, submesh.materialSlot) ? .none : .back)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: submesh.indexCount, indexType: .uint32, indexBuffer: indexBuffer,
                                              indexBufferOffset: submesh.indexOffset * MemoryLayout<UInt32>.stride, instanceCount: count)
                drawn += 1
            }
        }
        if batches {
            drawn += drawBatches(.shaded, encoder, packet: packet, table: table, forRender: forRender, part: part, glassApart: true, binder: binder, takes: takes).drawCalls
        }
        encoder.endEncoding()
        var uniforms = uniforms
        uniforms.fromClip = frame.invViewProjMatrix
        (uniforms.air, uniforms.airHeight) = (frame.fogColorAndDensity, frame.fogHeightParams)
        (uniforms.shift.x, uniforms.shift.y) = (frame.viewportParams.z, frame.viewportParams.w)
        return drawn > 0 && MirrorSearch.search(pictures, in: source, uniforms: uniforms, flat: flat, catalog: pipelines, on: commandBuffer) ? pictures : nil
    }

    /// Draws the volumes over a finished scene pass, for all rows or for a band of them.
    func encodeVolumes(_ scene: VolumeScene, commandBuffer: any MTLCommandBuffer, packet: RenderPacket, frameUniforms: FrameUniforms,
                       lights: [LightUniform], colorTarget: any MTLTexture, depthTarget: any MTLTexture, shadowMap: (any MTLTexture)?,
                       sky: (any MTLTexture)? = nil, forRender: Bool, picture: Int? = nil, rest: VolumeRest? = nil, rows: Range<Int>? = nil, quick: Bool = false) {
        volumes.encode(scene, commandBuffer: commandBuffer, packet: packet, frame: frameUniforms, lights: lights, color: colorTarget,
                       depth: depthTarget, sky: sky ?? cache.hdriTexture(for: packet.environment, images: packet.images),
                       shadowMap: (shadowMap ?? fallbackShadowTexture).asShadows(layered: false), shadowSampler: pipelines.shadowCompareSampler,
                       forRender: forRender, picture: picture, rest: rest, rows: rows, quick: quick)
    }

    // MARK: - Pass 3a: Linear Accumulation (4x Spatial Supersampling)

    public func encodeAccumulatePass(
        commandBuffer: any MTLCommandBuffer,
        sampleHDR: any MTLTexture,
        accumTarget: any MTLTexture,
        clearAccum: Bool,
        weight: Float
    ) {
        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = accumTarget
        passDesc.colorAttachments[0].loadAction = clearAccum ? .clear : .load
        passDesc.colorAttachments[0].storeAction = .store
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        encoder.label = "MacPoly.AccumulateLinear"
        encoder.setRenderPipelineState(pipelines.accumulateLinearPipeline)
        var uniforms = ResolveUniforms(exposureLinear: 1.0, sampleWeight: weight, flags: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ResolveUniforms>.stride, index: ShaderBufferIndex.resolveUniforms)
        encoder.setFragmentTexture(sampleHDR, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    // MARK: - Pass 3b: Final Linear HDR -> sRGB Resolve Pass

    public func encodeResolvePass(
        commandBuffer: any MTLCommandBuffer,
        linearSource: any MTLTexture,
        outputTarget: any MTLTexture,
        exposureStops: Double,
        transparentBackground: Bool,
        applyToneMap: Bool = true,
        encodeSRGB: Bool = true,
        toneMapper: ToneMapperMode = .aces,
        anamorphicGlare: Double = 0.0,
        chromaticAberration: Double = 0.0,
        colorLook: ColorGradeLook = .neutral,
        filmGrain: Double = 0.0,
        findsBrightTiles: Bool = true,
        fineDither: Bool = false
    ) {
        let tiles = anamorphicGlare > 0 && findsBrightTiles ? brightTiles(of: linearSource, commandBuffer: commandBuffer) : nil
        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = outputTarget
        passDesc.colorAttachments[0].loadAction = .dontCare
        passDesc.colorAttachments[0].storeAction = .store

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        encoder.label = "MacPoly.ResolveSRGB"
        encoder.setRenderPipelineState(pipelines.resolvePipeline(for: outputTarget.pixelFormat))

        var flags: UInt32 = 0
        if transparentBackground { flags |= ResolveUniforms.flagTransparentBackground }
        if applyToneMap { flags |= ResolveUniforms.flagApplyToneMap }
        if encodeSRGB { flags |= ResolveUniforms.flagEncodeSRGB }
        flags |= ((toneMapper.shaderCode & 0x3) << 3)
        flags |= ((colorLook.shaderCode & 0x7) << 5) | ((colorLook.shaderCode & 0x8) << 21)
        let glareByte = UInt32(max(0.0, min(1.0, anamorphicGlare)) * 255.0 + 0.5)
        let caByte = UInt32(max(0.0, min(1.0, chromaticAberration)) * 255.0 + 0.5)
        let grainByte = UInt32(max(0.0, min(1.0, filmGrain)) * 255.0 + 0.5)
        flags |= ((glareByte & 0xFF) << 8)
        flags |= ((caByte & 0xFF) << 16)

        var uniforms = ResolveUniforms(
            exposureLinear: Float(exp2(exposureStops)),
            sampleWeight: 1.0,
            flags: flags,
            pad0: (grainByte & 0xFF) | (tiles == nil ? 0 : ResolveUniforms.hasBrightTiles)
                | (fineDither ? ResolveUniforms.fineDither : 0)
        )
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<ResolveUniforms>.stride, index: ShaderBufferIndex.resolveUniforms)
        encoder.setFragmentTexture(linearSource, index: 0)
        encoder.setFragmentTexture(tiles ?? linearSource, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// Where the picture is bright enough to glare. Nil when there is no memory for it, and then every pixel has to look.
    private func brightTiles(of picture: any MTLTexture, commandBuffer: any MTLCommandBuffer) -> (any MTLTexture)? {
        let width = (picture.width + 15) / 16, height = (picture.height + 15) / 16
        let tiles = keptBrightTiles.withLockUnchecked { kept -> (any MTLTexture)? in
            if let kept, kept.width == width, kept.height == height { return kept }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            kept = cache.makeResidentTexture(descriptor)
            kept?.label = "MacPoly.BrightTiles"
            return kept
        }
        guard let tiles, let encoder = commandBuffer.makeComputeCommandEncoder() else { return nil }
        encoder.label = "MacPoly.BrightTiles"
        encoder.setComputePipelineState(pipelines.brightTilesPipeline)
        encoder.setTexture(picture, index: 0)
        encoder.setTexture(tiles, index: 1)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        return tiles
    }

    // MARK: - Pass 4: Editor Overlays Pass (Viewport ONLY, Never Called Offscreen)

    public func encodeOverlaysPass(
        commandBuffer: any MTLCommandBuffer,
        packet: RenderPacket,
        frameUniforms: FrameUniforms,
        colorTarget: any MTLTexture,
        depthTarget: any MTLTexture,
        overlayContext: ViewportOverlayContext,
        xRay: Bool,
        pixelsPerPoint: Float = 1,
        viewportTable: ViewportDrawTable? = nil,
        stage: StageFrame? = nil,
        beforeHandles: ((any MTLRenderCommandEncoder) -> Void)? = nil
    ) {
        let table = viewportTable?.packetIdentity == packet.packetIdentity ? viewportTable : nil
        let opts = overlayContext.options
        let hasAnyOverlay = opts.showGrid || opts.showAxes || opts.showNormals ||
            opts.showOutlines || opts.showWireframeOverlay || opts.showOrigin || opts.showGizmos ||
            opts.showIcons || opts.showEditCage || opts.showSafeFrame ||
            overlayContext.brushCursor != nil || overlayContext.snapMarker != nil || overlayContext.sketch != nil || overlayContext.sculptTint != nil ||
            overlayContext.weights != nil ||
            !overlayContext.weightHeatmapPoints.isEmpty || beforeHandles != nil
        // Only one previous frame is resident. Encoded commands hold their own references.
        var current = OverlayBuffers()
        let prior = overlayBuffers.withLock { $0 }
        defer {
            let completed = current
            overlayBuffers.withLock { $0 = completed }
        }
        guard hasAnyOverlay else { return }

        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = colorTarget
        passDesc.colorAttachments[0].loadAction = .load
        passDesc.colorAttachments[0].storeAction = .store
        passDesc.depthAttachment.texture = depthTarget
        passDesc.depthAttachment.loadAction = .load
        // A settled picture is not drawn again, and its depth is needed under the next overlays.
        passDesc.depthAttachment.storeAction = stage == nil ? .dontCare : .store

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        encoder.label = "MacPoly.OverlaysPass"

        var frame = frameUniforms
        // Overlays never jitter. Reuse the jitter slot for point diameters
        // so a display change can reuse the same logical vertex buffers.
        frame.viewportParams.z = pixelsPerPoint
        frame.viewportParams.w = 0.0

        let camPos = packet.cameraPositionWorld
        let contrastBoost: Float = overlayContext.highContrast ? 1.25 : 1.0

        // 1. Depth-tested lines: Grid, World Axes, Normals, Camera/Light Icons, Origin markers
        var depthLines: [OverlayVertex] = []
        if opts.showGrid {
            Self.appendGroundGrid(to: &depthLines, cameraPos: camPos, contrast: contrastBoost,
                                  onLight: overlayContext.backdrop?.isLight == true, onMiddle: overlayContext.backdrop?.isMiddle == true)
        }
        // Red and blue are as bright as a canvas of middle brightness, so a thin line vanishes on it.
        let axesAreRibbons = opts.showAxes && overlayContext.backdrop?.isMiddle == true
        if opts.showAxes, !axesAreRibbons {
            Self.appendWorldAxes(to: &depthLines, cameraPos: camPos, contrast: contrastBoost)
        }
        // The focused matrix comes from this packet, including when its placement
        // buffer was reused. Camera moves never scan the placement array.
        var focused: (mesh: EvaluatedRenderMesh, world: simd_double4x4)?
        if (opts.showOrigin || opts.showNormals), overlayContext.selection.activePlacementID != nil {
            for batch in packet.instanceBatches where batch.prototype.isActive && batch.prototype.viewportVisible {
                guard let matrix = cache.placementPage(batch, documentID: packet.documentID)?.selectedPlacement,
                      let mesh = packet.meshes[batch.prototype.contentKey] else { continue }
                focused = (mesh, batch.prototype.worldMatrix * matrix.placementMatrix)
                break
            }
        }
        if opts.showOrigin {
            if let focused {
                Self.appendCrosshair(to: &depthLines, center: focused.world.transformPoint(.zero),
                                     halfSize: 0.08, color: SIMD4(1, 0.72, 0.18, 1), cameraPos: camPos)
            }
            Self.appendOriginsAndCursor(
                to: &depthLines,
                packet: packet,
                selection: overlayContext.selection,
                show3DCursor: overlayContext.show3DCursor
            )
        }
        if opts.showIcons {
            Self.appendSceneIcons(to: &depthLines, icons: overlayContext.sceneIcons, cameraPos: camPos,
                                    onLight: overlayContext.backdrop?.isLight == true)
        }
        if opts.showNormals {
            Self.appendMeshNormals(to: &depthLines, packet: packet, focused: focused)
        }

        if !depthLines.isEmpty {
            encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
            encoder.setDepthStencilState(pipelines.depthLessEqualNoWrite)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            drawOverlayBuffer(encoder, .depthLines, prior, &current, depthLines, .line)
        }
        if axesAreRibbons {
            var ribbon = Self.ribbon(for: packet, height: colorTarget.height, pixelsPerPoint: pixelsPerPoint)
            (ribbon.width, ribbon.border, ribbon.lift) = (1.5, 0.75, 0.0005)
            encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
            encoder.setDepthStencilState(pipelines.depthLessEqualNoWrite)
            encoder.setCullMode(.none)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            drawOverlayBuffer(encoder, .axisRibbons, prior, &current, ribbon.triangles(Self.axisEdges(cameraPos: camPos)), .triangle)
        }

        // 2. Selection outlines & V3.2 Wireframe-on-Shaded topology overlay
        // The wire of the selected mesh would hide the weight colors on it.
        let outlines = opts.showOutlines && overlayContext.weights == nil
        if outlines || opts.showWireframeOverlay {
            encoder.setRenderPipelineState(pipelines.overlayWireframeBGRA8Pipeline)
            Self.bindOrdinary(encoder)
            encoder.setDepthStencilState(xRay ? pipelines.depthAlwaysNoWrite : pipelines.depthLessEqualNoWrite)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)

            for instance in table?.visible ?? packet.instances where instance.viewportVisible {
                let isActiveEditCage = opts.showEditCage &&
                    overlayContext.selection.mode == .edit &&
                    (instance.isActive || instance.isSelected)
                if isActiveEditCage {
                    continue
                }
                // Every edge of a dense sculpt would cover the sculpt itself.
                let isSculpted = (overlayContext.sculptTint != nil || overlayContext.hidesSelectionWire) && instance.isActive && !instance.hasInvalidModifier
                let drawSelectionOutline = outlines && !isSculpted && (instance.isSelected || instance.hasInvalidModifier)
                let drawTopologyWire = opts.showWireframeOverlay
                if (drawSelectionOutline || drawTopologyWire),
                   let evalMesh = packet.meshes[instance.contentKey],
                   let gpuMesh = buffers(for: evalMesh, object: instance.objectID, table: table),
                   let wireBuf = gpuMesh.wireIndexBuffer,
                   gpuMesh.wireIndexCount > 0 {
                    var inst = Self.makeInstanceUniforms(instance: instance, includeSelectionTint: drawSelectionOutline, xRay: xRay, pickMode: 0)
                    if !drawSelectionOutline && drawTopologyWire {
                        inst.selectionTint = SIMD4<Float>(0.12, 0.14, 0.18, 0.45)
                    }
                    encoder.setVertexBuffer(gpuMesh.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
                    encoder.setVertexBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
                    encoder.drawIndexedPrimitives(
                        type: .line,
                        indexCount: gpuMesh.wireIndexCount,
                        indexType: .uint32,
                        indexBuffer: wireBuf,
                        indexBufferOffset: 0
                    )
                }
            }
            drawBatches(.overlay, encoder, packet: packet, table: table,
                        includeSelectionTint: outlines, xRay: xRay, outlinesOnly: !opts.showWireframeOverlay)
        }

        if var tint = overlayContext.sculptTint, tint.max() > 0 {
            encoder.setRenderPipelineState(pipelines.sculptTintPipeline)
            Self.bindOrdinary(encoder)
            encoder.setCullMode(.none)
            encoder.setDepthStencilState(pipelines.depthLessEqualNoWrite)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            encoder.setFragmentBytes(&tint, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            for instance in packet.instances where instance.viewportVisible && instance.isActive {
                guard let mesh = packet.meshes[instance.contentKey],
                      let gpu = buffers(for: mesh, object: instance.objectID, table: table), let indices = gpu.indexBuffer else { continue }
                var uniforms = Self.makeInstanceUniforms(instance: instance, includeSelectionTint: false, xRay: false, pickMode: 0)
                encoder.setVertexBuffer(gpu.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
                for range in gpu.submeshes where range.indexCount > 0 {
                    encoder.drawIndexedPrimitives(type: .triangle, indexCount: range.indexCount, indexType: .uint32, indexBuffer: indices,
                                                  indexBufferOffset: range.indexOffset * MemoryLayout<UInt32>.stride)
                }
            }
        }

        // 3. Edit mode color-coded cage edges, translucent selected face fills, & circular vertex points
        if opts.showEditCage && overlayContext.selection.mode == .edit && !overlayContext.hidesEditCage {
            var editTriangles: [OverlayVertex] = []
            var editLines: [OverlayVertex] = []
            var editPoints: [OverlayVertex] = []
            var selectedEdges: [SelectionRibbon.Edge] = []
            for activeInst in packet.instances where activeInst.viewportVisible && (activeInst.isActive || activeInst.isSelected) {
                let meshKey = activeInst.editCageContentKey ?? activeInst.contentKey
                guard let evalMesh = packet.meshes[meshKey] else { continue }
                Self.appendEditModeComponents(
                    mesh: evalMesh.meshHandle,
                    surface: activeInst.facesPerCageFace > 1 ? packet.meshes[activeInst.contentKey]?.meshHandle : nil,
                    instance: activeInst,
                    selection: overlayContext.selection,
                    cameraPos: camPos,
                    cage: stage?.finish.cage(on: activeInst, in: packet) ?? .plain,
                    onStage: stage != nil,
                    showsFaceDots: !overlayContext.hidesFaceDots,
                    triangles: &editTriangles,
                    lines: &editLines,
                    points: &editPoints,
                    selectedEdges: &selectedEdges
                )
            }
            if !editTriangles.isEmpty {
                encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
                encoder.setDepthStencilState(xRay ? pipelines.depthAlwaysNoWrite : pipelines.depthLessEqualNoWrite)
                encoder.setCullMode(.none)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
                drawOverlayBuffer(encoder, .editTriangles, prior, &current, editTriangles, .triangle)
            }
            if !editLines.isEmpty {
                encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
                encoder.setDepthStencilState(xRay ? pipelines.depthAlwaysNoWrite : pipelines.depthLessEqualNoWrite)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
                drawOverlayBuffer(encoder, .editLines, prior, &current, editLines, .line)
            }
            if !selectedEdges.isEmpty {
                let ribbon = Self.ribbon(for: packet, height: colorTarget.height, pixelsPerPoint: pixelsPerPoint)
                encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
                encoder.setDepthStencilState(xRay ? pipelines.depthAlwaysNoWrite : pipelines.depthLessEqualNoWrite)
                encoder.setCullMode(.none)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
                drawOverlayBuffer(encoder, .editRibbons, prior, &current, ribbon.triangles(selectedEdges), .triangle)
            }
            if !editPoints.isEmpty {
                encoder.setRenderPipelineState(pipelines.overlayPointsBGRA8Pipeline)
                encoder.setDepthStencilState(xRay ? pipelines.depthAlwaysNoWrite : pipelines.depthLessEqualNoWrite)
                encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
                drawOverlayBuffer(encoder, .editPoints, prior, &current, editPoints, .point)
            }
        }

        if let weights = overlayContext.weights {
            encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
            encoder.setDepthStencilState(pipelines.depthLessEqualNoWrite)
            encoder.setCullMode(.back)
            encoder.setFrontFacing(weights.isMirrored ? .clockwise : .counterClockwise)
            weights.draw(encoder, frame: frame, camera: camPos)
        }

        if let sketch = overlayContext.sketch {
            func vertices(_ marks: [SketchOverlayState.Mark]) -> [OverlayVertex] {
                marks.flatMap { mark in
                    mark.positions.map { OverlayVertex(position: Self.relPos($0, camPos), color: mark.color, pointSize: mark.size) }
                }
            }
            encoder.setDepthStencilState(xRay || sketch.isOnTop ? pipelines.depthAlwaysNoWrite : pipelines.depthLessEqualNoWrite)
            encoder.setCullMode(.none)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
            drawOverlayBuffer(encoder, .sketchTriangles, prior, &current, vertices(sketch.triangles), .triangle)
            drawOverlayBuffer(encoder, .sketchLines, prior, &current, vertices(sketch.lines), .line)
            encoder.setRenderPipelineState(pipelines.overlayPointsBGRA8Pipeline)
            drawOverlayBuffer(encoder, .sketchPoints, prior, &current, vertices(sketch.points), .point)
        }

        beforeHandles?(encoder)

        // 4. Always-on-top overlays: Skeleton Armature Bones, 3D Gizmos (filled arrowheads/cubes/planes + shafts/rings), Sculpt Brush Ring, Snap Marker
        var topTriangles: [OverlayVertex] = []
        var topLines: [OverlayVertex] = []
        var topPoints: [OverlayVertex] = []
        if (opts.showIcons || opts.showOutlines) && overlayContext.showsSkeletons && !packet.skeletons.isEmpty {
            Self.appendSkeletonOverlays(
                triangles: &topTriangles,
                lines: &topLines,
                points: &topPoints,
                skeletons: packet.skeletons,
                context: overlayContext,
                cameraPos: camPos
            )
        }
        if opts.showGizmos, let gizmo = overlayContext.gizmo, gizmo.kind != .none {
            Self.appendGizmo(triangles: &topTriangles, lines: &topLines, gizmo: gizmo, cameraPos: camPos)
        }
        if let brush = overlayContext.brushCursor {
            Self.appendBrushCursor(to: &topLines, brush: brush, cameraPos: camPos)
        }
        if let snap = overlayContext.snapMarker {
            Self.appendSnapMarker(to: &topLines, snap: snap, cameraPos: camPos)
        }
        if !overlayContext.weightHeatmapPoints.isEmpty {
            for pt in overlayContext.weightHeatmapPoints {
                let w = min(max(pt.weight, 0.0), 1.0)
                // Classic skinning weight heatmap: blue(0) -> cyan(0.25) -> green(0.5) -> yellow(0.75) -> red(1.0)
                let col: SIMD4<Float>
                if w < 0.25 {
                    let t = w / 0.25
                    col = SIMD4<Float>(0.08, 0.20 + 0.72 * t, 0.95, 0.92)
                } else if w < 0.50 {
                    let t = (w - 0.25) / 0.25
                    col = SIMD4<Float>(0.08, 0.92, 0.95 * (1.0 - t) + 0.15 * t, 0.95)
                } else if w < 0.75 {
                    let t = (w - 0.50) / 0.25
                    col = SIMD4<Float>(0.08 + 0.90 * t, 0.92, 0.15 * (1.0 - t), 0.98)
                } else {
                    let t = (w - 0.75) / 0.25
                    col = SIMD4<Float>(1.0, 0.92 * (1.0 - t) + 0.12 * t, 0.08, 1.0)
                }
                topPoints.append(OverlayVertex(position: Self.relPos(pt.worldPosition, camPos), color: col, pointSize: 7.0 + w * 3.5))
            }
        }

        if !topTriangles.isEmpty {
            encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
            encoder.setDepthStencilState(pipelines.depthAlwaysNoWrite)
            encoder.setCullMode(.none)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            drawOverlayBuffer(encoder, .topTriangles, prior, &current, topTriangles, .triangle)
        }
        if !topLines.isEmpty {
            encoder.setRenderPipelineState(pipelines.overlayLinesBGRA8Pipeline)
            encoder.setDepthStencilState(pipelines.depthAlwaysNoWrite)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            drawOverlayBuffer(encoder, .topLines, prior, &current, topLines, .line)
        }
        if !topPoints.isEmpty {
            encoder.setRenderPipelineState(pipelines.overlayPointsBGRA8Pipeline)
            encoder.setDepthStencilState(pipelines.depthAlwaysNoWrite)
            encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
            drawOverlayBuffer(encoder, .topPoints, prior, &current, topPoints, .point)
        }

        encoder.endEncoding()
    }

    // MARK: - Pass 5: Offscreen ID Pick Pass (R32Uint)

    @discardableResult
    public func encodePickPass(
        commandBuffer: any MTLCommandBuffer,
        packet: RenderPacket,
        pickTexture: any MTLTexture,
        depthTexture: any MTLTexture,
        pickMode: UInt32 = 0,
        activeObjectOnly: ObjectID? = nil,
        skipLocked: Bool = true,
        viewportTable: ViewportDrawTable? = nil
    ) -> Bool {
        guard let maps = cache.maps(packet) else { return false }
        let table = viewportTable?.packetIdentity == packet.packetIdentity ? viewportTable : nil
        let passDesc = MTLRenderPassDescriptor()
        passDesc.colorAttachments[0].texture = pickTexture
        passDesc.colorAttachments[0].loadAction = .clear
        passDesc.colorAttachments[0].storeAction = .store
        passDesc.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        passDesc.depthAttachment.texture = depthTexture
        passDesc.depthAttachment.loadAction = .clear
        passDesc.depthAttachment.storeAction = .store
        passDesc.depthAttachment.clearDepth = 1.0

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return false }
        encoder.label = "MacPoly.PickPass"
        encoder.setRenderPipelineState(pipelines.pickPipeline)
        Self.bindOrdinary(encoder)
        encoder.setDepthStencilState(pipelines.depthLessWrite)

        var frame = FrameUniforms(
            viewProjMatrix: packet.activeCamera.cameraRelativeViewProjMatrix,
            viewMatrix: packet.activeCamera.cameraRelativeViewMatrix,
            viewportParams: SIMD4<Float>(Float(pickTexture.width), Float(pickTexture.height), 0, 0)
        )
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)

        let instances = table?.visible ?? packet.frustumCulledInstances(forRender: false)
        let prepared = activeObjectOnly == nil && pickMode == 0 ? table : nil
        let binder = MaterialBinder(encoder: encoder, maps: maps, cache: cache)
        var meshes: [String: PassMesh] = [:]
        var cursor = 0
        while cursor < instances.count {
            let index = cursor
            let instance = instances[index]
            cursor += 1
            guard instance.viewportVisible else { continue }
            if skipLocked && instance.locked { continue }
            if let only = activeObjectOnly, instance.objectID != only { continue }

            let meshKey = (activeObjectOnly != nil && pickMode != 0)
                ? (instance.editCageContentKey ?? instance.contentKey)
                : instance.contentKey
            guard let mesh = passMesh(meshKey, object: instance.objectID, packet: packet, table: table, known: &meshes),
                  let indexBuffer = mesh.gpu.indexBuffer else {
                continue
            }
            let gpuMesh = mesh.gpu

            let count = prepared?.runLength(from: index, mesh: gpuMesh, skipLocked: skipLocked) ?? 1
            cursor += count - 1
            encoder.setVertexBuffer(gpuMesh.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
            if prepared?.bind(index, encoder: encoder, fragment: false) != true {
                var inst = Self.makeInstanceUniforms(instance: instance, includeSelectionTint: false, xRay: false, pickMode: pickMode)
                if pickMode == 0, let id = table?.pickIDs[instance.objectID] { inst.pickID = id }
                encoder.setVertexBytes(&inst, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
            }
            encoder.setFrontFacing(instance.hasNegativeScale ? .clockwise : .counterClockwise)

            for submesh in gpuMesh.submeshes where submesh.indexCount > 0 {
                let surface = binder.surface(instance, slot: submesh.materialSlot, hash: mesh.hash)
                binder.bind(surface)
                encoder.setCullMode(showsBacks(surface, gpuMesh, submesh.materialSlot) ? .none : .back)

                encoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: submesh.indexCount,
                    indexType: .uint32,
                    indexBuffer: indexBuffer,
                    indexBufferOffset: submesh.indexOffset * MemoryLayout<UInt32>.stride,
                    instanceCount: count
                )
            }
        }

        if pickMode == 0 {
            drawBatches(.pick, encoder, packet: packet, table: table, skipLocked: skipLocked, only: activeObjectOnly, binder: binder)
        }
        encoder.endEncoding()
        return true
    }

    // MARK: - Guide for ink lines

    /// Distance, normal, object and look of every pixel. Everything is drawn, because plain objects can hide drawn ones.
    func encodeInkGuide(commandBuffer: any MTLCommandBuffer, packet: RenderPacket, maps: SurfaceMaps,
                        pipeline: any MTLRenderPipelineState, marks: any MTLRenderPipelineState,
                        guide: any MTLTexture, depth: any MTLTexture, crop: simd_float4x4, forRender: Bool, viewportTable: ViewportDrawTable? = nil) -> Bool {
        let table = !forRender && viewportTable?.packetIdentity == packet.packetIdentity ? viewportTable : nil
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = guide
        pass.colorAttachments[0].loadAction = .clear
        // Without this, the last value starts at 1, and the empty background belongs to the first drawn material.
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        defer { encoder.endEncoding() }
        encoder.label = "MacPoly.Ink.Guide"
        encoder.setRenderPipelineState(pipeline)
        Self.bindOrdinary(encoder)
        encoder.setDepthStencilState(pipelines.depthLessWrite)
        var frame = FrameUniforms(viewProjMatrix: crop * packet.activeCamera.cameraRelativeViewProjMatrix,
                                  viewMatrix: packet.activeCamera.cameraRelativeViewMatrix,
                                  viewportParams: SIMD4(Float(guide.width), Float(guide.height), 0, 0))
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
        let binder = MaterialBinder(encoder: encoder, maps: maps, cache: cache)
        var meshes: [String: PassMesh] = [:]
        var lift: Float = 0
        encoder.setVertexBytes(&lift, length: 4, index: 9)
        for (number, instance) in (table?.visible ?? packet.frustumCulledInstances(forRender: forRender)).enumerated() {
            guard forRender ? instance.renderVisible : instance.viewportVisible,
                  let mesh = passMesh(instance.contentKey, object: instance.objectID, packet: packet, table: table, known: &meshes),
                  let indices = mesh.gpu.indexBuffer else { continue }
            var place = Self.makeInstanceUniforms(instance: instance, includeSelectionTint: false, xRay: false, pickMode: 0)
            place.pickID = UInt32(number + 1)
            encoder.setVertexBuffer(mesh.gpu.vertexBuffer, offset: 0, index: ShaderBufferIndex.vertices)
            encoder.setVertexBytes(&place, length: MemoryLayout<InstanceUniforms>.stride, index: ShaderBufferIndex.instanceUniforms)
            encoder.setFrontFacing(instance.hasNegativeScale ? .clockwise : .counterClockwise)
            for part in mesh.gpu.submeshes where part.indexCount > 0 {
                let surface = binder.surface(instance, slot: part.materialSlot, hash: mesh.hash)
                binder.bind(surface)
                encoder.setCullMode(showsBacks(surface, mesh.gpu, part.materialSlot) ? .none : .back)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.indexCount, indexType: .uint32, indexBuffer: indices,
                                              indexBufferOffset: part.indexOffset * MemoryLayout<UInt32>.stride)
                if let edges = maps.markedEdges, let range = maps.marks[SurfaceKey(hash: mesh.hash, material: surface.material)] {
                    lift = 0.002
                    encoder.setVertexBytes(&lift, length: 4, index: 9)
                    encoder.setRenderPipelineState(marks)
                    encoder.drawIndexedPrimitives(type: .line, indexCount: range.count, indexType: .uint32, indexBuffer: edges,
                                                  indexBufferOffset: range.lowerBound * MemoryLayout<UInt32>.stride)
                    lift = 0
                    encoder.setVertexBytes(&lift, length: 4, index: 9)
                    encoder.setRenderPipelineState(pipeline)
                }
            }
        }
        drawBatches(.pick, encoder, packet: packet, table: table, forRender: forRender, binder: binder)
        return true
    }

    // MARK: - Helpers

    fileprivate static func makeInstanceUniforms(
        instance: RenderInstance,
        includeSelectionTint: Bool,
        xRay: Bool,
        pickMode: UInt32
    ) -> InstanceUniforms {
        var flags = CopyLooks.number(instance.objectID) << 8
        if instance.hasNegativeScale { flags |= InstanceUniforms.flagNegativeScale }
        if instance.isSelected { flags |= InstanceUniforms.flagSelected }
        if instance.isActive { flags |= InstanceUniforms.flagActive }
        if instance.hasInvalidModifier { flags |= InstanceUniforms.flagInvalidModifier }
        if xRay { flags |= InstanceUniforms.flagXRay }

        var tint = SIMD4<Float>.zero
        if includeSelectionTint {
            if instance.hasInvalidModifier {
                tint = SIMD4<Float>(0.95, 0.18, 0.18, 0.25)
            } else if instance.isActive {
                tint = SIMD4<Float>(1.0, 0.62, 0.14, 0.10)
            } else if instance.isSelected {
                tint = SIMD4<Float>(0.95, 0.45, 0.10, 0.08)
            }
        }

        return InstanceUniforms(
            modelMatrix: instance.cameraRelativeModelMatrix,
            normalMatrix: instance.normalMatrix,
            selectionTint: tint,
            pickID: instance.pickID,
            flags: flags,
            pickMode: pickMode
        )
    }

    // MARK: - Overlay Geometry Builders

    private func drawOverlayBuffer(
        _ encoder: any MTLRenderCommandEncoder, _ batch: OverlayBatch,
        _ prior: OverlayBuffers, _ current: inout OverlayBuffers,
        _ vertices: [OverlayVertex], _ primitive: MTLPrimitiveType
    ) {
        vertices.withUnsafeBytes { raw in
            guard let source = raw.baseAddress, raw.count > 0 else { return }
            if raw.count <= 4096 {
                encoder.setVertexBytes(source, length: raw.count, index: ShaderBufferIndex.vertices)
            } else {
                let buffer: any MTLBuffer
                if let old = prior.batches[batch], old.length == raw.count,
                   memcmp(source, old.contents(), raw.count) == 0 {
                    buffer = old
                } else {
                    guard let uploaded = cache.makeOverlayBuffer(raw) else { return }
                    buffer = uploaded
                }
                current.batches[batch] = buffer
                encoder.setVertexBuffer(buffer, offset: 0, index: ShaderBufferIndex.vertices)
            }
            encoder.drawPrimitives(type: primitive, vertexStart: 0, vertexCount: vertices.count)
        }
    }

    private static func relPos(_ p: SIMD3<Double>, _ camPos: SIMD3<Double>) -> SIMD3<Float> {
        SIMD3<Float>(Float(p.x - camPos.x), Float(p.y - camPos.y), Float(p.z - camPos.z))
    }

    private static func appendGroundGrid(to lines: inout [OverlayVertex], cameraPos: SIMD3<Double>, contrast: Float, onLight: Bool, onMiddle: Bool) {
        let halfExtent = 10
        // Gray on gray disappears, so a canvas of middle brightness gets nearly black lines.
        let minorAlpha = min((onMiddle ? 0.42 : 0.32) * contrast, 0.75)
        let majorAlpha = min((onMiddle ? 0.70 : 0.55) * contrast, 0.90)
        let minorCol = onMiddle ? SIMD4<Float>(0.13, 0.14, 0.17, minorAlpha) : onLight ? SIMD4<Float>(0.40, 0.42, 0.47, minorAlpha) : SIMD4<Float>(0.42, 0.44, 0.48, minorAlpha)
        let majorCol = onMiddle ? SIMD4<Float>(0.08, 0.09, 0.12, majorAlpha) : onLight ? SIMD4<Float>(0.28, 0.30, 0.35, majorAlpha) : SIMD4<Float>(0.56, 0.58, 0.62, majorAlpha)

        for i in -halfExtent...halfExtent {
            if i == 0 { continue } // Drawn by world axes
            let col = (i % 5 == 0) ? majorCol : minorCol
            let f = Double(i)
            let ext = Double(halfExtent)
            lines.append(OverlayVertex(position: relPos(SIMD3<Double>(f, 0, -ext), cameraPos), color: col))
            lines.append(OverlayVertex(position: relPos(SIMD3<Double>(f, 0, ext), cameraPos), color: col))
            lines.append(OverlayVertex(position: relPos(SIMD3<Double>(-ext, 0, f), cameraPos), color: col))
            lines.append(OverlayVertex(position: relPos(SIMD3<Double>(ext, 0, f), cameraPos), color: col))
        }
    }

    private static func ribbon(for packet: RenderPacket, height: Int, pixelsPerPoint: Float) -> SelectionRibbon {
        let view = packet.activeCamera, axis = view.viewMatrix.inverse.columns.2
        return SelectionRibbon(viewProjection: view.cameraRelativeViewProjMatrix, verticalScale: Float(view.projMatrix.columns.1.y),
                               heightInPoints: Float(height) / max(pixelsPerPoint, 1),
                               forward: view.orthoWidth == nil ? nil : -simd_normalize(SIMD3(Float(axis.x), Float(axis.y), Float(axis.z))))
    }

    /// The axes as ribbons, the halves below zero in a darker color.
    static func axisEdges(cameraPos: SIMD3<Double>) -> [SelectionRibbon.Edge] {
        let red = SIMD4<Float>(1, 0.30, 0.28, 1), green = SIMD4<Float>(0.35, 0.95, 0.40, 1), blue = SIMD4<Float>(0.36, 0.66, 1, 1)
        func edge(_ from: SIMD3<Double>, _ to: SIMD3<Double>, _ color: SIMD4<Float>, _ share: Float = 1) -> SelectionRibbon.Edge {
            .init(from: relPos(from, cameraPos), to: relPos(to, cameraPos), color: SIMD4(color.x * share, color.y * share, color.z * share, 1))
        }
        return [edge([-10, 0, 0], .zero, red, 0.7), edge([0, 0, -10], .zero, blue, 0.7),
                edge(.zero, [10, 0, 0], red), edge(.zero, [0, 0, 10], blue), edge(.zero, [0, 2, 0], green)]
    }

    private static func appendWorldAxes(to lines: inout [OverlayVertex], cameraPos: SIMD3<Double>, contrast: Float) {
        let ext = 10.0
        let alpha = min(0.85 * contrast, 1.0)
        // X axis (Red)
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(-ext, 0, 0), cameraPos), color: SIMD4<Float>(0.55, 0.16, 0.16, alpha * 0.55)))
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 0, 0), cameraPos), color: SIMD4<Float>(0.55, 0.16, 0.16, alpha * 0.55)))
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 0, 0), cameraPos), color: SIMD4<Float>(0.92, 0.24, 0.24, alpha)))
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(ext, 0, 0), cameraPos), color: SIMD4<Float>(0.92, 0.24, 0.24, alpha)))
        // Y axis (Green, shorter vertical reference)
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 0, 0), cameraPos), color: SIMD4<Float>(0.24, 0.85, 0.30, alpha)))
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 2.0, 0), cameraPos), color: SIMD4<Float>(0.24, 0.85, 0.30, alpha)))
        // Z axis (Blue)
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 0, -ext), cameraPos), color: SIMD4<Float>(0.18, 0.32, 0.65, alpha * 0.55)))
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 0, 0), cameraPos), color: SIMD4<Float>(0.18, 0.32, 0.65, alpha * 0.55)))
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 0, 0), cameraPos), color: SIMD4<Float>(0.24, 0.52, 0.96, alpha)))
        lines.append(OverlayVertex(position: relPos(SIMD3<Double>(0, 0, ext), cameraPos), color: SIMD4<Float>(0.24, 0.52, 0.96, alpha)))
    }

    private static func appendOriginsAndCursor(
        to lines: inout [OverlayVertex],
        packet: RenderPacket,
        selection: SelectionState,
        show3DCursor: Bool
    ) {
        let camPos = packet.cameraPositionWorld
        for inst in packet.instances where inst.viewportVisible && (inst.isSelected || inst.isActive) {
            if inst.isActive && selection.activePlacementID != nil { continue }
            let o = SIMD3<Double>(inst.worldMatrix.columns.3.x, inst.worldMatrix.columns.3.y, inst.worldMatrix.columns.3.z)
            let s = 0.08
            let col = inst.isActive ? SIMD4<Float>(1.0, 0.72, 0.18, 1.0) : SIMD4<Float>(0.95, 0.50, 0.15, 0.9)
            appendCrosshair(to: &lines, center: o, halfSize: s, color: col, cameraPos: camPos)
        }
        if show3DCursor {
            appendCrosshair(to: &lines, center: selection.cursor3D, halfSize: 0.12, color: SIMD4<Float>(0.95, 0.30, 0.35, 0.9), cameraPos: camPos)
        }
    }

    private static func appendCrosshair(
        to lines: inout [OverlayVertex],
        center: SIMD3<Double>,
        halfSize: Double,
        color: SIMD4<Float>,
        cameraPos: SIMD3<Double>
    ) {
        let offsets: [SIMD3<Double>] = [
            SIMD3<Double>(halfSize, 0, 0),
            SIMD3<Double>(0, halfSize, 0),
            SIMD3<Double>(0, 0, halfSize)
        ]
        for off in offsets {
            lines.append(OverlayVertex(position: relPos(center - off, cameraPos), color: color))
            lines.append(OverlayVertex(position: relPos(center + off, cameraPos), color: color))
        }
    }

    private static func appendSceneIcons(
        to lines: inout [OverlayVertex],
        icons: [SceneIconOverlayItem],
        cameraPos: SIMD3<Double>,
        onLight: Bool
    ) {
        // Cameras and lights stay quieter than the things being made.
        let quietCamera = onLight ? SIMD4<Float>(0.34, 0.36, 0.42, 0.62) : SIMD4<Float>(0.74, 0.77, 0.84, 0.42)
        let quietLight = onLight ? SIMD4<Float>(0.72, 0.46, 0.05, 0.80) : SIMD4<Float>(1.0, 0.86, 0.42, 0.62)
        for item in icons {
            let m = item.worldMatrix
            let color = item.isSelected
                ? SIMD4<Float>(1.0, 0.68, 0.18, 1.0)
                : quietCamera

            func addSeg(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ col: SIMD4<Float> = color) {
                lines.append(OverlayVertex(position: relPos(m.transformPoint(a), cameraPos), color: col))
                lines.append(OverlayVertex(position: relPos(m.transformPoint(b), cameraPos), color: col))
            }

            switch item.kind {
            case .camera(let focalMM, let aspect):
                let dist = 0.65
                let halfW = dist * (18.0 / max(focalMM, 6.0))
                let halfH = halfW / max(aspect, 0.25)
                let p0 = SIMD3<Double>(0, 0, 0)
                let c0 = SIMD3<Double>(-halfW, -halfH, -dist)
                let c1 = SIMD3<Double>(halfW, -halfH, -dist)
                let c2 = SIMD3<Double>(halfW, halfH, -dist)
                let c3 = SIMD3<Double>(-halfW, halfH, -dist)
                addSeg(p0, c0); addSeg(p0, c1); addSeg(p0, c2); addSeg(p0, c3)
                addSeg(c0, c1); addSeg(c1, c2); addSeg(c2, c3); addSeg(c3, c0)
                // Top up-arrow triangle on camera frame
                let topMid = SIMD3<Double>(0, halfH * 1.45, -dist)
                addSeg(SIMD3<Double>(-halfW * 0.4, halfH, -dist), topMid)
                addSeg(SIMD3<Double>(halfW * 0.4, halfH, -dist), topMid)

            case .directionalLight:
                let col = item.isSelected ? color : quietLight
                let r = 0.22
                for k in 0..<8 {
                    let a0 = Double(k) * .pi / 4.0
                    let a1 = Double(k + 1) * .pi / 4.0
                    addSeg(SIMD3<Double>(cos(a0) * r, sin(a0) * r, 0), SIMD3<Double>(cos(a1) * r, sin(a1) * r, 0), col)
                }
                addSeg(SIMD3<Double>(0, 0, 0), SIMD3<Double>(0, 0, -1.2), col)
                addSeg(SIMD3<Double>(r * 0.6, 0, 0), SIMD3<Double>(r * 0.6, 0, -0.9), col)
                addSeg(SIMD3<Double>(-r * 0.6, 0, 0), SIMD3<Double>(-r * 0.6, 0, -0.9), col)

            case .pointLight:
                let col = item.isSelected ? color : quietLight
                let r = 0.25
                addSeg(SIMD3<Double>(-r, 0, 0), SIMD3<Double>(r, 0, 0), col)
                addSeg(SIMD3<Double>(0, -r, 0), SIMD3<Double>(0, r, 0), col)
                addSeg(SIMD3<Double>(0, 0, -r), SIMD3<Double>(0, 0, r), col)

            case .spotLight(let outerRad):
                let col = item.isSelected ? color : quietLight
                let len = 1.0
                let rad = tan(min(max(outerRad, 0.05), 1.4)) * len
                let segs = 12
                for k in 0..<segs {
                    let a0 = Double(k) * 2.0 * .pi / Double(segs)
                    let a1 = Double(k + 1) * 2.0 * .pi / Double(segs)
                    let p0 = SIMD3<Double>(cos(a0) * rad, sin(a0) * rad, -len)
                    let p1 = SIMD3<Double>(cos(a1) * rad, sin(a1) * rad, -len)
                    addSeg(p0, p1, col)
                    if k % 3 == 0 {
                        addSeg(.zero, p0, col)
                    }
                }

            case .areaLight(let width, let height):
                let col = item.isSelected ? color : SIMD4<Float>(1.0, 0.90, 0.45, 0.95)
                let hw = max(width * 0.5, 0.05)
                let hh = max(height * 0.5, 0.05)
                let c0 = SIMD3<Double>(-hw, -hh, 0)
                let c1 = SIMD3<Double>( hw, -hh, 0)
                let c2 = SIMD3<Double>( hw,  hh, 0)
                let c3 = SIMD3<Double>(-hw,  hh, 0)
                addSeg(c0, c1, col); addSeg(c1, c2, col); addSeg(c2, c3, col); addSeg(c3, c0, col)
                addSeg(c0, c2, col); addSeg(c1, c3, col)
                // Emission direction indicator along local -Z
                addSeg(.zero, SIMD3<Double>(0, 0, -min(max(hw, hh), 1.0)), col)

            case .empty:
                let s = 0.35
                addSeg(SIMD3<Double>(-s, 0, 0), SIMD3<Double>(s, 0, 0))
                addSeg(SIMD3<Double>(0, -s, 0), SIMD3<Double>(0, s, 0))
                addSeg(SIMD3<Double>(0, 0, -s), SIMD3<Double>(0, 0, s))
            }
        }
    }

    private static func appendMeshNormals(
        to lines: inout [OverlayVertex], packet: RenderPacket, focused: (mesh: EvaluatedRenderMesh, world: simd_double4x4)?
    ) {
        let camPos = packet.cameraPositionWorld
        let col = SIMD4<Float>(0.25, 0.88, 0.95, 0.85)
        func append(_ evalMesh: EvaluatedRenderMesh, world: simd_double4x4, bounds: BoundingBox3d) {
            let dm = evalMesh.displayMesh
            let verts = dm.vertices
            let step = max(1, verts.count / 1000)
            let nLen = max(0.05, min(0.25, bounds.diagonal * 0.04))
            for i in stride(from: 0, to: verts.count, by: step) {
                let v = verts[i]
                let lp = SIMD3<Double>(Double(v.position.x), Double(v.position.y), Double(v.position.z))
                let ln = SIMD3<Double>(Double(v.normal.x), Double(v.normal.y), Double(v.normal.z))
                let wp = world.transformPoint(lp)
                let wn = world.transformNormal(ln)
                lines.append(OverlayVertex(position: relPos(wp, camPos), color: col))
                lines.append(OverlayVertex(position: relPos(wp + wn * nLen, camPos), color: col))
            }
        }
        for inst in packet.instances where inst.viewportVisible && (inst.isSelected || inst.isActive) {
            guard let mesh = packet.meshes[inst.contentKey], !inst.isActive || focused == nil else { continue }
            append(mesh, world: inst.worldMatrix, bounds: inst.worldBounds)
        }
        if let focused {
            append(focused.mesh, world: focused.world, bounds: focused.mesh.localBounds.transformed(by: focused.world))
        }
    }

    private static func nudgeTowardCamera(_ relPosition: SIMD3<Float>, amount: Float = 0.002) -> SIMD3<Float> {
        let len = simd_length(relPosition)
        guard len > 1e-4 else { return relPosition }
        return relPosition * (1.0 - min(amount, 0.02))
    }

    private static func appendEditModeComponents(
        mesh: MeshHandle,
        surface: MeshHandle?,
        instance: RenderInstance,
        selection: SelectionState,
        cameraPos: SIMD3<Double>,
        cage: CageColors,
        onStage: Bool,
        showsFaceDots: Bool,
        triangles: inout [OverlayVertex],
        lines: inout [OverlayVertex],
        points: inout [OverlayVertex],
        selectedEdges: inout [SelectionRibbon.Edge]
    ) {
        let components = selection.components(for: instance.objectID)
        let active = selection.activeObjectID == instance.objectID ? components.active : nil
        // Color palette:
        // - Normal cage: dark gray, or what stands out from the material on the stage
        // - Seam edge: magenta #FF3B9A
        // - Sharp edge: cyan #22D3EE
        // - Selected edge/vertex/face: bright orange #FF9F0A
        // - Active element: pure white #FFFFFF
        let normalCageColor = cage.edge
        let seamEdgeColor   = SIMD4<Float>(1.0, 59.0 / 255.0, 154.0 / 255.0, 1.0)
        let sharpEdgeColor  = SIMD4<Float>(34.0 / 255.0, 211.0 / 255.0, 238.0 / 255.0, 1.0)
        let selectedColor   = SIMD4<Float>(1.0, 159.0 / 255.0, 10.0 / 255.0, 1.0)
        let activeColor     = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
        let unselectedVert  = cage.vertex
        let selFaceFill     = SIMD4<Float>(1.0, 159.0 / 255.0, 10.0 / 255.0, onStage ? 0.42 : 0.26)
        let activeFaceFill  = onStage ? SIMD4<Float>(1.0, 0.80, 0.45, 0.50) : SIMD4<Float>(1.0, 0.90, 0.72, 0.36)

        var vertPos: [UInt64: SIMD3<Float>] = [:]
        let vBuf = mesh.vertices
        vertPos.reserveCapacity(vBuf.count)

        for v in vBuf {
            let wp = instance.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: v.position))
            let rp = nudgeTowardCamera(relPos(wp, cameraPos), amount: 0.0025)
            vertPos[v.id] = rp
            if selection.domain == .vertex || components.vertices.contains(v.id) {
                let isSel = components.vertices.contains(v.id)
                let isAct = (selection.domain == .vertex) && (active == v.id)
                let col: SIMD4<Float>
                let sz: Float
                if isAct {
                    col = activeColor
                    sz = 10.5
                } else if isSel {
                    col = selectedColor
                    sz = 8.0
                } else {
                    col = unselectedVert
                    sz = 5.0
                }
                points.append(OverlayVertex(position: rp, color: col, pointSize: sz))
            }
        }

        // Color-coded edit cage edges (normal, seam, sharp, selected, active)
        for e in mesh.edges {
            guard let p0 = vertPos[e.v0], let p1 = vertPos[e.v1] else { continue }
            let isSel = components.edges.contains(e.id)
            let isAct = (selection.domain == .edge) && (active == e.id)
            let isSeam = (e.flags & PG_EDGE_SEAM.rawValue) != 0
            let isSharp = (e.flags & PG_EDGE_SHARP.rawValue) != 0

            let col: SIMD4<Float>
            if isAct {
                col = activeColor
            } else if isSel {
                col = selectedColor
            } else if isSeam {
                col = seamEdgeColor
            } else if isSharp {
                col = sharpEdgeColor
            } else {
                col = normalCageColor
            }
            lines.append(OverlayVertex(position: p0, color: col))
            lines.append(OverlayVertex(position: p1, color: col))
            if onStage, isSel || isAct { selectedEdges.append(.init(from: p0, to: p1, color: col)) }
        }

        // Translucent orange fill + center point for selected faces
        if !components.faces.isEmpty {
            let corners = mesh.corners
            var rings: [[UInt64]] = []
            var fineRim: [UInt64: SIMD3<Float>] = [:]
            // On a sculpt with detail levels, the fill lies on the round surface. A flat face of the cage would stick out of it.
            let split = instance.facesPerCageFace
            let fine = components.faces.count * split <= 16_384 ? surface : nil
            for (index, face) in mesh.faces.enumerated() where components.faces.contains(face.id) {
                let isAct = (selection.domain == .face) && (active == face.id)
                let fillCol = isAct ? activeFaceFill : selFaceFill
                let start = Int(face.cornerStart)
                let count = Int(face.cornerCount)
                var middle: SIMD3<Double>?
                if let fine {
                    let faces = fine.faces, ring = fine.corners
                    var sum = SIMD3<Double>.zero, n = 0.0
                    for child in faces[(index * split)..<((index + 1) * split)] {
                        let ids = (0..<Int(child.cornerCount)).map { ring[Int(child.cornerStart) + $0].vertexID }
                        let quad = ids.compactMap { id in
                            fine.findVertex(id: id).map { instance.worldMatrix.transformPoint(SIMD3<Double>(pgVec3d: $0.position)) }
                        }
                        for p in quad { sum += p; n += 1 }
                        let near = quad.map { nudgeTowardCamera(relPos($0, cameraPos), amount: 0.0015) }
                        if onStage, near.count == ids.count {
                            rings.append(ids)
                            for (id, place) in zip(ids, near) { fineRim[id] = place }
                        }
                        for k in near.indices.dropFirst().dropLast() {
                            for p in [near[0], near[k], near[k + 1]] { triangles.append(OverlayVertex(position: p, color: fillCol)) }
                        }
                    }
                    if n > 0 { middle = sum / n }
                } else if count >= 3 && start >= 0 && start + count <= corners.count {
                    if onStage { rings.append(corners[start..<start + count].map(\.vertexID)) }
                    if let p0 = vertPos[corners[start].vertexID] {
                        let f0 = nudgeTowardCamera(p0, amount: 0.0015)
                        for k in 1..<(count - 1) {
                            guard let p1 = vertPos[corners[start + k].vertexID],
                                  let p2 = vertPos[corners[start + k + 1].vertexID] else {
                                continue
                            }
                            triangles.append(OverlayVertex(position: f0, color: fillCol))
                            triangles.append(OverlayVertex(position: nudgeTowardCamera(p1, amount: 0.0015), color: fillCol))
                            triangles.append(OverlayVertex(position: nudgeTowardCamera(p2, amount: 0.0015), color: fillCol))
                        }
                    }
                }
                if showsFaceDots, selection.domain == .face {
                    let wp = middle ?? instance.worldMatrix.transformPoint(mesh.faceCenter(faceID: face.id))
                    let ptCol = isAct ? activeColor : selectedColor
                    let ptSz: Float = isAct ? 9.0 : 7.0
                    points.append(OverlayVertex(position: nudgeTowardCamera(relPos(wp, cameraPos), amount: 0.003), color: ptCol, pointSize: ptSz))
                }
            }
            let rim = fine == nil ? vertPos : fineRim
            for side in SelectionRibbon.outline(of: rings) {
                guard let from = rim[side.x], let to = rim[side.y] else { continue }
                selectedEdges.append(.init(from: from, to: to, color: selectedColor))
            }
        }
    }

    private static func appendGizmo(
        triangles: inout [OverlayVertex],
        lines: inout [OverlayVertex],
        gizmo: GizmoOverlayState,
        cameraPos: SIMD3<Double>
    ) {
        let origin = gizmo.worldPosition
        let s = max(gizmo.worldScale, 1e-3)
        let frame = GizmoController.orthonormalize(gizmo.axisFrame)
        let ax = frame.columns.0
        let ay = frame.columns.1
        let az = frame.columns.2

        let activeHandle = gizmo.activeHandle ?? gizmo.activeAxis.map { GizmoHandle(axis3D: $0) }
        let hoveredHandle = gizmo.hoveredHandle

        let redBase   = SIMD4<Float>(0.96, 0.24, 0.24, 1.0)
        let greenBase = SIMD4<Float>(0.24, 0.88, 0.32, 1.0)
        let blueBase  = SIMD4<Float>(0.24, 0.54, 0.98, 1.0)
        let neutralBase = SIMD4<Float>(0.92, 0.93, 0.96, 0.92)
        let activeGold  = SIMD4<Float>(1.0, 0.95, 0.30, 1.0)
        let hoverGold   = SIMD4<Float>(1.0, 0.84, 0.16, 1.0)

        func resolvedColor(_ handle: GizmoHandle, base: SIMD4<Float>) -> SIMD4<Float> {
            if activeHandle == handle { return activeGold }
            if hoveredHandle == handle { return hoverGold }
            return base
        }

        let axes: [(GizmoHandle, SIMD3<Double>, SIMD4<Float>)] = [
            (.xAxis, ax, redBase),
            (.yAxis, ay, greenBase),
            (.zAxis, az, blueBase)
        ]

        switch gizmo.tool {
        case .select:
            break

        case .translate:
            // 1. Planar drag squares (XY, XZ, YZ): translucent fill + crisp outline
            let planes: [(GizmoHandle, SIMD3<Double>, SIMD3<Double>, SIMD4<Float>)] = [
                (.xyPlane, ax, ay, blueBase),
                (.xzPlane, ax, az, greenBase),
                (.yzPlane, ay, az, redBase)
            ]
            let pStart = GizmoController.planeOffsetStart * s
            let pEnd = GizmoController.planeOffsetEnd * s
            for (handle, u, v, baseCol) in planes {
                let isHot = (activeHandle == handle || hoveredHandle == handle)
                let col = resolvedColor(handle, base: baseCol)
                let fillCol = SIMD4<Float>(col.x, col.y, col.z, isHot ? 0.52 : 0.26)
                let edgeCol = SIMD4<Float>(col.x, col.y, col.z, isHot ? 1.0 : 0.90)

                let c0 = relPos(origin + u * pStart + v * pStart, cameraPos)
                let c1 = relPos(origin + u * pEnd + v * pStart, cameraPos)
                let c2 = relPos(origin + u * pEnd + v * pEnd, cameraPos)
                let c3 = relPos(origin + u * pStart + v * pEnd, cameraPos)

                triangles.append(OverlayVertex(position: c0, color: fillCol))
                triangles.append(OverlayVertex(position: c1, color: fillCol))
                triangles.append(OverlayVertex(position: c2, color: fillCol))
                triangles.append(OverlayVertex(position: c0, color: fillCol))
                triangles.append(OverlayVertex(position: c2, color: fillCol))
                triangles.append(OverlayVertex(position: c3, color: fillCol))

                lines.append(OverlayVertex(position: c0, color: edgeCol))
                lines.append(OverlayVertex(position: c1, color: edgeCol))
                lines.append(OverlayVertex(position: c1, color: edgeCol))
                lines.append(OverlayVertex(position: c2, color: edgeCol))
                lines.append(OverlayVertex(position: c2, color: edgeCol))
                lines.append(OverlayVertex(position: c3, color: edgeCol))
                lines.append(OverlayVertex(position: c3, color: edgeCol))
                lines.append(OverlayVertex(position: c0, color: edgeCol))
            }

            // 2. Axis shafts + 3D conical arrowheads
            let shaftStart = GizmoController.axisShaftStart * s
            let coneBaseDist = 0.80 * s
            let tipDist = GizmoController.axisShaftEnd * s
            let coneRadius = 0.068 * s

            for (handle, dir, baseCol) in axes {
                let col = resolvedColor(handle, base: baseCol)
                let p0 = relPos(origin + dir * shaftStart, cameraPos)
                let pBase = origin + dir * coneBaseDist
                let pTip = origin + dir * tipDist
                lines.append(OverlayVertex(position: p0, color: col))
                lines.append(OverlayVertex(position: relPos(pBase, cameraPos), color: col))

                appendCone3D(
                    to: &triangles,
                    baseCenter: pBase,
                    tip: pTip,
                    axis: dir,
                    radius: coneRadius,
                    segments: 12,
                    color: col,
                    cameraPos: cameraPos
                )
            }

        case .rotate:
            let segs = GizmoController.ringSegmentCount
            let ringRadius = GizmoController.rotateRingRadius * s
            for (handle, normal, baseCol) in axes {
                let col = resolvedColor(handle, base: baseCol)
                appendRing3D(to: &lines, center: origin, normal: normal, radius: ringRadius, segments: segs, color: col, cameraPos: cameraPos)
            }
            // Outer view-aligned screen ring (.uniform)
            let viewNormal = (cameraPos - origin).normalized() ?? SIMD3<Double>(0, 0, 1)
            let outerCol = resolvedColor(.uniform, base: neutralBase)
            appendRing3D(
                to: &lines,
                center: origin,
                normal: viewNormal,
                radius: GizmoController.screenRingRadius * s,
                segments: segs,
                color: outerCol,
                cameraPos: cameraPos
            )

        case .scale:
            let shaftStart = GizmoController.axisShaftStart * s
            let cubeCenterDist = 0.93 * s
            let endCubeHalf = 0.064 * s

            for (handle, dir, baseCol) in axes {
                let col = resolvedColor(handle, base: baseCol)
                let p0 = relPos(origin + dir * shaftStart, cameraPos)
                let pEnd = origin + dir * cubeCenterDist
                lines.append(OverlayVertex(position: p0, color: col))
                lines.append(OverlayVertex(position: relPos(pEnd, cameraPos), color: col))
                appendBox3D(
                    to: &triangles,
                    center: pEnd,
                    frame: frame,
                    halfExtent: endCubeHalf,
                    color: col,
                    cameraPos: cameraPos
                )
            }

            // Center uniform scale cube
            let centerCol = resolvedColor(.uniform, base: neutralBase)
            appendBox3D(
                to: &triangles,
                center: origin,
                frame: frame,
                halfExtent: 0.084 * s,
                color: centerCol,
                cameraPos: cameraPos
            )
        }
    }

    private static func appendRing3D(
        to lines: inout [OverlayVertex],
        center: SIMD3<Double>,
        normal: SIMD3<Double>,
        radius: Double,
        segments: Int,
        color: SIMD4<Float>,
        cameraPos: SIMD3<Double>
    ) {
        let n = normal.normalized() ?? SIMD3<Double>(0, 1, 0)
        let upHint = abs(n.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
        let u = simd_cross(n, upHint).normalized() ?? SIMD3<Double>(1, 0, 0)
        let v = simd_cross(n, u)
        for k in 0..<segments {
            let a0 = Double(k) * 2.0 * .pi / Double(segments)
            let a1 = Double(k + 1) * 2.0 * .pi / Double(segments)
            let p0 = center + (u * cos(a0) + v * sin(a0)) * radius
            let p1 = center + (u * cos(a1) + v * sin(a1)) * radius
            lines.append(OverlayVertex(position: relPos(p0, cameraPos), color: color))
            lines.append(OverlayVertex(position: relPos(p1, cameraPos), color: color))
        }
    }

    private static func appendCone3D(
        to triangles: inout [OverlayVertex],
        baseCenter: SIMD3<Double>,
        tip: SIMD3<Double>,
        axis: SIMD3<Double>,
        radius: Double,
        segments: Int,
        color: SIMD4<Float>,
        cameraPos: SIMD3<Double>
    ) {
        let n = axis.normalized() ?? SIMD3<Double>(0, 1, 0)
        let upHint = abs(n.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
        let u = simd_cross(n, upHint).normalized() ?? SIMD3<Double>(1, 0, 0)
        let v = simd_cross(n, u)
        let tipRel = relPos(tip, cameraPos)
        let baseRel = relPos(baseCenter, cameraPos)
        let capColor = SIMD4<Float>(color.x * 0.72, color.y * 0.72, color.z * 0.72, color.w)

        for k in 0..<segments {
            let a0 = Double(k) * 2.0 * .pi / Double(segments)
            let a1 = Double(k + 1) * 2.0 * .pi / Double(segments)
            let r0 = relPos(baseCenter + (u * cos(a0) + v * sin(a0)) * radius, cameraPos)
            let r1 = relPos(baseCenter + (u * cos(a1) + v * sin(a1)) * radius, cameraPos)

            // Subtle facet shading for crisp 3D depth perception
            let shade = Float(0.80 + 0.20 * cos(a0))
            let sideCol = SIMD4<Float>(min(color.x * shade, 1.0), min(color.y * shade, 1.0), min(color.z * shade, 1.0), color.w)
            triangles.append(OverlayVertex(position: tipRel, color: sideCol))
            triangles.append(OverlayVertex(position: r0, color: sideCol))
            triangles.append(OverlayVertex(position: r1, color: sideCol))

            // Base cap
            triangles.append(OverlayVertex(position: baseRel, color: capColor))
            triangles.append(OverlayVertex(position: r1, color: capColor))
            triangles.append(OverlayVertex(position: r0, color: capColor))
        }
    }

    private static func appendBox3D(
        to triangles: inout [OverlayVertex],
        center: SIMD3<Double>,
        frame: simd_double3x3,
        halfExtent: Double,
        color: SIMD4<Float>,
        cameraPos: SIMD3<Double>
    ) {
        let ex = frame.columns.0 * halfExtent
        let ey = frame.columns.1 * halfExtent
        let ez = frame.columns.2 * halfExtent

        let c: [SIMD3<Float>] = [
            relPos(center - ex - ey - ez, cameraPos),
            relPos(center + ex - ey - ez, cameraPos),
            relPos(center + ex + ey - ez, cameraPos),
            relPos(center - ex + ey - ez, cameraPos),
            relPos(center - ex - ey + ez, cameraPos),
            relPos(center + ex - ey + ez, cameraPos),
            relPos(center + ex + ey + ez, cameraPos),
            relPos(center - ex + ey + ez, cameraPos)
        ]

        let faces: [(Int, Int, Int, Int, Float)] = [
            (4, 5, 6, 7, 1.00), // +Z
            (1, 0, 3, 2, 0.82), // -Z
            (5, 1, 2, 6, 0.92), // +X
            (0, 4, 7, 3, 0.78), // -X
            (7, 6, 2, 3, 1.00), // +Y
            (0, 1, 5, 4, 0.72)  // -Y
        ]

        for (i0, i1, i2, i3, shade) in faces {
            let fc = SIMD4<Float>(min(color.x * shade, 1.0), min(color.y * shade, 1.0), min(color.z * shade, 1.0), color.w)
            triangles.append(OverlayVertex(position: c[i0], color: fc))
            triangles.append(OverlayVertex(position: c[i1], color: fc))
            triangles.append(OverlayVertex(position: c[i2], color: fc))
            triangles.append(OverlayVertex(position: c[i0], color: fc))
            triangles.append(OverlayVertex(position: c[i2], color: fc))
            triangles.append(OverlayVertex(position: c[i3], color: fc))
        }
    }

    private static func appendBrushCursor(to lines: inout [OverlayVertex], brush: BrushCursorOverlayState, cameraPos: SIMD3<Double>) {
        let n = brush.worldNormal.normalized() ?? SIMD3<Double>(0, 1, 0)
        let u = (abs(n.y) < 0.9 ? simd_cross(n, SIMD3<Double>(0, 1, 0)) : simd_cross(n, SIMD3<Double>(1, 0, 0))).normalized() ?? SIMD3<Double>(1, 0, 0)
        let v = simd_cross(n, u)
        let r = max(brush.radiusMeters, 1e-4)
        let segs = 32
        for k in 0..<segs {
            let a0 = Double(k) * 2.0 * .pi / Double(segs)
            let a1 = Double(k + 1) * 2.0 * .pi / Double(segs)
            let p0 = brush.worldPosition + (u * cos(a0) + v * sin(a0)) * r
            let p1 = brush.worldPosition + (u * cos(a1) + v * sin(a1)) * r
            lines.append(OverlayVertex(position: relPos(p0, cameraPos), color: brush.color))
            lines.append(OverlayVertex(position: relPos(p1, cameraPos), color: brush.color))
        }
    }

    private static func appendSnapMarker(to lines: inout [OverlayVertex], snap: SnapMarkerOverlayState, cameraPos: SIMD3<Double>) {
        let s = max(snap.sizeMeters, 1e-3)
        let c = snap.worldPosition
        let pts = [
            c + SIMD3<Double>(s, 0, 0),
            c + SIMD3<Double>(0, s, 0),
            c + SIMD3<Double>(-s, 0, 0),
            c + SIMD3<Double>(0, -s, 0),
            c + SIMD3<Double>(0, 0, s),
            c + SIMD3<Double>(0, 0, -s)
        ]
        let edges = [(0, 1), (1, 2), (2, 3), (3, 0), (4, 0), (4, 1), (4, 2), (4, 3), (5, 0), (5, 1), (5, 2), (5, 3)]
        for (a, b) in edges {
            lines.append(OverlayVertex(position: relPos(pts[a], cameraPos), color: snap.color))
            lines.append(OverlayVertex(position: relPos(pts[b], cameraPos), color: snap.color))
        }
    }

    static func appendSkeletonOverlays(
        triangles: inout [OverlayVertex],
        lines: inout [OverlayVertex],
        points: inout [OverlayVertex],
        skeletons: [EvaluatedSkeleton],
        context: ViewportOverlayContext,
        cameraPos: SIMD3<Double>
    ) {
        // Normal bone: bright cyan (#38BDF8); End-effector bone: warm gold (#FBBF24)
        let boneCyan      = SIMD4<Float>(56.0 / 255.0, 189.0 / 255.0, 248.0 / 255.0, 0.96)
        let boneCyanGlow  = SIMD4<Float>(56.0 / 255.0, 189.0 / 255.0, 248.0 / 255.0, 0.36)
        let boneCyanCore  = SIMD4<Float>(0.82, 0.96, 1.0, 1.0)
        let effectorGold  = SIMD4<Float>(251.0 / 255.0, 191.0 / 255.0, 36.0 / 255.0, 1.0)
        let effectorGlow  = SIMD4<Float>(251.0 / 255.0, 191.0 / 255.0, 36.0 / 255.0, 0.42)
        let effectorCore  = SIMD4<Float>(1.0, 0.97, 0.80, 1.0)

        for skeleton in skeletons {
            let bones = context.hiddenBones.isEmpty ? skeleton.bones : skeleton.bones.filter { !context.hiddenBones.contains($0.jointID) }
            if context.quietSkeletons.contains(skeleton.id) {
                // One thin, pale line for each bone. Those of hair show only while someone works on the armature.
                for bone in bones where !HairSwing.isHairBone(bone.name) {
                    for end in [bone.headWorld, bone.tailWorld] { lines.append(OverlayVertex(position: relPos(end, cameraPos), color: SIMD4(boneCyanCore.x, boneCyanCore.y, boneCyanCore.z, 0.3))) }
                }
                continue
            }
            for bone in bones {
                if let group = context.boneColors[bone.jointID] {
                    let shade = context.selectedBones.contains(bone.jointID) ? SolidBone.selected : group.shade
                    SolidBone.append(bone, triangles: &triangles, lines: &lines, points: &points, shade: shade) { relPos($0, cameraPos) }
                    continue
                }
                let lineCol = bone.isEndEffector ? effectorGold : boneCyan
                let glowCol = bone.isEndEffector ? effectorGlow : boneCyanGlow
                let coreCol = bone.isEndEffector ? effectorCore : boneCyanCore
                let glowSize: Float = bone.isEndEffector ? 14.0 : 11.5
                let coreSize: Float = bone.isEndEffector ? 7.5 : 6.0

                let head = bone.headWorld
                let tail = bone.tailWorld
                let headRel = relPos(head, cameraPos)
                let tailRel = relPos(tail, cameraPos)

                let axisVec = tail - head
                let length = simd_length(axisVec)
                if length > 1e-6 {
                    let dir = axisVec / length
                    let upHint = abs(dir.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
                    let u = simd_cross(dir, upHint).normalized() ?? SIMD3<Double>(1, 0, 0)
                    let v = simd_cross(dir, u)

                    let midCenter = head + axisVec * 0.20
                    let radius = min(max(length * 0.10, 0.015), 0.18)

                    let ring: [SIMD3<Float>] = [
                        relPos(midCenter + u * radius, cameraPos),
                        relPos(midCenter + v * radius, cameraPos),
                        relPos(midCenter - u * radius, cameraPos),
                        relPos(midCenter - v * radius, cameraPos)
                    ]

                    for i in 0..<4 {
                        let next = (i + 1) & 3
                        // Head -> mid-ring
                        lines.append(OverlayVertex(position: headRel, color: lineCol))
                        lines.append(OverlayVertex(position: ring[i], color: lineCol))
                        // Mid-ring perimeter
                        lines.append(OverlayVertex(position: ring[i], color: lineCol))
                        lines.append(OverlayVertex(position: ring[next], color: lineCol))
                        // Mid-ring -> tail
                        lines.append(OverlayVertex(position: ring[i], color: lineCol))
                        lines.append(OverlayVertex(position: tailRel, color: lineCol))
                    }
                }

                // Glowing joint dots at headWorld and tailWorld
                points.append(OverlayVertex(position: headRel, color: glowCol, pointSize: glowSize))
                points.append(OverlayVertex(position: headRel, color: coreCol, pointSize: coreSize))
                points.append(OverlayVertex(position: tailRel, color: glowCol, pointSize: glowSize * 0.85))
                points.append(OverlayVertex(position: tailRel, color: coreCol, pointSize: coreSize * 0.85))
            }
        }
    }

    // MARK: - V1.8 Real-Time Post-Processing (SSAO, HDR Bloom, Vignette, FXAA)

    /// Encodes linear-HDR SSAO, separable HDR Bloom, and subtle Vignette before final ACES tone mapping.
    /// Returns the final HDR texture to feed into `encodeResolvePass`.
    @discardableResult
    public func encodeHDRPostProcess(
        commandBuffer: any MTLCommandBuffer,
        linearSource: any MTLTexture,
        depthSource: any MTLTexture,
        postTargetA: any MTLTexture,
        postTargetB: any MTLTexture,
        bloomHalfA: any MTLTexture,
        bloomHalfB: any MTLTexture,
        packet: RenderPacket,
        effects: PostProcessSettings? = nil,
        turn: Float = 0,
        scale: Float = 1,
        fewerSamples: Bool = false,
        drawnParts: (any MTLTexture)? = nil,
        lighting: SoftShadeScene? = nil
    ) -> any MTLTexture {
        let pp = effects ?? packet.environment.postProcess
        let width = linearSource.width
        let height = linearSource.height
        guard width >= 1, height >= 1 else { return linearSource }

        let invProjD = packet.activeCamera.projMatrix.inverse
        let invProjF = invProjD.isFinite
            ? simd_float4x4(columns: (
                SIMD4<Float>(Float(invProjD.columns.0.x), Float(invProjD.columns.0.y), Float(invProjD.columns.0.z), Float(invProjD.columns.0.w)),
                SIMD4<Float>(Float(invProjD.columns.1.x), Float(invProjD.columns.1.y), Float(invProjD.columns.1.z), Float(invProjD.columns.1.w)),
                SIMD4<Float>(Float(invProjD.columns.2.x), Float(invProjD.columns.2.y), Float(invProjD.columns.2.z), Float(invProjD.columns.2.w)),
                SIMD4<Float>(Float(invProjD.columns.3.x), Float(invProjD.columns.3.y), Float(invProjD.columns.3.z), Float(invProjD.columns.3.w))
            ))
            : matrix_identity_float4x4

        var flags: UInt32 = 0
        if pp.ssaoEnabled { flags |= PostProcessUniforms.flagSSAO }
        if pp.bloomEnabled { flags |= PostProcessUniforms.flagBloom }
        if pp.fxaaEnabled { flags |= PostProcessUniforms.flagFXAA }
        if packet.activeCamera.orthoWidth != nil { flags |= PostProcessUniforms.flagOrtho }
        if fewerSamples { flags |= PostProcessUniforms.flagFewer }

        let exposureLinear = Float(exp2(packet.environment.exposureStops))
        var uniforms = PostProcessUniforms(
            invProjMatrix: invProjF,
            ssaoIntensity: Float(pp.ssaoIntensity),
            ssaoRadius: Float(pp.ssaoRadius),
            bloomThreshold: Float(pp.bloomThreshold),
            bloomIntensity: Float(pp.bloomIntensity),
            vignetteIntensity: Float(pp.vignetteIntensity),
            exposureLinear: exposureLinear,
            // Until the glow is blurred, these hold the picture's part of the full size and the turn of the shading pattern.
            blurDir: SIMD2<Float>(scale, turn),
            width: UInt32(width),
            height: UInt32(height),
            flags: flags
        )

        let tg = MTLSize(width: 8, height: 8, depth: 1)
        let fullGrid = MTLSize(width: width, height: height, depth: 1)
        let halfGrid = MTLSize(width: bloomHalfA.width, height: bloomHalfA.height, depth: 1)

        var currentHDR: any MTLTexture = linearSource

        // 1. Real-Time Depth-Based SSAO
        if pp.ssaoEnabled && pp.ssaoIntensity > 1e-4 {
            if let enc = commandBuffer.makeComputeCommandEncoder() {
                enc.label = "MacPoly.Post.SSAO"
                if pp.ssaoSurroundingsOnly, let lighting, let shading = try? pipelines.softShade.pipeline(drawn: drawnParts != nil) {
                    enc.setComputePipelineState(shading)
                    if let drawnParts { enc.setTexture(drawnParts, index: 3) }
                    var frame = lighting.frame
                    enc.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: ShaderBufferIndex.frameUniforms)
                    lighting.lights.withUnsafeBytes { raw in
                        if let base = raw.baseAddress { enc.setBytes(base, length: raw.count, index: ShaderBufferIndex.lights) }
                    }
                    let sky = lighting.sky ?? cache.hdriTexture(for: packet.environment, images: packet.images)
                    let soft = lighting.preparesSkyLight ? skyLight.texture(for: sky, queue: commandBuffer.commandQueue, pipelines: pipelines, cache: cache) : nil
                    enc.setTexture(sky, index: ShaderTextureIndex.hdriEnv)
                    enc.setTexture(soft ?? fallbackSkyLight, index: ShaderTextureIndex.skyLight)
                    enc.setTexture((lighting.shadowMap ?? fallbackShadowTexture).asShadows(layered: true), index: ShaderTextureIndex.shadowMap)
                    pipelines.clearShadows.bind(lighting.shadowMap != nil && frame.shadowUse.z > 0.5, to: enc)
                    enc.setSamplerState(pipelines.shadowCompareSampler, index: 5)
                    enc.setSamplerState(cache.hdriSampler, index: 6)
                } else if let drawnParts, let shading = try? pipelines.ink.pipelines().shading {
                    enc.setComputePipelineState(shading)
                    enc.setTexture(drawnParts, index: 3)
                } else {
                    enc.setComputePipelineState(pipelines.postSSAOPipeline)
                }
                enc.setBytes(&uniforms, length: MemoryLayout<PostProcessUniforms>.stride, index: 0)
                enc.setTexture(currentHDR, index: 0)
                enc.setTexture(depthSource, index: 1)
                enc.setTexture(postTargetA, index: 2)
                enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)
                enc.endEncoding()
                currentHDR = postTargetA
            }
        }

        // 2. Separable Linear HDR Bloom (Extract -> Blur H -> Blur V -> Composite) + Vignette
        let needBloom = pp.bloomEnabled && pp.bloomIntensity > 1e-4
        let needVignette = pp.vignetteIntensity > 1e-4
        if needBloom {
            if let enc = commandBuffer.makeComputeCommandEncoder() {
                enc.label = "MacPoly.Post.BloomExtract"
                enc.setComputePipelineState(pipelines.postBloomExtractPipeline)
                enc.setBytes(&uniforms, length: MemoryLayout<PostProcessUniforms>.stride, index: 0)
                enc.setTexture(currentHDR, index: 0)
                enc.setTexture(bloomHalfA, index: 1)
                enc.dispatchThreads(halfGrid, threadsPerThreadgroup: tg)
                enc.endEncoding()
            }
            // Each round blurs from A to B and back. How wide they are goes by the height of the picture, as in finished Realistic pictures.
            let steps = SceneGlow.steps(spread: Float(pp.bloomSpread), height: height, scale: bloomHalfA.width < width ? 2 : 1)
            for step in steps {
                for (label, way, from, to) in [("MacPoly.Post.BloomBlurH", SIMD2<Float>(step, 0), bloomHalfA, bloomHalfB), ("MacPoly.Post.BloomBlurV", SIMD2<Float>(0, step), bloomHalfB, bloomHalfA)] {
                    uniforms.params1.z = way.x
                    uniforms.params1.w = way.y
                    guard let enc = commandBuffer.makeComputeCommandEncoder() else { continue }
                    enc.label = label
                    enc.setComputePipelineState(pipelines.postBloomBlurPipeline)
                    enc.setBytes(&uniforms, length: MemoryLayout<PostProcessUniforms>.stride, index: 0)
                    enc.setTexture(from, index: 0)
                    enc.setTexture(to, index: 1)
                    enc.dispatchThreads(halfGrid, threadsPerThreadgroup: tg)
                    enc.endEncoding()
                }
            }
        }

        if needBloom || needVignette {
            let outTex = (currentHDR === postTargetA) ? postTargetB : postTargetA
            if let enc = commandBuffer.makeComputeCommandEncoder() {
                enc.label = "MacPoly.Post.Composite"
                enc.setComputePipelineState(pipelines.postBloomCompositePipeline)
                enc.setBytes(&uniforms, length: MemoryLayout<PostProcessUniforms>.stride, index: 0)
                enc.setTexture(currentHDR, index: 0)
                enc.setTexture(bloomHalfA, index: 1)
                enc.setTexture(outTex, index: 2)
                enc.setSamplerState(pipelines.postLinearSampler, index: 0)
                enc.dispatchThreads(fullGrid, threadsPerThreadgroup: tg)
                enc.endEncoding()
                currentHDR = outTex
            }
        }

        return currentHDR
    }

    /// Encodes post-tonemap FXAA 3.11 edge anti-aliasing (`srgbIn -> srgbOut`).
    public func encodeFXAAPass(
        commandBuffer: any MTLCommandBuffer,
        srgbIn: any MTLTexture,
        srgbOut: any MTLTexture
    ) {
        let width = srgbIn.width
        let height = srgbIn.height
        guard width >= 1, height >= 1 else { return }
        var uniforms = PostProcessUniforms(
            width: UInt32(width),
            height: UInt32(height),
            flags: PostProcessUniforms.flagFXAA
        )
        if let enc = commandBuffer.makeComputeCommandEncoder() {
            enc.label = "MacPoly.Post.FXAA"
            enc.setComputePipelineState(pipelines.postFXAAPipeline)
            enc.setBytes(&uniforms, length: MemoryLayout<PostProcessUniforms>.stride, index: 0)
            enc.setTexture(srgbIn, index: 0)
            enc.setTexture(srgbOut, index: 1)
            enc.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            enc.endEncoding()
        }
    }
}
