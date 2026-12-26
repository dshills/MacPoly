import Foundation
import Metal
import os
import PolyCore
import PolyEvaluation
import simd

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
    private struct Key: Hashable { let digest: String, frame: Int, smooth: Bool, foot: Int }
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
    fileprivate func frame(_ bake: VolumeBake, _ index: Int, smooth: Bool, foot: Int, cache: GPUResourceCache) -> VolumeFrame? {
        let key = Key(digest: bake.digest, frame: index, smooth: smooth, foot: foot)
        if let hit = state.withLockUnchecked({ state -> VolumeFrame? in
            state.clock += 1
            state.frames[key]?.used = state.clock
            return state.frames[key]?.frame
        }) { return hit }
        do {
            let made = try Self.upload(bake, index, smooth: smooth, foot: foot, cache: cache)
            state.withLockUnchecked { state in
                state.uploads += 1
                state.clock += 1
                state.frames[key] = (made, state.clock)
                var total = state.frames.values.reduce(0) { $0 + $1.frame.bytes }
                // One picture shows at most sixteen frames, each as stored and sharpened. They must not push each other out.
                while total > Self.maximumBytes, state.frames.count > 4 * SceneVolume.maximumVisible,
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

    private static func upload(_ bake: VolumeBake, _ index: Int, smooth: Bool, foot: Int, cache: GPUResourceCache) throws -> VolumeFrame {
        let size = MTLSize(width: Int(bake.dimensions.x), height: Int(bake.dimensions.y), depth: Int(bake.dimensions.z))
        guard smooth else { return try make(shown(of: bake, frame: index, foot: foot), size: size, cache: cache) }
        let cells = sharp(try values(of: bake, frame: index, foot: foot), size: bake.dimensions)
        return VolumeFrame(density: try texture(.r16Float, cells.map { Float16($0.x) }, "MacPoly.Smoke.Density.Sharp", size: size, cache: cache),
                           heat: try texture(.rg16Float, cells.map { SIMD2(Float16($0.y), Float16($0.z)) }, "MacPoly.Smoke.Heat.Sharp", size: size, cache: cache))
    }

    /// Density, temperature times flames, and flames of each cell. Straight lines and curves between cells then agree on how hot a flame is,
    /// also at its edge, where the gas beside it is cold.
    static func values(of bake: VolumeBake, frame: Int, foot: Int = 0) throws -> [SIMD4<Float>] {
        try shown(of: bake, frame: frame, foot: foot).map { packed in
            let cell = UInt32(littleEndian: packed), density = Float(Float16(bitPattern: UInt16(truncatingIfNeeded: cell)))
            // A damaged bake can hold infinity or NaN.
            let flame = Float(cell >> 24) / 255
            return SIMD4(density > 0 ? min(density, 65_504) : 0, Float(cell >> 16 & 255) / 255 * flame, flame, 0)
        }
    }

    /// The same cells for reading along a smooth curve. That curve blurs more than straight lines between cells do.
    /// Cells that stand out a little more make up for it, so that smoke keeps its brightness whichever way it is read. Straight lines pass on
    /// (8 / pi^2) of a wave four cells long, and the curve the square of that. The share that evens this out is (pi^2 / 8 - 1) / 2.
    static func sharp(_ stored: [SIMD4<Float>], size: SIMD3<Int32>) -> [SIMD4<Float>] {
        let x = Int(size.x), y = Int(size.y), z = Int(size.z), share = (Float.pi * Float.pi / 8 - 1) / 2
        return [SIMD4<Float>](unsafeUninitializedCapacity: stored.count) { out, used in
            stored.withUnsafeBufferPointer { cells in
                for k in 0..<z {
                    let back = k > 0 ? -x * y : 0, front = k < z - 1 ? x * y : 0
                    for j in 0..<y {
                        let down = j > 0 ? -x : 0, up = j < y - 1 ? x : 0, row = x * (j + y * k)
                        for i in 0..<x {
                            let at = row + i
                            var around = cells[i > 0 ? at - 1 : at] + cells[i < x - 1 ? at + 1 : at]
                            around += cells[at + down] + cells[at + up]
                            around += cells[at + back] + cells[at + front]
                            out[at] = simd_clamp(cells[at] * (1 + 6 * share) - around * share, SIMD4(repeating: -65_504), SIMD4(repeating: 65_504))
                        }
                    }
                }
            }
            used = stored.count
        }
    }

    /// How far a fire is drawn up at its foot, in eighths of the most. Only a few steps, so that moving the setting rarely makes new textures.
    static func foot(of volume: SceneVolume) -> Int {
        guard volume.kind == .fire, volume.look.glow > 0, volume.look.flameDetail > 0 else { return 0 }
        return max(1, Int((min(1, volume.look.flameDetail) * 8).rounded()))
    }

    /// The cells as they are drawn. `smokeGlow` lets flames begin at uneven heights above their source. Smoke that stayed below them would
    /// show the shape of the source as a gray slab, so it thins out over the same heights. Only smoke that burns with nothing burning
    /// below it does, and the bake itself keeps all of it.
    static func shown(of bake: VolumeBake, frame: Int, foot: Int) throws -> [UInt32] {
        let stored = try cells(of: bake, frame: frame)
        guard foot > 0 else { return stored }
        let row = Int(bake.dimensions.x), rows = Int(bake.dimensions.y)
        // The lengths that `smokeGlow` works with: tongues are 6.6 times as tall as a 44th of the longest side.
        let reach = Float(bake.dimensions.max()) * 6.6 / 44 * Float(foot) / 8
        let drops = [Float(0.25), 0.4, 0.55, 0.7].map { $0 * reach }
        return [UInt32](unsafeUninitializedCapacity: stored.count) { out, used in
            stored.withUnsafeBufferPointer { cells in
                func flame(_ at: Int) -> Float { Float(UInt32(littleEndian: cells[at]) >> 24) }
                for at in 0..<stored.count {
                    let cell = UInt32(littleEndian: cells[at]), own = Float(cell >> 24), density = Float(Float16(bitPattern: UInt16(truncatingIfNeeded: cell)))
                    out[at] = cells[at]
                    guard own > 0, density > 0, density.isFinite else { continue }
                    let y = at / row % rows, column = at - y * row
                    var share: Float = 0
                    for drop in drops {
                        let place = Float(y) - drop, floor = min(1, max(0, place + 0.5))
                        guard floor > 0 else { continue }
                        let low = max(0, place.rounded(.down)), part = max(0, place - low), j = Int(low)
                        let below = flame(column + j * row) * (1 - part) + flame(column + min(j + 1, rows - 1) * row) * part
                        share += min(1, below / own) * floor / Float(drops.count)
                    }
                    // Smoke with next to no flame in it stays.
                    let kept = 1 - (1 - share) * min(1, own / 25)
                    out[at] = (cell & 0xffff_0000 | UInt32(Float16(density * kept).bitPattern)).littleEndian
                }
            }
            used = stored.count
        }
    }

    /// The cells as a bake stores them.
    static func cells(of bake: VolumeBake, frame: Int) throws -> [UInt32] {
        var cells = [UInt32](repeating: 0, count: bake.cellCount)
        try cells.withUnsafeMutableBytes { try bake.decode(frame: frame, into: $0) }
        return cells
    }

    private static func texture<T>(_ format: MTLPixelFormat, _ values: [T], _ label: String, size: MTLSize, cache: GPUResourceCache) throws -> any MTLTexture {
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

    private static func make(_ cells: [UInt32], size: MTLSize, cache: GPUResourceCache) throws -> VolumeFrame {
        let count = cells.count
        let densities = [UInt16](unsafeUninitializedCapacity: count) { out, used in
            cells.withUnsafeBufferPointer { cells in for i in 0..<count { out[i] = UInt16(truncatingIfNeeded: UInt32(littleEndian: cells[i])) } }
            used = count
        }
        let heats = [UInt16](unsafeUninitializedCapacity: count) { out, used in
            cells.withUnsafeBufferPointer { cells in for i in 0..<count {
                let cell = UInt32(littleEndian: cells[i]), flame = cell >> 24
                out[i] = UInt16(((cell >> 16 & 255) * flame + 127) / 255 | flame << 8)
            } }
            used = count
        }
        return VolumeFrame(density: try texture(.r16Float, densities, "MacPoly.Smoke.Density", size: size, cache: cache), heat: try texture(.rg8Unorm, heats, "MacPoly.Smoke.Heat", size: size, cache: cache))
    }
}

/// Everything a shader needs to draw the volumes of one picture. Nil when the picture shows none.
struct VolumeBinding: @unchecked Sendable {
    let media: [VolumeMedium]
    let volumes: [EvaluatedVolume]
    let density: [any MTLTexture]
    let heat: [any MTLTexture]
    /// The stored frame behind each pair of textures, and nil where there is none.
    private let stored: [(bake: VolumeBake, frame: Int, foot: Int)?]

    /// `receives` leaves out lights that are linked to other objects.
    init?(packet: RenderPacket, forRender: Bool, cache: GPUResourceCache, lightMask: (ObjectID) -> UInt32 = { _ in .max }) {
        let drawn = EvaluatedVolume.drawn(in: packet, forRender: forRender)
        guard !drawn.isEmpty, let blank = cache.volumeTextures.blank(cache: cache) else { return nil }
        var frames: [VolumeFrame] = [], stored: [(bake: VolumeBake, frame: Int, foot: Int)?] = []
        for (volume, _) in drawn {
            guard let bake = volume.bake, volume.volume.holdsCells else {
                frames += [blank, blank]
                stored += [nil, nil]
                continue
            }
            let place = bake.place(at: volume.frame), foot = VolumeTextures.foot(of: volume.volume)
            guard let first = cache.volumeTextures.frame(bake, place.first, smooth: false, foot: foot, cache: cache) else { return nil }
            stored += [(bake, place.first, foot), place.blend > 0 ? (bake, place.second, foot) : nil]
            guard place.blend > 0 else {
                frames += [first, blank]
                continue
            }
            guard let second = cache.volumeTextures.frame(bake, place.second, smooth: false, foot: foot, cache: cache) else { return nil }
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
        self.stored = stored
    }

    /// The same frames for reading along a smooth curve. They are made when they are first asked for, so a moving view never waits for them.
    /// Nil when memory runs out.
    func smooth(cache: GPUResourceCache) -> (density: [any MTLTexture], heat: [any MTLTexture])? {
        var density = density, heat = heat
        for case (let i, let source?) in stored.enumerated() {
            guard let made = cache.volumeTextures.frame(source.bake, source.frame, smooth: true, foot: source.foot, cache: cache) else { return nil }
            (density[i], heat[i]) = (made.density, made.heat)
        }
        return (density, heat)
    }

    /// How many times the work of a scene without volumes one ray can take, for limits on each command buffer.
    func work(lights: Int) -> Int {
        // A single small bake has a hard cap on how many cells a ray can visit.
        // Avoid paying for up to four dispatches per sample for a modest flame.
        // Heavy bakes, noisy fog and scenes with many shadow rays keep their budget.
        if media.count == 1, lights <= 2, media[0].cells.w == 0,
           media[0].cells.xyz.max() <= 64, media[0].cool.w == 0 { return 1 }
        return 2 + media.count * (4 + max(1, lights)) / 2
    }

    /// Steps for the path tracer. The live view draws a whole frame at once, so many volumes and lights share a fixed
    /// number of steps there. Final pictures cover fewer pixels per command buffer instead.
    func set(interactive: Bool, lights: Int, smooth: Bool = true) -> VolumeSet {
        guard interactive else { return VolumeSet(media, steps: 128, shadowSteps: 48, smooth: smooth) }
        return VolumeSet(media, steps: max(12, 48 / media.count), shadowSteps: max(2, min(16, 192 / (media.count * max(1, lights)))), smooth: smooth)
    }
}
