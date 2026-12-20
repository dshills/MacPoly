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
    public var textureUploadBytes: UInt64 = 0
    public var uploadFailures: UInt64 = 0
    public var lastUploadError: String?
    public var lastFrameDrawCalls: Int
    public var lastFrameTriangleCount: Int
    public var lastFrameMilliseconds: Double

    public var totalResidentBytes: Int {
        residentMeshBufferBytes + residentTextureBytes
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

    public init(
        meshHash: String,
        vertexBuffer: any MTLBuffer,
        indexBuffer: (any MTLBuffer)?,
        wireIndexBuffer: (any MTLBuffer)?,
        submeshes: [GPUSubmeshRange],
        vertexCount: Int,
        indexCount: Int,
        wireIndexCount: Int,
        byteSize: Int
    ) {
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
}

// MARK: - GPU Resource Cache

public final class GPUResourceCache: @unchecked Sendable {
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

    private struct State: @unchecked Sendable {
        var maxTextureCacheBytes: Int
        var maxMeshCacheBytes: Int
        var accessClock: UInt64 = 0
        var meshCache: [String: MeshEntry] = [:]
        var textureCache: [TextureCacheKey: TextureEntry] = [:]
        var hdriCache: [String: TextureEntry] = [:]
        var samplerCache: [SamplerCacheKey: SamplerBox] = [:]

        var meshHits: Int = 0
        var meshMisses: Int = 0
        var textureHits: Int = 0
        var textureMisses: Int = 0
        var meshUploadBytes: UInt64 = 0
        var textureUploadBytes: UInt64 = 0
        var uploadFailures: UInt64 = 0
        var lastUploadError: String?
        var lastFrameDrawCalls: Int = 0
        var lastFrameTriangleCount: Int = 0
        var lastFrameMilliseconds: Double = 0.0

        var residentMeshBytes: Int {
            meshCache.values.reduce(0) { $0 + $1.buffers.byteSize }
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

    private func recordFailure(_ message: String) {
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

    private func makeResidentTexture(_ descriptor: MTLTextureDescriptor) -> (any MTLTexture)? {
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
            }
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
        lock.withLock { s in
            s.meshCache.removeAll()
            s.textureCache.removeAll()
            s.hdriCache.removeAll()
        }
    }

    // MARK: - Mesh Buffers (Shared Across Linked Instances by Content Hash)

    public func meshBuffers(for evaluatedMesh: EvaluatedRenderMesh) -> GPUMeshBuffers? {
        let key = evaluatedMesh.evaluatedMeshHash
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
        var required = 0
        for bytes in [vBytes, iBytes, wBytes] where bytes > 0 {
            let aligned = device.heapBufferSizeAndAlign(length: bytes, options: .storageModeShared).size
            guard aligned >= 0, aligned <= Int.max - required else {
                recordFailure("GPU mesh allocation exceeds addressable storage.")
                return nil
            }
            required += aligned
        }
        guard let lease = reserve(max(totalBytes, required)) else { return nil }
        func upload(_ address: UnsafeRawPointer?, _ bytes: Int, _ label: String) -> (any MTLBuffer)? {
            guard bytes > 0 else { return nil }
            guard let address,
                  let buffer = device.makeBuffer(bytes: address, length: bytes, options: .storageModeShared) else {
                recordFailure("Metal failed to allocate \(bytes) bytes for \(label).")
                return nil
            }
            buffer.label = "MacPoly.\(label).\(key.prefix(8))"
            retainLease(lease, on: buffer)
            return buffer
        }
        guard let vertexBuffer = upload(dm.vertices.baseAddress, vBytes, "VB") else { return nil }
        let indexBuffer = upload(dm.indices.baseAddress, iBytes, "IB")
        let wireIndexBuffer = upload(dm.wireIndices.baseAddress, wBytes, "WireIB")
        guard iCount == 0 || indexBuffer != nil, wCount == 0 || wireIndexBuffer != nil else { return nil }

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
        if submeshes.isEmpty && iCount > 0 {
            submeshes.append(GPUSubmeshRange(materialSlot: 0, indexOffset: 0, indexCount: iCount))
        }

        let buffers = GPUMeshBuffers(
            meshHash: key,
            vertexBuffer: vertexBuffer,
            indexBuffer: indexBuffer,
            wireIndexBuffer: wireIndexBuffer,
            submeshes: submeshes,
            vertexCount: vCount,
            indexCount: iCount,
            wireIndexCount: wCount,
            byteSize: totalBytes
        )

        lock.withLock { s in
            s.accessClock &+= 1
            s.meshUploadBytes &+= UInt64(totalBytes)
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
        if let imageID = environment.hdriImageID,
           let img = images[imageID],
           !img.isMissingOrCorrupt,
           !img.encodedBytes.isEmpty,
           let tex = hdriTexture(for: img) {
            return tex
        }
        return proceduralHDRITexture(preset: environment.preset)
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
    public func proceduralHDRITexture(preset: EnvironmentPreset) -> any MTLTexture {
        let effectivePreset: EnvironmentPreset = (preset == .transparent) ? .studio : preset
        let cacheKey = effectivePreset.rawValue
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
        let buffer = HDRILoader.generateProceduralHDRI(preset: effectivePreset, width: hdriW, height: hdriH)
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

    private func makeHDRITexture(from buffer: HDRIImageBuffer, label: String) -> (any MTLTexture)? {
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

    // MARK: - Image Decoding (Exact sRGB vs Linear Data & Straight Alpha Preservation)

    /// Decodes PNG/JPEG bytes into top-left origin straight-alpha 8-bit RGBA.
    /// - When `isSRGB == true`: converts/preserves sRGB encoded bytes so Metal `.rgba8Unorm_srgb`
    ///   decodes them to linear light accurately.
    /// - When `isSRGB == false`: suppresses gamma conversion so raw linear data values
    ///   (normal maps, AO/roughness/metallic maps) survive bit-exact!
    internal static func decodeRGBA8(data: Data, isSRGB: Bool) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0, width <= 8192, height <= 8192 else {
            return nil
        }

        // Fast exact path for 8-bit straight RGBA / RGB images when decoding linear data:
        // preserves exact raw bytes without CoreGraphics alpha premultiplication rounding or gamma conversion!
        if !isSRGB, let direct = extractDirect8BitRGBA(cgImage: cgImage, width: width, height: height) {
            return (width, height, direct)
        }
        if isSRGB,
           let csName = cgImage.colorSpace?.name,
           csName == CGColorSpace.sRGB,
           let direct = extractDirect8BitRGBA(cgImage: cgImage, width: width, height: height) {
            return (width, height, direct)
        }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let bytesPerRow = width * 4

        let targetColorSpace: CGColorSpace
        let drawImage: CGImage

        if isSRGB {
            targetColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            drawImage = cgImage
        } else {
            // For linear data maps, match source and destination color spaces to DeviceRGB
            // so CoreGraphics performs zero gamma transformation.
            let devRGB = CGColorSpaceCreateDeviceRGB()
            targetColorSpace = devRGB
            if cgImage.colorSpace?.model == .rgb, let untagged = cgImage.copy(colorSpace: devRGB) {
                drawImage = untagged
            } else {
                drawImage = cgImage
            }
        }

        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        let ok: Bool = pixels.withUnsafeMutableBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: targetColorSpace,
                      bitmapInfo: bitmapInfo.rawValue
                  ) else {
                return false
            }
            ctx.interpolationQuality = .none
            ctx.draw(drawImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }

        // Unpremultiply alpha so alpha-mask textures retain exact straight RGB & alpha values.
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = pixels[i + 3]
            if a > 0 && a < 255 {
                let scale = 255.0 / Double(a)
                pixels[i] = UInt8(min(255, Int((Double(pixels[i]) * scale).rounded())))
                pixels[i + 1] = UInt8(min(255, Int((Double(pixels[i + 1]) * scale).rounded())))
                pixels[i + 2] = UInt8(min(255, Int((Double(pixels[i + 2]) * scale).rounded())))
            }
        }

        return (width, height, pixels)
    }

    private static func extractDirect8BitRGBA(cgImage: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard cgImage.bitsPerComponent == 8,
              let provider = cgImage.dataProvider,
              let cfData = provider.data else {
            return nil
        }
        let bpp = cgImage.bitsPerPixel
        let srcBytesPerRow = cgImage.bytesPerRow
        let alphaInfo = cgImage.alphaInfo
        let byteOrder = cgImage.bitmapInfo.intersection(.byteOrderMask)
        let is32Little = (byteOrder == .byteOrder32Little)
        let length = CFDataGetLength(cfData)
        guard let srcPtr = CFDataGetBytePtr(cfData), length >= height * srcBytesPerRow else {
            return nil
        }

        if bpp == 32 && !is32Little && (alphaInfo == .last || alphaInfo == .noneSkipLast) {
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let srcRow = srcPtr.advanced(by: y * srcBytesPerRow)
                let dstBase = y * width * 4
                for x in 0..<width {
                    let s = x * 4
                    let d = dstBase + s
                    out[d] = srcRow[s]
                    out[d + 1] = srcRow[s + 1]
                    out[d + 2] = srcRow[s + 2]
                    out[d + 3] = (alphaInfo == .noneSkipLast) ? 255 : srcRow[s + 3]
                }
            }
            return out
        }

        if bpp == 24 && alphaInfo == .none {
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let srcRow = srcPtr.advanced(by: y * srcBytesPerRow)
                let dstBase = y * width * 4
                for x in 0..<width {
                    let s = x * 3
                    let d = dstBase + x * 4
                    out[d] = srcRow[s]
                    out[d + 1] = srcRow[s + 1]
                    out[d + 2] = srcRow[s + 2]
                    out[d + 3] = 255
                }
            }
            return out
        }

        if bpp == 8 && cgImage.colorSpace?.model == .monochrome {
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let srcRow = srcPtr.advanced(by: y * srcBytesPerRow)
                let dstBase = y * width * 4
                for x in 0..<width {
                    let g = srcRow[x]
                    let d = dstBase + x * 4
                    out[d] = g
                    out[d + 1] = g
                    out[d + 2] = g
                    out[d + 3] = 255
                }
            }
            return out
        }

        return nil
    }

    // MARK: - LRU Eviction

    private static func evictMeshesLRU(state: inout State, protectedKeys: Set<String>) {
        var total = state.residentMeshBytes
        guard total > state.maxMeshCacheBytes else { return }
        let candidates = state.meshCache
            .filter { !protectedKeys.contains($0.key) }
            .sorted { $0.value.lastAccess < $1.value.lastAccess }
        for (key, entry) in candidates {
            guard total > state.maxMeshCacheBytes else { break }
            state.meshCache.removeValue(forKey: key)
            total -= entry.buffers.byteSize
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
