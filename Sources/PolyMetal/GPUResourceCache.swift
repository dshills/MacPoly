import simd
import Foundation
import CoreGraphics
import ImageIO
import Metal
import ObjectiveC
import os
import PolyCore
import PolyEvaluation
import PolyGeometry

// MARK: - GPU Cache Telemetry (ARCH-03)

public struct GPUCacheStats: Sendable, Equatable {
    public var residentMeshBufferBytes: Int
    public var residentTextureBytes: Int
    public var cachedMeshCount: Int
    public var cachedTextureCount: Int
    public var meshCacheHits: Int
    public var meshCacheMisses: Int
    public var textureCacheHits: Int
    public var textureCacheMisses: Int
    public var meshUploadBytes: UInt64 = 0
    /// Device-side copies, including staging-to-destination writes. Separate from CPU uploads.
    public var meshBlitBytes: UInt64 = 0
    public var reusedMeshBytes: UInt64 = 0
    public var instanceUploadBytes: UInt64 = 0
    public var residentPlacementBytes: Int = 0
    public var overlayUploadBytes: UInt64 = 0
    public var textureUploadBytes: UInt64 = 0
    public var uploadFailures: UInt64 = 0
    public var lastUploadError: String?
    public var lastFrameDrawCalls: Int
    public var lastFrameTriangleCount: Int
    public var lastFrameMilliseconds: Double

    public var totalResidentBytes: Int {
        residentMeshBufferBytes + residentTextureBytes + residentPlacementBytes
    }

    public init(
        residentMeshBufferBytes: Int = 0,
        residentTextureBytes: Int = 0,
        cachedMeshCount: Int = 0,
        cachedTextureCount: Int = 0,
        meshCacheHits: Int = 0,
        meshCacheMisses: Int = 0,
        textureCacheHits: Int = 0,
        textureCacheMisses: Int = 0,
        lastFrameDrawCalls: Int = 0,
        lastFrameTriangleCount: Int = 0,
        lastFrameMilliseconds: Double = 0.0
    ) {
        self.residentMeshBufferBytes = residentMeshBufferBytes
        self.residentTextureBytes = residentTextureBytes
        self.cachedMeshCount = cachedMeshCount
        self.cachedTextureCount = cachedTextureCount
        self.meshCacheHits = meshCacheHits
        self.meshCacheMisses = meshCacheMisses
        self.textureCacheHits = textureCacheHits
        self.textureCacheMisses = textureCacheMisses
        self.lastFrameDrawCalls = lastFrameDrawCalls
        self.lastFrameTriangleCount = lastFrameTriangleCount
        self.lastFrameMilliseconds = lastFrameMilliseconds
    }
}

// MARK: - Cached GPU Mesh Buffers

public struct GPUSubmeshRange: Sendable, Equatable {
    public let materialSlot: UInt32
    public let indexOffset: Int
    public let indexCount: Int

    public init(materialSlot: UInt32, indexOffset: Int, indexCount: Int) {
        self.materialSlot = materialSlot
        self.indexOffset = indexOffset
        self.indexCount = indexCount
    }
}

public final class GPUMeshBuffers: @unchecked Sendable {
    public let meshHash: String
    public let vertexBuffer: any MTLBuffer
    public let indexBuffer: (any MTLBuffer)?
    public let wireIndexBuffer: (any MTLBuffer)?
    public let submeshes: [GPUSubmeshRange]
    public let vertexCount: Int
    public let indexCount: Int
    public let wireIndexCount: Int
    public let byteSize: Int
    private let open: OpenSurfaces.Slots

    init(
        meshHash: String,
        vertexBuffer: any MTLBuffer,
        indexBuffer: (any MTLBuffer)?,
        wireIndexBuffer: (any MTLBuffer)?,
        submeshes: [GPUSubmeshRange],
        vertexCount: Int,
        indexCount: Int,
        wireIndexCount: Int,
        byteSize: Int,
        open: OpenSurfaces.Slots? = nil
    ) {
        self.open = open ?? OpenSurfaces.Slots()
        self.meshHash = meshHash
        self.vertexBuffer = vertexBuffer
        self.indexBuffer = indexBuffer
        self.wireIndexBuffer = wireIndexBuffer
        self.submeshes = submeshes
        self.vertexCount = vertexCount
        self.indexCount = indexCount
        self.wireIndexCount = wireIndexCount
        self.byteSize = byteSize
    }

    /// Whether the part with this material has no inside, so that both of its sides show. Only for buffers from an upload, not
    /// for one that the graphics chip still fills: those take over the answer from the mesh before.
    func isOpen(_ slot: UInt32) -> Bool {
        open.contains(slot) {
            guard let indexBuffer else { return [] }
            let vertices = vertexBuffer.contents().bindMemory(to: PGDisplayVertex.self, capacity: vertexCount)
            let indices = UnsafeBufferPointer(start: indexBuffer.contents().bindMemory(to: UInt32.self, capacity: indexCount), count: indexCount)
            return OpenSurfaces.slots(count: vertexCount, indices: indices, submeshes: submeshes) {
                let p = vertices[$0].position
                return SIMD3(p.x, p.y, p.z)
            }
        }
    }

    /// For a mesh that only moved, with the same triangles. Its open edges stay where they are.
    func openSlots(for indices: (any MTLBuffer)?, _ submeshes: [GPUSubmeshRange]) -> OpenSurfaces.Slots? {
        guard let indices, indices === indexBuffer, submeshes == self.submeshes, let first = submeshes.first else { return nil }
        // Found now, while these vertices are still at hand.
        _ = isOpen(first.materialSlot)
        return open
    }
}

// MARK: - GPU Resource Cache

public final class GPUResourceCache: @unchecked Sendable {
    let liveMaterials = LiveMaterialMaps()
    public static let defaultMaxTextureCacheBytes: Int = 512 * 1024 * 1024 // 512 MiB
    public static let defaultMaxMeshCacheBytes: Int = 512 * 1024 * 1024    // 512 MiB

    public let device: any MTLDevice

    // Built-in default & fallback textures
    public let whiteSRGBTexture: any MTLTexture
    public let whiteLinearTexture: any MTLTexture
    public let flatNormalTexture: any MTLTexture
    public let fallbackCheckerTexture: any MTLTexture
    public let fallbackHDRITexture: any MTLTexture
    public let defaultLinearSampler: any MTLSamplerState
    public let hdriSampler: any MTLSamplerState
    let volumeTextures = VolumeTextures()
    private let edgeLock = NSLock()
    private var knownEdges: [String: HardEdges?] = [:]

    /// The hard edges of a mesh, kept while materials change. Meshes that move in every frame push the others out now and then.
    func hardEdges(_ mesh: EvaluatedRenderMesh) -> HardEdges? {
        let key = mesh.renderCacheKey
        if let known = edgeLock.withLock({ knownEdges[key] }) { return known }
        let made = HardEdges(mesh)
        edgeLock.withLock {
            if knownEdges.count >= 256 { knownEdges.removeAll() }
            knownEdges[key] = .some(made)
        }
        return made
    }

    private let facetLock = NSLock()
    private var knownFacets: [String: [SIMD2<Float>]?] = [:]

    /// For tests: how many shapes were measured.
    var measuredFacets: Int { facetLock.withLock { knownFacets.count } }

    /// The roundness of flat facets, measured once for each shape. A figure that moves keeps what its resting mesh has.
    func drawnFacets(_ mesh: EvaluatedRenderMesh) -> [SIMD2<Float>]? {
        let key = mesh.rest?.contentHashHex ?? mesh.renderCacheKey
        if let known = facetLock.withLock({ knownFacets[key] }) { return known }
        let made: [SIMD2<Float>]?
        if let rest = mesh.rest, let shown = try? rest.triangulateDisplay().get().displayMesh, shown.vertexCount == mesh.displayMesh.vertexCount {
            let size = rest.bounds.max - rest.bounds.min
            made = withExtendedLifetime(shown) { DrawnFacets.bends(shown.vertices, shown.indices, reach: Float(size.max()) / 2) }
        } else if mesh.rest != nil {
            return DrawnFacets.bends(mesh)   // a sculpted figure has other corners than its resting mesh
        } else {
            made = DrawnFacets.bends(mesh)
        }
        facetLock.withLock {
            if knownFacets.count >= 256 { knownFacets.removeAll() }
            knownFacets[key] = .some(made)
        }
        return made
    }

    private struct TextureCacheKey: Hashable, Sendable {
        let sha256: String
        let isSRGB: Bool
    }

    private struct SamplerCacheKey: Hashable, Sendable {
        let wrapS: SamplerWrap
        let wrapT: SamplerWrap
        let minFilter: SamplerFilter
        let magFilter: SamplerFilter
    }

    private struct MeshEntry: @unchecked Sendable {
        let buffers: GPUMeshBuffers
        var lastAccess: UInt64
    }

    private struct TextureEntry: @unchecked Sendable {
        let texture: any MTLTexture
        let byteSize: Int
        var lastAccess: UInt64
    }

    private struct SamplerBox: @unchecked Sendable {
        let sampler: any MTLSamplerState
    }

    private struct TextureBox: @unchecked Sendable {
        let texture: any MTLTexture
    }

    // A draw keeps the original host uniform. This page contains only
    // the generation-dependent local data, reusable across camera changes.
    struct PlacementPage: @unchecked Sendable {
        let buffer: any MTLBuffer
        let positiveCount: Int
        let negativeCount: Int
        var selectedPlacement: simd_float4x4?
        var lastAccess: UInt64 = 0
    }

    private struct PlacementKey: Hashable {
        enum Content: Hashable {
            case batch(UInt64)
            case shared(generation: UInt64, firstPickID: UInt32, count: Int)
        }
        let document: DocumentID
        let host: ObjectID
        let content: Content
    }

    private struct LiveTexture { weak var texture: (any MTLTexture)? }

    private let emptyMapArray: any MTLTexture

    private struct State: @unchecked Sendable {
        var surfaceMaps: SurfaceMaps?
        var placements: [PlacementKey: PlacementPage] = [:]
        var placementBytes = 0
        var maxTextureCacheBytes: Int
        var maxMeshCacheBytes: Int
        var accessClock: UInt64 = 0
        var meshCache: [String: MeshEntry] = [:]
        var textureCache: [TextureCacheKey: TextureEntry] = [:]
        var hdriCache: [String: TextureEntry] = [:]
        /// Arrays of material pictures that something still draws with, also those the cache let go because they exceed its limit.
        /// Making one again would take longer and hold the same pictures twice.
        var liveMapArrays: [TextureCacheKey: LiveTexture] = [:]
        var samplerCache: [SamplerCacheKey: SamplerBox] = [:]

        var meshHits: Int = 0
        var meshMisses: Int = 0
        var textureHits: Int = 0
        var textureMisses: Int = 0
        var meshUploadBytes: UInt64 = 0
        var meshBlitBytes: UInt64 = 0
        var epoch: UInt64 = 0
        var textureUploadBytes: UInt64 = 0
        var uploadFailures: UInt64 = 0
        var lastUploadError: String?
        var lastFrameDrawCalls: Int = 0
        var lastFrameTriangleCount: Int = 0
        var lastFrameMilliseconds: Double = 0.0

        var reusedMeshBytes: UInt64 = 0
        var instanceUploadBytes: UInt64 = 0
        var overlayUploadBytes: UInt64 = 0
        var residentMeshBytes = 0
        var references: [ObjectIdentifier: Int] = [:]

        // Unchanged vertex, triangle and wire buffers can outlive their first cache entry.
        mutating func account(_ mesh: GPUMeshBuffers, delta: Int) {
            for case let buffer? in [mesh.vertexBuffer, mesh.indexBuffer, mesh.wireIndexBuffer] {
                let key = ObjectIdentifier(buffer)
                let old = references[key] ?? 0
                let new = old + delta
                if old == 0 { residentMeshBytes += buffer.length }
                if new == 0 { residentMeshBytes -= buffer.length }
                references[key] = new == 0 ? nil : new
            }
        }
        var residentTextureBytes: Int {
            textureCache.values.reduce(0) { $0 + $1.byteSize } +
            hdriCache.values.reduce(0) { $0 + $1.byteSize }
        }
    }

    private let lock: OSAllocatedUnfairLock<State>
    public let resourceBroker: ResourceBroker

    private final class UploadContext: Sendable {
        let documentID: DocumentID
        let priority: ResourcePriority
        let error = OSAllocatedUnfairLock<String?>(initialState: nil)

        init(documentID: DocumentID, priority: ResourcePriority) {
            self.documentID = documentID
            self.priority = priority
        }
    }

    static func withViewport<T>(_ documentID: DocumentID, _ encode: () -> T) -> T {
        uploadContext.withValue(UploadContext(documentID: documentID, priority: .foreground), operation: encode)
    }

    private static let uploadContext = TaskLocal<UploadContext?>(wrappedValue: nil)

    /// Keep failures local to one render even when two documents use the same cache.
    /// Existing optional lookup APIs still permit fallbacks for missing source data.
    static func checkingUploads<T>(for documentID: DocumentID, priority: ResourcePriority,
                                   _ encode: () throws -> T) throws -> T {
        let context = UploadContext(documentID: documentID, priority: priority)
        let result = try uploadContext.withValue(context, operation: encode)
        if let error = context.error.withLock({ $0 }) {
            throw PolyMetalError.commandExecutionFailed(error)
        }
        return result
    }

    func recordPaintUpload(bytes: Int) {
        lock.withLock { $0.textureUploadBytes &+= UInt64(bytes) }
    }

    func recordFailure(_ message: String) {
        Self.uploadContext.get()?.error.withLock { $0 = message }
        lock.withLock {
            $0.uploadFailures &+= 1
            $0.lastUploadError = message
        }
    }

    private func reserve(_ bytes: Int) -> ResourceLease? {
        let context = Self.uploadContext.get()
        func acquire() throws -> ResourceLease {
            try resourceBroker.acquire(.init(gpuResidencyBytes: bytes),
                                       priority: context?.priority ?? .foreground, documentID: context?.documentID)
        }
        do {
            return try acquire()
        } catch {
            // Cached resources may still be in flight. Only their last owner can return the bytes.
            clearAll()
            do { return try acquire() } catch {
                recordFailure(error.localizedDescription)
                return nil
            }
        }
    }

    /// Metal command buffers retain the actual MTLResource, not the Swift cache entry.
    /// Tie admission to that resource so LRU eviction cannot prematurely free its claim.
    private func retainLease(_ lease: ResourceLease, on resource: any MTLResource) {
        let key = UnsafeRawPointer(Unmanaged.passUnretained(lease).toOpaque())
        objc_setAssociatedObject(resource, key, lease, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// TLAS storage scales with placements even when prototype geometry is shared.
    /// Bind admission to the resources so in-flight tracing retains its claim.
    func makePlacementAcceleration(sizes: MTLAccelerationStructureSizes) ->
        (structure: any MTLAccelerationStructure, scratch: any MTLBuffer)? {
        let asBytes = max(sizes.accelerationStructureSize, 256)
        let scratchBytes = max(sizes.buildScratchBufferSize, 256)
        let scratchSize = device.heapBufferSizeAndAlign(length: scratchBytes, options: .storageModePrivate).size
        guard let storage = reserve(asBytes), let temporary = reserve(max(scratchSize, scratchBytes)) else { return nil }
        guard let tlas = device.makeAccelerationStructure(size: asBytes),
              let scratch = device.makeBuffer(length: scratchBytes, options: .storageModePrivate) else {
            recordFailure("Metal could not allocate the placement acceleration structure.")
            return nil
        }
        retainLease(storage, on: tlas)
        retainLease(temporary, on: scratch)
        return (tlas, scratch)
    }

    /// Direct CPU writes into shared storage avoid a second million-element
    /// host allocation. Hold the lease until Metal releases the last command.
    func makeInstanceBuffer(length: Int, label: String) -> (any MTLBuffer)? {
        guard length > 0, length <= device.maxBufferLength else {
            recordFailure("Placement data exceeds the device buffer limit.")
            return nil
        }
        let allocated = device.heapBufferSizeAndAlign(length: length, options: .storageModeShared).size
        guard let lease = reserve(max(length, allocated)) else { return nil }
        guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
            recordFailure("Metal could not allocate the placement buffer.")
            return nil
        }
        buffer.label = label
        retainLease(lease, on: buffer)
        lock.withLock { $0.instanceUploadBytes &+= UInt64(length) }
        return buffer
    }

    func placementPage(_ batch: RenderInstanceBatch, documentID: DocumentID) -> PlacementPage? {
        guard let first = batch.placements.first else { return nil }
        let shared = batch.sharedPlacements
        let content = shared.map {
            PlacementKey.Content.shared(generation: $0.generation, firstPickID: first.pickID, count: batch.placements.count)
        } ?? .batch(batch.generation)
        let key = PlacementKey(document: documentID, host: batch.prototype.objectID, content: content)
        // A selection belongs to this draw. Never edit a page used by an earlier command.
        func forDraw(_ page: PlacementPage) -> PlacementPage {
            guard let index = shared?.selectedIndex else { return page }
            var result = page
            result.selectedPlacement = batch.placements[index].localMatrix
            return result
        }
        let hit: (PlacementPage?, UInt64) = lock.withLock { state in
            state.accessClock &+= 1
            state.placements[key]?.lastAccess = state.accessClock
            return (state.placements[key], state.epoch)
        }
        if let page = hit.0 { return forDraw(page) }
        let count = batch.placements.count
        let bytes = count * MemoryLayout<GPUPlacement>.stride
        guard let buffer = makeInstanceBuffer(length: bytes, label: "MacPoly.Placements") else { return nil }
        let output = buffer.contents().bindMemory(to: GPUPlacement.self, capacity: count)
        // Split determinant signs for fixed-function winding and culling.
        var positive = 0, negative = count
        var selected: simd_float4x4?
        for p in batch.placements {
            let m = p.localMatrix
            let index: Int
            if simd_determinant(m) < 0 {
                negative -= 1
                index = negative
            } else {
                index = positive
                positive += 1
            }
            var record = GPUPlacement(p, of: batch.prototype.objectID)
            if shared != nil {
                record.selected = 0
            } else if p.isSelected && !batch.prototype.isSelected {
                selected = p.localMatrix
            }
            output[index] = record
        }
        // Preserve packet order within each winding group, including tie picks.
        if negative < count - 1 {
            var mirrored = UnsafeMutableBufferPointer(start: output + negative, count: count - negative)
            mirrored.reverse()
        }
        let page = PlacementPage(buffer: buffer, positiveCount: positive, negativeCount: count - positive,
                                 selectedPlacement: selected)
        lock.withLock { state in
            guard hit.1 == state.epoch, state.placements[key] == nil else { return }
            let limit = min(state.maxMeshCacheBytes, 256 << 20)
            guard bytes <= limit else { return }
            Self.trimPlacements(&state, to: limit - bytes)
            var entry = page
            entry.lastAccess = state.accessClock
            state.placements[key] = entry
            state.placementBytes += bytes
        }
        return forDraw(page)
    }

    private static func trimPlacements(_ state: inout State, to limit: Int) {
        while state.placementBytes > limit,
              let victim = state.placements.min(by: { $0.value.lastAccess < $1.value.lastAccess }) {
            state.placementBytes -= victim.value.buffer.length
            state.placements.removeValue(forKey: victim.key)
        }
    }

    func makeInstancePage(_ data: UnsafeRawBufferPointer) -> (any MTLBuffer)? {
        guard let source = data.baseAddress, data.count > 0 else { return nil }
        let size = device.heapBufferSizeAndAlign(length: data.count, options: .storageModeShared).size
        // Optional acceleration. On refusal the caller uses inline instance uniforms.
        guard let lease = try? resourceBroker.acquire(.init(gpuResidencyBytes: max(data.count, size)),
                                                       documentID: Self.uploadContext.get()?.documentID),
              let page = device.makeBuffer(bytes: source, length: data.count, options: .storageModeShared) else {
            return nil
        }
        page.label = "MacPoly.ViewportInstances"
        retainLease(lease, on: page)
        let bytes = UInt64(data.count)
        lock.withLock { $0.instanceUploadBytes &+= bytes }
        return page
    }

    func makeOverlayBuffer(_ data: UnsafeRawBufferPointer) -> (any MTLBuffer)? {
        guard let source = data.baseAddress, data.count > 0 else { return nil }
        let allocated = device.heapBufferSizeAndAlign(length: data.count, options: .storageModeShared).size
        guard let lease = reserve(max(data.count, allocated)) else { return nil }
        guard let buffer = device.makeBuffer(bytes: source, length: data.count, options: .storageModeShared) else {
            recordFailure("Metal failed to allocate a viewport overlay.")
            return nil
        }
        buffer.label = "MacPoly.ViewportOverlay"
        retainLease(lease, on: buffer)
        let bytes = UInt64(data.count)
        lock.withLock { $0.overlayUploadBytes &+= bytes }
        return buffer
    }

    func makeResidentTexture(_ descriptor: MTLTextureDescriptor) -> (any MTLTexture)? {
        let bytes = device.heapTextureSizeAndAlign(descriptor: descriptor).size
        guard let lease = reserve(bytes) else { return nil }
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            recordFailure("Metal failed to allocate a texture requiring \(bytes) bytes.")
            return nil
        }
        retainLease(lease, on: texture)
        return texture
    }

    public init(
        device: any MTLDevice,
        maxTextureCacheBytes: Int = defaultMaxTextureCacheBytes,
        maxMeshCacheBytes: Int = defaultMaxMeshCacheBytes,
        resourceBroker: ResourceBroker = .shared
    ) throws {
        self.device = device
        self.resourceBroker = resourceBroker
        let empty = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        empty.textureType = .type2DArray
        empty.usage = .shaderRead
        guard let dummy = device.makeTexture(descriptor: empty) else {
            throw PolyMetalError.commandExecutionFailed("Could not create a texture array fallback.")
        }
        self.emptyMapArray = dummy
        self.whiteSRGBTexture = try Self.makeSolidTexture(device: device, rgba: (255, 255, 255, 255), pixelFormat: .rgba8Unorm_srgb, label: "MacPoly.White.sRGB")
        self.whiteLinearTexture = try Self.makeSolidTexture(device: device, rgba: (255, 255, 255, 255), pixelFormat: .rgba8Unorm, label: "MacPoly.White.Linear")
        self.flatNormalTexture = try Self.makeSolidTexture(device: device, rgba: (128, 128, 255, 255), pixelFormat: .rgba8Unorm, label: "MacPoly.FlatNormal")
        self.fallbackCheckerTexture = try Self.makeFallbackCheckerTexture(device: device)
        self.fallbackHDRITexture = try Self.makeFallbackHDRITexture(device: device)

        let defaultSamp = MTLSamplerDescriptor()
        defaultSamp.minFilter = .linear
        defaultSamp.magFilter = .linear
        defaultSamp.mipFilter = .notMipmapped
        defaultSamp.sAddressMode = .repeat
        defaultSamp.tAddressMode = .repeat
        guard let sampler = device.makeSamplerState(descriptor: defaultSamp) else {
            throw PolyMetalError.pipelineCreationFailed("DefaultLinearSampler")
        }
        self.defaultLinearSampler = sampler

        let hdriSampDesc = MTLSamplerDescriptor()
        hdriSampDesc.minFilter = .linear
        hdriSampDesc.magFilter = .linear
        hdriSampDesc.mipFilter = .notMipmapped
        hdriSampDesc.sAddressMode = .repeat
        hdriSampDesc.tAddressMode = .clampToEdge
        guard let hdriSamp = device.makeSamplerState(descriptor: hdriSampDesc) else {
            throw PolyMetalError.pipelineCreationFailed("HDRISampler")
        }
        self.hdriSampler = hdriSamp

        self.lock = OSAllocatedUnfairLock(initialState: State(
            maxTextureCacheBytes: max(1024 * 1024, maxTextureCacheBytes),
            maxMeshCacheBytes: max(1024 * 1024, maxMeshCacheBytes)
        ))
    }

    public var maxTextureCacheBytes: Int {
        get { lock.withLock { $0.maxTextureCacheBytes } }
        set {
            lock.withLock { s in
                s.maxTextureCacheBytes = max(1024 * 1024, newValue)
                Self.evictTexturesLRU(state: &s, protectedKeys: [])
            }
        }
    }

    public var maxMeshCacheBytes: Int {
        get { lock.withLock { $0.maxMeshCacheBytes } }
        set {
            lock.withLock { s in
                s.maxMeshCacheBytes = max(1024 * 1024, newValue)
                Self.evictMeshesLRU(state: &s, protectedKeys: [])
                Self.trimPlacements(&s, to: min(s.maxMeshCacheBytes, 256 << 20))
            }
        }
    }

    struct UploadCounters {
        let uploadFailures: UInt64
        let meshUploadBytes: UInt64
        let meshBlitBytes: UInt64
        let textureUploadBytes: UInt64
        let instanceUploadBytes: UInt64
        let overlayUploadBytes: UInt64
    }

    var uploadCounters: UploadCounters {
        lock.withLock {
            UploadCounters(uploadFailures: $0.uploadFailures, meshUploadBytes: $0.meshUploadBytes,
                           meshBlitBytes: $0.meshBlitBytes,
                           textureUploadBytes: $0.textureUploadBytes, instanceUploadBytes: $0.instanceUploadBytes,
                           overlayUploadBytes: $0.overlayUploadBytes)
        }
    }

    var uploadFailureCount: UInt64 { lock.withLock { $0.uploadFailures } }

    public func stats() -> GPUCacheStats {
        lock.withLock { s in
            var stats = GPUCacheStats(
                residentMeshBufferBytes: s.residentMeshBytes,
                residentTextureBytes: s.residentTextureBytes,
                cachedMeshCount: s.meshCache.count,
                cachedTextureCount: s.textureCache.count + s.hdriCache.count,
                meshCacheHits: s.meshHits,
                meshCacheMisses: s.meshMisses,
                textureCacheHits: s.textureHits,
                textureCacheMisses: s.textureMisses,
                lastFrameDrawCalls: s.lastFrameDrawCalls,
                lastFrameTriangleCount: s.lastFrameTriangleCount,
                lastFrameMilliseconds: s.lastFrameMilliseconds
            )
            stats.meshUploadBytes = s.meshUploadBytes
            stats.meshBlitBytes = s.meshBlitBytes
            stats.instanceUploadBytes = s.instanceUploadBytes
            stats.residentPlacementBytes = s.placementBytes
            stats.overlayUploadBytes = s.overlayUploadBytes
            stats.reusedMeshBytes = s.reusedMeshBytes
            stats.textureUploadBytes = s.textureUploadBytes
            stats.uploadFailures = s.uploadFailures
            stats.lastUploadError = s.lastUploadError
            return stats
        }
    }

    public func recordFrameMetrics(drawCalls: Int, triangleCount: Int, milliseconds: Double) {
        lock.withLock { s in
            s.lastFrameDrawCalls = drawCalls
            s.lastFrameTriangleCount = triangleCount
            s.lastFrameMilliseconds = milliseconds
        }
    }

    public func clearAll() {
        liveMaterials.removeAll()
        volumeTextures.removeAll()
        lock.withLock { s in
            s.epoch &+= 1
            s.meshCache.removeAll()
            s.placements.removeAll()
            s.placementBytes = 0
            s.references.removeAll()
            s.residentMeshBytes = 0
            s.surfaceMaps = nil
            s.textureCache.removeAll()
            s.liveMapArrays.removeAll()
            s.hdriCache.removeAll()
        }
    }

    // MARK: - Mesh Buffers (Shared Across Linked Instances by Content Hash)

    private static func ranges(_ dm: DisplayMeshHandle) -> [GPUSubmeshRange] {
        var submeshes: [GPUSubmeshRange] = []
        let smBuf = dm.submeshes
        submeshes.reserveCapacity(smBuf.count)
        for sm in smBuf {
            submeshes.append(GPUSubmeshRange(
                materialSlot: sm.materialSlot,
                indexOffset: Int(sm.indexOffset),
                indexCount: Int(sm.indexCount)
            ))
        }
        if submeshes.isEmpty && dm.indexCount > 0 {
            submeshes.append(GPUSubmeshRange(materialSlot: 0, indexOffset: 0, indexCount: dm.indexCount))
        }

        return submeshes
    }

    /// Optional sparse vertex update. Copy-on-write is required even on unified memory:
    /// a prior frame, a pick or an offscreen job may still read the original buffers.
    /// The provisional result is usable only by later encoders on this command buffer.
    func encodeSparseUpdate(_ mesh: EvaluatedRenderMesh, previousHash: String,
                            commandBuffer: any MTLCommandBuffer) -> GPUMeshBuffers? {
        let key = mesh.renderCacheKey
        guard key != previousHash else { return nil }
        let (prior, epoch) = lock.withLock { state in
            (state.meshCache[key] == nil ? state.meshCache[previousHash]?.buffers : nil, state.epoch)
        }
        let dm = mesh.displayMesh
        guard let prior, prior.vertexCount == dm.vertexCount, prior.indexCount == dm.indexCount,
              prior.wireIndexCount == dm.wireIndexCount, prior.vertexBuffer.length >= 256 * 1024,
              let address = dm.vertices.baseAddress else { return nil }

        func matches(_ old: (any MTLBuffer)?, _ indices: UnsafeBufferPointer<UInt32>) -> Bool {
            if indices.isEmpty { return old == nil }
            guard let old, let start = indices.baseAddress else { return false }
            return memcmp(old.contents(), start, old.length) == 0
        }
        guard matches(prior.indexBuffer, dm.indices), matches(prior.wireIndexBuffer, dm.wireIndices) else { return nil }
        let bytes = prior.vertexBuffer.length
        let previous = prior.vertexBuffer.contents()
        let source = UnsafeRawPointer(address)
        let pageSize = 4096
        var changes: [Range<Int>] = []
        var upload = 0
        for start in stride(from: 0, to: bytes, by: pageSize) {
            let end = min(start + pageSize, bytes)
            if memcmp(previous + start, source + start, end - start) == 0 { continue }
            upload += end - start
            if let last = changes.last, last.upperBound == start {
                changes[changes.count - 1] = last.lowerBound..<end
            } else {
                changes.append(start..<end)
            }
            // Dense deformation and highly fragmented edits use the direct upload.
            if upload > bytes / 2 || changes.count > 512 { return nil }
        }
        guard upload > 0 else { return nil }

        func allocate(_ length: Int, _ label: String) -> (any MTLBuffer)? {
            let size = device.heapBufferSizeAndAlign(length: length, options: .storageModeShared).size
            guard let lease = try? resourceBroker.acquire(.init(gpuResidencyBytes: max(size, length)),
                                                          documentID: Self.uploadContext.get()?.documentID),
                  let buffer = device.makeBuffer(length: length, options: .storageModeShared) else { return nil }
            buffer.label = label
            retainLease(lease, on: buffer)
            return buffer
        }
        guard let destination = allocate(bytes, "MacPoly.SparseVertex"),
              let staging = allocate(upload, "MacPoly.VertexChanges"),
              let blit = commandBuffer.makeBlitCommandEncoder() else { return nil }

        blit.label = "MacPoly.SparseMeshUpdate"
        var cursor = 0
        var offset = 0
        for range in changes {
            if cursor < range.lowerBound {
                blit.copy(from: prior.vertexBuffer, sourceOffset: cursor, to: destination,
                          destinationOffset: cursor, size: range.lowerBound - cursor)
            }
            memcpy(staging.contents() + offset, source + range.lowerBound, range.count)
            blit.copy(from: staging, sourceOffset: offset, to: destination,
                      destinationOffset: range.lowerBound, size: range.count)
            cursor = range.upperBound
            offset += range.count
        }
        if cursor < bytes {
            blit.copy(from: prior.vertexBuffer, sourceOffset: cursor, to: destination,
                      destinationOffset: cursor, size: bytes - cursor)
        }
        blit.endEncoding()
        let updated = GPUMeshBuffers(
            meshHash: key, vertexBuffer: destination, indexBuffer: prior.indexBuffer,
            wireIndexBuffer: prior.wireIndexBuffer, submeshes: Self.ranges(dm),
            vertexCount: dm.vertexCount, indexCount: dm.indexCount, wireIndexCount: dm.wireIndexCount,
            byteSize: prior.byteSize, open: prior.openSlots(for: prior.indexBuffer, Self.ranges(dm))
        )
        let transferred = UInt64(upload)
        lock.withLock { state in
            state.meshMisses += 1
            state.meshUploadBytes &+= transferred
            state.meshBlitBytes &+= UInt64(bytes)
            state.reusedMeshBytes &+= UInt64(prior.byteSize - bytes)
        }
        commandBuffer.addCompletedHandler { [weak self] completed in
            guard completed.status == .completed, let self else { return }
            self.lock.withLock { state in
                guard epoch == state.epoch, state.meshCache[key] == nil else { return }
                state.accessClock &+= 1
                state.account(updated, delta: 1)
                state.meshCache[key] = MeshEntry(buffers: updated, lastAccess: state.accessClock)
                Self.evictMeshesLRU(state: &state, protectedKeys: [key])
            }
        }
        return updated
    }

    public func meshBuffers(for evaluatedMesh: EvaluatedRenderMesh, previousMeshHash: String? = nil) -> GPUMeshBuffers? {
        let key = evaluatedMesh.renderCacheKey
        let cached: GPUMeshBuffers? = lock.withLock { s in
            if var entry = s.meshCache[key] {
                s.accessClock &+= 1
                entry.lastAccess = s.accessClock
                s.meshCache[key] = entry
                s.meshHits += 1
                return entry.buffers
            }
            s.meshMisses += 1
            return nil
        }
        if let cached {
            return cached
        }

        let dm = evaluatedMesh.displayMesh
        let vCount = dm.vertexCount
        guard vCount > 0 else { return nil }

        let iCount = dm.indexCount
        let wCount = dm.wireIndexCount
        // Check size_t counts before computing payload sizes, including the sum of all three buffers.
        guard vCount <= Int.max / 3 / MemoryLayout<PGDisplayVertex>.stride,
              iCount <= Int.max / 3 / MemoryLayout<UInt32>.stride,
              wCount <= Int.max / 3 / MemoryLayout<UInt32>.stride else {
            recordFailure("GPU mesh payload exceeds addressable storage.")
            return nil
        }
        let vBytes = vCount * MemoryLayout<PGDisplayVertex>.stride
        let iBytes = iCount * MemoryLayout<UInt32>.stride
        let wBytes = wCount * MemoryLayout<UInt32>.stride
        let totalBytes = vBytes + iBytes + wBytes
        let prior = previousMeshHash.flatMap { hash in lock.withLock { $0.meshCache[hash]?.buffers } }
        var uploadedBytes = 0

        // Never mutate a buffer in flight. Even equal counts and stable topology IDs do not
        // imply equal display indices (a deformed n-gon may triangulate differently).
        func upload(_ address: UnsafeRawPointer?, _ bytes: Int, _ label: String,
                    reusing previous: (any MTLBuffer)?) -> (any MTLBuffer)? {
            guard bytes > 0 else { return nil }
            guard let address else {
                recordFailure("Missing Metal upload source for \(label).")
                return nil
            }
            if let previous, previous.length == bytes,
               memcmp(address, previous.contents(), bytes) == 0 {
                return previous
            }
            let aligned = device.heapBufferSizeAndAlign(length: bytes, options: .storageModeShared).size
            guard let lease = reserve(max(bytes, aligned)) else { return nil }
            guard let buffer = device.makeBuffer(bytes: address, length: bytes, options: .storageModeShared) else {
                recordFailure("Metal failed to allocate \(bytes) bytes for \(label).")
                return nil
            }
            buffer.label = "MacPoly.\(label).\(key.prefix(8))"
            retainLease(lease, on: buffer)
            uploadedBytes += bytes
            return buffer
        }
        guard let vertexBuffer = upload(dm.vertices.baseAddress, vBytes, "VB", reusing: prior?.vertexBuffer) else { return nil }
        let indexBuffer = upload(dm.indices.baseAddress, iBytes, "IB", reusing: prior?.indexBuffer)
        let wireIndexBuffer = upload(dm.wireIndices.baseAddress, wBytes, "WireIB", reusing: prior?.wireIndexBuffer)
        guard iCount == 0 || indexBuffer != nil, wCount == 0 || wireIndexBuffer != nil else { return nil }

        let buffers = GPUMeshBuffers(
            meshHash: key,
            vertexBuffer: vertexBuffer,
            indexBuffer: indexBuffer,
            wireIndexBuffer: wireIndexBuffer,
            submeshes: Self.ranges(dm),
            vertexCount: vCount,
            indexCount: iCount,
            wireIndexCount: wCount,
            byteSize: totalBytes,
            open: prior?.openSlots(for: indexBuffer, Self.ranges(dm))
        )

        let transferred = uploadedBytes
        lock.withLock { s in
            s.accessClock &+= 1
            s.meshUploadBytes &+= UInt64(transferred)
            s.reusedMeshBytes &+= UInt64(totalBytes - transferred)
            if let old = s.meshCache[key] { s.account(old.buffers, delta: -1) }
            s.account(buffers, delta: 1)
            s.meshCache[key] = MeshEntry(buffers: buffers, lastAccess: s.accessClock)
            Self.evictMeshesLRU(state: &s, protectedKeys: [key])
        }

        return buffers
    }

    // MARK: - Textures (Keyed by (imageSHA256, isSRGB) with Bounded LRU Eviction)

    /// Resolves a GPU texture for an `ImageResource`.
    /// Returns `(texture, isMissingOrCorrupt)`. If the image is missing or corrupt,
    /// returns the procedural fallback checkerboard (for sRGB) or white/flat default and flags `isMissingOrCorrupt = true`.
    public func texture(
        for image: ImageResource?,
        isSRGB: Bool,
        isNormalMap: Bool = false
    ) -> (texture: any MTLTexture, isMissing: Bool) {
        guard let image, !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else {
            if isNormalMap {
                return (flatNormalTexture, true)
            }
            return (isSRGB ? fallbackCheckerTexture : whiteLinearTexture, true)
        }

        let key = TextureCacheKey(sha256: image.sha256, isSRGB: isSRGB)
        let cached: TextureBox? = lock.withLock { s in
            if var entry = s.textureCache[key] {
                s.accessClock &+= 1
                entry.lastAccess = s.accessClock
                s.textureCache[key] = entry
                s.textureHits += 1
                return TextureBox(texture: entry.texture)
            }
            s.textureMisses += 1
            return nil
        }
        if let cached {
            return (cached.texture, false)
        }

        // Decode outside lock using ImageIO + CoreGraphics with exact sRGB / linear data fidelity.
        guard let decoded = Self.decodeRGBA8(data: image.encodedBytes, isSRGB: isSRGB) else {
            if isNormalMap {
                return (flatNormalTexture, true)
            }
            return (isSRGB ? fallbackCheckerTexture : whiteLinearTexture, true)
        }

        let pixelFormat: MTLPixelFormat = isSRGB ? .rgba8Unorm_srgb : .rgba8Unorm
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: decoded.width,
            height: decoded.height,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared

        guard let tex = makeResidentTexture(desc) else {
            return (isSRGB ? fallbackCheckerTexture : whiteLinearTexture, true)
        }
        tex.label = "MacPoly.Tex.\(image.name).\(isSRGB ? "sRGB" : "Lin")"

        let bytesPerRow = decoded.width * 4
        decoded.bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, decoded.width, decoded.height),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: bytesPerRow
                )
            }
        }

        let byteSize = decoded.width * decoded.height * 4
        let texBox = TextureBox(texture: tex)
        lock.withLock { s in
            s.accessClock &+= 1
            s.textureUploadBytes &+= UInt64(byteSize)
            s.textureCache[key] = TextureEntry(texture: texBox.texture, byteSize: byteSize, lastAccess: s.accessClock)
            Self.evictTexturesLRU(state: &s, protectedKeys: [key])
        }

        return (tex, false)
    }

    // MARK: - HDRI Environment Textures (`rgba16Float`, keyed by `imageSHA256` or `preset.rawValue`)

    /// Resolves and caches the active equirectangular HDRI `MTLTexture` (`.rgba16Float`, `.shaderRead`)
    /// for the given `EnvironmentSettings`, preferring an authored `.hdr` `ImageResource` when valid
    /// and falling back to the rich procedural HDRI dome for `environment.preset`.
    public func hdriTexture(
        for environment: EnvironmentSettings,
        images: [ImageID: ImageResource]
    ) -> any MTLTexture {
        if let sky = environment.sunSky { return skyTexture(sky) }
        if let imageID = environment.hdriImageID,
           let img = images[imageID],
           !img.isMissingOrCorrupt,
           !img.encodedBytes.isEmpty,
           let tex = hdriTexture(for: img) {
            return tex
        }
        return proceduralHDRITexture(preset: environment.preset, softAurora: environment.softAurora)
    }

    /// Paints and caches a calculated sky. Which light follows it makes no difference to the picture.
    private func skyTexture(_ sky: SunSky) -> any MTLTexture {
        var plain = sky
        plain.sunLightID = nil
        let key = "sky|" + plain.fingerprint
        let cached: TextureBox? = lock.withLock { s in
            guard var entry = s.hdriCache[key] else { s.textureMisses += 1; return nil }
            s.accessClock &+= 1
            entry.lastAccess = s.accessClock
            s.hdriCache[key] = entry
            s.textureHits += 1
            return TextureBox(texture: entry.texture)
        }
        if let cached { return cached.texture }
        let buffer = HDRILoader.sky(plain)
        guard let texture = makeHDRITexture(from: buffer, label: "MacPoly.HDRI.Sky") else { return fallbackHDRITexture }
        let size = buffer.width * buffer.height * 8, box = TextureBox(texture: texture)
        lock.withLock { s in
            s.accessClock &+= 1
            s.textureUploadBytes &+= UInt64(size)
            s.hdriCache[key] = TextureEntry(texture: box.texture, byteSize: size, lastAccess: s.accessClock)
            Self.evictTexturesLRU(state: &s, protectedKeys: [], protectedHDRIKeys: [key])
        }
        return texture
    }

    /// Decodes and caches a Radiance `.hdr` `ImageResource` as `.rgba16Float` keyed by `image.sha256`.
    public func hdriTexture(for image: ImageResource) -> (any MTLTexture)? {
        guard !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else {
            return nil
        }
        let cacheKey = image.sha256
        let cached: TextureBox? = lock.withLock { s in
            if var entry = s.hdriCache[cacheKey] {
                s.accessClock &+= 1
                entry.lastAccess = s.accessClock
                s.hdriCache[cacheKey] = entry
                s.textureHits += 1
                return TextureBox(texture: entry.texture)
            }
            s.textureMisses += 1
            return nil
        }
        if let cached {
            return cached.texture
        }

        guard let decoded = try? HDRILoader.decodeRadianceHDR(data: image.encodedBytes),
              let tex = makeHDRITexture(from: decoded, label: "MacPoly.HDRI.\(image.name)") else {
            return nil
        }
        let byteSize = decoded.width * decoded.height * 8
        let texBox = TextureBox(texture: tex)
        lock.withLock { s in
            s.accessClock &+= 1
            s.textureUploadBytes &+= UInt64(byteSize)
            s.hdriCache[cacheKey] = TextureEntry(texture: texBox.texture, byteSize: byteSize, lastAccess: s.accessClock)
            Self.evictTexturesLRU(state: &s, protectedKeys: [], protectedHDRIKeys: [cacheKey])
        }
        return tex
    }

    /// Generates and caches a procedural equirectangular HDRI dome (`256×128`, `.rgba16Float`) keyed by `preset.rawValue`.
    public func proceduralHDRITexture(preset: EnvironmentPreset, softAurora: Bool = false) -> any MTLTexture {
        let effectivePreset: EnvironmentPreset = (preset == .transparent) ? .studio : preset
        let cacheKey = effectivePreset.rawValue + (softAurora && effectivePreset == .auroraNight ? ".soft" : "")
        let cached: TextureBox? = lock.withLock { s in
            if var entry = s.hdriCache[cacheKey] {
                s.accessClock &+= 1
                entry.lastAccess = s.accessClock
                s.hdriCache[cacheKey] = entry
                s.textureHits += 1
                return TextureBox(texture: entry.texture)
            }
            s.textureMisses += 1
            return nil
        }
        if let cached {
            return cached.texture
        }

        let isHighResDome = (effectivePreset == .auroraNight || effectivePreset == .cosmicNebula || effectivePreset == .marsDustSky || effectivePreset == .emeraldForest || effectivePreset == .alpineDawn || effectivePreset == .imperialTwilight || effectivePreset == .tropicalLagoon || effectivePreset == .cyberRainStorm || effectivePreset == .andeanCloudSea || effectivePreset == .goldenSaharaDunes || effectivePreset == .bioluminescentTwilight || effectivePreset == .sunlitCoralAtoll || effectivePreset == .snowyMountainPeak || effectivePreset == .enchantedBiolumForest)
        let hdriW = isHighResDome ? 1024 : 256
        let hdriH = isHighResDome ? 512 : 128
        let buffer = HDRILoader.generateProceduralHDRI(preset: effectivePreset, width: hdriW, height: hdriH, softAurora: softAurora)
        guard let tex = makeHDRITexture(from: buffer, label: "MacPoly.HDRI.Preset.\(effectivePreset.rawValue)") else {
            return fallbackHDRITexture
        }
        let byteSize = buffer.width * buffer.height * 8
        let texBox = TextureBox(texture: tex)
        lock.withLock { s in
            s.accessClock &+= 1
            s.textureUploadBytes &+= UInt64(byteSize)
            s.hdriCache[cacheKey] = TextureEntry(texture: texBox.texture, byteSize: byteSize, lastAccess: s.accessClock)
            Self.evictTexturesLRU(state: &s, protectedKeys: [], protectedHDRIKeys: [cacheKey])
        }
        return tex
    }

    func makeHDRITexture(from buffer: HDRIImageBuffer, label: String) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: buffer.width,
            height: buffer.height,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = makeResidentTexture(desc) else {
            return nil
        }
        tex.label = label
        let bytesPerRow = buffer.width * 4 * MemoryLayout<Float16>.stride
        buffer.float16RGBA.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, buffer.width, buffer.height),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: bytesPerRow
                )
            }
        }
        return tex
    }

    // MARK: - Samplers

    public func sampler(for binding: TextureBinding?) -> any MTLSamplerState {
        guard let binding else { return defaultLinearSampler }
        let key = SamplerCacheKey(
            wrapS: binding.wrapS,
            wrapT: binding.wrapT,
            minFilter: binding.minFilter,
            magFilter: binding.magFilter
        )
        if let cached = lock.withLock({ $0.samplerCache[key] }) {
            return cached.sampler
        }
        let desc = MTLSamplerDescriptor()
        desc.sAddressMode = Self.mtlAddressMode(binding.wrapS)
        desc.tAddressMode = Self.mtlAddressMode(binding.wrapT)
        desc.minFilter = (binding.minFilter == .nearest) ? .nearest : .linear
        desc.magFilter = (binding.magFilter == .nearest) ? .nearest : .linear
        desc.mipFilter = .notMipmapped
        let created = device.makeSamplerState(descriptor: desc) ?? defaultLinearSampler
        let box = SamplerBox(sampler: created)
        lock.withLock { $0.samplerCache[key] = box }
        return created
    }

    public var surfaceDiagnostics: [String] {
        lock.withLock { $0.surfaceMaps?.warnings ?? [] }
    }

    func maps(_ packet: RenderPacket) -> SurfaceMaps? {
        if let hit = lock.withLock({ $0.surfaceMaps }), hit.sceneIdentity == packet.sceneIdentity { return hit }
        let epoch = lock.withLock { $0.epoch }
        do {
            let maps = try SurfaceMaps(packet: packet, cache: self)
            lock.withLock { state in
                if state.epoch == epoch { state.surfaceMaps = maps }
            }
            return maps
        } catch {
            recordFailure(error.localizedDescription)
            return nil
        }
    }

    func makeMapBuffer<T>(_ values: [T], label: String) throws -> (any MTLBuffer)? {
        guard !values.isEmpty else { return nil }
        let length = values.count * MemoryLayout<T>.stride
        let bytes = device.heapBufferSizeAndAlign(length: length, options: .storageModeShared).size
        guard let lease = reserve(max(bytes, length)),
              let buffer = values.withUnsafeBytes({ raw in
                  device.makeBuffer(bytes: raw.baseAddress!, length: length, options: .storageModeShared)
              }) else {
            throw PolyMetalError.commandExecutionFailed("Could not allocate \(label).")
        }
        retainLease(lease, on: buffer)
        buffer.label = label
        return buffer
    }

    /// How much memory pictures may take on their way into an array.
    private static let openPictureBytes = 192 << 20

    /// Arrays are keyed by ordered decoded-image identities, independent of
    /// view, material factors, placement count, selection or UV layer.
    /// `smaller` adds half, quarter and smaller copies, which only materials with a real size read.
    func mapArray(_ images: [ImageResource], srgb: Bool, smaller: Bool = false) throws -> any MTLTexture {
        if images.isEmpty { return emptyMapArray }
        let width = images.map(\.width).max() ?? 0
        let height = images.map(\.height).max() ?? 0
        guard (1...8192).contains(width), (1...8192).contains(height) else {
            throw PolyMetalError.unsupportedFeature("Texture array dimensions must be within 1...8192.")
        }
        let key = TextureCacheKey(sha256: (smaller ? "sized:" : "tiles:") + "\(width)x\(height):" + images.map(\.sha256).joined(separator: ","), isSRGB: srgb)
        let (found, epoch) = lock.withLock { state -> (TextureBox?, UInt64) in
            if var value = state.textureCache[key] {
                state.accessClock &+= 1
                value.lastAccess = state.accessClock
                state.textureCache[key] = value
                state.textureHits += 1
                return (TextureBox(texture: value.texture), state.epoch)
            }
            if let alive = state.liveMapArrays[key]?.texture {
                state.textureHits += 1
                return (TextureBox(texture: alive), state.epoch)
            }
            state.textureMisses += 1
            return (nil, state.epoch)
        }
        if let found { return found.texture }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: srgb ? .rgba8Unorm_srgb : .rgba8Unorm,
                                                           width: width, height: height, mipmapped: smaller)
        desc.textureType = .type2DArray
        desc.arrayLength = images.count
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let array = makeResidentTexture(desc) else {
            throw PolyMetalError.commandExecutionFailed("Not enough GPU memory for \(images.count) texture slices.")
        }
        array.label = srgb ? "MacPoly.SurfaceColor" : "MacPoly.SurfaceData"
        // Budget a source and a destination RGBA buffer per worker, with at least one worker for large images.
        // Serialize writes into the shared texture and release each decoded slice before taking the next.
        let bytesPerPicture = width * height * 4
        let workers = min(max(Self.openPictureBytes / (bytesPerPicture * 2), 1), ProcessInfo.processInfo.activeProcessorCount, images.count)
        let target = TextureBox(texture: array)
        let progress = OSAllocatedUnfairLock(initialState: (next: 0, failed: nil as Int?))
        let upload = NSLock()
        DispatchQueue.concurrentPerform(iterations: workers) { _ in
            while let slice = progress.withLock({ state -> Int? in
                guard state.failed == nil, state.next < images.count else { return nil }
                defer { state.next += 1 }
                return state.next
            }) {
                autoreleasepool {
                    guard let bytes = ColorService.decodeRGBA8(data: images[slice].encodedBytes, isSRGB: srgb, width: width, height: height)?.bytes else {
                        progress.withLock { $0.failed = min($0.failed ?? slice, slice) }
                        return
                    }
                    upload.withLock {
                        bytes.withUnsafeBytes { pixels in
                            target.texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, slice: slice,
                                                   withBytes: pixels.baseAddress!, bytesPerRow: width * 4, bytesPerImage: bytesPerPicture)
                        }
                    }
                }
            }
        }
        if let failed = progress.withLock({ $0.failed }) {
            throw PolyMetalError.commandExecutionFailed("Cannot decode texture \(images[failed].name).")
        }
        if smaller {
            guard let commands = device.makeCommandQueue()?.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else {
                throw PolyMetalError.commandExecutionFailed("Cannot prepare material pictures for the distance.")
            }
            blit.generateMipmaps(for: array)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            guard commands.status == .completed else {
                throw PolyMetalError.commandExecutionFailed("Cannot prepare material pictures for the distance.")
            }
        }
        let bytes = bytesPerPicture * images.count * (smaller ? 4 : 3) / 3
        lock.withLock { state in
            state.textureUploadBytes &+= UInt64(bytes)
            // A clear during this upload invalidates both strong and weak entries.
            guard epoch == state.epoch else { return }
            state.accessClock &+= 1
            state.textureCache[key] = TextureEntry(texture: target.texture, byteSize: bytes, lastAccess: state.accessClock)
            state.liveMapArrays = state.liveMapArrays.filter { $0.value.texture != nil }
            state.liveMapArrays[key] = LiveTexture(texture: target.texture)
            Self.evictTexturesLRU(state: &state, protectedKeys: [key])
        }
        return array
    }

    internal static func decodeRGBA8(data: Data, isSRGB: Bool) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let decoded = ColorService.decodeRGBA8(data: data, isSRGB: isSRGB) else { return nil }
        return (decoded.width, decoded.height, decoded.bytes)
    }

    // MARK: - LRU Eviction

    private static func evictMeshesLRU(state: inout State, protectedKeys: Set<String>) {
        guard state.residentMeshBytes > state.maxMeshCacheBytes else { return }
        let candidates = state.meshCache
            .filter { !protectedKeys.contains($0.key) }
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
        for (key, entry) in candidates {
            guard state.residentMeshBytes > state.maxMeshCacheBytes else { break }
            state.meshCache.removeValue(forKey: key)
            state.account(entry.buffers, delta: -1)
        }
    }

    private static func evictTexturesLRU(
        state: inout State,
        protectedKeys: Set<TextureCacheKey>,
        protectedHDRIKeys: Set<String> = []
    ) {
        var total = state.residentTextureBytes
        guard total > state.maxTextureCacheBytes else { return }
        let candidates = state.textureCache
            .filter { !protectedKeys.contains($0.key) }
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
        for (key, entry) in candidates {
            guard total > state.maxTextureCacheBytes else { break }
            state.textureCache.removeValue(forKey: key)
            total -= entry.byteSize
        }
        guard total > state.maxTextureCacheBytes else { return }
        let hdriCandidates = state.hdriCache
            .filter { !protectedHDRIKeys.contains($0.key) }
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
        for (key, entry) in hdriCandidates {
            guard total > state.maxTextureCacheBytes else { break }
            state.hdriCache.removeValue(forKey: key)
            total -= entry.byteSize
        }
    }

    // MARK: - Procedural Default Textures

    private static func makeSolidTexture(
        device: any MTLDevice,
        rgba: (UInt8, UInt8, UInt8, UInt8),
        pixelFormat: MTLPixelFormat,
        label: String
    ) throws -> any MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: 1,
            height: 1,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw PolyMetalError.textureAllocationFailed(width: 1, height: 1)
        }
        tex.label = label
        var px: [UInt8] = [rgba.0, rgba.1, rgba.2, rgba.3]
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 4)
        return tex
    }

    /// 64x64 4-quadrant magenta/gray fallback checkerboard texture for missing/corrupt resources (`SURF-02`).
    private static func makeFallbackCheckerTexture(device: any MTLDevice) throws -> any MTLTexture {
        let size = 64
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm_srgb,
            width: size,
            height: size,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw PolyMetalError.textureAllocationFailed(width: size, height: size)
        }
        tex.label = "MacPoly.FallbackChecker"

        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let qx = x / 16
                let qy = y / 16
                let isMagenta = ((qx + qy) % 2) == 0
                let idx = (y * size + x) * 4
                if isMagenta {
                    bytes[idx] = 235
                    bytes[idx + 1] = 45
                    bytes[idx + 2] = 220
                    bytes[idx + 3] = 255
                } else {
                    bytes[idx] = 75
                    bytes[idx + 1] = 75
                    bytes[idx + 2] = 82
                    bytes[idx + 3] = 255
                }
            }
        }
        bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0, withBytes: base, bytesPerRow: size * 4)
            }
        }
        return tex
    }

    private static func makeFallbackHDRITexture(device: any MTLDevice) throws -> any MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: 1,
            height: 1,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw PolyMetalError.textureAllocationFailed(width: 1, height: 1)
        }
        tex.label = "MacPoly.FallbackHDRI"
        var px: [Float16] = [Float16(0.5), Float16(0.5), Float16(0.5), Float16(1.0)]
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &px, bytesPerRow: 8)
        return tex
    }

    private static func mtlAddressMode(_ wrap: SamplerWrap) -> MTLSamplerAddressMode {
        switch wrap {
        case .repeat: return .repeat
        case .clampToEdge: return .clampToEdge
        case .mirroredRepeat: return .mirrorRepeat
        }
    }
}
