import Foundation
import Metal
import os
import PolyCore
import PolyEvaluation

/// Baked frames on the GPU: one texture of densities and one of temperatures and flames for each stored frame.
final class VolumeFrame: @unchecked Sendable {
    let density: any MTLTexture
    let heat: any MTLTexture
    let bytes: Int

    init(density: any MTLTexture, heat: any MTLTexture) {
        self.density = density
        self.heat = heat
        bytes = density.allocatedSize + heat.allocatedSize
    }
}

/// Keeps the frames that were drawn last. Neighbouring pictures of a movie share one of their two frames.
final class VolumeTextures: Sendable {
    private struct Key: Hashable { let digest: String, frame: Int }
    private struct State {
        var frames: [Key: (frame: VolumeFrame, used: UInt64)] = [:]
        var clock: UInt64 = 0
        var blank: VolumeFrame?
        var uploads = 0
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    static let maximumBytes = 256 * 1024 * 1024

    func removeAll() { state.withLockUnchecked { $0.frames.removeAll() } }

    var uploads: Int { state.withLockUnchecked { $0.uploads } }

    /// Nil when memory runs out. The cache then holds the reason, and a render that checks its uploads fails with it.
    fileprivate func frame(_ bake: VolumeBake, _ index: Int, cache: GPUResourceCache) -> VolumeFrame? {
        let key = Key(digest: bake.digest, frame: index)
        if let hit = state.withLockUnchecked({ state -> VolumeFrame? in
            state.clock += 1
            state.frames[key]?.used = state.clock
            return state.frames[key]?.frame
        }) { return hit }
        do {
            let made = try Self.upload(bake, index, cache: cache)
            state.withLockUnchecked { state in
                state.uploads += 1
                state.clock += 1
                state.frames[key] = (made, state.clock)
                var total = state.frames.values.reduce(0) { $0 + $1.frame.bytes }
                // One picture shows at most sixteen frames. They must not push each other out.
                while total > Self.maximumBytes, state.frames.count > 2 * SceneVolume.maximumVisible,
                      let oldest = state.frames.min(by: { $0.value.used < $1.value.used }) {
                    total -= oldest.value.frame.bytes
                    state.frames[oldest.key] = nil
                }
            }
            return made
        } catch {
            cache.recordFailure(error.localizedDescription)
            return nil
        }
    }

    fileprivate func blank(cache: GPUResourceCache) -> VolumeFrame? {
        if let made = state.withLockUnchecked({ $0.blank }) { return made }
        do {
            let made = try Self.make([0], size: MTLSize(width: 1, height: 1, depth: 1), cache: cache)
            state.withLockUnchecked { $0.blank = made }
            return made
        } catch {
            cache.recordFailure(error.localizedDescription)
            return nil
        }
    }

    private static func upload(_ bake: VolumeBake, _ index: Int, cache: GPUResourceCache) throws -> VolumeFrame {
        try make(cells(of: bake, frame: index), size: MTLSize(width: Int(bake.dimensions.x), height: Int(bake.dimensions.y), depth: Int(bake.dimensions.z)),
                 cache: cache)
    }

    static func cells(of bake: VolumeBake, frame: Int) throws -> [UInt32] {
        var cells = [UInt32](repeating: 0, count: bake.cellCount)
        try cells.withUnsafeMutableBytes { try bake.decode(frame: frame, into: $0) }
        return cells
    }

    private static func make(_ cells: [UInt32], size: MTLSize, cache: GPUResourceCache) throws -> VolumeFrame {
        func texture<T>(_ format: MTLPixelFormat, _ values: [T], _ label: String) throws -> any MTLTexture {
            let descriptor = MTLTextureDescriptor()
            descriptor.textureType = .type3D
            descriptor.pixelFormat = format
            (descriptor.width, descriptor.height, descriptor.depth) = (size.width, size.height, size.depth)
            descriptor.usage = .shaderRead
            descriptor.storageMode = cache.device.hasUnifiedMemory ? .shared : .managed
            guard let made = cache.makeResidentTexture(descriptor) else {
                throw PolyMetalError.commandExecutionFailed("Not enough GPU memory for smoke of \(size.width) × \(size.height) × \(size.depth) cells.")
            }
            made.label = label
            let row = size.width * MemoryLayout<T>.stride
            values.withUnsafeBytes {
                made.replace(region: MTLRegion(origin: MTLOrigin(), size: size), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!,
                             bytesPerRow: row, bytesPerImage: row * size.height)
            }
            return made
        }
        let count = cells.count
        let densities = [UInt16](unsafeUninitializedCapacity: count) { out, used in
            cells.withUnsafeBufferPointer { cells in for i in 0..<count { out[i] = UInt16(truncatingIfNeeded: UInt32(littleEndian: cells[i])) } }
            used = count
        }
        let heats = [UInt16](unsafeUninitializedCapacity: count) { out, used in
            cells.withUnsafeBufferPointer { cells in for i in 0..<count { out[i] = UInt16(truncatingIfNeeded: UInt32(littleEndian: cells[i]) >> 16) } }
            used = count
        }
        return VolumeFrame(density: try texture(.r16Float, densities, "MacPoly.Smoke.Density"), heat: try texture(.rg8Unorm, heats, "MacPoly.Smoke.Heat"))
    }
}

/// Everything a shader needs to draw the volumes of one picture. Nil when the picture shows none.
struct VolumeBinding: @unchecked Sendable {
    let media: [VolumeMedium]
    let volumes: [EvaluatedVolume]
    let density: [any MTLTexture]
    let heat: [any MTLTexture]

    /// `receives` leaves out lights that are linked to other objects.
    init?(packet: RenderPacket, forRender: Bool, cache: GPUResourceCache, lightMask: (ObjectID) -> UInt32 = { _ in .max }) {
        let drawn = EvaluatedVolume.drawn(in: packet, forRender: forRender)
        guard !drawn.isEmpty, let blank = cache.volumeTextures.blank(cache: cache) else { return nil }
        var frames: [VolumeFrame] = []
        for (volume, _) in drawn {
            guard let bake = volume.bake, volume.volume.needsBake else {
                frames += [blank, blank]
                continue
            }
            let place = bake.place(at: volume.frame)
            guard let first = cache.volumeTextures.frame(bake, place.first, cache: cache) else { return nil }
            guard place.blend > 0 else {
                frames += [first, blank]
                continue
            }
            guard let second = cache.volumeTextures.frame(bake, place.second, cache: cache) else { return nil }
            frames += [first, second]
        }
        while frames.count < 2 * SceneVolume.maximumVisible { frames.append(blank) }
        volumes = drawn.map(\.volume)
        media = drawn.map { volume, medium in
            var medium = medium
            medium.mask.x = lightMask(volume.objectID)
            return medium
        }
        density = frames.map(\.density)
        heat = frames.map(\.heat)
    }

    /// How many times the work of a scene without volumes one ray can take, for limits on each command buffer.
    func work(lights: Int) -> Int { 2 + media.count * (4 + max(1, lights)) / 2 }

    /// Steps for the path tracer. The live view draws a whole frame at once, so many volumes and lights share a fixed
    /// number of steps there. Final pictures cover fewer pixels per command buffer instead.
    func set(interactive: Bool, lights: Int) -> VolumeSet {
        guard interactive else { return VolumeSet(media, steps: 128, shadowSteps: 48, smooth: true) }
        return VolumeSet(media, steps: max(12, 48 / media.count), shadowSteps: max(2, min(16, 192 / (media.count * max(1, lights)))), smooth: true)
    }
}
