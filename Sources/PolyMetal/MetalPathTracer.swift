import Foundation
import CoreGraphics
import ImageIO
import Metal
import os
import simd
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyGeometry

/// Only replay a failed, unpublished region after its outstanding buffers have
/// drained. Never retry allocation, access, page-fault or validation failures.
struct TraceBatchFailure: LocalizedError {
    let cause: NSError?
    let message: String
    var errorDescription: String? { message }
    var isTransient: Bool {
        guard let cause, cause.domain == MTLCommandBufferErrorDomain else { return false }
        return cause.code == MTLCommandBufferError.timeout.rawValue ||
               cause.code == MTLCommandBufferError.internal.rawValue
    }

    /// Failed GPU work of this process, the latest last. A retry or a cancelled render hides the error from the caller, so it is kept here
    /// and in the system log. A GPU that hangs must never go unnoticed.
    static let reported = OSAllocatedUnfairLock(initialState: [String]())

    static func report(_ failure: TraceBatchFailure) {
        let text = "GPU work failed: \(failure.message)"
        Logger(subsystem: "com.macpoly", category: "Render").error("\(text, privacy: .public)")
        reported.withLock {
            $0.append(text)
            if $0.count > 100 { $0.removeFirst() }
        }
    }

    // Preserve the Metal domain and code through the acceleration build.
    // A discarded command previously lost both in a generic error string.
    static func checkBuild(completed: Bool, error: (any Error)?, stage: String) throws {
        guard !completed else { return }
        let detail = error?.localizedDescription ?? "Command did not complete"
        let failure = TraceBatchFailure(cause: error as NSError?, message: "\(stage) build failed: \(detail)")
        report(failure)
        throw failure
    }
}

/// Committed work of one trace. At most two batches are in flight, or one when they must run one after the other.
struct TraceFlight<Batch> {
    let serial: Bool
    let commit: (Batch) -> Void
    /// Waits for the batch. Reports and throws when it failed.
    let check: (Batch) throws -> Void
    private var last: Batch?

    init(serial: Bool, commit: @escaping (Batch) -> Void, check: @escaping (Batch) throws -> Void) {
        self.serial = serial
        self.commit = commit
        self.check = check
    }

    mutating func submit(_ batch: Batch, cancelled: () -> Bool) throws {
        if serial { try drain() }
        guard !cancelled() else { throw CancellationError() }
        let previous = last
        commit(batch)
        last = batch
        if let previous { try check(previous) }
    }

    mutating func drain() throws {
        guard let batch = last else { return }
        last = nil
        try check(batch)
    }

    /// For the way out after an error or a cancel. The caller already has its error, so a failure of the outstanding batch is only reported.
    mutating func close() { try? drain() }
}

// MARK: - Public Path Tracing Output & AOV Types

/// Arbitrary Output Variables (AOVs) and 32-bit linear HDR pass emitted by `MetalPathTracer`.
public struct PathTraceAOVBundle: Sendable {
    public let albedoPNG: Data
    public let normalPNG: Data
    public let depthPNG: Data
    public let linearHDRTIFF: Data

    public init(albedoPNG: Data, normalPNG: Data, depthPNG: Data, linearHDRTIFF: Data) {
        self.albedoPNG = albedoPNG
        self.normalPNG = normalPNG
        self.depthPNG = depthPNG
        self.linearHDRTIFF = linearHDRTIFF
    }
}

/// Complete output of a hardware Metal ray-traced path-tracing render.
public struct PathTraceOutput: Sendable {
    public let width: Int
    public let height: Int
    public let samplesRendered: Int
    public let pngData: Data
    public let rgba8SRGBBytes: [UInt8]
    public let aovs: PathTraceAOVBundle?
    public let renderTimeMilliseconds: Double
    public let usedHardwareRayTracing: Bool

    public init(
        width: Int,
        height: Int,
        samplesRendered: Int,
        pngData: Data,
        rgba8SRGBBytes: [UInt8],
        aovs: PathTraceAOVBundle?,
        renderTimeMilliseconds: Double,
        usedHardwareRayTracing: Bool
    ) {
        self.width = width
        self.height = height
        self.samplesRendered = samplesRendered
        self.pngData = pngData
        self.rgba8SRGBBytes = rgba8SRGBBytes
        self.aovs = aovs
        self.renderTimeMilliseconds = renderTimeMilliseconds
        self.usedHardwareRayTracing = usedHardwareRayTracing
    }
}

// MARK: - Internal GPU Structs (Exact MSL Alignment Matching MacPolyPathTracer.metal)

internal struct PTVertex: Sendable {
    var positionAndU: SIMD4<Float>
    var normalAndV: SIMD4<Float>
}

/// Derived from the *evaluated* groom, including its skinned filament layer.
/// Keep the editable cage, scalp attachment triangles and interchange mesh intact.
/// Any unrecognized topology stays on the regular triangle path.
struct PTStrandCurves {
    private(set) var controls = [SIMD4<Float>]() // local center and radius
    private(set) var starts = [UInt32: [UInt32]]()
    private(set) var vertices = [PTVertex]()
    private(set) var indices = [UInt32]()
    private(set) var parts = [GPUSubmeshRange]()
    private(set) var strandCount = 0

    // A longitudinal tint can use the original V. Circumferential textures,
    // secondary coordinates, painted attributes and cutouts need real corners.
    static func compatible(_ host: RenderInstance, packet: RenderPacket) -> Bool {
        !host.materialSlots.isEmpty && host.materialSlots.allSatisfy {
            guard let id = $0, let m = packet.materials[id], m.hairRoughness > 0,
                  case .opaque = m.alphaMode, m.shaderGraph == nil, m.realSize == nil,
                  m.surfacePattern == .none, m.anime == nil, m.softEdges == 0, m.transmissionFactor == 0 else { return false }
            guard let binding = m.baseColorTexture else { return m.allTextureBindings.isEmpty }
            guard m.allTextureBindings.count == 1, let image = packet.images[binding.imageID],
                  image.width == 8, image.height == 256, !image.isMissingOrCorrupt,
                  image.name == "Studio strand tint • " + image.sha256.prefix(16) else { return false }
            return binding == TextureBinding(imageID: binding.imageID, wrapS: .clampToEdge, wrapT: .clampToEdge)
        }
    }

    @_optimize(speed)
    static func build(_ mesh: MeshHandle, slots: Int, hasAnchors: Bool) -> Self? {
        let vs = mesh.vertices, fs = mesh.faces, cs = mesh.corners
        guard !vs.isEmpty, !fs.isEmpty, cs.count == 3 * fs.count, cs.count < Int(UInt32.max) else { return nil }
        var v = 0, f = 0, curves = Self()
        if hasAnchors {
            // Only the generated, independent scalp patches preceding the tubes.
            while f < fs.count && cs[3*f].uv.x == 0.85 {
                guard fs[f].cornerCount == 3, fs[f].materialSlot == 0, cs[3*f].uv.y == 0.5,
                      cs[3*f+1].uv.x == 0.325, cs[3*f+2].uv.x == 0.325, v+3 <= vs.count else { return nil }
                for i in 0..<3 where cs[3*f+i].vertexID != UInt64(v+i+1) || vs[v+i].id != UInt64(v+i+1) { return nil }
                v += 3
                f += 1
            }
            guard f > 0 else { return nil }
        }
        var centers = [SIMD3<Double>](), radii = [Float](), lengths = [Float](), materials = [UInt32]()
        var shading = [UInt32: [UInt32]]()
        while f < fs.count {
            let sides = cs[3*f+1].uv.x == 0.25 ? 4 : 3
            centers.removeAll(keepingCapacity: true)
            radii.removeAll(keepingCapacity: true)
            materials.removeAll(keepingCapacity: true)
            lengths.removeAll(keepingCapacity: true)
            var u: Float = 0
            while true {
                guard v+sides <= vs.count else { return nil }
                var center = SIMD3<Double>.zero
                for j in 0..<sides {
                    let vertex = vs[v+j], p = vertex.position
                    guard vertex.id == UInt64(v+j+1) else { return nil }
                    center += SIMD3<Double>(p.x,p.y,p.z)
                }
                center /= Double(sides)
                var perimeter = 0.0
                for j in 0..<sides {
                    let a = vs[v+j].position, b = vs[v+(j+1)%sides].position
                    perimeter += simd_length(SIMD3<Double>(a.x-b.x,a.y-b.y,a.z-b.z))
                }
                // Match mean projected width under rotation, including taper.
                let radius = Float(perimeter / (2 * Double.pi))
                guard radius.isFinite, radius > 0, simd_length(center).isFinite else { return nil }
                if let prior = centers.last, simd_distance(center,prior) < 1e-10 { return nil }
                centers.append(center)
                lengths.append(u)
                radii.append(radius)
                if u == 1 { v += sides; break }
                guard f+2*sides <= fs.count else { return nil }
                let next = cs[3*f+2].uv.y, slot = fs[f].materialSlot
                guard next > u, next <= 1, Int(slot) < slots, cs[3*f].uv.x == 0,
                      abs(cs[3*f+1].uv.x - 1/Float(sides)) < 1e-5 else { return nil }
                for j in 0..<sides {
                    let l = UInt64(v+j+1), r = UInt64(v+(j+1)%sides+1), n = UInt64(sides)
                    for k in f...f+1 where fs[k].cornerCount != 3 || Int(fs[k].cornerStart) != k*3 || fs[k].materialSlot != slot { return nil }
                    let i = f*3
                    guard cs[i].vertexID == l, cs[i+1].vertexID == r, cs[i+2].vertexID == r+n,
                          cs[i+3].vertexID == l, cs[i+4].vertexID == r+n, cs[i+5].vertexID == l+n,
                          cs[i].uv.y == u, cs[i+1].uv.y == u, cs[i+2].uv.y == next,
                          cs[i+3].uv.y == u, cs[i+4].uv.y == next, cs[i+5].uv.y == next else { return nil }
                    f += 2
                }
                materials.append(slot)
                u = next
                v += sides
            }
            // Unit chord bisectors give a shared tangent even with unequally
            // spaced guides. Limit handles near short roots and tight turns.
            func handle(_ i: Int) -> SIMD3<Double> {
                if i == 0 { return (centers[1]-centers[0])/3 }
                if i == materials.count { return (centers[i]-centers[i-1])/3 }
                let a = centers[i]-centers[i-1], b = centers[i+1]-centers[i]
                return (simd_normalize(a)+simd_normalize(b)) * (min(simd_length(a),simd_length(b))/6)
            }
            var h = handle(0)
            curves.controls.append(SIMD4(SIMD3<Float>(centers[0]),radii[0]))
            for (i,slot) in materials.enumerated() {
                let k = i+1, a = SIMD3<Float>(centers[i]+h)
                h = handle(k)
                let b = SIMD3<Float>(centers[k]-h), dr = (radii[k]-radii[i])/3
                let root = curves.controls.last!, tip = SIMD4(SIMD3<Float>(centers[k]),radii[k])
                guard root != tip, simd_length(tip).isFinite else { return nil }
                curves.starts[slot, default: []].append(UInt32(curves.controls.count-1))
                curves.controls.append(SIMD4(a,radii[i]+dr))
                curves.controls.append(SIMD4(b,radii[k]-dr))
                curves.controls.append(tip)
                // The two endpoint records carry the interior handles in the
                // normal lanes and radius in the otherwise constant U lane.
                let index = UInt32(curves.vertices.count)
                shading[slot, default: []].append(index)
                curves.vertices.append(.init(positionAndU: root, normalAndV: SIMD4(a,lengths[i])))
                curves.vertices.append(.init(positionAndU: tip, normalAndV: SIMD4(b,lengths[k])))
            }
            curves.strandCount += 1
        }
        guard v == vs.count, curves.strandCount > 0 else { return nil }
        for slot in shading.keys.sorted() {
            let offset = curves.indices.count
            for i in shading[slot]! {
                curves.indices.append(i)
                curves.indices.append(i+1)
                curves.indices.append(i+1)
            }
            curves.parts.append(.init(materialSlot: slot, indexOffset: offset, indexCount: curves.indices.count-offset))
        }
        return curves
    }

    func descriptor(_ device: any MTLDevice) throws -> MTLPrimitiveAccelerationStructureDescriptor {
        let stride = MemoryLayout<SIMD4<Float>>.stride
        guard let buffer = device.makeBuffer(bytes: controls, length: stride * controls.count, options: .storageModeShared)
        else { throw PolyMetalError.commandExecutionFailed("Cannot allocate strand control points.") }
        let desc = MTLPrimitiveAccelerationStructureDescriptor()
        desc.geometryDescriptors = try parts.map { part in
            let offsets = starts[part.materialSlot]!
            guard let indices = device.makeBuffer(bytes: offsets, length: offsets.count * 4, options: .storageModeShared)
            else { throw PolyMetalError.commandExecutionFailed("Cannot allocate strand offsets.") }
            let g = MTLAccelerationStructureCurveGeometryDescriptor()
            g.controlPointCount = controls.count
            g.controlPointBuffer = buffer
            g.controlPointStride = stride
            g.controlPointFormat = .float3
            g.radiusBuffer = buffer
            g.radiusBufferOffset = 12
            g.radiusStride = stride
            g.radiusFormat = .float
            g.indexBuffer = indices
            g.indexType = .uint32
            g.segmentCount = offsets.count
            g.segmentControlPointCount = 4
            g.curveType = .round
            g.curveBasis = .bezier
            g.curveEndCaps = .sphere
            g.opaque = true
            return g
        }
        return desc
    }
}


internal struct PTSubmeshMeta: Sendable {
    var vertexOffset: UInt32
    var indexOffset: UInt32
    var materialIndex: UInt32
    var pad0: UInt32 = 0
    var lightMask: UInt32 = .max
    var overlaps: UInt32 = 0
}

internal struct PTInstanceMeta: Sendable {
    var modelMatrix: simd_float4x4
    var normalMatrixCol0: SIMD4<Float>
    var normalMatrixCol1: SIMD4<Float>
    var normalMatrixCol2: SIMD4<Float>
    var submeshBaseIndex: UInt32
    var submeshCount: UInt32
    var flags: UInt32
    var pad0: UInt32 = 0

    static let flagNegativeScale: UInt32 = 1 << 0
}

internal struct PTMaterial: Sendable {
    var baseColor: SIMD4<Float>
    var emissiveAndCutoff: SIMD4<Float>
    var pbrParams: SIMD4<Float>
    var coatTransParams: SIMD4<Float>
    var sheenParams: SIMD4<Float>
    var subsurfaceColorAndFactor: SIMD4<Float>
    var baseColorTexIndex: Int32
    var normalTexIndex: Int32
    var metallicRoughnessTexIndex: Int32
    var emissiveTexIndex: Int32
    var materialFlags: UInt32
    var dispersion: Float = 0.0
    var iridescenceFactor: Float = 0.0
    var iridescenceThicknessNM: Float = 420.0
    var maps = SurfaceMapUniforms()
    var edgeTint: SIMD4<Float> = .zero

    static let flagDoubleSided: UInt32 = 1 << 0
    static let flagAlphaMask: UInt32 = 1 << 1
    /// The surface has no inside. See `OpenSurfaces`.
    static let flagOpen: UInt32 = 1 << 4
}

internal struct PTFrameUniforms: Sendable {
    var invViewProjMatrix: simd_float4x4
    var nextInvViewProjMatrix: simd_float4x4
    var viewProjMatrix: simd_float4x4
    var camRightAndLensRadius: SIMD4<Float>
    var camUpAndFocusDistance: SIMD4<Float>
    var camForwardAndOrthoFlag: SIMD4<Float>
    var backgroundAndAlpha: SIMD4<Float>
    var hdriParams: SIMD4<Float>
    var shutterParams: SIMD4<Float>
    var fogColorAndDensity: SIMD4<Float>
    var fogHeightParams: SIMD4<Float>
    var width: UInt32
    var height: UInt32
    var sampleIndex: UInt32
    var maxBounces: UInt32
    var lightCount: UInt32
    var hasGeometry: UInt32
    var seed: UInt32
    var hasAlphaMask: UInt32 = 0
    var tileInfo: SIMD4<UInt32> = .zero
    var passInfo: SIMD4<UInt32> = .zero
    var cameraWorld: SIMD4<Float> = .zero
    var nextViewProjMatrix: simd_float4x4 = matrix_identity_float4x4
    /// Exposure and film curve, or -1 where a view of its own replaces the curve. Drawn surfaces behind glass and in mirrors undo it.
    /// z = strength of light patterns under water, w = seconds.
    var film = SIMD4<Float>(1, -1, 0, 0)
    /// Offset from the cached TLAS anchor to the current camera (`cameraPositionWorld - anchorWorld`).
    var rayOriginOffset: SIMD4<Float> = .zero
    /// x = samples in one go, y = step between their numbers.
    var sampling = SIMD4<UInt32>(1, 1, 0, 0)
    /// How much more of a night sky reaches matte surfaces than mirrors.
    var nightSky = SIMD4<Float>.zero
    /// x = strength of sunbeams in haze.
    var air = SIMD4<Float>.zero
    var cameraClip: SIMD2<Float>
}

internal struct PTDenoiseUniforms: Sendable {
    var width: UInt32
    var height: UInt32
    var stepSize: Int32
    var passIndex: UInt32
    var phiColor: Float
    var phiNormal: Float
    var phiDepth: Float
    var phiAlbedo: Float
}

internal struct PTResolveUniforms: Sendable {
    var width: UInt32
    var height: UInt32
    var exposureLinear: Float
    var flags: UInt32
    var tileInfo: SIMD4<UInt32> = .zero

    static let flagTransparent: UInt32 = 1 << 0
    static let flagToneMap: UInt32 = 1 << 1
    static let flagEncodeSRGB: UInt32 = 1 << 2
}

// MARK: - Hardware Metal Ray-Traced Path Tracer

/// Apple Silicon hardware ray-traced path tracer with cached per-mesh BLAS,
/// per-frame TLAS, PBR 2.0 BSDF importance sampling, Next Event Estimation,
/// Edge-Avoiding À-Trous Wavelet Denoiser, and Linear HDR / AOV pass export.
public final class MetalPathTracer: @unchecked Sendable {
    public let device: any MTLDevice
    /// Tests turn this off to compare. It must not change how bright a picture is.
    var aimsAtSky = true
    private let lastSky = OSAllocatedUnfairLock<(texture: any MTLTexture, aim: SkyAim?)?>(uncheckedState: nil)
    public let commandQueue: any MTLCommandQueue
    /// Seconds of tracing that a reset may cost at most, about.
    var checkpointInterval: TimeInterval = 2
    /// Tests turn the result of a finished command buffer into a failure here. The buffer has done its work by then, so the test
    /// also shows that nothing of a failed buffer stays in the picture.
    typealias PostEncoderFactory = @Sendable (any MTLCommandBuffer, String) -> (any MTLComputeCommandEncoder)?
    private let makePostEncoder: PostEncoderFactory
    var simulatedFailure: ((any MTLCommandBuffer) -> NSError?)?
    /// Whether this many more bytes fit into the memory that the graphics processor can use without slowing down.
    lazy var hasRoom: (Int) -> Bool = { [device] bytes in
        UInt64(device.currentAllocatedSize + bytes) <= device.recommendedMaxWorkingSetSize
    }
    var recoveryWait: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    public let resourceCache: GPUResourceCache

    private let pipelines: TracerPipelines
    private let denoisePipeline: any MTLComputePipelineState
    private let resolvePipeline: any MTLComputePipelineState
    private let depthProjectPipeline: any MTLRenderPipelineState
    private let depthAlwaysWriteState: any MTLDepthStencilState

    private let dummyPasses: PTTransportPasses
    private let dummyBLAS: any MTLAccelerationStructure
    private let dummyTLAS: any MTLAccelerationStructure

    // Retain the identity of exactly one immutable set of positions, indices
    // and submesh ranges without pinning its BLAS or buffers after eviction.
    private final class OverlapGeometry: Sendable, Equatable {
        static func == (lhs: OverlapGeometry, rhs: OverlapGeometry) -> Bool { lhs === rhs }
    }

    private struct CachedBLASEntry: @unchecked Sendable {
        let geometry = OverlapGeometry()
        let blas: any MTLAccelerationStructure
        let submeshes: [GPUSubmeshRange]
        let vertices: [PTVertex]
        let indices: [UInt32]
        let open = OpenSurfaces.Slots()
        var lastAccess: UInt64
        var curved = false

        func isOpen(_ slot: UInt32) -> Bool {
            if curved { return true }
            return open.contains(slot) { OpenSurfaces.slots(vertices: vertices, indices: indices, submeshes: submeshes) }
        }
    }

    private struct BLASCacheState: @unchecked Sendable {
        var entries: [String: CachedBLASEntry] = [:]
        var accessClock: UInt64 = 0
        let maxEntries: Int = 256
    }

    /// The shading buffers are shared by all TLAS instances. Moving emitters,
    /// changing density or editing materials does not require repacking geometry.
    private struct PackedGeometry: @unchecked Sendable {
        let hashes: [String]
        let vertices: any MTLBuffer
        let indices: any MTLBuffer
    }
    private let packedGeometry = OSAllocatedUnfairLock<PackedGeometry?>(initialState: nil)

    private struct OverlapHost: Equatable, Sendable {
        let geometry: OverlapGeometry
        let ranges: [GPUSubmeshRange]
        let placements: [simd_float4x4]
    }
    private enum OverlapCacheKey: Equatable, Sendable {
        case spatial([OverlapHost])
        case packet(UUID)

        // Only transforms can change. Each token owns exactly one immutable
        // geometry, and each ordered range contributes one mask.
        func hasSameParts(as previous: Self?) -> Bool {
            guard case let .spatial(now) = self, case let .spatial(old) = previous,
                  now.count == old.count else { return false }
            return now.indices.allSatisfy {
                now[$0].geometry == old[$0].geometry && now[$0].ranges == old[$0].ranges
            }
        }
    }
    private struct OverlapCacheState: Sendable {
        var key: OverlapCacheKey?
        var marks: [[UInt32]] = []
        var refinements: OverlappingSurfaces.Refinements?
        var searches = 0
    }
    private let overlapCache = OSAllocatedUnfairLock(initialState: OverlapCacheState())
    var overlapSearchCount: Int { overlapCache.withLock { $0.searches } }

    private struct CachedSceneKey: Equatable, Sendable {
        let packetIdentity: UUID
        let forRender: Bool
        let hasGroups: Bool
        let transport: TransportOptions
        let aimsAtSky: Bool
    }
    private struct CachedPreparedScene: @unchecked Sendable {
        let key: CachedSceneKey
        let scene: PreparedScene
    }
    private let preparedSceneCache = OSAllocatedUnfairLock<CachedPreparedScene?>(initialState: nil)

    private let blasLock = OSAllocatedUnfairLock(initialState: BLASCacheState())

    /// Prepared GPU scene buffers and TLAS for a single `RenderPacket`.
    internal final class PreparedScene: @unchecked Sendable {
        let tlas: any MTLAccelerationStructure
        let referencedBLASes: [any MTLAccelerationStructure]
        let vertexBuffer: any MTLBuffer
        let indexBuffer: any MTLBuffer
        let submeshBuffer: any MTLBuffer
        let instanceBuffer: any MTLBuffer
        let materialBuffer: any MTLBuffer
        let lightBuffer: any MTLBuffer
        let lightCount: UInt32
        /// The lamps as the kernels see them.
        var lights: [LightUniform] {
            Array(UnsafeBufferPointer(start: lightBuffer.contents().bindMemory(to: LightUniform.self, capacity: max(1, Int(lightCount))), count: Int(lightCount)))
        }
        let hasGeometry: Bool
        let hasAlphaMask: UInt32
        /// Some surfaces lie in the same place.
        let hasOverlaps: Bool
        let hasPatterns: Bool
        let hasRealSize: Bool
        let hasDrawn: Bool
        let hasExtendedBSDF: Bool
        let hasRefractiveOrPortal: Bool
        let hdriTexture: any MTLTexture
        /// Nil when no part of the sky stands out. The kernel then leaves it to chance.
        var skyAim: SkyAim?
        let maps: SurfaceMaps
        let baseColorSampler: any MTLSamplerState
        /// World-space origin that this TLAS, instances, and lights were packed relative to.
        let anchorWorld: SIMD3<Double>
        /// Nil when every light is plain and there are few. The unchanged kernel then runs.
        var lightShapes: (any MTLBuffer)?
        /// Nil without visible smoke, fire or fog. The unchanged kernel then runs.
        var volumes: VolumeBinding?
        /// Where rain makes the ground wet. Nil in dry scenes. The unchanged kernel then runs.
        var wetGround: WeatherCoverUniforms?

        init(
            tlas: any MTLAccelerationStructure,
            referencedBLASes: [any MTLAccelerationStructure],
            vertexBuffer: any MTLBuffer,
            indexBuffer: any MTLBuffer,
            submeshBuffer: any MTLBuffer,
            instanceBuffer: any MTLBuffer,
            materialBuffer: any MTLBuffer,
            lightBuffer: any MTLBuffer,
            lightCount: UInt32,
            hasGeometry: Bool,
            hasAlphaMask: UInt32,
            hasOverlaps: Bool,
            hasPatterns: Bool,
            hasRealSize: Bool,
            hasDrawn: Bool,
            hasExtendedBSDF: Bool,
            hasRefractiveOrPortal: Bool,
            hdriTexture: any MTLTexture,
            maps: SurfaceMaps,
            baseColorSampler: any MTLSamplerState,
            anchorWorld: SIMD3<Double>
        ) {
            self.tlas = tlas
            self.referencedBLASes = referencedBLASes
            self.vertexBuffer = vertexBuffer
            self.indexBuffer = indexBuffer
            self.submeshBuffer = submeshBuffer
            self.instanceBuffer = instanceBuffer
            self.materialBuffer = materialBuffer
            self.lightBuffer = lightBuffer
            self.lightCount = lightCount
            self.hasGeometry = hasGeometry
            self.hasAlphaMask = hasAlphaMask
            self.hasOverlaps = hasOverlaps
            self.hasPatterns = hasPatterns
            self.hasRealSize = hasRealSize
            self.hasDrawn = hasDrawn
            self.hasExtendedBSDF = hasExtendedBSDF
            self.hasRefractiveOrPortal = hasRefractiveOrPortal
            self.hdriTexture = hdriTexture
            self.maps = maps
            self.baseColorSampler = baseColorSampler
            self.anchorWorld = anchorWorld
        }
    }

    /// Persistent progressive viewport path-tracing state owned by `MetalViewportRenderer`.
    internal final class ProgressiveViewportState: @unchecked Sendable {
        var accumBeauty: (any MTLTexture)?
        var denoiseA: (any MTLTexture)?
        var denoiseB: (any MTLTexture)?
        var aovAlbedo: (any MTLTexture)?
        var aovNormal: (any MTLTexture)?
        var aovDepth: (any MTLTexture)?
        var width: Int = 0
        var height: Int = 0
        /// Passes given to the graphics processor. `completed` counts those that came back complete.
        var sampleCount: Int = 0
        var completed = 0
        private(set) var accumulation = LiveAccumulation()
        /// How much of a picture goes into one band. Follows the measured time, unless a test sets it.
        var bandPixels = 256 * 1024
        var tracesSmoke = false
        var adaptsBands = true

        var lastSceneIdentity: UUID?
        var lastCameraSignature: UInt64 = 0
        var lastForRender = false
        var preparedScene: PreparedScene?

        func resetAccumulation() {
            sampleCount = 0
            completed = 0
            accumulation = LiveAccumulation()
        }

        func invalidateScene() {
            preparedScene = nil
            lastSceneIdentity = nil
            resetAccumulation()
        }

        func releaseTextures() {
            accumBeauty = nil
            denoiseA = nil
            denoiseB = nil
            aovAlbedo = nil
            aovNormal = nil
            aovDepth = nil
            width = 0
            height = 0
            resetAccumulation()
        }
    }

    /// Waits for the work. Reports and throws when it was lost.
    func finish(_ buffer: any MTLCommandBuffer, _ message: (String) -> String) throws {
        buffer.waitUntilCompleted()
        let simulated = simulatedFailure?(buffer)
        guard buffer.status != .completed || simulated != nil else { return }
        let error = buffer.error as NSError? ?? simulated
        let failure = TraceBatchFailure(cause: error, message: message(error?.localizedDescription ?? "The command did not complete"))
        TraceBatchFailure.report(failure)
        throw failure
    }

    // MARK: - Support Check & Initialization

    public static func isSupported(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) -> Bool {
        device?.supportsRaytracing ?? false
    }

    public var supportsHardwareRayTracing: Bool {
        device.supportsRaytracing
    }

    public convenience init(
        device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(),
        resourceCache: GPUResourceCache? = nil
    ) throws {
        try self.init(device: device, resourceCache: resourceCache, library: nil)
    }

    // A precompiled test kernel can induce an accepted-surface disagreement
    // without adding fault switches to the production shader or CLI.
    internal init(device: (any MTLDevice)?, resourceCache: GPUResourceCache? = nil,
                  library supplied: (any MTLLibrary)?, recovery: TraceRecovery? = TraceRecovery(),
                  makePostEncoder: @escaping PostEncoderFactory = { commands, _ in commands.makeComputeCommandEncoder() },
                  simulatedFailure: ((any MTLCommandBuffer) -> NSError?)? = nil) throws {
        self.makePostEncoder = makePostEncoder
        guard let dev = device else {
            throw PolyMetalError.noMetalDevice
        }
        guard dev.supportsRaytracing else {
            throw PolyMetalError.unsupportedFeature("Metal ray tracing not supported on this GPU")
        }
        guard let queue = dev.makeCommandQueue() else {
            throw PolyMetalError.commandQueueCreationFailed
        }
        let cache = try resourceCache ?? GPUResourceCache(device: dev)

        let pipelines = try supplied.map { try TracerPipelines(device: dev, library: $0) } ?? SharedShaders.tracer(device: dev)
        self.pipelines = pipelines
        self.denoisePipeline = pipelines.denoise
        self.resolvePipeline = pipelines.resolve
        self.depthProjectPipeline = pipelines.depthProject
        self.depthAlwaysWriteState = pipelines.depthAlwaysWrite

        self.device = dev
        self.commandQueue = queue
        self.resourceCache = cache

        // Build minimal dummy BLAS/TLAS for safe binding on empty scenes.
        // Another app may reset the graphics processor at this moment. That must not make path tracing unavailable.
        // Without a recovery the first loss is thrown at once, for callers on the main thread, which must not wait here.
        let build = { try Self.buildDummyAccelerationStructures(device: dev, queue: queue, simulatedFailure: simulatedFailure) }
        let (dBLAS, dTLAS) = try recovery.map { try $0.run(cancelled: { false }, build) } ?? build()
        recovery?.progress()
        self.dummyPasses = try PTTransportPasses(device: dev, width: 1, height: 1, enabled: false, calibrated: false)
        self.dummyBLAS = dBLAS
        self.dummyTLAS = dTLAS
        self.simulatedFailure = simulatedFailure
    }

    // MARK: - Offscreen Hardware Ray-Traced Frame Render

    public func renderFrame(
        packet: RenderPacket,
        width: Int,
        height: Int,
        settings: PathTracerSettings = PathTracerSettings(),
        transparentBackground: Bool = false,
        forRender: Bool = true,
        nextCameraViewProjMatrix: simd_float4x4? = nil,
        isCancelled: @Sendable () -> Bool = { false }
    ) throws -> PathTraceOutput {
        // A single dense strand prototype can cause long divergent traversals
        // in a small region of the image. Bound each dispatch independently
        // of the number of instances, without changing the sample sequence.
        let densePrototype = packet.instanceBatches.contains { batch in
            (packet.meshes[batch.prototype.contentKey]?.triangleCount ?? 0) >= 100_000
        }
        // Telling noise from detail takes two samples that can be compared.
        if settings.enableDenoiser, settings.samplesPerPixel > 1 {
            return try withoutActuallyEscaping(isCancelled) { isCancelled in
                try renderCleaned(packet: packet, width: width, height: height, settings: settings, transparentBackground: transparentBackground,
                                  forRender: forRender, nextCameraViewProjMatrix: nextCameraViewProjMatrix, isCancelled: isCancelled)
            }
        }
        return try renderRows(packet: packet, width: width, height: height, settings: settings,
                       transparentBackground: transparentBackground, forRender: forRender,
                       nextCameraViewProjMatrix: nextCameraViewProjMatrix,
                       pixelBudget: densePrototype ? 64 * 64 : 384 * 384, isCancelled: isCancelled)
    }

    private struct ResidentTile {
        let work: PathTraceTileWork
        let readback: PathTraceTilePlan.Readback
        let plan: PathTraceTilePlan
        let prepared: PreparedScene
        let shader: ShaderPassProgram
        let left, top: Int
        /// Nil without the denoiser, and for a single sample.
        let cleaner: (filter: FilmDenoiser, scale: FilmScale)?
        /// Whether the color next to other passes has ink lines too. Mixing lights starts from the light alone.
        let linesInColor: Bool
        /// 2 takes every other sample, for one of the two halves that the filter compares.
        let sampleStride: Int
        /// Keep the same guide rounding boundaries even when a visibility retry reduces the row budget.
        let halfBatchSize: Int?
    }

    /// The picture with the ink lines of drawn materials.
    func drawInk(_ ink: InkRenderer, over source: any MTLTexture, part: InkPart, packet: RenderPacket, commands: any MTLCommandBuffer,
                 forRender: Bool = true) throws -> any MTLTexture {
        let raster = try SceneRenderEncoder(device: device, pipelines: SharedShaders.raster(device: device, bundle: .main), cache: resourceCache)
        _ = try ink.prepare(part, packet: packet, encoder: raster, commandBuffer: commands, forRender: forRender)
        return try ink.draw(over: source, part: part, packet: packet, encoder: raster, commandBuffer: commands, forRender: forRender)
    }

    /// All tiles of a frame share one prepared acceleration structure. Sampling and
    /// post processing see absolute film coordinates, textures stay tile-local.
    public func renderTiles(
        packet: RenderPacket, settings: PathTracerSettings, plan: PathTraceTilePlan,
        nextCameraViewProjMatrix: simd_float4x4? = nil, linesInColor: Bool = true, sampleStride: Int = 1,
        checkpointDirectory: URL? = nil, isCancelled: @Sendable () -> Bool = { false },
        progress: (PathTraceTileMetrics) -> Void = { _ in },
        consume: (PathTraceTile) throws -> Void
    ) throws -> PathTraceTileMetrics {
        try renderTiles(packet: packet, settings: settings, plan: plan, nextCameraViewProjMatrix: nextCameraViewProjMatrix,
                        linesInColor: linesInColor, sampleStride: sampleStride, checkpointDirectory: checkpointDirectory,
                        readback: .full, isCancelled: isCancelled, progress: progress, consume: consume)
    }

    /// Keep the full GPU result through filtering and verification. Transfer
    /// only the plane used by the PNG writer unless a restart needs all planes.
    public func renderPNGTiles(
        packet: RenderPacket, settings: PathTracerSettings, plan: PathTraceTilePlan, to png: TilePNG,
        checkpointDirectory: URL? = nil, isCancelled: @Sendable () -> Bool = { false },
        progress: (PathTraceTileMetrics) -> Void = { _ in }
    ) throws -> PathTraceTileMetrics {
        guard !settings.enableAOVExport else {
            throw PolyCoreError.invalidOperation("Use EXR for render passes.")
        }
        let readback: PathTraceTilePlan.Readback = checkpointDirectory != nil
            ? .full : packet.filmColor == nil ? .display : .linearDisplay
        return try renderTiles(packet: packet, settings: settings, plan: plan, checkpointDirectory: checkpointDirectory,
                               readback: readback, isCancelled: isCancelled, progress: progress) { tile in
            try png.append(tile, rgba: tile.displayRGBA8(using: packet.filmColor))
        }
    }

    private func renderTiles(
        packet: RenderPacket, settings: PathTracerSettings, plan: PathTraceTilePlan,
        nextCameraViewProjMatrix: simd_float4x4? = nil, linesInColor: Bool = true, sampleStride: Int = 1,
        checkpointDirectory: URL? = nil, readback: PathTraceTilePlan.Readback, isCancelled: @Sendable () -> Bool = { false },
        progress: (PathTraceTileMetrics) -> Void = { _ in },
        consume: (PathTraceTile) throws -> Void
    ) throws -> PathTraceTileMetrics {
        guard !isCancelled() else { throw CancellationError() }
        let settings = settings.focused(by: packet.activeCamera)
        try plan.validate(settings: settings)
        // Check the last absolute sample without overflowing on caller input.
        guard (1...16_777_216).contains(sampleStride),
              settings.samplesPerPixel - 1 <= (16_777_215 - plan.sampleStart) / sampleStride else {
            throw PolyCoreError.invalidOperation("Invalid tile sample stride or range.")
        }
        try plan.transport.validate(packet: packet)
        guard !packet.hasBlockingErrors else {
            throw PolyMetalError.commandExecutionFailed("The evaluated frame has blocking diagnostics.")
        }
        let start = ProcessInfo.processInfo.systemUptime
        var metrics = PathTraceTileMetrics()
        let shader = try ShaderPassProgram(packet: packet, enabled: settings.enableAOVExport)
        let groups = LightGroupPasses(packet: packet, enabled: settings.enableAOVExport)
        let previous = blasLock.withLock { Set($0.entries.keys) }
        let recovery = TraceRecovery(wait: recoveryWait)
        let prepared = try prepareScene(packet: packet, forRender: true, transport: plan.transport, groups: groups,
                                        recovery: recovery, isCancelled: isCancelled)
        let hashes = Set((packet.instances + packet.instanceBatches.map(\.prototype)).compactMap {
            $0.renderVisible ? packet.meshes[$0.contentKey]?.renderCacheKey : nil
        })
        metrics.blasReuses = previous.intersection(hashes).count
        metrics.blasBuilds = hashes.count - metrics.blasReuses
        metrics.preparationMilliseconds = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let needsCleaner = settings.enableDenoiser && settings.samplesPerPixel > 1
        var cleaner: (filter: FilmDenoiser, scale: FilmScale)?
        // Both filters read this many pixels either side. A single sample gets five à-trous passes: 2*(1+2+4+8+16).
        // Lens FX read the filtered image, so add rather than overlap that support.
        let fx = packet.environment.postProcess
        let maxX = 0.5 + Double(plan.overscan) / Double(plan.width)
        let maxY = 0.5 + Double(plan.overscan) / Double(plan.height)
        let extent = max(Double(plan.width) * maxX, Double(plan.height) * maxY)
        let shift = extent * (maxX * maxX + maxY * maxY) * min(1, max(0, fx.chromaticAberration)) * 0.024
        let hasInk = prepared.maps.hasInk, inkScale = InkPart(left: 0, top: 0, width: 1, height: 1, fullWidth: plan.width, fullHeight: plan.height).scale(forRender: true)
        // A line reaches across the border of a tile.
        let halo = max(needsCleaner ? FilmDenoiserSettings().reach : settings.enableDenoiser ? 62 : 0, hasInk ? InkUniforms.reach + 2 : 0) + max(fx.anamorphicGlare > 0 ? 28 : 0, Int(ceil(shift)))
        let dense = packet.instanceBatches.contains {
            (packet.meshes[$0.prototype.contentKey]?.triangleCount ?? 0) >= 100_000
        }
        var peak = 0
        var denoise = 0.0
        var retries = 0
        let motionKey = nextCameraViewProjMatrix.map { matrix in
            withUnsafeBytes(of: matrix) { Data($0).base64EncodedString() }
        } ?? "stationary"
        let edgeKey = packet.materials.values.contains { $0.shaderGraph?.edgeFinish != nil } ? "-edge-tint-v1" : ""
        // A composite traces each denoiser half separately. Match HalfTracer's FP32 accumulation
        // before storing its half-float albedo and normal guides, including when exporting passes.
        let halfBatchSize = sampleStride == 2 && !needsCleaner && prepared.volumes == nil ? Self.halfBatchSize(dense: dense) : nil
        let strideKey = sampleStride == 1 ? "" : "-stride-\(sampleStride)-v1"
        var result = try plan.render(packet: packet, settings: settings,
            engine: "metal-visibility-\(packet.calibratedLighting || plan.calibrated ? "v29" : (packet.realisticSurfaces ? "v29-surfaces" : "v21"))-\(device.registryID)-\(packet.calibratedLighting)-\(motionKey)\(edgeKey)\(TemporalTransport.fiberKey(packet, plan: plan))\(TemporalTransport.heightFogKey(packet))\(TemporalTransport.sheenKey(packet, plan: plan))\(TemporalTransport.panelKey(packet, plan: plan))\(strideKey)\(prepared.volumes == nil ? "" : "-volumes-v1")\(hasInk ? linesInColor ? "-ink-v2" : "-ink-v2-light" : "")\(packet.materials.values.contains { $0.occlusionTexture != nil } ? "-shade-v1" : "")\(!needsCleaner ? "" : FilmDenoiserSource.checkpointSuffix)\(prepared.skyAim == nil ? "" : "-sky-v4")", initialMetrics: metrics,
            checkpointDirectory: checkpointDirectory, readback: readback, isCancelled: isCancelled,
            progress: progress, consume: consume) { work in
            let left = max(-plan.overscan, work.filmX - halo)
            let top = max(-plan.overscan, work.filmY - halo)
            let width = min(plan.width + plan.overscan, work.filmX + work.width + halo) - left
            let height = min(plan.height + plan.overscan, work.filmY + work.height + halo) - top
            let pixels = width * height
            let passBytes = settings.enableAOVExport ? PTTransportPasses.bytesPerPixel + 16*(shader.outputs.count + groups.passes.count) : 0
            let auditBytes = prepared.hasGeometry ? PrimaryVisibilityAudit.bytes(pixels) : 0
            let gpu = pixels * (80 + passBytes + (hasInk ? InkRenderer.bytesPerPixel(scale: inkScale) * (settings.enableAOVExport && settings.enableDenoiser ? 2 : 1) : 0)) + auditBytes + 512 * 1024
            let cpu = pixels * (128 + 2 * passBytes + (!needsCleaner ? 0 : 480)) // The filter keeps both halves and its own steps.
            guard width <= 16_384, height <= 16_384, gpu + cpu <= plan.memoryLimitBytes else {
                throw PolyCoreError.invalidOperation("Filtered tile exceeds memory budget. Reduce tile or lens effect size.")
            }
            peak = max(peak, gpu + cpu)
            // Only missing tiles need calibration rays. Measure the entire film
            // once, before acquiring a tile lease, even on a partial restart.
            if needsCleaner && cleaner == nil {
                cleaner = try withoutActuallyEscaping(isCancelled) { cancelled in
                    try (filter: FilmDenoiser(device: device, queue: commandQueue, recovery: recovery, simulatedFailure: simulatedFailure),
                         scale: filmScale(packet: packet, prepared: prepared, settings: settings, plan: plan,
                                          nextCameraViewProjMatrix: nextCameraViewProjMatrix, recovery: recovery, isCancelled: cancelled))
                }
            }
            let lease = try resourceCache.resourceBroker.acquire(.init(cpuScratchBytes: cpu, gpuResidencyBytes: gpu),
                priority: .background, documentID: packet.documentID)
            defer { lease.release() }
            let tile = ResidentTile(work: work, readback: readback, plan: plan, prepared: prepared, shader: shader, left: left, top: top, cleaner: cleaner,
                                    linesInColor: linesInColor, sampleStride: sampleStride, halfBatchSize: halfBatchSize)
            let calibrated = packet.calibratedLighting || plan.calibrated
            let budget = dense ? 64 * 64 : (calibrated ? 192 * 192 : 384 * 384)
            let resets = recovery.total
            var replayed = false
            let output = try PrimaryVisibilityMismatch.checkAgain(budget: budget, cancelled: isCancelled, retry: {
                replayed = true
                Logger(subsystem: "com.macpoly", category: "Render").warning("Tracing a tile again after its visibility check failed")
            }) { limit in
                // A tile is small. After a reset it starts again with new textures and a new visibility status.
                try recovery.run(cancelled: isCancelled) {
                    try autoreleasepool {
                        try traceRegion(packet: packet, width: width, height: height,
                            settings: settings, transparentBackground: plan.transparentBackground, forRender: true,
                            nextCameraViewProjMatrix: nextCameraViewProjMatrix, pixelBudget: limit,
                            tile: tile, recovery: recovery, isCancelled: isCancelled)
                    }
                }
            }
            // A reset and a visibility mismatch can affect the same tile.
            if replayed || recovery.total > resets { retries += 1 }
            recovery.progress()
            guard case .tile(let value, let post) = output else {
                throw PolyMetalError.commandExecutionFailed("Missing tile output.")
            }
            denoise += post
            return value
        }
        result.peakTileBytes = max(result.peakTileBytes, peak)
        result.retriedTiles = retries
        result.denoiseMilliseconds = denoise
        result.tracingMilliseconds = max(0, result.tracingMilliseconds - denoise)
        return result
    }

    private enum RegionOutput {
        case frame(PathTraceOutput)
        case tile(PathTraceTile, Double)
    }

    private func readTile(_ tile: ResidentTile, beauty: any MTLTexture, albedo: any MTLTexture,
                          normal: any MTLTexture, depth: any MTLTexture, display: any MTLTexture,
                          passes: PTTransportPasses?) -> PathTraceTile {
        let work = tile.work
        let x = work.filmX - tile.left
        let y = work.filmY - tile.top
        let region = MTLRegionMake2D(x, y, work.width, work.height)
        let n = work.width * work.height
        func read<T>(_ texture: any MTLTexture, zero: T) -> [T] {
            var values = [T](repeating: zero, count: n)
            values.withUnsafeMutableBytes { bytes in
                texture.getBytes(bytes.baseAddress!, bytesPerRow: work.width * MemoryLayout<T>.stride,
                                 from: region, mipmapLevel: 0)
            }
            return values
        }
        let cropped = passes?.readback(region: region) ?? [:]
        let full = tile.readback == .full
        var rgba = [UInt8]()
        if tile.readback != .linearDisplay {
            rgba = [UInt8](unsafeUninitializedCapacity: n * 4) { bytes, count in
                display.getBytes(bytes.baseAddress!, bytesPerRow: work.width * 4, from: region, mipmapLevel: 0)
                count = bytes.count
            }
        }
        return PathTraceTile(x: work.x, y: work.y, width: work.width, height: work.height,
            beauty: tile.readback == .display ? [] : read(beauty, zero: SIMD4<Float>.zero),
            albedo: !full ? [] : read(albedo, zero: SIMD4<Float16>.zero).map { SIMD4<Float>($0) },
            normal: !full ? [] : read(normal, zero: SIMD4<Float16>.zero).map { SIMD4<Float>($0) },
            depth: !full ? [] : read(depth, zero: Float.zero), rgba8: rgba, passes: cropped,
            shaderAOVs: passes?.outputs ?? [])
    }

    func renderRows(
        packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings,
        transparentBackground: Bool = false, forRender: Bool = true,
        nextCameraViewProjMatrix: simd_float4x4? = nil,
        pixelBudget: Int, isCancelled: @Sendable () -> Bool = { false }
    ) throws -> PathTraceOutput {
        guard !isCancelled() else { throw CancellationError() }
        let settings = settings.focused(by: packet.activeCamera)
        guard device.supportsRaytracing else {
            throw PolyMetalError.unsupportedFeature("Metal ray tracing not supported on this GPU")
        }
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width),
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height) else {
            throw PolyMetalError.invalidDimensions(width: width, height: height)
        }

        let output: RegionOutput
        do {
            output = try autoreleasepool {
                try traceRegion(packet: packet, width: width, height: height, settings: settings,
                    transparentBackground: transparentBackground, forRender: forRender,
                    nextCameraViewProjMatrix: nextCameraViewProjMatrix, pixelBudget: pixelBudget,
                    tile: nil, recovery: TraceRecovery(wait: recoveryWait), isCancelled: isCancelled)
            }
        } catch let failure as TraceBatchFailure {
            forgetUploads()
            throw failure
        }
        guard !isCancelled() else { throw CancellationError() }
        guard case .frame(let frame) = output else {
            throw PolyMetalError.commandExecutionFailed("Missing frame output.")
        }
        return frame
    }

    private struct WFChunkUniforms {
        var stripRowStart: UInt32
        var stripRowCount: UInt32
        var batchCount: UInt32
        var batchStep: UInt32
        var maxPaths: UInt32
        var maxShadowRays: UInt32
        var bounceIndex: UInt32
        var pad0: UInt32 = 0
    }

    /// Reusable GPU-private SoA scratch buffers for one in-flight Wavefront Path Tracing command buffer.
    final class WavefrontBuffers: @unchecked Sendable {
        let maxPaths: Int
        let maxShadowRays: Int
        let ctrl: any MTLBuffer
        let raysA: any MTLBuffer
        let raysB: any MTLBuffer
        let queueA: any MTLBuffer
        let queueB: any MTLBuffer
        let rayBins: any MTLBuffer
        let hits: any MTLBuffer
        let pathRadiance: any MTLBuffer
        let pathThroughput: any MTLBuffer
        let pathRng: any MTLBuffer
        let pathAux: any MTLBuffer
        let pathInside: any MTLBuffer
        let shadowQueue: any MTLBuffer
        let pathAov: any MTLBuffer
        let pathDepth: any MTLBuffer

        /// Room for half a million paths takes about 200 MB. Smaller pictures need less, and so do Macs with little memory.
        static func paths(for work: Int, memory: UInt64) -> Int {
            let most = memory < 12 << 30 ? 131_072 : memory < 24 << 30 ? 262_144 : 524_288
            return [32_768, 65_536, 131_072, 262_144].first { $0 >= work && $0 <= most } ?? most
        }

        /// A panel can add both a light and a glossy shadow ray per path.
        /// The wavefront kernels process whole rows. A partial row would silently lose light.
        static func stripCapacity(width: Int, paths: Int, shadows: Int, lights: Int, shaped: Bool) -> Int? {
            let perPath = 2 * max(shaped ? 4 : 1, min(ShaderConstants.maxLights, lights))
            let limit = min(paths, shadows / perPath)
            return limit >= width ? limit : nil
        }

        init?(device: any MTLDevice, maxPaths: Int) {
            let maxShadowRays = maxPaths * 4
            self.maxPaths = maxPaths
            self.maxShadowRays = maxShadowRays
            func mk(_ bytes: Int, _ label: String) -> (any MTLBuffer)? {
                let b = device.makeBuffer(length: max(256, bytes), options: .storageModePrivate)
                b?.label = "MacPoly.PT.WF." + label
                return b
            }
            guard let ctrl = mk(1024, "Ctrl"),
                  let raysA = mk(maxPaths * 24, "RaysA"),
                  let raysB = mk(maxPaths * 24, "RaysB"),
                  let queueA = mk(maxPaths * 4, "QueueA"),
                  let queueB = mk(maxPaths * 4, "QueueB"),
                  let rayBins = mk(maxPaths, "RayBins"),
                  let hits = mk(maxPaths * 24, "Hits"),
                  let pathRadiance = mk(maxPaths * 16, "Radiance"),
                  let pathThroughput = mk(maxPaths * 16, "Throughput"),
                  let pathRng = mk(maxPaths * 16, "Rng"),
                  let pathAux = mk(maxPaths * 16, "Aux"),
                  let pathInside = mk(maxPaths * 16, "Inside"),
                  let shadowQueue = mk(maxShadowRays * 48, "ShadowQueue"),
                  let pathAov = mk(maxPaths * 24, "Aov"),
                  let pathDepth = mk(maxPaths * 4, "Depth") else {
                return nil
            }
            self.ctrl = ctrl
            self.raysA = raysA
            self.raysB = raysB
            self.queueA = queueA
            self.queueB = queueB
            self.rayBins = rayBins
            self.hits = hits
            self.pathRadiance = pathRadiance
            self.pathThroughput = pathThroughput
            self.pathRng = pathRng
            self.pathAux = pathAux
            self.pathInside = pathInside
            self.shadowQueue = shadowQueue
            self.pathAov = pathAov
            self.pathDepth = pathDepth
        }
    }

    /// Tests turn this off to hold the quick kernels against the one that knows every feature.
    var usesQuickKernels: Bool {
        get { quickKernels.withLock { $0 } }
        set { quickKernels.withLock { $0 = newValue } }
    }
    private let quickKernels = OSAllocatedUnfairLock(initialState: true)

    /// Tests turn this on for a picture that leaves no lamp to chance after the first surface. Slower, and right without any luck.
    var asksEveryLamp: Bool {
        get { everyLamp.withLock { $0 } }
        set { everyLamp.withLock { $0 = newValue } }
    }
    private let everyLamp = OSAllocatedUnfairLock(initialState: false)
    private let wavefrontPool = OSAllocatedUnfairLock<[WavefrontBuffers]>(uncheckedState: [])

    private func acquireWavefrontBuffers(work: Int) -> WavefrontBuffers? {
        let paths = WavefrontBuffers.paths(for: work, memory: ProcessInfo.processInfo.physicalMemory)
        let reused = wavefrontPool.withLockUnchecked { pool in
            pool.firstIndex { $0.maxPaths == paths }.map { pool.remove(at: $0) }
        }
        return reused ?? WavefrontBuffers(device: device, maxPaths: paths)
    }

    private func releaseWavefrontBuffers(_ buffers: WavefrontBuffers) {
        wavefrontPool.withLockUnchecked { pool in
            // At most two commands are under way. Buffers of another size belong to an earlier picture.
            pool.removeAll { $0.maxPaths < buffers.maxPaths }
            if pool.count < 2, pool.allSatisfy({ $0.maxPaths == buffers.maxPaths }) { pool.append(buffers) }
        }
    }

    /// For when repeating did not help. The next picture starts with newly built structures and uploads.
    func forgetUploads() {
        blasLock.withLock { $0.entries.removeAll() }
        packedGeometry.withLock { $0 = nil }
        overlapCache.withLock { $0 = OverlapCacheState() }
        preparedSceneCache.withLock { $0 = nil }
        wavefrontPool.withLockUnchecked { $0.removeAll() }
        resourceCache.clearAll()
    }

    private func traceRegion(
        packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings,
        transparentBackground: Bool, forRender: Bool, nextCameraViewProjMatrix: simd_float4x4?,
        pixelBudget: Int, tile: ResidentTile?, recovery: TraceRecovery, isCancelled: @Sendable () -> Bool
    ) throws -> RegionOutput {
        let startTime = CFAbsoluteTimeGetCurrent()
        let spp = max(1, min(4096, settings.samplesPerPixel))
        let maxBounces = max(1, min(16, settings.maxBounces))
        let effectiveTransparent = transparentBackground || (packet.environment.preset == .transparent && forRender)

        let prepared = try tile?.prepared ?? prepareScene(packet: packet, forRender: forRender, recovery: recovery, isCancelled: isCancelled)
        // A tile does not see the whole picture, so it has no glow.
        let glow = tile == nil ? SceneGlow(packet, settings) : nil
        let storage: MTLStorageMode = tile != nil || settings.enableAOVExport || packet.filmColor != nil || glow != nil ? .shared : .private
        let passes = try tile.map { resident in
            try PTTransportPasses(device: device, width: width, height: height, enabled: settings.enableAOVExport,
                                  calibrated: packet.calibratedLighting || resident.plan.calibrated, surfaces: packet.realisticSurfaces,
                                  shader: resident.shader, groups: LightGroupPasses(packet: packet, enabled: settings.enableAOVExport))
        }

        let accumBeauty = try makeTexture(
            pixelFormat: .rgba32Float,
            width: width,
            height: height,
            usage: [.shaderRead, .shaderWrite],
            storage: storage,
            label: "MacPoly.PT.AccumBeauty"
        )
        let aovAlbedo = try makeTexture(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            usage: [.shaderRead, .shaderWrite],
            storage: storage,
            label: "MacPoly.PT.AOV.Albedo"
        )
        let aovNormal = try makeTexture(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            usage: [.shaderRead, .shaderWrite],
            storage: storage,
            label: "MacPoly.PT.AOV.Normal"
        )
        let aovDepth = try makeTexture(
            pixelFormat: .r32Float,
            width: width,
            height: height,
            usage: [.shaderRead, .shaderWrite],
            storage: storage,
            label: "MacPoly.PT.AOV.Depth"
        )
        let outRGBA8 = try makeTexture(
            pixelFormat: .rgba8Unorm,
            width: width,
            height: height,
            usage: [.shaderWrite, .shaderRead],
            storage: .shared,
            label: "MacPoly.PT.OutRGBA8"
        )

        var frameUniforms = buildFrameUniforms(
            packet: packet,
            prepared: prepared,
            width: width,
            height: height,
            maxBounces: maxBounces,
            apertureFStop: settings.apertureFStop,
            focusDistance: settings.focusDistance,
            transparentBackground: effectiveTransparent,
            seed: 0x9E37_79B9,
            motionBlurShutter: settings.motionBlurShutter,
            nextCameraViewProjMatrix: nextCameraViewProjMatrix
        )
        frameUniforms.cameraWorld.w = settings.bounceLimit(at: packet.environment.exposureStops)

        if let tile, let passes {
            frameUniforms.tileInfo = SIMD4(UInt32(truncatingIfNeeded: tile.left), UInt32(truncatingIfNeeded: tile.top),
                                           UInt32(tile.plan.width), UInt32(tile.plan.height))
            frameUniforms.passInfo = passes.info
            frameUniforms.passInfo.z = UInt32(tile.plan.sampleStart)
            // Camera position uses xyz only. Keep the existing GPU layout.
            frameUniforms.cameraWorld.w = tile.plan.indirectClamp ?? settings.bounceLimit(at: packet.environment.exposureStops)
            frameUniforms.shutterParams.y = tile.plan.transport.panoramic ? 1 : 0
            frameUniforms.shutterParams.z = Float(tile.plan.transport.eyeOffset)
            frameUniforms.shutterParams.w = Float(tile.plan.transport.convergenceDistance)
        }
        // When cancelled, drain the outstanding write before releasing the
        // buffers and their leases.
        let pixelCount = max(width * height, 1)
        // Each direct skin sample can require three exit and three visibility
        // rays. Bound the work even after a cheap strip of empty background.
        let skin = prepared.maps.layouts.values.contains { $0.skin.x > 0 }
        let budget = skin ? min(pixelBudget, 128 * 128) : pixelBudget
        // Smoke takes many more steps per ray, so each command buffer covers fewer pixels.
        let pixelBudget = prepared.volumes.map { max(min(1024, budget), budget / $0.work(lights: min(ShaderConstants.maxLights, Int(prepared.lightCount)))) } ?? budget
        // A successful command can lose primary hits even when no extra
        // passes are requested. Replay each tile's accepted-surface bits in
        // windows of 32 samples before publishing pixels or a checkpoint.
        let audit = try (tile != nil && prepared.hasGeometry)
            ? PrimaryVisibilityAudit(device: device, pixels: pixelCount) : nil
        // Keep color-only samples in registers. TraceWork still bounds each
        // command in pixel-samples. Avoid splitting a tile just to batch it.
        // Larger tiles and visibility retries use the original dispatches.
        let batchColor = usesQuickKernels && audit != nil && tile?.sampleStride == 1 && tile?.cleaner == nil &&
            prepared.volumes == nil && !skin && !settings.enableAOVExport && pixelBudget > 64 * 64 &&
            pixelCount <= pixelBudget / 4
        let multiSampleAllowed = batchColor || tile?.halfBatchSize != nil || (tile == nil && prepared.volumes == nil && !settings.enableAOVExport)
        // Several samples in one dispatch are quicker. Then rows alone keep a command small, see `TraceWork`.
        let candidateBatch = tile?.halfBatchSize ?? (multiSampleAllowed ? (pixelBudget <= 64 * 64 ? 2 : 8) : max(1, min(4, pixelBudget / pixelCount)))
        let batchSize = batchColor ? 4 : (audit != nil && candidateBatch == 3 ? 2 : candidateBatch)
        // Limit work even when one sample exceeds the command budget. The
        // shader uses full-frame coordinates for RNG, lens, motion and AOVs.
        let rows = pixelCount <= pixelBudget ? height : max(1, pixelBudget / width)
        // The CPU may encode one new batch while the GPU runs the previous
        // one, but with surfaces to hit it never commits the new work until the
        // last command completed. With two batches in flight, about one in 500
        // found no surface at all and still reported success, so all of its
        // samples showed the sky. Writes to the shared pass textures and the
        // visibility replay require this ordering too.
        let serial = prepared.hasGeometry || pixelBudget <= 64 * 64 || (tile != nil && settings.enableAOVExport)
        let work = TraceWork(start: pixelBudget, fixed: skin || !multiSampleAllowed || tile != nil,
                             hardwareRays: prepared.hasGeometry && device.supportsFamily(.apple9))
        let tileResets = tile == nil ? 0 : recovery.total
        var amounts: [ObjectIdentifier: Int] = [:]
        var flight = TraceFlight<any MTLCommandBuffer>(serial: serial, commit: { $0.commit() }) { [self] buffer in
            try finish(buffer) { error in
                let location = tile.map {
                    " tile (\($0.left),\($0.top)) in \($0.plan.width)×\($0.plan.height), start \($0.plan.sampleStart), stride \($0.sampleStride)"
                } ?? ""
                return "\(buffer.label ?? "Trace") at \(width)×\(height)\(location): \(error)"
            }
            if let amount = amounts.removeValue(forKey: ObjectIdentifier(buffer)) {
                work.measured(seconds: buffer.gpuEndTime - buffer.gpuStartTime, amount: amount)
            }
        }
        // The scene must outlive the work that reads it.
        defer { withExtendedLifetime(prepared) { flight.close() } }
        // Whole pictures are copied aside now and then. After a reset only the samples since the last copy are traced again. The sample
        // sequence and the size of the batches stay the same, so the picture does too. A tile starts again instead, see renderTiles.
        var checkpoint = tile == nil ? TraceCheckpoint(of: [accumBeauty, aovAlbedo, aovNormal, aovDepth]) : nil
        func copy(_ encode: (any MTLBlitCommandEncoder) -> Void) throws {
            guard let buffer = commandQueue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else {
                throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for a path tracer checkpoint.")
            }
            buffer.label = "MacPoly.PT.Checkpoint"
            encode(blit)
            blit.endEncoding()
            buffer.commit()
            try finish(buffer) { "Checkpoint at \(width)×\(height): \($0)" }
        }
        // The filter compares two halves of the samples. The second one is what the finished picture has more than the first.
        let half = tile?.cleaner == nil ? 0 : spp - spp / 2
        var firstHalf: FilmHalf?
        func film() -> FilmHalf {
            func read<T>(_ texture: any MTLTexture, _ zero: T) -> [T] {
                var values = [T](repeating: zero, count: width * height)
                values.withUnsafeMutableBytes {
                    texture.getBytes($0.baseAddress!, bytesPerRow: width * MemoryLayout<T>.stride,
                                     from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                }
                return values
            }
            return FilmHalf(color: read(accumBeauty, .zero), albedo: read(aovAlbedo, SIMD4<Float16>.zero).map { SIMD4<Float>($0) },
                            normal: read(aovNormal, SIMD4<Float16>.zero).map { SIMD4<Float>($0) }, depth: read(aovDepth, 0))
        }
        /// The average goes by the number of samples so far, and the random path by the number in the whole picture.
        func number(_ uniforms: inout PTFrameUniforms, _ sample: Int) {
            uniforms.sampleIndex = UInt32(sample)
            if let tile { uniforms.passInfo.z = UInt32(tile.plan.sampleStart + sample * (tile.sampleStride - 1)) }
        }
        func resolve(_ commands: any MTLCommandBuffer, linear: any MTLTexture) throws {
            try encodeResolveSRGB(
                commandBuffer: commands,
                linearBeauty: linear,
                outputSRGB: outRGBA8,
                exposureStops: packet.environment.exposureStops,
                transparentBackground: effectiveTransparent,
                applyToneMap: true,
                encodeSRGB: true,
                toneMapper: packet.environment.postProcess.toneMapper,
                anamorphicGlare: packet.environment.postProcess.anamorphicGlare,
                chromaticAberration: packet.environment.postProcess.chromaticAberration,
                vignetteIntensity: packet.environment.postProcess.vignetteIntensity,
                colorLook: packet.environment.postProcess.colorLook,
                filmGrain: packet.environment.postProcess.filmGrain, tileInfo: frameUniforms.tileInfo
            )
        }
        // For a plain display tile the last replay and the display conversion
        // both read the finished film. Keep them as separate encoders, but
        // pay for one submission. Publication still waits for audit.finish.
        let resolveWithReplay = tile?.readback == .display && !settings.enableDenoiser &&
            packet.environment.weather == nil && !prepared.maps.hasInk && usesQuickKernels
        // Even the earliest adaptive test needs 16 completed samples. Up to
        // that point a plain PNG has no consumer of variance or guide planes.
        // Keep transport, visibility history and the separate replay intact.
        let beautyOnly = resolveWithReplay && audit != nil && spp <= 16
        var resolvedWithReplay = false
        var sampleIdx = 0
        // One batch may still be running, so the lost sample is only certain two batches later.
        var repeatedUntil = 0
        var saved = ProcessInfo.processInfo.systemUptime
        while sampleIdx < spp {
            var due = false
            do {
                // Batches keep their places after the middle, where the filter needs a stop.
                let batchEnd = min(sampleIdx - sampleIdx % batchSize + batchSize, sampleIdx < half ? half : spp)
                var row = 0
                while row < height {
                    guard !isCancelled() else { throw CancellationError() }
                    guard let cmdBuf = commandQueue.makeCommandBuffer() else {
                        throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for path tracer batch.")
                    }
                    // A command containing multiple single-sample encoders must
                    // charge for all of them, just like a batched dispatch.
                    let end = row + work.rows(width: width, samples: batchEnd - sampleIdx,
                                              left: height - row, height: height, resets: tileResets)
                    if multiSampleAllowed && tile == nil { amounts[ObjectIdentifier(cmdBuf)] = (end - row) * width * (batchEnd - sampleIdx) }
                    cmdBuf.label = "MacPoly.PT.Batch.\(sampleIdx)..\(batchEnd).Rows.\(row)..\(end)"
                    if multiSampleAllowed && batchEnd - sampleIdx > 1 {
                        // The kernel strides the absolute sample itself. Replay below still checks one sample at a time.
                        frameUniforms.sampleIndex = UInt32(sampleIdx)
                        if let tile { frameUniforms.passInfo.z = UInt32(tile.plan.sampleStart) }
                        try encodePathTraceSample(
                            commandBuffer: cmdBuf, prepared: prepared, frameUniforms: frameUniforms,
                            accumBeauty: accumBeauty, aovAlbedo: aovAlbedo, aovNormal: aovNormal,
                            aovDepth: aovDepth, rowRange: row..<end, passes: passes, audit: audit,
                            sampleCount: batchEnd - sampleIdx, sampleStep: tile?.sampleStride ?? 1, beautyOnly: beautyOnly
                        )
                    } else {
                        let sharedWfBufs = (batchEnd - sampleIdx > 1 && usesQuickKernels && !asksEveryLamp
                            && prepared.volumes == nil && prepared.wetGround == nil && !prepared.hasRealSize && !prepared.hasDrawn
                            && audit == nil && passes == nil && pipelines.wavefront != nil)
                            ? acquireWavefrontBuffers(work: width * (end - row)) : nil
                        var releaseOnError = false
                        do {
                            for s in sampleIdx..<batchEnd {
                                number(&frameUniforms, s)
                                try encodePathTraceSample(
                                    commandBuffer: cmdBuf, prepared: prepared, frameUniforms: frameUniforms,
                                    accumBeauty: accumBeauty, aovAlbedo: aovAlbedo, aovNormal: aovNormal,
                                    aovDepth: aovDepth, rowRange: row..<end, passes: passes, audit: audit,
                                    beautyOnly: beautyOnly, sharedWavefrontBuffers: sharedWfBufs
                                )
                            }
                        } catch {
                            releaseOnError = true
                            if let sharedWfBufs { releaseWavefrontBuffers(sharedWfBufs) }
                            throw error
                        }
                        if !releaseOnError, let sharedWfBufs {
                            cmdBuf.addCompletedHandler { [weak self] _ in
                                self?.releaseWavefrontBuffers(sharedWfBufs)
                            }
                        }
                    }
                    try flight.submit(cmdBuf, cancelled: isCancelled)
                    row = end
                }
                if let audit, batchEnd == spp || batchEnd.isMultiple(of: 32) {
                    let first = (batchEnd - 1) & ~31
                    // Use the identical camera, lens, motion and cutout code in
                    // fresh commands. Primary-only work is cheaper than transport
                    // but the size is bounded even on dense geometry.
                    let dense = pixelBudget <= 64 * 64
                    // A small tile can replay its entire 32-bit history at once.
                    // Keep the original pixel-sample limit for each dispatch.
                    let layers = batchColor && pixelCount <= pixelBudget / 8 ? 32 : 8
                    let step = dense || (tile?.sampleStride ?? 1) > 1 ? 1 : max(1, min(layers, pixelBudget * 4 / (width * rows)))
                    let replayRows = dense ? rows : min(height, pixelBudget * 8 / (step * width))
                    let rowsPerBuffer = TraceWork.retryRows(replayRows, after: tileResets)
                    var expected = 0
                    for sample in stride(from: first, to: batchEnd, by: step) {
                        var uniforms = frameUniforms
                        number(&uniforms, sample)
                        for start in stride(from: 0, to: height, by: rowsPerBuffer) {
                            guard !isCancelled() else { throw CancellationError() }
                            guard let buffer = commandQueue.makeCommandBuffer() else {
                                throw PolyMetalError.commandExecutionFailed("Could not allocate visibility check.")
                            }
                            buffer.label = "MacPoly.PT.PrimaryVisibility"
                            let end = min(height, start + rowsPerBuffer)
                            for row in stride(from: start, to: end, by: rows) {
                                try encodePathTraceSample(commandBuffer: buffer, prepared: prepared, frameUniforms: uniforms,
                                    accumBeauty: accumBeauty, aovAlbedo: aovAlbedo, aovNormal: aovNormal, aovDepth: aovDepth,
                                    rowRange: row..<min(end, row + rows), passes: passes, audit: audit,
                                    verifySamples: min(step, batchEnd - sample))
                                expected += 1
                            }
                            if resolveWithReplay, batchEnd == spp, sample + step >= batchEnd, end == height {
                                try resolve(buffer, linear: accumBeauty)
                                resolvedWithReplay = true
                            }
                            try flight.submit(buffer, cancelled: isCancelled)
                        }
                    }
                    try flight.drain()
                    try audit.finish(expected: expected, left: tile?.left ?? 0, top: tile?.top ?? 0,
                                     start: tile?.plan.sampleStart ?? 0, stride: tile?.sampleStride ?? 1)
                    // Adaptive stops are final. Skip empty windows only after
                    // verification and leave the two denoiser halves intact.
                    if batchEnd < spp, tile?.cleaner == nil, tile?.sampleStride == 1,
                       usesQuickKernels, audit.allStopped { break }
                }
                due = tile == nil && ProcessInfo.processInfo.systemUptime - saved >= checkpointInterval
                if batchEnd == spp || batchEnd == half || due { try flight.drain() }
                if batchEnd == half { firstHalf = film() }
                sampleIdx = batchEnd
                if sampleIdx >= repeatedUntil { recovery.caughtUp() }
            } catch let failure as TraceBatchFailure {
                guard let checkpoint else { throw failure }
                repeatedUntil = max(repeatedUntil, sampleIdx + 2 * batchSize)
                flight.close()
                try recovery.pause(after: failure, cancelled: isCancelled)
                // Keep absolute sample indices and checkpoint boundaries. Only the
                // number of rows changes. AOV visibility replay uses fixed bands.
                if multiSampleAllowed || (prepared.volumes != nil && !settings.enableAOVExport) { work.backOffAfterReset() }
                amounts.removeAll(keepingCapacity: true)
                try recovery.run(cancelled: isCancelled) { try checkpoint.restore(submit: copy) }
                sampleIdx = checkpoint.samples
                continue
            }
            if due, sampleIdx < spp, let checkpoint {
                saved = ProcessInfo.processInfo.systemUptime
                guard checkpoint.prepare(device: device, hasRoom: hasRoom) else { continue }
                try recovery.run(cancelled: isCancelled) { try checkpoint.save(samples: sampleIdx, submit: copy) }
                recovery.progress()
            }
        }
        recovery.caughtUp() // After a loss in the last batches nothing follows that could say it.
        checkpoint = nil // Its memory is needed by the filter below.
        guard !isCancelled() else { throw CancellationError() }

        // Optional 5-pass Edge-Avoiding À-Trous Wavelet Denoiser + Final sRGB Resolve
        // Count only filter work. Display resolve and lens effects also run
        // with denoising disabled and stay in the tile rendering time.
        var filterMilliseconds = 0.0
        recovery.progress()
        var cleaned: (any MTLTexture)?
        if let cleaner = tile?.cleaner, let first = firstHalf {
            let filterStart = ProcessInfo.processInfo.systemUptime
            var second = film()
            second.subtract(first, share: Float(half) / Float(spp))
            let pixels = try cleaner.filter.denoise(first, second, width: width, height: height, scale: cleaner.scale, isCancelled: isCancelled)
            let texture = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: .shaderRead, storage: .shared,
                                          label: "MacPoly.PT.Cleaned")
            pixels.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 16)
            }
            cleaned = texture
            filterMilliseconds = (ProcessInfo.processInfo.systemUptime - filterStart) * 1000
        }
        var tileColor: any MTLTexture = accumBeauty
        // The separate passes stay without glow.
        var plainBeauty: (any MTLTexture)?, light: (any MTLTexture)?
        // The filter only reads the traced textures, so after a reset it can simply run again.
        let finalLinearBeauty: any MTLTexture = try recovery.run(cancelled: isCancelled) {
            // One command buffer for each step, so that a large picture never holds the graphics processor for long.
            func post(_ encode: (any MTLCommandBuffer) throws -> any MTLTexture) throws -> any MTLTexture {
                guard !isCancelled() else { throw CancellationError() }
                guard let commands = commandQueue.makeCommandBuffer() else {
                    throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for denoise/resolve.")
                }
                commands.label = "MacPoly.PT.DenoiseAndResolve"
                let result = try encode(commands)
                commands.commit()
                try finish(commands) { $0 }
                return result
            }

            var finalLinearBeauty: any MTLTexture = cleaned ?? accumBeauty
            tileColor = accumBeauty
            if cleaned == nil, settings.enableDenoiser {
                let filterStart = ProcessInfo.processInfo.systemUptime
                defer { filterMilliseconds += (ProcessInfo.processInfo.systemUptime - filterStart) * 1000 }
                let denoiseA = try makeTexture(
                    pixelFormat: .rgba32Float,
                    width: width,
                    height: height,
                    usage: [.shaderRead, .shaderWrite],
                    storage: storage,
                    label: "MacPoly.PT.DenoiseA"
                )
                let denoiseB = try makeTexture(
                    pixelFormat: .rgba32Float,
                    width: width,
                    height: height,
                    usage: [.shaderRead, .shaderWrite],
                    storage: .private,
                    label: "MacPoly.PT.DenoiseB"
                )
                let steps: [Int32] = [1, 2, 4, 8, 16]
                for pass in steps.indices {
                    finalLinearBeauty = try post {
                        try encodeAtrousDenoiser(commandBuffer: $0, inputBeauty: accumBeauty, pingTexture: denoiseA, pongTexture: denoiseB,
                                             aovAlbedo: aovAlbedo, aovNormal: aovNormal, aovDepth: aovDepth, stepSizes: steps, only: pass)
                    }
                }
            }
            // Rain and snow come after the filter, which would take them for noise, and before the glow, so that they shine in front of a lamp.
            // Mixing lights starts from the light alone.
            if packet.environment.weather != nil, tile?.linesInColor != false, tile?.plan.transport.panoramic != true, tile?.plan.transport.eye ?? .mono == .mono {
                let part = tile.map { InkPart(left: $0.left, top: $0.top, width: width, height: height, fullWidth: $0.plan.width, fullHeight: $0.plan.height) }
                    ?? InkPart(finalLinearBeauty)
                let isRaw = finalLinearBeauty === accumBeauty, clean = finalLinearBeauty
                finalLinearBeauty = try post { try drawWeather(over: clean, part: part, packet: packet, commands: $0, forRender: forRender) }
                if tile != nil, settings.enableAOVExport {
                    tileColor = isRaw ? finalLinearBeauty : try post { try drawWeather(over: accumBeauty, part: part, packet: packet, commands: $0, forRender: forRender) }
                }
            }
            plainBeauty = finalLinearBeauty
            if let glow { finalLinearBeauty = try glowing(finalLinearBeauty, glow) }
            if prepared.maps.hasInk, tile?.plan.transport.panoramic != true, tile?.plan.transport.eye ?? .mono == .mono {
                let part = tile.map { InkPart(left: $0.left, top: $0.top, width: width, height: height, fullWidth: $0.plan.width, fullHeight: $0.plan.height) }
                    ?? InkPart(finalLinearBeauty)
                let lit = tileColor
                let isRaw = finalLinearBeauty === lit
                let source = finalLinearBeauty
                finalLinearBeauty = try post { try drawInk(InkRenderer(), over: source, part: part, packet: packet, commands: $0) }
                if glow != nil, settings.enableAOVExport, let plain = plainBeauty {
                    plainBeauty = try post { try drawInk(InkRenderer(), over: plain, part: part, packet: packet, commands: $0) }
                }
                // The color among the extra outputs of a tile is the traced light, with the same lines.
                if let tile, tile.linesInColor, settings.enableAOVExport {
                    tileColor = isRaw ? finalLinearBeauty : try post { try drawInk(InkRenderer(), over: lit, part: part, packet: packet, commands: $0) }
                }
            }
            let linear = finalLinearBeauty
            if glow == nil { plainBeauty = linear }
            if glow != nil, effectiveTransparent, packet.filmColor == nil {
                light = try post { try encodeLight(of: linear, packet: packet, commands: $0) }
            }

            if !resolvedWithReplay {
                _ = try post { commands in
                    try resolve(commands, linear: linear)
                    return outRGBA8
                }
            }
            return linear
        }

        guard !isCancelled() else { throw CancellationError() }
        if let tile {
            return .tile(readTile(tile, beauty: settings.enableAOVExport || !tile.linesInColor ? tileColor : finalLinearBeauty, albedo: aovAlbedo,
                                  normal: aovNormal, depth: aovDepth, display: outRGBA8, passes: passes), filterMilliseconds)
        }
        // Read back resolved 8-bit sRGB RGBA bytes and encode color-tagged PNG
        var rgba8 = [UInt8](repeating: 0, count: width * height * 4)
        rgba8.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                outRGBA8.getBytes(base, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        if let color = packet.filmColor {
            var hdr = [SIMD4<Float>](repeating:.zero,count:width*height)
            hdr.withUnsafeMutableBytes { bytes in
                finalLinearBeauty.getBytes(bytes.baseAddress!,bytesPerRow:width*16,
                    from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
            }
            rgba8 = color.displayRGBA8(hdr, premultiplied: true, dither: FineDither(width: width))
            if glow != nil, effectiveTransparent { GlowPicture.uncover(&rgba8, light: color.lightRGBA8(hdr, dither: FineDither(width: width))) }
        } else if let light { GlowPicture.uncover(&rgba8, light: bytes(of: light)) }
        let pngData = try OffscreenRenderer.encodeSRGBPNG(
            rgba8Bytes: rgba8,
            width: width,
            height: height,
            transparentBackground: effectiveTransparent
        )

        // Optional AOV Bundle (Albedo PNG, Normal PNG, Depth PNG, 32-bit Linear Float RGBA TIFF)
        let aovBundle: PathTraceAOVBundle?
        if settings.enableAOVExport {
            aovBundle = try encodeAOVBundle(
                linearBeautyTexture: plainBeauty ?? finalLinearBeauty,
                albedoTexture: aovAlbedo,
                normalTexture: aovNormal,
                depthTexture: aovDepth,
                width: width,
                height: height,
                transparentBackground: effectiveTransparent
            )
        } else {
            aovBundle = nil
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        return .frame(PathTraceOutput(
            width: width,
            height: height,
            samplesRendered: spp,
            pngData: pngData,
            rgba8SRGBBytes: rgba8,
            aovs: aovBundle,
            renderTimeMilliseconds: elapsedMs,
            usedHardwareRayTracing: true
        ))
    }

    // MARK: - Progressive Viewport Integration Helper

    /// Encodes 1 progressive path-traced sample + adaptive À-Trous denoiser + overlay depth projection
    /// into `commandBuffer`, returning the denoised linear HDR texture and updated sample count.
    internal func encodeProgressiveViewportStep(
        commandBuffer: any MTLCommandBuffer,
        state: ProgressiveViewportState,
        packet: RenderPacket,
        width: Int,
        height: Int,
        depthTarget: any MTLTexture,
        forRender: Bool = false,
        maxBounces: Int = 5,
        submitBand: ((any MTLCommandBuffer) -> Void)? = nil
    ) throws -> (linearTexture: any MTLTexture, sampleCount: Int) {
        let camSig = Self.cameraSignature(packet.activeCamera)
        let lens = PathTracerSettings().focused(by: packet.activeCamera)
        let sizeChanged = (state.width != width || state.height != height || state.accumBeauty == nil)
        let cameraChanged = (state.lastCameraSignature != camSig)
        let anchorMoved = state.preparedScene.map { simd_length(packet.cameraPositionWorld - $0.anchorWorld) > 100.0 } ?? true
        let volumeCameraRebuild = (state.preparedScene?.volumes != nil) && cameraChanged
        let sceneChanged = state.lastSceneIdentity != packet.sceneIdentity || state.preparedScene == nil
            || state.lastForRender != forRender || anchorMoved || volumeCameraRebuild

        if sizeChanged {
            state.accumBeauty = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.PT.VP.Accum")
            state.denoiseA = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.PT.VP.DenoiseA")
            state.denoiseB = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.PT.VP.DenoiseB")
            state.aovAlbedo = try makeTexture(pixelFormat: .rgba16Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.PT.VP.Albedo")
            state.aovNormal = try makeTexture(pixelFormat: .rgba16Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.PT.VP.Normal")
            state.aovDepth = try makeTexture(pixelFormat: .r32Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.PT.VP.Depth")
            state.width = width
            state.height = height
            state.resetAccumulation()
        }

        if sceneChanged {
            // Rebuild TLAS & scene buffers only when geometry/materials/lights change or camera moves > 100m from anchor.
            state.preparedScene = try prepareScene(packet: packet, forRender: forRender, priority: .foreground)
            state.lastSceneIdentity = packet.sceneIdentity
            state.lastForRender = forRender
            state.lastCameraSignature = camSig
            state.resetAccumulation()
        } else if cameraChanged {
            // Anchored TLAS: reuse TLAS & scene buffers with zero rebuild/stall; pass cameraOffset in raygen!
            state.lastCameraSignature = camSig
            state.resetAccumulation()
        }

        guard let prepared = state.preparedScene,
              let accumBeauty = state.accumBeauty,
              let denoiseA = state.denoiseA,
              let denoiseB = state.denoiseB,
              let aovAlbedo = state.aovAlbedo,
              let aovNormal = state.aovNormal,
              let aovDepth = state.aovDepth else {
            throw PolyMetalError.textureAllocationFailed(width: width, height: height)
        }

        var frameUniforms = buildFrameUniforms(
            packet: packet,
            prepared: prepared,
            width: width,
            height: height,
            maxBounces: prepared.volumes == nil ? maxBounces : min(maxBounces, 3),
            apertureFStop: lens.apertureFStop,
            focusDistance: lens.focusDistance,
            transparentBackground: forRender && packet.environment.preset == .transparent,
            seed: UInt32(truncatingIfNeeded: packet.packetSerial ^ 0x517C_C1B7)
        )
        frameUniforms.sampleIndex = UInt32(state.sampleCount)

        // Bands give the GPU a place to pause for other work. One pass of a heavy scene can take more than 100 ms.
        // With `submitBand` each band is a command buffer of its own, committed before `commandBuffer` on the same queue, so the
        // order stays the same.
        state.tracesSmoke = prepared.volumes != nil
        let hasBands = submitBand != nil || prepared.volumes != nil
        let band = hasBands ? state.rowsPerBand(width: width, height: height) : height
        // Reuse ONE WavefrontBuffers across all sequential bands of this frame (same serial queue),
        // eliminating up to 48x 50-100 MB GPU buffer allocations per frame.
        let sharedWfBufs: WavefrontBuffers? = (usesQuickKernels && !asksEveryLamp
            && prepared.volumes == nil && prepared.wetGround == nil
            && !prepared.hasRealSize && !prepared.hasDrawn
            && pipelines.wavefront != nil)
            ? acquireWavefrontBuffers(work: width * min(height, band)) : nil
        var releasedSharedOnError = false
        do {
            for row in stride(from: 0, to: height, by: band) {
                var target = commandBuffer
                if submitBand != nil {
                    guard let own = commandBuffer.commandQueue.makeCommandBuffer() else {
                        throw PolyMetalError.commandExecutionFailed("Failed to create a command buffer for a band.")
                    }
                    own.label = "MacPoly.ViewportBand"
                    target = own
                }
                try encodePathTraceSample(
                    commandBuffer: target,
                    prepared: prepared,
                    frameUniforms: frameUniforms,
                    accumBeauty: accumBeauty,
                    aovAlbedo: aovAlbedo,
                    aovNormal: aovNormal,
                    aovDepth: aovDepth,
                    rowRange: hasBands ? row..<min(height, row + band) : nil,
                    interactive: true,
                    sharedWavefrontBuffers: sharedWfBufs
                )
                if target !== commandBuffer { submitBand?(target) }
            }
        } catch {
            releasedSharedOnError = true
            if let sharedWfBufs { releaseWavefrontBuffers(sharedWfBufs) }
            throw error
        }
        if !releasedSharedOnError, let sharedWfBufs {
            commandBuffer.addCompletedHandler { [weak self] _ in
                self?.releaseWavefrontBuffers(sharedWfBufs)
            }
        }

        // While orbiting, resolve the two local passes first. The wider pass
        // returns on the next stationary sample. Never change the accumulation.
        let orbiting = cameraChanged && !sceneChanged && !sizeChanged && !forRender
        let denoised = try encodeAtrousDenoiser(
            commandBuffer: commandBuffer,
            inputBeauty: accumBeauty,
            pingTexture: denoiseA,
            pongTexture: denoiseB,
            aovAlbedo: aovAlbedo,
            aovNormal: aovNormal,
            aovDepth: aovDepth,
            stepSizes: orbiting ? [1, 2] : [1, 2, 4]
        )

        // Project Linear Depth AOV -> Metal NDC depth for crisp depth-tested editor overlays
        encodeDepthProjection(
            commandBuffer: commandBuffer,
            frameUniforms: frameUniforms,
            aovDepth: aovDepth,
            depthTarget: depthTarget
        )

        state.sampleCount += 1
        return (denoised, state.sampleCount)
    }

    private static func cameraSignature(_ cam: EvaluatedCamera) -> UInt64 {
        var hasher = Hasher()
        hasher.combine(cam.position.x.bitPattern)
        hasher.combine(cam.position.y.bitPattern)
        hasher.combine(cam.position.z.bitPattern)
        let vp = cam.viewProjMatrix
        hasher.combine(vp.columns.0.x.bitPattern)
        hasher.combine(vp.columns.0.y.bitPattern)
        hasher.combine(vp.columns.0.z.bitPattern)
        hasher.combine(vp.columns.0.w.bitPattern)
        hasher.combine(vp.columns.1.x.bitPattern)
        hasher.combine(vp.columns.1.y.bitPattern)
        hasher.combine(vp.columns.1.z.bitPattern)
        hasher.combine(vp.columns.1.w.bitPattern)
        hasher.combine(vp.columns.2.x.bitPattern)
        hasher.combine(vp.columns.2.y.bitPattern)
        hasher.combine(vp.columns.2.z.bitPattern)
        hasher.combine(vp.columns.2.w.bitPattern)
        hasher.combine(vp.columns.3.x.bitPattern)
        hasher.combine(vp.columns.3.y.bitPattern)
        hasher.combine(vp.columns.3.z.bitPattern)
        hasher.combine(vp.columns.3.w.bitPattern)
        hasher.combine(cam.optics)
        return UInt64(bitPattern: Int64(hasher.finalize()))
    }

    // MARK: - BLAS Cache & TLAS / Scene Buffer Builder

    /// A full build overwrites the structure, so it can be repeated in place.
    private func encodeBuild(_ structure: any MTLAccelerationStructure, _ descriptor: MTLAccelerationStructureDescriptor,
                             _ scratch: any MTLBuffer, stage: String) throws {
        try encodeBuilds([(structure, descriptor, scratch)], stage: stage)
    }

    private func encodeBuilds(_ builds: [(structure: any MTLAccelerationStructure, descriptor: MTLAccelerationStructureDescriptor, scratch: any MTLBuffer)],
                              stage: String) throws {
        guard !builds.isEmpty else { return }
        guard let buffer = commandQueue.makeCommandBuffer(), let encoder = buffer.makeAccelerationStructureCommandEncoder() else {
            throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for a \(stage) build.")
        }
        buffer.label = "MacPoly.PT.Build\(stage)"
        encoder.label = "MacPoly.PT.Build\(stage)"
        for item in builds {
            encoder.build(accelerationStructure: item.structure, descriptor: item.descriptor,
                          scratchBuffer: item.scratch, scratchBufferOffset: 0)
        }
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        let simulated = simulatedFailure?(buffer)
        try TraceBatchFailure.checkBuild(completed: buffer.status == .completed && simulated == nil,
                                         error: buffer.error ?? simulated, stage: stage)
    }

    private func cachedOrPrepareBLAS(
        for evalMesh: EvaluatedRenderMesh, key: String, slots: Int,
        pending: inout [(key: String, entry: CachedBLASEntry, descriptor: MTLPrimitiveAccelerationStructureDescriptor, scratch: any MTLBuffer)]
    ) throws -> CachedBLASEntry? {
        let existing: CachedBLASEntry? = blasLock.withLock { state in
            if var entry = state.entries[key] {
                state.accessClock &+= 1
                entry.lastAccess = state.accessClock
                state.entries[key] = entry
                return entry
            }
            return nil
        }
        if let existing {
            return existing
        }
        if let queued = pending.first(where: { $0.key == key }) {
            return queued.entry
        }

        if key != evalMesh.renderCacheKey,
           let fibers = PTStrandCurves.build(evalMesh.meshHandle, slots: slots, hasAnchors: key.hasPrefix("scalp:")) {
            let descriptor = try fibers.descriptor(device)
            if #available(macOS 26.0, *) { descriptor.usage = .preferFastIntersection }
            let sizes = device.accelerationStructureSizes(descriptor: descriptor)
            guard let blas = device.makeAccelerationStructure(size: max(sizes.accelerationStructureSize, 256)),
                  let scratch = device.makeBuffer(length: max(sizes.buildScratchBufferSize, 256), options: .storageModePrivate) else {
                throw PolyMetalError.commandExecutionFailed("Failed to allocate the strand acceleration structure.")
            }
            blas.label = "MacPoly.PT.Strands.\(fibers.strandCount)"
            let entry = CachedBLASEntry(blas: blas, submeshes: fibers.parts, vertices: fibers.vertices,
                                        indices: fibers.indices, lastAccess: 0, curved: true)
            pending.append((key: key, entry: entry, descriptor: descriptor, scratch: scratch))
            return entry
        }

        guard let gpuMesh = resourceCache.meshBuffers(for: evalMesh),
              let indexBuffer = gpuMesh.indexBuffer,
              gpuMesh.vertexCount > 0,
              gpuMesh.indexCount >= 3 else {
            return nil
        }

        let validSubmeshes = gpuMesh.submeshes.filter { $0.indexCount >= 3 }
        guard !validSubmeshes.isEmpty else { return nil }

        // Build hardware BLAS with one triangle geometry descriptor per valid submesh
        var geomDescriptors: [MTLAccelerationStructureTriangleGeometryDescriptor] = []
        geomDescriptors.reserveCapacity(validSubmeshes.count)
        for sm in validSubmeshes {
            let geom = MTLAccelerationStructureTriangleGeometryDescriptor()
            geom.vertexBuffer = gpuMesh.vertexBuffer
            geom.vertexBufferOffset = 0
            geom.vertexFormat = .float3
            geom.vertexStride = MemoryLayout<PGDisplayVertex>.stride
            geom.indexBuffer = indexBuffer
            geom.indexBufferOffset = sm.indexOffset * MemoryLayout<UInt32>.stride
            geom.indexType = .uint32
            geom.triangleCount = sm.indexCount / 3
            geom.opaque = true
            geomDescriptors.append(geom)
        }

        let blasDesc = MTLPrimitiveAccelerationStructureDescriptor()
        blasDesc.geometryDescriptors = geomDescriptors
        if #available(macOS 26.0, *) {
            blasDesc.usage = .preferFastIntersection
        }

        let sizes = device.accelerationStructureSizes(descriptor: blasDesc)
        guard let blas = device.makeAccelerationStructure(size: max(sizes.accelerationStructureSize, 256)),
              let scratch = device.makeBuffer(length: max(sizes.buildScratchBufferSize, 256), options: .storageModePrivate) else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate Metal BLAS for mesh \(key.prefix(8)).")
        }
        blas.label = "MacPoly.PT.BLAS.\(key.prefix(8))"

        // Pack compact 32-byte PTVertex & UInt32 indices once per unique mesh hash
        let dm = evalMesh.displayMesh
        let rawVerts = dm.vertices
        var ptVertices: [PTVertex] = []
        ptVertices.reserveCapacity(rawVerts.count)
        for v in rawVerts {
            ptVertices.append(PTVertex(
                positionAndU: SIMD4<Float>(v.position.x, v.position.y, v.position.z, v.uv.x),
                normalAndV: SIMD4<Float>(v.normal.x, v.normal.y, v.normal.z, v.uv.y)
            ))
        }
        let ptIndices = Array(dm.indices)

        let entry = CachedBLASEntry(
            blas: blas,
            submeshes: validSubmeshes,
            vertices: ptVertices,
            indices: ptIndices,
            lastAccess: 0
        )
        pending.append((key: key, entry: entry, descriptor: blasDesc, scratch: scratch))
        return entry
    }

    /// Without `recovery`, as in the viewport, a failed build is thrown at once.
    func prepareScene(packet: RenderPacket, forRender: Bool, transport: TransportOptions = .init(), groups: LightGroupPasses? = nil,
                              priority: ResourcePriority? = nil, recovery: TraceRecovery? = nil,
                              isCancelled: () -> Bool = { false }) throws -> PreparedScene {
        let cacheKey = CachedSceneKey(packetIdentity: packet.packetIdentity, forRender: forRender,
                                      hasGroups: !(groups?.passes.isEmpty ?? true), transport: transport, aimsAtSky: aimsAtSky)
        let keeps = simulatedFailure == nil && groups == nil
        if keeps, let cached = preparedSceneCache.withLock({ $0?.key == cacheKey ? $0?.scene : nil }) {
            return cached
        }
        let uploadPriority = priority ?? (forRender ? .background : .foreground)
        let built = try GPUResourceCache.checkingUploads(for: packet.documentID, priority: uploadPriority) {
            try encodeSceneResources(packet: packet, forRender: forRender, transport: transport, groups: groups) { step in
                guard let recovery else { return try step() }
                try recovery.run(cancelled: isCancelled, step)
                recovery.progress()
            }
        }
        if keeps {
            preparedSceneCache.withLock { $0 = CachedPreparedScene(key: cacheKey, scene: built) }
        }
        return built
    }

    /// `build` runs one structure build. It may run it again after a reset.
    private func encodeSceneResources(packet: RenderPacket, forRender: Bool, transport: TransportOptions, groups: LightGroupPasses?,
                                      build: (() throws -> Void) throws -> Void) throws -> PreparedScene {
        guard let maps = resourceCache.maps(packet) else {
            throw PolyMetalError.commandExecutionFailed("Failed to prepare path tracer material bindings.")
        }
        let hdriTex = resourceCache.hdriTexture(for: packet.environment, images: packet.images)

        // Resolve scene lights (preserving ray-traced shadows for ALL light kinds)
        let lights = buildLights(packet: packet, forRender: forRender)
        let shapes = LightShapes(packet.environment.studioPreviewOverride ? [] : LightShapes.used(in: packet, forRender: forRender), images: packet.images)
        let (shapeWords, lightMasks) = shapes.packed(for: packet.instances.map(\.objectID) + packet.instanceBatches.map(\.prototype.objectID)
                                                         + packet.volumes.map(\.objectID), transport: transport, groups: groups)
        // The kernel for shaped lights counts mask rows from 1, and the first one holds every light.
        let everyLight: UInt32 = shapeWords == nil ? .max : 1
        let lightBuffer = try makeSharedBuffer(array: lights.isEmpty ? [LightUniform()] : lights, label: "MacPoly.PT.Lights")

        // Gather visible instances and deduplicate BLAS/geometry per evaluatedMeshHash
        var blasIndexByHash: [String: Int] = [:]
        var referencedBLASes: [any MTLAccelerationStructure] = []
        var meshOffsetsByHash: [String: (vertexOffset: UInt32, indexOffset: UInt32, submeshes: [GPUSubmeshRange])] = [:]

        var flatVertices: [PTVertex] = []
        var flatIndices: [UInt32] = []
        var flatSubmeshes: [PTSubmeshMeta] = []
        var surfaces: [OverlappingSurfaces.Part] = [], overlapMarks: [UInt32] = []
        // Write directly to shared Metal storage. Only the TLAS descriptors
        // and per-hit shading metadata scale with the placement count.
        let materialIDs = Dictionary(uniqueKeysWithValues: packet.materials.keys.sorted().enumerated().map {
            ($0.element, UInt32($0.offset + 1))
        })
        let hosts = packet.instances.map { ($0, Optional<[RenderPlacement]>.none, false) }
            + packet.instanceBatches.map { ($0.prototype, Optional($0.placements), $0.isParticles) }
        func visible(_ host: RenderInstance) -> Bool { forRender ? host.renderVisible : host.viewportVisible }
        var capacity = 0
        // Only the evaluated groom placement and its matching filament host
        // qualify. Never reinterpret an ordinary mesh because it looks like hair.
        let groomHosts = Set(packet.instanceBatches.filter {
            !$0.isParticles && $0.placements.count == 1 && $0.placements[0].stableID == UInt64.max
        }.map { $0.prototype.objectID })
        func geometryKey(_ host: RenderInstance, _ mesh: EvaluatedRenderMesh, _ placements: [RenderPlacement]?) -> String {
            let key = mesh.renderCacheKey
            guard groomHosts.contains(host.objectID), maps.pointColors[key] == nil, maps.pointLights[key] == nil,
                  placements == nil || (placements?.count == 1 && placements?.first?.stableID == UInt64.max),
                  PTStrandCurves.compatible(host, packet: packet) else { return key }
            return (placements == nil ? "scalp:" : "groom:") + String(host.materialSlots.count) + ":" + key
        }
        var geometryKeys: [String] = []
        var seen = Set<String>()
        for (host, placements, _) in hosts where visible(host) && placements?.isEmpty != true {
            guard let mesh = packet.meshes[host.contentKey] else { continue }
            capacity += placements?.count ?? 1
            let key = geometryKey(host, mesh, placements)
            if seen.insert(key).inserted { geometryKeys.append(key) }
        }
        let keys = geometryKeys
        let previous = packedGeometry.withLock { $0?.hashes == keys ? $0 : nil }
        var vertexOffset: UInt32 = 0, indexOffset: UInt32 = 0
        capacity = max(capacity, 1)
        guard let instanceBuffer = resourceCache.makeInstanceBuffer(
            length: capacity * MemoryLayout<PTInstanceMeta>.stride, label: "MacPoly.PT.Instances"),
              let instDescBuffer = resourceCache.makeInstanceBuffer(
            length: capacity * MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride,
            label: "MacPoly.PT.TLASInstances") else {
            throw PolyMetalError.commandExecutionFailed("Not enough GPU memory for path tracing instances.")
        }
        let metadata = instanceBuffer.contents().bindMemory(to: PTInstanceMeta.self, capacity: capacity)
        let descriptors = instDescBuffer.contents().bindMemory(to: MTLAccelerationStructureInstanceDescriptor.self,
                                                               capacity: capacity)
        var instanceCount = 0
        struct PTMaterialKey: Hashable {
            let surface: SurfaceKey
            let isOpen: Bool
        }
        var flatMaterials: [PTMaterial] = []
        var materialIndexByID: [PTMaterialKey: UInt32] = [:]
        var defaultMaterialIndex: UInt32? = nil
        // Bit 0 requires UV opacity tests. Bit 1 requests legacy glass shadow tint.
        var hasAnyAlphaMask: UInt32 = 0
        var hasPatterns = false
        var hasRealSize = false
        var hasDrawn = maps.hasInk
        var hasExtendedBSDF = false
        var hasRefractiveOrPortal = false

        let portals = try packet.materials.compactMapValues { try $0.shaderGraph?.program?.rayPortal() }
        func materialIndex(for instance: RenderInstance, slot: UInt32, mesh: CachedBLASEntry) -> UInt32 {
            let slotIdx = Int(slot)
            if slotIdx >= 0 && slotIdx < instance.materialSlots.count,
               let matID = instance.materialSlots[slotIdx],
               let mat = maps.materials[matID] {
                let surfaceKey = SurfaceKey(hash: packet.meshes[instance.contentKey]?.renderCacheKey ?? "", material: matID)
                let open = mesh.isOpen(slot)
                let key = PTMaterialKey(surface: surfaceKey, isOpen: open)
                if let existing = materialIndexByID[key] {
                    return existing
                }
                let newIdx = UInt32(flatMaterials.count)
                if case .mask = mat.alphaMode { hasAnyAlphaMask |= 1 }
                if mat.transmissionFactor > 0.05 { hasAnyAlphaMask |= 2 }
                if case .blend = mat.alphaMode { hasAnyAlphaMask |= 1 }
                if mat.surfacePattern != .none { hasPatterns = true }
                if mat.realSize != nil { hasRealSize = true }
                if mat.anime != nil { hasDrawn = true }
                if mat.clearcoatFactor > 1e-4 || mat.transmissionFactor > 1e-3 || mat.sheenColor.max() > 1e-5
                    || mat.iridescenceFactor > 1e-4 || mat.subsurfaceFactor > 1e-3 || mat.dispersion > 1e-4 {
                    hasExtendedBSDF = true
                }
                if mat.transmissionFactor > 1e-3 { hasRefractiveOrPortal = true }
                var packed = Self.packMaterial(
                    mat,
                    baseColorTexIndex: mat.baseColorTexture == nil ? -1 : 0,
                    normalTexIndex: mat.normalTexture == nil ? -1 : 0,
                    metallicRoughnessTexIndex: mat.metallicRoughnessTexture == nil ? -1 : 0,
                    emissiveTexIndex: mat.emissiveTexture == nil || mat.realSize?.covered == true ? -1 : 0
                )
                if open { packed.materialFlags |= PTMaterial.flagOpen }
                if let portal = portals[matID] {
                    hasExtendedBSDF = true
                    hasRefractiveOrPortal = true
                    // Portal materials never enter PBR evaluation. Reuse the
                    // unused fields of that record to preserve the same GPU ABI.
                    // Transform hit * scale + offset into camera-relative space.
                    let delta = portal.offset + packet.cameraPositionWorld * (portal.scale - .one)
                    packed.materialFlags = 1 << 3
                    packed.coatTransParams = .zero
                    packed.pbrParams = SIMD4(SIMD3<Float>(portal.scale),0)
                    packed.emissiveAndCutoff = SIMD4(SIMD3<Float>(delta),0)
                    packed.sheenParams = SIMD4(SIMD3<Float>(portal.unitDirection),0)
                    packed.subsurfaceColorAndFactor = SIMD4(SIMD3<Float>(portal.tint),0)
                }
                packed.maps = maps.layouts[surfaceKey] ?? maps.plainLayout(hash: surfaceKey.hash)
                // Resolve ordered strand transmission along direct-light shadow rays.
                if packed.maps.closure.z > 0 { hasAnyAlphaMask |= 4 }
                if packed.maps.skin.x > 0 || packed.maps.closure.x > 0 || packed.maps.closure.y > 0 || packed.maps.closure.z > 0 {
                    hasExtendedBSDF = true
                }
                if packed.maps.closure.y > 0 { hasRefractiveOrPortal = true }
                if packed.maps.closure.w > 0 || packed.maps.drawn.w != 0 { hasRealSize = true }
                if packed.maps.drawn.x != 0 { hasDrawn = true }
                flatMaterials.append(packed)
                materialIndexByID[key] = newIdx
                return newIdx
            }
            if let hash = packet.meshes[instance.contentKey]?.renderCacheKey, maps.pointColors[hash] != nil {
                let surfaceKey = SurfaceKey(hash: hash, material: SurfaceBinding.defaultMaterial.id)
                let key = PTMaterialKey(surface: surfaceKey, isOpen: false)
                if let existing = materialIndexByID[key] { return existing }
                var packed = Self.packMaterial(MaterialResource(name: "Default"))
                packed.maps = maps.plainLayout(hash: hash)
                flatMaterials.append(packed)
                materialIndexByID[key] = UInt32(flatMaterials.count - 1)
                return UInt32(flatMaterials.count - 1)
            }
            if let defIdx = defaultMaterialIndex {
                return defIdx
            }
            let newIdx = UInt32(flatMaterials.count)
            flatMaterials.append(Self.packMaterial(MaterialResource(name: "Default")))
            defaultMaterialIndex = newIdx
            return newIdx
        }

        var pendingBLAS: [(key: String, entry: CachedBLASEntry, descriptor: MTLPrimitiveAccelerationStructureDescriptor, scratch: any MTLBuffer)] = []
        // One ordered entry per visible host. Bound retained placement matrices
        // to 1 MiB and use only packet-local reuse for crowds and incomplete input.
        // A denied upload is reported by checkingUploads only after encoding.
        // Never publish partial offsets or masks under the complete input key.
        var completeGeometry = true
        var overlapHosts: [OverlapHost]? = forRender && capacity <= 16_384 ? [] : nil
        for (instance, placements, isParticles) in hosts where visible(instance) && placements?.isEmpty != true {
            guard let evalMesh = packet.meshes[instance.contentKey] else {
                completeGeometry = false
                overlapHosts = nil
                continue
            }
            let meshHash = geometryKey(instance, evalMesh, placements)
            guard let blasEntry = try cachedOrPrepareBLAS(for: evalMesh, key: meshHash, slots: instance.materialSlots.count,
                                                          pending: &pendingBLAS) else {
                completeGeometry = false
                overlapHosts = nil
                continue
            }

            let blasIndex: Int
            let meshOffsets: (vertexOffset: UInt32, indexOffset: UInt32, submeshes: [GPUSubmeshRange])

            if let existingIdx = blasIndexByHash[meshHash], let existingOff = meshOffsetsByHash[meshHash] {
                blasIndex = existingIdx
                meshOffsets = existingOff
            } else {
                blasIndex = referencedBLASes.count
                referencedBLASes.append(blasEntry.blas)
                blasIndexByHash[meshHash] = blasIndex

                if previous == nil {
                    flatVertices.append(contentsOf: blasEntry.vertices)
                    flatIndices.append(contentsOf: blasEntry.indices)
                }
                meshOffsets = (vertexOffset, indexOffset, blasEntry.submeshes)
                vertexOffset += UInt32(blasEntry.vertices.count)
                indexOffset += UInt32(blasEntry.indices.count)
                meshOffsetsByHash[meshHash] = meshOffsets
            }

            // The search bins depend on camera-relative Float coordinates, even
            // when reprojection preserves sceneIdentity. Share the exact same
            // products between the key and every material range of this host.
            var models: [simd_float4x4] = []
            if forRender {
                models = placements?.map { instance.cameraRelativeModelMatrix * $0.localMatrix } ?? [instance.cameraRelativeModelMatrix]
                if overlapHosts != nil {
                    if isParticles || meshOffsets.submeshes.isEmpty ||
                        flatSubmeshes.count + meshOffsets.submeshes.count > 4096 ||
                        !models.allSatisfy({ m in
                            (0..<4).allSatisfy { all(abs(m[$0]) .<= Float.greatestFiniteMagnitude) }
                        }) || !meshOffsets.submeshes.allSatisfy({ range in
                            range.indexOffset >= 0 && range.indexCount > 0 && range.indexCount.isMultiple(of: 3) &&
                            range.indexOffset <= blasEntry.indices.count - range.indexCount
                        }) {
                        overlapHosts = nil
                    } else {
                        overlapHosts?.append(OverlapHost(geometry: blasEntry.geometry, ranges: meshOffsets.submeshes,
                                                         placements: models))
                    }
                }
            }
            let submeshBaseIndex = UInt32(flatSubmeshes.count)
            for sm in meshOffsets.submeshes {
                let matIdx = materialIndex(for: instance, slot: sm.materialSlot, mesh: blasEntry)
                flatSubmeshes.append(PTSubmeshMeta(
                    vertexOffset: meshOffsets.vertexOffset,
                    indexOffset: meshOffsets.indexOffset + UInt32(sm.indexOffset),
                    materialIndex: matIdx,
                    pad0: Int(sm.materialSlot) < instance.materialSlots.count
                        ? instance.materialSlots[Int(sm.materialSlot)].flatMap { materialIDs[$0] } ?? 0 : 0,
                    lightMask: lightMasks[instance.objectID] ?? everyLight,
                    overlaps: blasEntry.curved ? .max : 0
                ))
                if forRender {
                    let first = sm.indexOffset, end = min(first + sm.indexCount / 3 * 3, blasEntry.indices.count)
                    surfaces.append(.init(vertices: blasEntry.vertices, indices: blasEntry.indices[first..<(blasEntry.curved ? first : max(first, end))],
                                          placements: models, isCrowd: isParticles))
                }
            }

            func appendInstance(_ placement: RenderPlacement?) {
                let m: simd_float4x4
                let nm: simd_float3x3
                let negative: Bool
                if let placement {
                    m = instance.cameraRelativeModelMatrix * placement.localMatrix
                    let basis = simd_float3x3(columns: (
                        SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                        SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                        SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
                    ))
                    nm = basis.inverse.transpose
                    negative = basis.determinant < 0
                } else {
                    m = instance.cameraRelativeModelMatrix
                    nm = instance.normalMatrix
                    negative = instance.hasNegativeScale
                }
                let color = placement?.color ?? .one
                // The shaders read only three rows of the matrix. The spare one takes the fixed number of the copy.
                var numbered = m
                numbered.columns.0.w = Float(CopyLooks.number(instance.objectID, piece: placement?.stableID))
                metadata[instanceCount] = PTInstanceMeta(
                    modelMatrix: numbered,
                    normalMatrixCol0: SIMD4<Float>(nm.columns.0, color.x),
                    normalMatrixCol1: SIMD4<Float>(nm.columns.1, color.y),
                    normalMatrixCol2: SIMD4<Float>(nm.columns.2, color.z),
                    submeshBaseIndex: submeshBaseIndex,
                    submeshCount: UInt32(meshOffsets.submeshes.count),
                    flags: ((placement?.pickID ?? instance.pickID) << 1) | (negative ? PTInstanceMeta.flagNegativeScale : 0),
                    pad0: color.w.bitPattern
                )
                var descriptor = MTLAccelerationStructureInstanceDescriptor()
                descriptor.accelerationStructureIndex = UInt32(blasIndex)
                descriptor.intersectionFunctionTableOffset = 0
                descriptor.mask = 0xFF
                descriptor.options = .opaque
                descriptor.transformationMatrix = MTLPackedFloat4x3(columns: (
                    MTLPackedFloat3Make(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                    MTLPackedFloat3Make(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                    MTLPackedFloat3Make(m.columns.2.x, m.columns.2.y, m.columns.2.z),
                    MTLPackedFloat3Make(m.columns.3.x, m.columns.3.y, m.columns.3.z)
                ))
                descriptors[instanceCount] = descriptor
                instanceCount += 1
            }
            if let placements {
                for placement in placements { appendInstance(placement) }
            } else {
                appendInstance(nil)
            }
        }

        if !pendingBLAS.isEmpty {
            let jobs = pendingBLAS.map { ($0.entry.blas as any MTLAccelerationStructure, $0.descriptor as MTLAccelerationStructureDescriptor, $0.scratch) }
            try build { try encodeBuilds(jobs, stage: "BLAS") }
            let builtEntries: [(String, CachedBLASEntry)] = pendingBLAS.map { ($0.key, $0.entry) }
            blasLock.withLock { state in
                for (key, entry) in builtEntries {
                    state.accessClock &+= 1
                    var stored = entry
                    stored.lastAccess = state.accessClock
                    state.entries[key] = stored
                    if state.entries.count > state.maxEntries {
                        let oldest = state.entries.min { $0.value.lastAccess < $1.value.lastAccess }?.key
                        if let oldest, oldest != key {
                            state.entries.removeValue(forKey: oldest)
                        }
                    }
                }
            }
        }

        if forRender {
            let cacheKey = overlapHosts.map(OverlapCacheKey.spatial) ?? .packet(packet.packetIdentity)
            let previous = overlapCache.withLock { $0 }
            let computedMarks: [[UInt32]]
            if completeGeometry && previous.key == cacheKey && previous.marks.count == surfaces.count && !surfaces.isEmpty {
                computedMarks = previous.marks
            } else {
                var refinements: OverlappingSurfaces.Refinements?
                if completeGeometry, overlapHosts != nil {
                    refinements = cacheKey.hasSameParts(as: previous.key) ? previous.refinements : .init()
                }
                computedMarks = OverlappingSurfaces.transportMarks(surfaces, refinements: &refinements)
                overlapCache.withLock { [completeGeometry, refinements] state in
                    state.searches += 1
                    if completeGeometry {
                        state.key = cacheKey
                        state.marks = computedMarks
                        state.refinements = refinements
                    }
                }
            }
            let start = flatSubmeshes.count * MemoryLayout<PTSubmeshMeta>.stride / 4
            for (index, bits) in computedMarks.enumerated() where !bits.isEmpty {
                flatSubmeshes[index].overlaps = UInt32(start + overlapMarks.count)
                overlapMarks += bits
            }
        }

        // Empty scene fallback
        let hasGeometry = instanceCount > 0
        let tlas: any MTLAccelerationStructure
        let boundBLASes: [any MTLAccelerationStructure]

        if hasGeometry {
            let tlasDesc = MTLInstanceAccelerationStructureDescriptor()
            tlasDesc.instancedAccelerationStructures = referencedBLASes
            tlasDesc.instanceCount = instanceCount
            tlasDesc.instanceDescriptorBuffer = instDescBuffer
            tlasDesc.instanceDescriptorStride = MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride
            if #available(macOS 26.0, *) {
                tlasDesc.usage = .preferFastIntersection
            }

            let tlasSizes = device.accelerationStructureSizes(descriptor: tlasDesc)
            guard let (builtTLAS, scratch) = resourceCache.makePlacementAcceleration(sizes: tlasSizes) else {
                throw PolyMetalError.commandExecutionFailed("Failed to allocate Metal TLAS.")
            }
            builtTLAS.label = "MacPoly.PT.TLAS"
            try build { try encodeBuild(builtTLAS, tlasDesc, scratch, stage: "TLAS") }

            tlas = builtTLAS
            boundBLASes = referencedBLASes
        } else {
            tlas = dummyTLAS
            boundBLASes = [dummyBLAS]
        }

        let vertexBuffer: any MTLBuffer
        let indexBuffer: any MTLBuffer
        if let previous {
            vertexBuffer = previous.vertices
            indexBuffer = previous.indices
        } else {
            vertexBuffer = try makeSharedBuffer(
                array: flatVertices.isEmpty ? [PTVertex(positionAndU: .zero, normalAndV: SIMD4<Float>(0, 1, 0, 0))] : flatVertices,
                label: "MacPoly.PT.Vertices"
            )
            indexBuffer = try makeSharedBuffer(
                array: flatIndices.isEmpty ? [UInt32(0), 0, 0] : flatIndices,
                label: "MacPoly.PT.Indices"
            )
            if completeGeometry {
                let packed = PackedGeometry(hashes: keys, vertices: vertexBuffer, indices: indexBuffer)
                packedGeometry.withLock { $0 = packed }
            }
        }
        let submeshBuffer = try makeSharedBuffer(
            array: (flatSubmeshes.isEmpty ? [PTSubmeshMeta(vertexOffset: 0, indexOffset: 0, materialIndex: 0)] : flatSubmeshes)
                .withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) } + overlapMarks,
            label: "MacPoly.PT.Submeshes"
        )
        let materialBuffer = try makeSharedBuffer(
            array: flatMaterials.isEmpty ? [Self.packMaterial(MaterialResource(name: "Default"))] : flatMaterials,
            label: "MacPoly.PT.Materials"
        )
        let baseColorSampler = resourceCache.sampler(for: nil)

        let scene = PreparedScene(
            tlas: tlas,
            referencedBLASes: boundBLASes,
            vertexBuffer: vertexBuffer,
            indexBuffer: indexBuffer,
            submeshBuffer: submeshBuffer,
            instanceBuffer: instanceBuffer,
            materialBuffer: materialBuffer,
            lightBuffer: lightBuffer,
            lightCount: UInt32(lights.count),
            hasGeometry: hasGeometry,
            hasAlphaMask: hasAnyAlphaMask,
            hasOverlaps: !overlapMarks.isEmpty,
            hasPatterns: hasPatterns,
            hasRealSize: hasRealSize,
            hasDrawn: hasDrawn,
            hasExtendedBSDF: hasExtendedBSDF,
            hasRefractiveOrPortal: hasRefractiveOrPortal,
            hdriTexture: hdriTex,
            maps: maps,
            baseColorSampler: baseColorSampler,
            anchorWorld: packet.cameraPositionWorld
        )
        if aimsAtSky, packet.environment.fullSkyLight, packet.environment.ambientIntensity > 0 {
            scene.skyAim = SkyAim(windowIn: packet, forRender: forRender, device: device) ?? skyAim(of: hdriTex)
        }
        if let shapeWords { scene.lightShapes = try makeSharedBuffer(array: shapeWords, label: "MacPoly.PT.LightShapes") }
        if !packet.volumes.isEmpty {
            scene.volumes = VolumeBinding(packet: packet, forRender: forRender, cache: resourceCache) { lightMasks[$0] ?? everyLight }
        }
        if let weather = packet.environment.weather, weather.isValid, weather.wetness > 0 { scene.wetGround = WeatherPass.place(weather, packet).uniforms }
        return scene
    }

    /// Worked out once for each sky picture.
    private func skyAim(of texture: any MTLTexture) -> SkyAim? {
        lastSky.withLockUnchecked { last in
            if let last, last.texture === texture { return last.aim }
            let aim = SkyAim(texture, device: device)
            last = (texture, aim)
            return aim
        }
    }

    private static func packMaterial(
        _ mat: MaterialResource,
        baseColorTexIndex: Int32 = -1,
        normalTexIndex: Int32 = -1,
        metallicRoughnessTexIndex: Int32 = -1,
        emissiveTexIndex: Int32 = -1
    ) -> PTMaterial {
        let cutoff: Float
        var matFlags: UInt32 = mat.doubleSided ? PTMaterial.flagDoubleSided : 0
        if case .blend = mat.alphaMode { matFlags |= 1 << 2 }
        if case .mask(let c) = mat.alphaMode {
            cutoff = Float(c)
            matFlags |= PTMaterial.flagAlphaMask
        } else {
            cutoff = 0.5
        }
        // Pack V3.8–V5.8 8-bit procedural surface pattern code (bits 8..15 -> up to 255 shaders!) & fixed-point scale*100 (bits 16..31)
        let patCode = mat.surfacePattern.shaderCode & 0xFF
        let scaleFixed = UInt32(max(1, min(65535, Int((mat.patternScale * 100.0).rounded()))))
        matFlags |= (patCode << 8) | (scaleFixed << 16)
        return PTMaterial(
            baseColor: SIMD4<Float>(
                Float(mat.baseColorFactor.x),
                Float(mat.baseColorFactor.y),
                Float(mat.baseColorFactor.z),
                Float(mat.baseColorFactor.w)
            ),
            emissiveAndCutoff: SIMD4<Float>(
                Float(mat.emissiveFactor.x),
                Float(mat.emissiveFactor.y),
                Float(mat.emissiveFactor.z),
                cutoff
            ),
            pbrParams: SIMD4<Float>(
                Float(mat.metallicFactor),
                Float(mat.roughnessFactor),
                Float(mat.occlusionStrength),
                Float(mat.normalScale)
            ),
            coatTransParams: SIMD4<Float>(
                Float(mat.clearcoatFactor),
                Float(mat.clearcoatRoughness),
                Float(mat.transmissionFactor),
                Float(mat.ior)
            ),
            sheenParams: SIMD4<Float>(
                Float(mat.sheenColor.x),
                Float(mat.sheenColor.y),
                Float(mat.sheenColor.z),
                Float(mat.sheenRoughness)
            ),
            subsurfaceColorAndFactor: SIMD4<Float>(
                Float(mat.subsurfaceColor.x),
                Float(mat.subsurfaceColor.y),
                Float(mat.subsurfaceColor.z),
                Float(min(max(mat.subsurfaceFactor, 0.0), 1.0))
            ),
            baseColorTexIndex: baseColorTexIndex,
            normalTexIndex: normalTexIndex,
            metallicRoughnessTexIndex: metallicRoughnessTexIndex,
            emissiveTexIndex: emissiveTexIndex,
            materialFlags: matFlags,
            dispersion: Float(min(max(mat.dispersion, 0.0), 1.0)),
            iridescenceFactor: Float(min(max(mat.iridescenceFactor, 0.0), 1.0)),
            iridescenceThicknessNM: Float(min(max(mat.iridescenceThicknessNM, 100.0), 1200.0)),
            edgeTint: mat.liveEdgeTint
        )
    }

    private func buildLights(packet: RenderPacket, forRender: Bool) -> [LightUniform] {
        let env = packet.environment
        var gpuLights: [LightUniform] = []
        gpuLights.reserveCapacity(ShaderConstants.maxLights)

        if env.studioPreviewOverride {
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(-0.45, -0.75, -0.48)),
                range: 0,
                color: SIMD3<Float>(1.0, 0.98, 0.96),
                intensity: 4.5,
                castsShadows: true
            ))
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(0.75, -0.30, -0.40)),
                range: 0,
                color: SIMD3<Float>(0.85, 0.92, 1.0),
                intensity: 1.6,
                castsShadows: true
            ))
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(0.10, -0.35, 0.93)),
                range: 0,
                color: SIMD3<Float>(0.95, 0.97, 1.0),
                intensity: 1.8,
                castsShadows: true
            ))
            return gpuLights
        }

        for light in LightShapes.used(in: packet, forRender: forRender) {
            let kindCode: UInt32
            var innerOrWidth = Float(light.innerCosine)
            var outerOrHeight = Float(light.outerCosine)
            var rollRad: Float = 0.0
            let dirF = SIMD3<Float>(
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
                innerOrWidth = Float(max(width, 1e-4))
                outerOrHeight = Float(max(height, 1e-4))
                let rightF = SIMD3<Float>(Float(light.worldRight.x), Float(light.worldRight.y), Float(light.worldRight.z))
                rollRad = LightUniform.computeAreaRollRadians(direction: dirF, right: rightF)
            }

            gpuLights.append(LightUniform(
                position: light.cameraRelativePosition,
                kind: kindCode,
                direction: dirF,
                range: Float(light.range ?? 0.0),
                color: SIMD3<Float>(
                    Float(light.linearColor.x),
                    Float(light.linearColor.y),
                    Float(light.linearColor.z)
                ),
                intensity: Float(light.intensity),
                innerCos: innerOrWidth,
                outerCos: outerOrHeight,
                castsShadows: light.castsShadows,
                areaRollRadians: rollRad
            ))
        }

        if gpuLights.isEmpty && env.preset == .keyFillRim {
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(-0.5, -0.75, -0.45)),
                range: 0,
                color: SIMD3<Float>(1.0, 0.97, 0.93),
                intensity: 4.5,
                castsShadows: true
            ))
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(0.7, -0.25, -0.5)),
                range: 0,
                color: SIMD3<Float>(0.80, 0.88, 1.0),
                intensity: 1.4,
                castsShadows: true
            ))
            gpuLights.append(LightUniform(
                position: .zero,
                kind: 0,
                direction: simd_normalize(SIMD3<Float>(0.0, -0.4, 0.92)),
                range: 0,
                color: SIMD3<Float>(1.0, 0.99, 0.96),
                intensity: 1.6,
                castsShadows: true
            ))
        }

        return gpuLights
    }

    func buildFrameUniforms(
        packet: RenderPacket,
        prepared: PreparedScene,
        width: Int,
        height: Int,
        maxBounces: Int,
        apertureFStop: Double,
        focusDistance: Double,
        transparentBackground: Bool,
        seed: UInt32,
        motionBlurShutter: Double = 0.0,
        nextCameraViewProjMatrix: simd_float4x4? = nil
    ) -> PTFrameUniforms {
        // Exact double-precision inverse of camera-relative viewProjMatrix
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
        let nextInvViewProjFloat: simd_float4x4
        let effectiveShutter: Float
        if let nextVP = nextCameraViewProjMatrix, motionBlurShutter > 1e-4 {
            let nvpD = simd_double4x4(columns: (
                SIMD4<Double>(Double(nextVP.columns.0.x), Double(nextVP.columns.0.y), Double(nextVP.columns.0.z), Double(nextVP.columns.0.w)),
                SIMD4<Double>(Double(nextVP.columns.1.x), Double(nextVP.columns.1.y), Double(nextVP.columns.1.z), Double(nextVP.columns.1.w)),
                SIMD4<Double>(Double(nextVP.columns.2.x), Double(nextVP.columns.2.y), Double(nextVP.columns.2.z), Double(nextVP.columns.2.w)),
                SIMD4<Double>(Double(nextVP.columns.3.x), Double(nextVP.columns.3.y), Double(nextVP.columns.3.z), Double(nextVP.columns.3.w))
            ))
            let nInv = nvpD.inverse
            nextInvViewProjFloat = nInv.isFinite
                ? simd_float4x4(columns: (
                    SIMD4<Float>(Float(nInv.columns.0.x), Float(nInv.columns.0.y), Float(nInv.columns.0.z), Float(nInv.columns.0.w)),
                    SIMD4<Float>(Float(nInv.columns.1.x), Float(nInv.columns.1.y), Float(nInv.columns.1.z), Float(nInv.columns.1.w)),
                    SIMD4<Float>(Float(nInv.columns.2.x), Float(nInv.columns.2.y), Float(nInv.columns.2.z), Float(nInv.columns.2.w)),
                    SIMD4<Float>(Float(nInv.columns.3.x), Float(nInv.columns.3.y), Float(nInv.columns.3.z), Float(nInv.columns.3.w))
                ))
                : invViewProjFloat
            effectiveShutter = Float(max(0.0, min(1.0, motionBlurShutter)))
        } else {
            nextInvViewProjFloat = invViewProjFloat
            effectiveShutter = 0.0
        }

        let fwdRaw = SIMD3<Float>(
            Float(packet.activeCamera.forward.x),
            Float(packet.activeCamera.forward.y),
            Float(packet.activeCamera.forward.z)
        )
        let upRaw = SIMD3<Float>(
            Float(packet.activeCamera.up.x),
            Float(packet.activeCamera.up.y),
            Float(packet.activeCamera.up.z)
        )
        let camForward = simd_length_squared(fwdRaw) > 1e-8 ? simd_normalize(fwdRaw) : SIMD3<Float>(0, 0, -1)
        let rightRaw = simd_cross(camForward, upRaw)
        let camRight = simd_length_squared(rightRaw) > 1e-8 ? simd_normalize(rightRaw) : SIMD3<Float>(1, 0, 0)
        let camUp = simd_normalize(simd_cross(camRight, camForward))

        let isOrtho = packet.activeCamera.orthoWidth != nil
        let focalLengthMM = packet.activeCamera.focalLengthMM ?? 36.0
        let lensRadius: Float = (!isOrtho && apertureFStop > 0.0)
            ? Float(0.5 * (focalLengthMM * 0.001) / apertureFStop)
            : 0.0

        let env = packet.environment
        let bgRGB = transparentBackground
            ? SIMD3<Float>.zero
            : SIMD3<Float>(Float(env.backgroundColor.x), Float(env.backgroundColor.y), Float(env.backgroundColor.z))
        let hdriRot = Float(env.hdriRotationDegrees * .pi / 180.0)
        let hdriVisible = NightStars.visible(!transparentBackground && env.hdriVisibleInBackground, env, images: packet.images)
        let ambientIntensity = Float(max(0.0, env.ambientIntensity))
        let exposureLinear = Float(exp2(env.exposureStops))
        let atmo = env.atmosphere
        let fogColorAndDensity = SIMD4<Float>(
            Float(max(0.0, atmo.fogColor.x)),
            Float(max(0.0, atmo.fogColor.y)),
            Float(max(0.0, atmo.fogColor.z)),
            Float(max(0.0, atmo.fogDensity))
        )
        let rayOffset = SIMD3<Float>(packet.cameraPositionWorld - prepared.anchorWorld)
        let fogHeightParams = SIMD4<Float>(
            Float(max(0.0, atmo.fogHeightFalloff)),
            Float(atmo.fogBaseHeight - prepared.anchorWorld.y),
            Float(max(0.0, atmo.fogStartDistance)),
            Float(min(max(atmo.fogMaxOpacity, 0.0), 1.0))
        )

        let water = FrameUniforms.waterLight(packet)
        return PTFrameUniforms(
            invViewProjMatrix: invViewProjFloat,
            nextInvViewProjMatrix: nextInvViewProjFloat,
            viewProjMatrix: packet.activeCamera.cameraRelativeViewProjMatrix,
            camRightAndLensRadius: SIMD4<Float>(camRight, lensRadius),
            camUpAndFocusDistance: SIMD4<Float>(camUp, Float(max(focusDistance, 0.05))),
            camForwardAndOrthoFlag: SIMD4<Float>(camForward, isOrtho ? 1.0 : 0.0),
            backgroundAndAlpha: SIMD4<Float>(bgRGB, transparentBackground ? 1.0 : 0.0),
            hdriParams: SIMD4<Float>(hdriRot, hdriVisible, ambientIntensity, exposureLinear),
            shutterParams: SIMD4<Float>(effectiveShutter, 0, 0, 0),
            fogColorAndDensity: fogColorAndDensity,
            fogHeightParams: fogHeightParams,
            width: UInt32(width),
            height: UInt32(height),
            sampleIndex: 0,
            maxBounces: UInt32(maxBounces),
            lightCount: prepared.lightCount,
            hasGeometry: prepared.hasGeometry ? 1 : 0,
            seed: seed,
            hasAlphaMask: prepared.hasAlphaMask,
            tileInfo: SIMD4(0, 0, UInt32(width), UInt32(height)),
            passInfo: SIMD4(0, 0, 0, PTTransportPasses.light(units: packet.calibratedLighting, surfaces: packet.realisticSurfaces)),
            cameraWorld: SIMD4(SIMD3<Float>(prepared.anchorWorld), 0),
            nextViewProjMatrix: nextInvViewProjFloat.inverse,
            film: SIMD4(exposureLinear, packet.filmColor == nil ? Float(env.postProcess.toneMapper.shaderCode) : -1, water.strength, water.seconds),
            rayOriginOffset: SIMD4<Float>(rayOffset, 0),
            nightSky: SIMD4(Float(env.nightLift - 1), 0, 0, 0),
            air: SIMD4(LightShafts.sun(packet, lights: prepared.lights) == nil ? 0 : Float(env.sunShafts), 0, 0, 0),
            cameraClip: SIMD2(Float(packet.activeCamera.near), Float(packet.activeCamera.far))
        )
    }

    // MARK: - Compute & Depth Projection Encoders

    func encodePathTraceSample(
        commandBuffer: any MTLCommandBuffer,
        prepared: PreparedScene,
        frameUniforms: PTFrameUniforms,
        accumBeauty: any MTLTexture,
        aovAlbedo: any MTLTexture,
        aovNormal: any MTLTexture,
        aovDepth: any MTLTexture,
        rowRange: Range<Int>? = nil, passes: PTTransportPasses? = nil,
        audit: PrimaryVisibilityAudit? = nil, verifySamples: Int = 0, interactive: Bool = false, counting: FirstHitCounts? = nil,
        sampleCount: Int = 1, sampleStep: Int = 1, beautyOnly: Bool = false,
        sharedWavefrontBuffers: WavefrontBuffers? = nil
    ) throws {
        let rows = try prepared.volumes == nil ? pipelines.rows : SharedShaders.volumeTracer(device: device)
        var needs: TracingKernel.Needs = prepared.hasOverlaps ? .settlingTies : []
        if prepared.lightShapes != nil { needs.insert(.shapedLights) }
        if !(passes?.groups?.names.isEmpty ?? true) { needs.insert(.lightGroups) }
        if prepared.skyAim != nil { needs.insert(.aimedSky) }
        if prepared.hasPatterns { needs.insert(.patterns) }
        if prepared.hasRealSize { needs.insert(.realSize) }
        if prepared.hasDrawn { needs.insert(.drawn) }
        if passes != nil && frameUniforms.passInfo.x >= 12 { needs.insert(.passes) }
        let isUnits = (frameUniforms.passInfo.w & 1) != 0
        if (prepared.hasAlphaMask & (isUnits ? 5 : 7)) != 0 { needs.insert(.alphaShadow) }
        if prepared.hasExtendedBSDF { needs.insert(.extendedBSDF) }
        if frameUniforms.fogColorAndDensity.w > 1e-6 || frameUniforms.hdriParams.y >= 1.5
            || frameUniforms.shutterParams.x > 1e-4 || frameUniforms.shutterParams.y > 0.5
            || frameUniforms.shutterParams.z != 0 || frameUniforms.camRightAndLensRadius.w > 1e-6 {
            needs.insert(.envEffects)
        }
        if audit != nil { needs.insert(.audit) }
        if beautyOnly { needs.insert(.beautyOnly) }
        if verifySamples > 0 && usesQuickKernels { needs.insert(.replay) }

        // Dispatch through the Wavefront Path Tracer (dedicated RTU intersect/shadow kernels + 64-bin
        // octahedral ray sorting) whenever scene features are covered and no audit/pass/volume is active.
        if usesQuickKernels, !asksEveryLamp,
           prepared.volumes == nil, prepared.wetGround == nil,
           !prepared.hasRealSize,
           !prepared.hasDrawn,
           audit == nil,
           counting == nil,
           passes == nil,
           verifySamples == 0,
           let wfPipes = pipelines.wavefront,
           let wfBufs = sharedWavefrontBuffers ?? acquireWavefrontBuffers(work: Int(frameUniforms.width) * (rowRange?.count ?? Int(frameUniforms.height)) * max(1, sampleCount)),
           let stripCapacity = WavefrontBuffers.stripCapacity(
               width: Int(frameUniforms.width), paths: wfBufs.maxPaths, shadows: wfBufs.maxShadowRays,
               lights: Int(prepared.lightCount), shaped: prepared.lightShapes != nil) {
            let ownsBuffers = (sharedWavefrontBuffers == nil)
            var releasedOnError = false
            do {
                try encodeWavefrontSample(
                    commandBuffer: commandBuffer,
                    wfPipes: wfPipes,
                    wfBufs: wfBufs, maxPathsPerStrip: stripCapacity,
                    needs: needs,
                    prepared: prepared,
                    frameUniforms: frameUniforms,
                    accumBeauty: accumBeauty,
                    aovAlbedo: aovAlbedo,
                    aovNormal: aovNormal,
                    aovDepth: aovDepth,
                    rowRange: rowRange,
                    sampleCount: sampleCount,
                    sampleStep: sampleStep
                )
            } catch {
                if ownsBuffers {
                    releasedOnError = true
                    releaseWavefrontBuffers(wfBufs)
                }
                throw error
            }
            if ownsBuffers && !releasedOnError {
                commandBuffer.addCompletedHandler { [weak self] _ in
                    self?.releaseWavefrontBuffers(wfBufs)
                }
            }
            return
        }

        if prepared.wetGround != nil { needs.insert(.wetGround) }
        let pipeline = try rows.pipeline(for: needs)
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw PolyMetalError.commandExecutionFailed("Could not create a path trace sample encoder.")
        }
        encoder.label = "MacPoly.PT.TraceSample.\(frameUniforms.sampleIndex)"
        encoder.setComputePipelineState(pipeline)

        // Ensure all instanced BLASes referenced by the TLAS are resident for GPU ray tracing
        if !prepared.referencedBLASes.isEmpty {
            encoder.useResources(prepared.referencedBLASes, usage: .read)
        }

        var params = frameUniforms
        params.sampling.x = UInt32(max(1, sampleCount))
        params.sampling.y = UInt32(max(1, sampleStep))
        params.sampling.z = asksEveryLamp ? 1 : 0
        encoder.setBytes(&params, length: MemoryLayout<PTFrameUniforms>.stride, index: 0)
        encoder.setAccelerationStructure(prepared.tlas, bufferIndex: 1)
        encoder.setBuffer(prepared.vertexBuffer, offset: 0, index: 2)
        encoder.setBuffer(prepared.indexBuffer, offset: 0, index: 3)
        encoder.setBuffer(prepared.submeshBuffer, offset: 0, index: 4)
        encoder.setBuffer(prepared.instanceBuffer, offset: 0, index: 5)
        encoder.setBuffer(prepared.materialBuffer, offset: 0, index: 6)
        encoder.setBuffer(prepared.lightBuffer, offset: 0, index: 7)
        if let sky = prepared.skyAim { encoder.setBuffer(sky.buffer, offset: 0, index: 16) }
        if var wet = prepared.wetGround { encoder.setBytes(&wet, length: MemoryLayout<WeatherCoverUniforms>.stride, index: 17) }
        encoder.setBuffer(prepared.lightShapes ?? dummyPasses.buffer, offset: 0, index: 15)
        encoder.setBuffer(passes?.program ?? dummyPasses.buffer, offset: 0, index: 14)
        encoder.setBuffer((passes ?? dummyPasses).buffer, offset: 0, index: 25)
        var visibilityMode: UInt32 = audit == nil ? 0 : (verifySamples > 0 ? 2 : 1)
        encoder.setBuffer(audit?.buffer ?? dummyPasses.buffer, offset: audit == nil ? 0 : 256, index: 11)
        encoder.setBuffer(audit?.buffer ?? dummyPasses.buffer, offset: 0, index: 12)
        if let counting {
            visibilityMode = 3
            encoder.setBuffer(counting.chosen, offset: 0, index: 11)
            encoder.setBuffer(counting.counts, offset: 0, index: 12)
        }
        encoder.setBytes(&visibilityMode, length: 4, index: 13)
        var firstRow = UInt32(rowRange?.lowerBound ?? 0)
        encoder.setBytes(&firstRow, length: MemoryLayout<UInt32>.stride, index: 8)

        encoder.setTexture(accumBeauty, index: 0)
        encoder.setTexture(aovAlbedo, index: 1)
        encoder.setTexture(aovNormal, index: 2)
        encoder.setTexture(aovDepth, index: 3)
        encoder.setTexture(prepared.hdriTexture, index: 4)
        encoder.setTexture(prepared.maps.texture(.base), index: 5)
        encoder.setTexture(prepared.maps.texture(.normal), index: 6)
        encoder.setTexture(prepared.maps.texture(.combined), index: 7)
        encoder.setTexture(prepared.maps.texture(.emission), index: 8)
        encoder.setTexture(prepared.maps.texture(.occlusion), index: 12)
        var empty = SIMD2<UInt32>.zero
        if let coordinates = prepared.maps.coordinates {
            encoder.setBuffer(coordinates, offset: 0, index: 9)
        } else {
            encoder.setBytes(&empty, length: 8, index: 9)
        }
        if let tiles = prepared.maps.tileTable {
            encoder.setBuffer(tiles, offset: 0, index: 10)
        } else {
            encoder.setBytes(&empty, length: 8, index: 10)
        }
        encoder.setSamplerState(resourceCache.hdriSampler, index: 0)
        encoder.setSamplerState(prepared.baseColorSampler, index: 1)
        if let volumes = prepared.volumes {
            let smooth = volumes.smooth(cache: resourceCache)
            var set = volumes.set(interactive: interactive, lights: min(ShaderConstants.maxLights, Int(prepared.lightCount)), smooth: smooth != nil)
            encoder.setBytes(&set, length: MemoryLayout<VolumeSet>.stride, index: 26)
            encoder.setTextures(volumes.density, range: 13..<29)
            encoder.setTextures(volumes.heat, range: 29..<45)
            encoder.setTextures(smooth?.density ?? volumes.density, range: 45..<61)
            encoder.setTextures(smooth?.heat ?? volumes.heat, range: 61..<77)
        }

        let tg = Self.tileThreadgroupSize(for: pipeline)
        let grid = MTLSize(width: Int(frameUniforms.width), height: rowRange?.count ?? Int(frameUniforms.height), depth: max(1, counting?.samples ?? verifySamples))
        encoder.dispatchThreads(grid, threadsPerThreadgroup: tg)
        encoder.endEncoding()
    }

    /// Prepares a scene for counting what the camera sees first. The result encodes some rows and samples of it.
    func firstHits(packet: RenderPacket, width: Int, height: Int, area: FilmRegion, lens: PathTracerSettings, recovery: TraceRecovery,
                   isCancelled: @Sendable () -> Bool) throws -> (_ commands: any MTLCommandBuffer, _ rows: Range<Int>, _ start: Int, _ counting: FirstHitCounts) throws -> Void {
        let prepared = try prepareScene(packet: packet, forRender: true, recovery: recovery, isCancelled: isCancelled)
        let lens = lens.focused(by: packet.activeCamera)
        // Bound, but neither read nor written while counting.
        func unused(_ format: MTLPixelFormat) throws -> any MTLTexture {
            try makeTexture(pixelFormat: format, width: 1, height: 1, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.PT.Unused")
        }
        let color = try unused(.rgba32Float), albedo = try unused(.rgba16Float), normal = try unused(.rgba16Float), depth = try unused(.r32Float)
        var uniforms = buildFrameUniforms(packet: packet, prepared: prepared, width: area.width, height: area.height, maxBounces: 1, apertureFStop: lens.apertureFStop,
                                          focusDistance: lens.focusDistance, transparentBackground: true, seed: 0x9E37_79B9)
        uniforms.tileInfo = SIMD4(UInt32(area.x), UInt32(area.y), UInt32(width), UInt32(height))
        uniforms.cameraWorld.w = 0
        (uniforms.shutterParams.y, uniforms.shutterParams.z, uniforms.shutterParams.w) = (0, 0, 0)
        return { [self] commands, rows, start, counting in
            var uniforms = uniforms
            uniforms.passInfo = [0, UInt32(area.width * area.height), UInt32(start), PTTransportPasses.light(units: packet.calibratedLighting, surfaces: packet.realisticSurfaces)]
            try encodePathTraceSample(commandBuffer: commands, prepared: prepared, frameUniforms: uniforms, accumBeauty: color, aovAlbedo: albedo, aovNormal: normal,
                                      aovDepth: depth, rowRange: rows, counting: counting)
        }
    }

    private func encodeWavefrontSample(
        commandBuffer: any MTLCommandBuffer,
        wfPipes: WavefrontPipelines,
        wfBufs: WavefrontBuffers, maxPathsPerStrip: Int,
        needs: TracingKernel.Needs,
        prepared: PreparedScene,
        frameUniforms: PTFrameUniforms,
        accumBeauty: any MTLTexture,
        aovAlbedo: any MTLTexture,
        aovNormal: any MTLTexture,
        aovDepth: any MTLTexture,
        rowRange: Range<Int>?,
        sampleCount: Int,
        sampleStep: Int
    ) throws {
        let spec = try wfPipes.specialized(for: needs)
        let bounce0PSO = spec.bounce0
        let intersectPSO = spec.intersect
        let settleTiesPSO = spec.settleTies
        let shadePSO = spec.shade
        let shadowPSO = spec.shadow

        guard let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw PolyMetalError.commandExecutionFailed("Could not create a wavefront path trace encoder.")
        }
        encoder.label = "MacPoly.PT.Wavefront.\(frameUniforms.sampleIndex)"

        if !prepared.referencedBLASes.isEmpty {
            encoder.useResources(prepared.referencedBLASes, usage: .read)
        }

        let width = Int(frameUniforms.width)
        let totalStartRow = rowRange?.lowerBound ?? 0
        let totalRows = rowRange?.count ?? Int(frameUniforms.height)
        let batch = max(1, sampleCount)
        let step = max(1, sampleStep)

        // Bounce 0 traces shadow rays inline, so shadowQueue is only used on bounces >= 1.
        let isCalibrated = frameUniforms.passInfo.w != 0
        // Split sample batch into sub-batches if a single row * batch would overflow shadowQueue or path pool.
        let subBatchCap = max(1, min(batch, maxPathsPerStrip / max(1, width)))
        let maxRowsPerStrip = max(1, maxPathsPerStrip / max(1, width * subBatchCap))

        let maxBounces = max(1, min(16, Int(frameUniforms.maxBounces)))
        let maxIterations = prepared.hasRefractiveOrPortal
            ? max(maxBounces, isCalibrated ? 16 : maxBounces) + 2
            : maxBounces

        var params = frameUniforms
        params.sampling.x = UInt32(subBatchCap)
        params.sampling.y = UInt32(step)

        // Bind invariant scene & wavefront buffers once across all sub-strips
        encoder.setBytes(&params, length: MemoryLayout<PTFrameUniforms>.stride, index: 0)
        encoder.setAccelerationStructure(prepared.tlas, bufferIndex: 1)
        encoder.setBuffer(prepared.vertexBuffer, offset: 0, index: 2)
        encoder.setBuffer(prepared.indexBuffer, offset: 0, index: 3)
        encoder.setBuffer(prepared.submeshBuffer, offset: 0, index: 4)
        encoder.setBuffer(prepared.instanceBuffer, offset: 0, index: 5)
        encoder.setBuffer(prepared.materialBuffer, offset: 0, index: 6)
        encoder.setBuffer(prepared.lightBuffer, offset: 0, index: 7)
        var empty = SIMD2<UInt32>.zero
        if let coordinates = prepared.maps.coordinates {
            encoder.setBuffer(coordinates, offset: 0, index: 9)
        } else {
            encoder.setBytes(&empty, length: 8, index: 9)
        }
        if let tiles = prepared.maps.tileTable {
            encoder.setBuffer(tiles, offset: 0, index: 10)
        } else {
            encoder.setBytes(&empty, length: 8, index: 10)
        }
        encoder.setBuffer(prepared.lightShapes ?? dummyPasses.buffer, offset: 0, index: 15)

        if let sky = prepared.skyAim { encoder.setBuffer(sky.buffer, offset: 0, index: 13) }
        encoder.setBuffer(wfBufs.ctrl, offset: 0, index: 16)
        encoder.setBuffer(wfBufs.raysA, offset: 0, index: 17)
        encoder.setBuffer(wfBufs.raysB, offset: 0, index: 18)
        encoder.setBuffer(wfBufs.queueA, offset: 0, index: 19)
        encoder.setBuffer(wfBufs.queueB, offset: 0, index: 20)
        encoder.setBuffer(wfBufs.rayBins, offset: 0, index: 21)
        encoder.setBuffer(wfBufs.hits, offset: 0, index: 22)
        encoder.setBuffer(wfBufs.pathRadiance, offset: 0, index: 23)
        encoder.setBuffer(wfBufs.pathThroughput, offset: 0, index: 24)
        encoder.setBuffer(wfBufs.pathRng, offset: 0, index: 25)
        encoder.setBuffer(wfBufs.pathAux, offset: 0, index: 26)
        encoder.setBuffer(wfBufs.pathInside, offset: 0, index: 27)
        encoder.setBuffer(wfBufs.shadowQueue, offset: 0, index: 28)
        encoder.setBuffer(wfBufs.pathAov, offset: 0, index: 29)
        encoder.setBuffer(wfBufs.pathDepth, offset: 0, index: 30)

        encoder.setTexture(accumBeauty, index: 0)
        encoder.setTexture(aovAlbedo, index: 1)
        encoder.setTexture(aovNormal, index: 2)
        encoder.setTexture(aovDepth, index: 3)
        encoder.setTexture(prepared.hdriTexture, index: 4)
        encoder.setTexture(prepared.maps.texture(.base), index: 5)
        encoder.setTexture(prepared.maps.texture(.normal), index: 6)
        encoder.setTexture(prepared.maps.texture(.combined), index: 7)
        encoder.setTexture(prepared.maps.texture(.emission), index: 8)
        encoder.setTexture(prepared.maps.texture(.occlusion), index: 12)
        encoder.setSamplerState(resourceCache.hdriSampler, index: 0)
        encoder.setSamplerState(prepared.baseColorSampler, index: 1)

        let tg128 = MTLSize(width: 128, height: 1, depth: 1)
        let tg64 = MTLSize(width: 64, height: 1, depth: 1)
        let oneTG = MTLSize(width: 1, height: 1, depth: 1)
        let tgRaygen = MTLSize(width: 8, height: 4, depth: 1)
        let tgAccum = MTLSize(width: 16, height: 8, depth: 1)

        var batchOffset = 0
        while batchOffset < batch {
            let curBatch = min(subBatchCap, batch - batchOffset)
            if batchOffset > 0 || curBatch != subBatchCap {
                params.sampleIndex = frameUniforms.sampleIndex + UInt32(batchOffset * step)
                params.sampling.x = UInt32(curBatch)
                encoder.setBytes(&params, length: MemoryLayout<PTFrameUniforms>.stride, index: 0)
            }
            var rowOffset = 0
            while rowOffset < totalRows {
                let stripRows = min(maxRowsPerStrip, totalRows - rowOffset)
                var wfUniforms = WFChunkUniforms(
                    stripRowStart: UInt32(totalStartRow + rowOffset),
                    stripRowCount: UInt32(stripRows),
                    batchCount: UInt32(curBatch),
                    batchStep: UInt32(step),
                    maxPaths: UInt32(wfBufs.maxPaths),
                    maxShadowRays: UInt32(wfBufs.maxShadowRays),
                    bounceIndex: 0
                )
                encoder.setBytes(&wfUniforms, length: MemoryLayout<WFChunkUniforms>.stride, index: 8)

                // 0. Clear control counters & bin histogram (only needed if bounces >= 1 will run)
                if maxIterations > 1 {
                    encoder.setComputePipelineState(wfPipes.initStrip)
                    encoder.dispatchThreadgroups(oneTG, threadsPerThreadgroup: tg64)
                }

                // 1. Fused Bounce 0 (raygen + coherent primary intersect + inline bounce-0 shadows + BSDF + bounce-1 compaction)
                encoder.setBuffer(wfBufs.pathThroughput, offset: 0, index: 24)
                encoder.setComputePipelineState(bounce0PSO)
                let rgGroups = MTLSize(width: (width + 7) / 8, height: (stripRows + 3) / 4, depth: curBatch)
                encoder.dispatchThreadgroups(rgGroups, threadsPerThreadgroup: tgRaygen)

                // 2. Indirect wavefront bounce loop for bounces 1 ..< maxIterations (zero CPU sync)
                if maxIterations > 1 {
                    // Prepare 64-bin octahedral prefix sum + bounce-1 indirect args, then sort bounce-1 rays into raysA/queueA
                    encoder.setComputePipelineState(wfPipes.prepNext)
                    encoder.dispatchThreadgroups(oneTG, threadsPerThreadgroup: tg64)

                    encoder.setComputePipelineState(wfPipes.scatter)
                    encoder.dispatchThreadgroups(indirectBuffer: wfBufs.ctrl, indirectBufferOffset: 52, threadsPerThreadgroup: tg128)

                    for iter in 1..<maxIterations {
                        // 2a. Ultra-lean RTU intersection on sorted 24B rays (ZERO intersection_query!)
                        encoder.setComputePipelineState(intersectPSO)
                        encoder.dispatchThreadgroups(indirectBuffer: wfBufs.ctrl, indirectBufferOffset: 16, threadsPerThreadgroup: tg128)

                        // 2a'. Resolve the queued edge and layer ties.
                        encoder.setComputePipelineState(wfPipes.prepTies)
                        encoder.dispatchThreadgroups(oneTG, threadsPerThreadgroup: tg64)
                        encoder.setComputePipelineState(settleTiesPSO)
                        encoder.dispatchThreadgroups(indirectBuffer: wfBufs.ctrl, indirectBufferOffset: 856, threadsPerThreadgroup: tg64)

                        // 2b. Bounce >= 1 shading + NEE shadow emission + BSDF + octant histogram
                        encoder.setBuffer(wfBufs.pathThroughput, offset: 0, index: 24)
                        encoder.setComputePipelineState(shadePSO)
                        encoder.dispatchThreadgroups(indirectBuffer: wfBufs.ctrl, indirectBufferOffset: 28, threadsPerThreadgroup: tg128)

                        // 2c. Prepare shadow indirect args + 64-bin octahedral prefix sum + next-bounce indirect args
                        encoder.setComputePipelineState(wfPipes.prepNext)
                        encoder.dispatchThreadgroups(oneTG, threadsPerThreadgroup: tg64)

                        // 2d. The head of each shadow chain owns its path's radiance at slot 23.
                        encoder.setComputePipelineState(shadowPSO)
                        encoder.dispatchThreadgroups(indirectBuffer: wfBufs.ctrl, indirectBufferOffset: 40, threadsPerThreadgroup: tg128)

                        // 2e. 64-bin octahedral directional ray sorting into raysA/queueA for next bounce
                        if iter + 1 < maxIterations {
                            encoder.setComputePipelineState(wfPipes.scatter)
                            encoder.dispatchThreadgroups(indirectBuffer: wfBufs.ctrl, indirectBufferOffset: 52, threadsPerThreadgroup: tg128)
                        }
                    }
                }

                // 3. Accumulate all batch samples per pixel once
                encoder.setBuffer(wfBufs.pathThroughput, offset: 0, index: 24)
                encoder.setComputePipelineState(wfPipes.accumulate)
                encoder.dispatchThreads(MTLSize(width: width, height: stripRows, depth: 1), threadsPerThreadgroup: tgAccum)

                rowOffset += stripRows
            }
            batchOffset += curBatch
        }

        encoder.endEncoding()
    }

    // A missing encoder would leave the output texture unwritten. Fail
    // before a tile can be consumed or saved as a valid checkpoint.
    private func postEncoder(_ commands: any MTLCommandBuffer, label: String) throws -> any MTLComputeCommandEncoder {
        guard let encoder = makePostEncoder(commands, label) else {
            throw PolyMetalError.commandExecutionFailed("Could not create the \(label) encoder.")
        }
        encoder.label = label
        return encoder
    }

    func encodeAtrousDenoiser(
        commandBuffer: any MTLCommandBuffer,
        inputBeauty: any MTLTexture,
        pingTexture: any MTLTexture,
        pongTexture: any MTLTexture,
        aovAlbedo: any MTLTexture,
        aovNormal: any MTLTexture,
        aovDepth: any MTLTexture,
        stepSizes: [Int32],
        only: Int? = nil
    ) throws -> any MTLTexture {
        let width = inputBeauty.width
        let height = inputBeauty.height
        var currentInput: any MTLTexture = inputBeauty
        var currentOutput: any MTLTexture = pingTexture

        for (passIdx, step) in stepSizes.enumerated() {
            if passIdx == 0 {
                currentInput = inputBeauty
                currentOutput = pingTexture
            } else if passIdx % 2 == 1 {
                currentInput = pingTexture
                currentOutput = pongTexture
            } else {
                currentInput = pongTexture
                currentOutput = pingTexture
            }

            if let only, only != passIdx { continue }
            let encoder = try postEncoder(commandBuffer, label: "MacPoly.PT.AtrousDenoise.Step\(step)")
            encoder.setComputePipelineState(denoisePipeline)

            // Gently tighten color edge-stopping at coarser wavelet scales to preserve lighting edges
            let phiColor: Float = 2.6 * pow(0.85, Float(passIdx))
            var uniforms = PTDenoiseUniforms(
                width: UInt32(width),
                height: UInt32(height),
                stepSize: step,
                passIndex: UInt32(passIdx),
                phiColor: phiColor,
                phiNormal: 64.0,
                phiDepth: 1.5,
                phiAlbedo: 0.20
            )
            encoder.setBytes(&uniforms, length: MemoryLayout<PTDenoiseUniforms>.stride, index: 0)
            encoder.setTexture(currentInput, index: 0)
            encoder.setTexture(aovAlbedo, index: 1)
            encoder.setTexture(aovNormal, index: 2)
            encoder.setTexture(aovDepth, index: 3)
            encoder.setTexture(currentOutput, index: 4)

            let tg = Self.tileThreadgroupSize(for: denoisePipeline)
            let grid = MTLSize(width: width, height: height, depth: 1)
            encoder.dispatchThreads(grid, threadsPerThreadgroup: tg)
            encoder.endEncoding()
        }

        return currentOutput
    }

    func encodeResolveSRGB(
        commandBuffer: any MTLCommandBuffer,
        linearBeauty: any MTLTexture,
        outputSRGB: any MTLTexture,
        exposureStops: Double,
        transparentBackground: Bool,
        applyToneMap: Bool,
        encodeSRGB: Bool,
        toneMapper: ToneMapperMode = .aces,
        anamorphicGlare: Double = 0.0,
        chromaticAberration: Double = 0.0,
        vignetteIntensity: Double = 0.0,
        colorLook: ColorGradeLook = .neutral,
        filmGrain: Double = 0.0, tileInfo: SIMD4<UInt32>? = nil
    ) throws {
        let encoder = try postEncoder(commandBuffer, label: "MacPoly.PT.ResolveSRGB")
        encoder.setComputePipelineState(resolvePipeline)

        var flags: UInt32 = 0
        if transparentBackground { flags |= PTResolveUniforms.flagTransparent }
        if applyToneMap { flags |= PTResolveUniforms.flagToneMap }
        if encodeSRGB { flags |= PTResolveUniforms.flagEncodeSRGB }
        flags |= ((toneMapper.shaderCode & 0x3) << 3)
        flags |= ((colorLook.shaderCode & 0x7) << 5)
        let glareByte = UInt32(max(0.0, min(1.0, anamorphicGlare)) * 255.0 + 0.5)
        let caByte = UInt32(max(0.0, min(1.0, chromaticAberration)) * 255.0 + 0.5)
        let vigByte = UInt32(max(0.0, min(1.0, vignetteIntensity)) * 255.0 + 0.5)
        let grainByte = UInt32(max(0.0, min(1.0, filmGrain)) * 255.0 + 0.5)
        flags |= ((glareByte & 0xFF) << 8)
        flags |= ((caByte & 0xFF) << 16)
        flags |= ((vigByte & 0xFF) << 24)

        let packedWidth = (UInt32(outputSRGB.width) & 0xFFFF) | ((colorLook.shaderCode & 8) << 13) | ((grainByte & 0xFF) << 24)
        var uniforms = PTResolveUniforms(
            width: packedWidth,
            height: UInt32(outputSRGB.height),
            exposureLinear: Float(exp2(exposureStops)),
            flags: flags,
            tileInfo: tileInfo ?? SIMD4(0, 0, UInt32(outputSRGB.width), UInt32(outputSRGB.height))
        )
        encoder.setBytes(&uniforms, length: MemoryLayout<PTResolveUniforms>.stride, index: 0)
        encoder.setTexture(linearBeauty, index: 0)
        encoder.setTexture(outputSRGB, index: 1)

        let tg = Self.tileThreadgroupSize(for: resolvePipeline)
        let grid = MTLSize(width: outputSRGB.width, height: outputSRGB.height, depth: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: tg)
        encoder.endEncoding()
    }

    private func encodeDepthProjection(
        commandBuffer: any MTLCommandBuffer,
        frameUniforms: PTFrameUniforms,
        aovDepth: any MTLTexture,
        depthTarget: any MTLTexture
    ) {
        let passDesc = MTLRenderPassDescriptor()
        passDesc.depthAttachment.texture = depthTarget
        passDesc.depthAttachment.loadAction = .clear
        passDesc.depthAttachment.storeAction = .store
        passDesc.depthAttachment.clearDepth = 1.0

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDesc) else { return }
        encoder.label = "MacPoly.PT.DepthProject"
        encoder.setRenderPipelineState(depthProjectPipeline)
        encoder.setDepthStencilState(depthAlwaysWriteState)
        encoder.setCullMode(.none)

        var params = frameUniforms
        encoder.setFragmentBytes(&params, length: MemoryLayout<PTFrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(aovDepth, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    // MARK: - AOV & 32-bit Linear Float HDR TIFF Encoding

    func encodeAOVBundle(
        linearBeautyTexture: any MTLTexture,
        albedoTexture: any MTLTexture,
        normalTexture: any MTLTexture,
        depthTexture: any MTLTexture,
        width: Int,
        height: Int,
        transparentBackground: Bool
    ) throws -> PathTraceAOVBundle {
        let pixelCount = width * height
        let region = MTLRegionMake2D(0, 0, width, height)

        // Read all 4 shared-memory GPU textures once on caller, then convert & encode all 4 AOVs in parallel!
        var albedoHalf = [Float16](repeating: 0, count: pixelCount * 4)
        albedoHalf.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                albedoTexture.getBytes(base, bytesPerRow: width * 8, from: region, mipmapLevel: 0)
            }
        }
        var normalHalf = [Float16](repeating: 0, count: pixelCount * 4)
        normalHalf.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                normalTexture.getBytes(base, bytesPerRow: width * 8, from: region, mipmapLevel: 0)
            }
        }
        var depthFloats = [Float](repeating: 0, count: pixelCount)
        depthFloats.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                depthTexture.getBytes(base, bytesPerRow: width * MemoryLayout<Float>.stride, from: region, mipmapLevel: 0)
            }
        }
        var linearFloatRGBA = [Float](repeating: 0, count: pixelCount * 4)
        linearFloatRGBA.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                linearBeautyTexture.getBytes(
                    base,
                    bytesPerRow: width * 4 * MemoryLayout<Float>.stride,
                    from: region,
                    mipmapLevel: 0
                )
            }
        }

        let albedoRO = albedoHalf
        let normalRO = normalHalf
        let depthRO = depthFloats
        let beautyRO = linearFloatRGBA

        let encoded: [Result<Data, any Error>] = ParallelWork.map(count: 4) { idx in
            switch idx {
            case 0:
                // 1. Albedo AOV PNG (linear -> sRGB 8-bit)
                var albedoRGBA8 = [UInt8](repeating: 255, count: pixelCount * 4)
                for i in 0..<pixelCount {
                    let b = i * 4
                    albedoRGBA8[b + 0] = Self.linearToSRGBUInt8(Float(albedoRO[b + 0]))
                    albedoRGBA8[b + 1] = Self.linearToSRGBUInt8(Float(albedoRO[b + 1]))
                    albedoRGBA8[b + 2] = Self.linearToSRGBUInt8(Float(albedoRO[b + 2]))
                    albedoRGBA8[b + 3] = 255
                }
                return Result {
                    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: albedoRGBA8, width: width, height: height, transparentBackground: false)
                }
            case 1:
                // 2. World Normal AOV PNG (world normal [-1, 1] -> [0, 255], miss -> black)
                var normalRGBA8 = [UInt8](repeating: 255, count: pixelCount * 4)
                for i in 0..<pixelCount {
                    let b = i * 4
                    if Float(normalRO[b + 3]) > 0.5 {
                        let nRaw = SIMD3<Float>(Float(normalRO[b + 0]), Float(normalRO[b + 1]), Float(normalRO[b + 2]))
                        let n = simd_length_squared(nRaw) > 1e-8 ? simd_normalize(nRaw) : SIMD3<Float>(0, 1, 0)
                        normalRGBA8[b + 0] = Self.unitToUInt8(n.x * 0.5 + 0.5)
                        normalRGBA8[b + 1] = Self.unitToUInt8(n.y * 0.5 + 0.5)
                        normalRGBA8[b + 2] = Self.unitToUInt8(n.z * 0.5 + 0.5)
                    } else {
                        normalRGBA8[b + 0] = 0
                        normalRGBA8[b + 1] = 0
                        normalRGBA8[b + 2] = 0
                    }
                    normalRGBA8[b + 3] = 255
                }
                return Result {
                    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: normalRGBA8, width: width, height: height, transparentBackground: false)
                }
            case 2:
                // 3. Linear Depth AOV PNG (normalized monotonic depth: bright near, dark far, 0 on miss)
                var minDepth: Float = .greatestFiniteMagnitude
                var maxDepth: Float = 0.0
                for d in depthRO where d.isFinite && d > 1e-5 {
                    if d < minDepth { minDepth = d }
                    if d > maxDepth { maxDepth = d }
                }
                let hasValidDepth = minDepth <= maxDepth && maxDepth > 1e-5
                let nearRef = hasValidDepth ? (minDepth * 0.9) : 0.0
                let farRef = hasValidDepth ? max(maxDepth * 1.05, nearRef + 0.1) : 1.0
                let depthSpan = max(farRef - nearRef, 1e-4)

                var depthRGBA8 = [UInt8](repeating: 255, count: pixelCount * 4)
                for i in 0..<pixelCount {
                    let b = i * 4
                    let d = depthRO[i]
                    let g: UInt8
                    if hasValidDepth && d.isFinite && d > 1e-5 {
                        g = Self.unitToUInt8(1.0 - min(max((d - nearRef) / depthSpan, 0.0), 1.0))
                    } else {
                        g = 0
                    }
                    depthRGBA8[b + 0] = g
                    depthRGBA8[b + 1] = g
                    depthRGBA8[b + 2] = g
                    depthRGBA8[b + 3] = 255
                }
                return Result {
                    try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: depthRGBA8, width: width, height: height, transparentBackground: false)
                }
            default:
                // 4. 32-bit Float Linear HDR RGBA TIFF (UTType.tiff + CGColorSpace.linearSRGB)
                var cleaned = beautyRO
                for i in 0..<pixelCount {
                    let b = i * 4
                    var r = cleaned[b + 0]
                    var g = cleaned[b + 1]
                    var bl = cleaned[b + 2]
                    var a = transparentBackground ? min(max(cleaned[b + 3], 0.0), 1.0) : 1.0
                    if !r.isFinite || r < 0.0 { r = 0.0 }
                    if !g.isFinite || g < 0.0 { g = 0.0 }
                    if !bl.isFinite || bl < 0.0 { bl = 0.0 }
                    if !a.isFinite { a = transparentBackground ? 0.0 : 1.0 }
                    if transparentBackground && a > 1e-5 {
                        r /= a; g /= a; bl /= a
                    } else if transparentBackground && a <= 1e-5 {
                        r = 0.0; g = 0.0; bl = 0.0; a = 0.0
                    }
                    cleaned[b + 0] = r
                    cleaned[b + 1] = g
                    cleaned[b + 2] = bl
                    cleaned[b + 3] = a
                }
                return Result {
                    try Self.encodeLinearHDR32FloatTIFF(floatRGBA: cleaned, width: width, height: height)
                }
            }
        }

        return PathTraceAOVBundle(
            albedoPNG: try encoded[0].get(),
            normalPNG: try encoded[1].get(),
            depthPNG: try encoded[2].get(),
            linearHDRTIFF: try encoded[3].get()
        )
    }

    /// Register-heavy kernels can report a different thread limit for each pipeline.
    static func tileThreadgroupSize(for pipeline: any MTLComputePipelineState) -> MTLSize {
        tileThreadgroupSize(maxThreads: pipeline.maxTotalThreadsPerThreadgroup,
                            executionWidth: pipeline.threadExecutionWidth)
    }

    static func tileThreadgroupSize(maxThreads: Int, executionWidth: Int) -> MTLSize {
        if maxThreads >= 128 { return MTLSize(width: 16, height: 8, depth: 1) }
        if maxThreads >= 64 { return MTLSize(width: 8, height: 8, depth: 1) }
        let width = max(1, min(executionWidth, maxThreads))
        return MTLSize(width: width, height: max(1, maxThreads / width), depth: 1)
    }

    public static func encodeLinearHDR32FloatTIFF(
        floatRGBA: [Float],
        width: Int,
        height: Int
    ) throws -> Data {
        guard width > 0, height > 0, floatRGBA.count == width * height * 4 else {
            throw PolyMetalError.imageEncodingFailed("Linear HDR float buffer size mismatch for \(width)x\(height).")
        }
        guard let linearSpace = CGColorSpace(name: CGColorSpace.linearSRGB) else {
            throw PolyMetalError.imageEncodingFailed("Failed to create linearSRGB CGColorSpace.")
        }

        let bytesPerRow = width * 4 * MemoryLayout<Float>.stride
        let rawData: Data = floatRGBA.withUnsafeBytes { Data($0) }
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.last.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGImageByteOrderInfo.order32Host.rawValue
        )

        guard let provider = CGDataProvider(data: rawData as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 32,
                  bitsPerPixel: 128,
                  bytesPerRow: bytesPerRow,
                  space: linearSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            throw PolyMetalError.imageEncodingFailed("Failed to construct 32-bit float linear CGImage.")
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.tiff.identifier as CFString,
            1,
            nil
        ) else {
            throw PolyMetalError.imageEncodingFailed("Failed to create TIFF CGImageDestination.")
        }

        // Uncompressed IEEE 754 32-bit float TIFF for lossless linear HDR pipeline compatibility
        let tiffDict: [CFString: Any] = [
            kCGImagePropertyTIFFCompression: 1
        ]
        let properties: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: tiffDict
        ]

        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw PolyMetalError.imageEncodingFailed("Failed to finalize 32-bit float linear HDR TIFF.")
        }
        return mutableData as Data
    }

    private static func linearToSRGBUInt8(_ c: Float) -> UInt8 {
        let v = c.isFinite ? min(max(c, 0.0), 1.0) : 0.0
        let srgb: Float = (v <= 0.0031308) ? (v * 12.92) : (1.055 * pow(v, 1.0 / 2.4) - 0.055)
        return unitToUInt8(srgb)
    }

    private static func unitToUInt8(_ v: Float) -> UInt8 {
        let clamped = v.isFinite ? min(max(v, 0.0), 1.0) : 0.0
        return UInt8(min(255, max(0, Int((clamped * 255.0).rounded()))))
    }

    // MARK: - Low-Level Metal Resource Helpers

    func makeTexture(
        pixelFormat: MTLPixelFormat,
        width: Int,
        height: Int,
        usage: MTLTextureUsage,
        storage: MTLStorageMode,
        label: String
    ) throws -> any MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = usage
        desc.storageMode = storage
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw PolyMetalError.textureAllocationFailed(width: width, height: height)
        }
        tex.label = label
        return tex
    }

    private func makeSharedBuffer<T>(array: [T], label: String) throws -> any MTLBuffer {
        let byteLen = max(array.count * MemoryLayout<T>.stride, 16)
        guard let buf = device.makeBuffer(length: byteLen, options: .storageModeShared) else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate Metal buffer '\(label)' (\(byteLen) bytes).")
        }
        buf.label = label
        if !array.isEmpty {
            array.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    buf.contents().copyMemory(from: base, byteCount: raw.count)
                }
            }
        }
        return buf
    }

    private static func buildDummyAccelerationStructures(
        device: any MTLDevice,
        queue: any MTLCommandQueue,
        simulatedFailure: ((any MTLCommandBuffer) -> NSError?)?
    ) throws -> (any MTLAccelerationStructure, any MTLAccelerationStructure) {
        let verts: [SIMD3<Float>] = [
            SIMD3<Float>(0, 0, 0),
            SIMD3<Float>(0, 0, 0),
            SIMD3<Float>(0, 0, 0)
        ]
        guard let vBuf = device.makeBuffer(
            bytes: verts,
            length: verts.count * MemoryLayout<SIMD3<Float>>.stride,
            options: .storageModeShared
        ) else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate dummy ray tracing vertex buffer.")
        }

        let geom = MTLAccelerationStructureTriangleGeometryDescriptor()
        geom.vertexBuffer = vBuf
        geom.vertexFormat = .float3
        geom.vertexStride = MemoryLayout<SIMD3<Float>>.stride
        geom.triangleCount = 1
        geom.opaque = true

        let blasDesc = MTLPrimitiveAccelerationStructureDescriptor()
        blasDesc.geometryDescriptors = [geom]
        let blasSizes = device.accelerationStructureSizes(descriptor: blasDesc)

        guard let blas = device.makeAccelerationStructure(size: max(blasSizes.accelerationStructureSize, 256)),
              let blasScratch = device.makeBuffer(length: max(blasSizes.buildScratchBufferSize, 256), options: .storageModePrivate) else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate dummy BLAS.")
        }
        blas.label = "MacPoly.PT.DummyBLAS"

        var instDesc = MTLAccelerationStructureInstanceDescriptor()
        instDesc.accelerationStructureIndex = 0
        instDesc.mask = 0x00 // Never intersected
        instDesc.options = .opaque
        instDesc.transformationMatrix = MTLPackedFloat4x3(columns: (
            MTLPackedFloat3Make(1, 0, 0),
            MTLPackedFloat3Make(0, 1, 0),
            MTLPackedFloat3Make(0, 0, 1),
            MTLPackedFloat3Make(0, 0, 0)
        ))
        guard let instBuf = device.makeBuffer(
            bytes: &instDesc,
            length: MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride,
            options: .storageModeShared
        ) else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate dummy TLAS instance buffer.")
        }

        let tlasDesc = MTLInstanceAccelerationStructureDescriptor()
        tlasDesc.instancedAccelerationStructures = [blas]
        tlasDesc.instanceCount = 1
        tlasDesc.instanceDescriptorBuffer = instBuf
        tlasDesc.instanceDescriptorStride = MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride
        let tlasSizes = device.accelerationStructureSizes(descriptor: tlasDesc)

        guard let tlas = device.makeAccelerationStructure(size: max(tlasSizes.accelerationStructureSize, 256)),
              let tlasScratch = device.makeBuffer(length: max(tlasSizes.buildScratchBufferSize, 256), options: .storageModePrivate),
              let cmdBuf = queue.makeCommandBuffer(),
              let accel = cmdBuf.makeAccelerationStructureCommandEncoder() else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate dummy TLAS.")
        }
        tlas.label = "MacPoly.PT.DummyTLAS"
        cmdBuf.label = "MacPoly.PT.BuildDummy"

        accel.build(accelerationStructure: blas, descriptor: blasDesc, scratchBuffer: blasScratch, scratchBufferOffset: 0)
        accel.build(accelerationStructure: tlas, descriptor: tlasDesc, scratchBuffer: tlasScratch, scratchBufferOffset: 0)
        accel.endEncoding()
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        let simulated = simulatedFailure?(cmdBuf)
        try TraceBatchFailure.checkBuild(completed: cmdBuf.status == .completed && simulated == nil,
                                         error: cmdBuf.error ?? simulated, stage: "Placeholder")

        return (blas, tlas)
    }
}
