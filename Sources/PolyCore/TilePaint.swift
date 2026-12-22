import Foundation
import simd
import os

public struct PaintChannels: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let red = Self(rawValue: 1)
    public static let green = Self(rawValue: 2)
    public static let blue = Self(rawValue: 4)
    public static let alpha = Self(rawValue: 8)
    public static let rgb: Self = [.red, .green, .blue]
    public static let rgba: Self = [.rgb, .alpha]
}

private func paintError(_ reason: String) -> PolyCoreError { .invalidOperation(reason) }
private func pixels(_ image: ImageResource) throws -> [UInt8] {
    guard !image.isMissingOrCorrupt,
          let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true),
          rgba.width == image.width, rgba.height == image.height else {
        throw paintError("Cannot decode paint tile \(image.name).")
    }
    return rgba.bytes
}
private func encode(_ bytes: [UInt8], _ image: ImageResource) throws -> Data {
    try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(bytes), width: image.width, height: image.height).get()
}

/// Retain a short, bounded window of immutable PNG results. A cache miss
/// always falls back to the sparse history, including after eviction.
private enum PaintEncodings {
    private struct State {
        var pngs: [String: Data] = [:]
        var order: [String] = []
        var bytes = 0
    }
    private static let storage = OSAllocatedUnfairLock(initialState: State())

    static func lookup(_ hash: String) -> Data? {
        storage.withLock { $0.pngs[hash] }
    }

    static func remember(_ png: Data, hash: String) {
        let limit = 64 << 20
        guard png.count <= limit else { return }
        storage.withLock { state in
            guard state.pngs[hash] == nil else { return }
            while state.bytes + png.count > limit || state.order.count >= 64 {
                let oldest = state.order.removeFirst()
                state.bytes -= state.pngs.removeValue(forKey: oldest)!.count
            }
            state.order.append(hash)
            state.pngs[hash] = png
            state.bytes += png.count
        }
    }
}

/// Changed RGBA spans only. Foreign codecs and PNGs with custom metadata
/// retain the original bitstream if ImageIO cannot reproduce it exactly.
public struct TilePaintPatch: Sendable {
    struct Span: Sendable {
        let start: Int
        let old, new: [UInt8]
    }
    public let id: ImageID
    let width, height: Int
    let oldHash, newHash: String
    let oldFormat: ImageFormat
    let original: Data?
    let spans: [Span]
    public var estimatedBytes: Int { spans.reduce(256 + (original?.count ?? 0)) { $0 + 64 + $1.old.count * 2 } }

    func applying(to current: ImageResource?, forward: Bool) throws -> ImageResource {
        guard var resource = current, resource.id == id, !resource.isMissingOrCorrupt,
              resource.width == width, resource.height == height,
              resource.format == (forward ? oldFormat : .png),
              resource.sha256 == (forward ? oldHash : newHash),
              ImageResource.computeSHA256Hex(resource.encodedBytes) == resource.sha256 else {
            throw paintError("The tile changed during this stroke.")
        }
        let expected = forward ? newHash : oldHash
        if !forward, let original {
            resource.encodedBytes = original
        } else if let cached = PaintEncodings.lookup(expected) {
            resource.encodedBytes = cached
        } else {
            var bytes = try pixels(resource)
            for span in spans {
                let value = forward ? span.new : span.old
                guard span.start >= 0, span.start + value.count <= bytes.count else {
                    throw paintError("Invalid paint patch extent.")
                }
                bytes.replaceSubrange(span.start..<(span.start + value.count), with: value)
            }
            resource.encodedBytes = try encode(bytes, resource)
        }
        resource.format = forward ? .png : oldFormat
        resource.sha256 = ImageResource.computeSHA256Hex(resource.encodedBytes)
        guard resource.sha256 == expected else {
            throw paintError("Texture encoding changed. No edit was applied.")
        }
        if forward || original == nil { PaintEncodings.remember(resource.encodedBytes, hash: expected) }
        return resource
    }
}

/// Copy-on-write stroke on a binding. Only touched tiles are decoded.
/// Evicted pages keep only changed row spans over the immutable source.
public final class TilePaintStroke {
    /// A tightly packed RGBA8 rectangle. The source image and the patch
    /// history remain immutable while the viewport consumes these pixels.
    public struct PreviewRegion: Sendable {
        public let imageID: ImageID
        public let dimensions: SIMD2<Int>
        public let x, y, width, height: Int
        public let bytes: [UInt8]
    }

    private struct Bounds {
        var x0, y0, x1, y1: Int
        mutating func include(_ first: Int, _ last: Int, row: Int) {
            x0 = min(x0, first)
            x1 = max(x1, last)
            y0 = min(y0, row)
            y1 = max(y1, row + 1)
        }
    }

    private var pending: [Int: Bounds] = [:]
    public var imageIDs: Set<ImageID> { Set(tiles.values.map(\.id)) }
    private let tiles: [Int: ImageResource]
    private let tiled: Bool
    private let size: SIMD2<Int>
    private let pageLimit: Int
    private var pages: [Int: [UInt8]] = [:]
    private var recency: [Int] = []
    private struct ParkedRow {
        let start: Int
        let bytes: [UInt8]
    }
    private var parked: [Int: [ParkedRow]] = [:]
    // Save unmodified row bytes before the first write to each interval.
    // A broad stroke falls back to decoding the source rather than keeping
    // another tile's worth of mutable storage alongside the resident pages.
    private var originals: [Int: [Int: ParkedRow]] = [:]
    private var originalBytes = 0
    private var reconstructOriginals = false

    private func capture(_ tile: Int, row: Int, columns: Range<Int>) {
        guard !reconstructOriginals else { return }
        let prior = originals[tile]?[row]
        var lo = (row * size.x + columns.lowerBound) * 4
        var hi = lo + columns.count * 4
        if let prior {
            lo = min(lo, prior.start)
            hi = max(hi, prior.start + prior.bytes.count)
            if hi - lo == prior.bytes.count { return }
        }
        originalBytes += hi - lo - (prior?.bytes.count ?? 0)
        if originalBytes > 8 << 20 {
            originals.removeAll()
            reconstructOriginals = true
            return
        }
        var bytes = Array(pages[tile]![lo..<hi])
        if let prior {
            let offset = prior.start - lo
            bytes.replaceSubrange(offset..<(offset + prior.bytes.count), with: prior.bytes)
        }
        originals[tile, default: [:]][row] = ParkedRow(start: lo, bytes: bytes)
    }

    private var dirty: [Int: [Int: Range<Int>]] = [:]
    public var residentTileCount: Int { pages.count }
    public var touchedTiles: [Int] { dirty.keys.sorted() }
    public private(set) var missingTiles: Set<Int> = []

    public init(binding: TextureBinding, images: [ImageID: ImageResource],
                budget: Int = 128 << 20) throws {
        var ids = binding.udimTiles ?? [:]
        if let base = ids[1001], base != binding.imageID { throw paintError("Conflicting base tile.") }
        ids[1001] = binding.imageID
        guard let base = images[binding.imageID], (1...8192).contains(base.width), (1...8192).contains(base.height),
              Set(ids.values).count == ids.count else { throw paintError("Missing or aliased paint tiles.") }
        var sources: [Int: ImageResource] = [:]
        for (tile, id) in ids {
            guard (1001...2000).contains(tile), let image = images[id],
                  image.width == base.width, image.height == base.height else {
                throw paintError("Tile \(tile) must exist and match the base resolution.")
            }
            sources[tile] = image
        }
        let bytes = base.width * base.height * 4
        guard budget >= bytes else { throw paintError("A single tile exceeds the paint budget.") }
        self.pageLimit = budget / bytes
        self.size = SIMD2(base.width, base.height)
        self.tiles = sources
        self.tiled = binding.udimTiles != nil
    }

    private func pagePixels(_ id: Int) throws -> [UInt8] {
        if let resident = pages[id] { return resident }
        guard let image = tiles[id] else { throw paintError("Missing tile \(id).") }
        var page = try pixels(image)
        for row in parked[id] ?? [] {
            page.replaceSubrange(row.start..<(row.start + row.bytes.count), with: row.bytes)
        }
        return page
    }

    private func load(_ id: Int) throws {
        if pages[id] == nil {
            if pages.count >= pageLimit {
                let evicted = recency[0]
                if let rows = dirty[evicted], let page = pages[evicted] {
                    parked[evicted] = rows.map { y, bounds in
                        let start = (y * size.x + bounds.lowerBound) * 4
                        return ParkedRow(start: start, bytes: Array(page[start..<(start + bounds.count * 4)]))
                    }
                }
                pages.removeValue(forKey: evicted)
                recency.removeFirst()
            }
            pages[id] = try pagePixels(id)
            parked.removeValue(forKey: id)
        }
        recency.removeAll { $0 == id }
        recency.append(id)
    }

    public func paint(from start: SIMD2<Float>? = nil, to uv: SIMD2<Float>, brush: PaintBrushSettings,
                      channels: PaintChannels = .rgb, pressure: Float = 1, cloneOffset: SIMD2<Float>? = nil,
                      mask: (SIMD2<Float>) -> Float = { _ in 1 }) throws {
        let a = start ?? uv
        guard abs(uv.x) < 1000, abs(uv.y) < 1000, abs(a.x) < 1000, abs(a.y) < 1000,
              pressure.isFinite, brush.strength.isFinite, brush.hardness.isFinite,
              (0.1...4096).contains(brush.radiusPixels), (0..<4).allSatisfy({ brush.color[$0].isFinite }) else {
            throw paintError("Invalid paint settings.")
        }
        guard pressure > 0, !channels.isEmpty else { return }
        let dimensions = SIMD2<Float>(Float(size.x), Float(size.y))
        let radius = max(0.5, brush.radiusPixels * sqrt(min(1, pressure)))
        let distance = simd_length((uv - a) * dimensions)
        let steps = Int(ceil(distance / max(1, radius * 0.35)))
        guard steps <= 8192 else { throw paintError("Stroke is too long. Split it into shorter segments.") }
        var cloneSource: [Int: [UInt8]] = [:]
        for step in min(steps, 1)...steps {
            var center = a + (uv - a) * (Float(step) / Float(max(1, steps)))
            if !tiled { center -= floor(center) }
            let extent = SIMD2<Float>(repeating: radius) / dimensions
            let lo = simd_max(SIMD2<Int>(floor(center - extent)), .zero)
            let hi = simd_min(SIMD2<Int>(floor(center + extent)), tiled ? SIMD2(9,99) : .zero)
            guard lo.x <= hi.x, lo.y <= hi.y else { continue }
            for v in lo.y...hi.y {
                for u in lo.x...hi.x {
                    let id = 1001 + u + 10 * v
                    guard tiles[id] != nil else { missingTiles.insert(id); continue }
                    let origin = SIMD2<Float>(Float(u),Float(v))
                    let c = (center - origin) * dimensions
                    let x0 = max(0, Int(floor(c.x-radius))), x1 = min(size.x, Int(ceil(c.x+radius)))
                    let y0 = max(0, Int(floor(c.y-radius))), y1 = min(size.y, Int(ceil(c.y+radius)))
                    guard x0 < x1, y0 < y1 else { continue }
                    try load(id)
                    for y in y0..<y1 {
                        var first = x1, last = x0
                        for x in x0..<x1 {
                            let q = SIMD2<Float>(Float(x)+0.5, Float(y)+0.5)
                            let d = simd_length(q-c) / radius
                            if d >= 1 { continue }
                            let point = origin + q / dimensions
                            let strength = min(1, (1-d) / max(0.00001, 1-brush.hardness))
                            let weight = min(1, max(0, pressure * mask(point) * brush.strength * strength))
                            if weight == 0 { continue }
                            var color = brush.erase ? SIMD4<Float>(0.78,0.78,0.78,1) : brush.color
                            if let offset = cloneOffset {
                                let src = point + offset
                                guard src.x >= 0, src.x < 10, src.y >= 0, src.y < 100 else { continue }
                                let tile = 1001 + Int(src.x) + 10 * Int(src.y)
                                guard let original = tiles[tile] else { continue }
                                if cloneSource[tile] == nil {
                                    if cloneSource.count >= pageLimit { cloneSource.removeAll() }
                                    cloneSource[tile] = try pixels(original)
                                }
                                let pixel = SIMD2<Int>((src - floor(src)) * dimensions)
                                let j = (pixel.y * size.x + pixel.x) * 4
                                for k in 0..<4 { color[k] = Float(cloneSource[tile]![j+k]) / 255 }
                            }
                            let i = (y * size.x + x) * 4
                            for k in 0..<4 where channels.rawValue & (1 << k) != 0 {
                                let old = Float(pages[id]![i+k]) / 255
                                let value: UInt8
                                if k == 3 {
                                    value = ColorService.linearToUInt8(old + weight * (color[k] - old))
                                } else {
                                    let a = ColorService.sRGBToLinear(old)
                                    let b = ColorService.sRGBToLinear(color[k])
                                    value = ColorService.linearToSRGB8(a + weight * (b-a))
                                }
                                if pages[id]![i+k] != value {
                                    if first == x1 { capture(id, row: y, columns: x0..<x1) }
                                    pages[id]![i+k] = value
                                    first = min(x, first)
                                    last = max(x+1, last)
                                }
                            }
                        }
                        if first < last {
                            let prior = dirty[id]?[y] ?? first..<last
                            dirty[id, default: [:]][y] = min(first, prior.lowerBound)..<max(last, prior.upperBound)
                            pending[id, default: Bounds(x0: first, y0: y, x1: last, y1: y+1)]
                                .include(first, last, row: y)
                        }
                    }
                }
            }
        }
    }

    /// Pull once per submitted frame. Coalesced mouse events accumulate
    /// until draw time. Replay from the undo spans after a device or scene
    /// change, or when the previous command buffer could not be submitted.
    public func takePreviewRegions(replay: Bool = false) throws -> [PreviewRegion] {
        if replay {
            for (id, rows) in dirty {
                for (y, range) in rows {
                    pending[id, default: Bounds(x0: range.lowerBound, y0: y, x1: range.upperBound, y1: y+1)]
                        .include(range.lowerBound, range.upperBound, row: y)
                }
            }
        }
        var result: [PreviewRegion] = []
        for (id, rect) in pending {
            guard let image = tiles[id] else { throw paintError("Missing preview tile.") }
            let page = try pagePixels(id)
            let width = rect.x1 - rect.x0, height = rect.y1 - rect.y0
            var bytes: [UInt8] = []
            bytes.reserveCapacity(width * height * 4)
            for y in rect.y0..<rect.y1 {
                let first = (y * size.x + rect.x0) * 4
                bytes.append(contentsOf: page[first..<(first + width * 4)])
            }
            result.append(PreviewRegion(imageID: image.id, dimensions: size, x: rect.x0, y: rect.y0,
                                        width: width, height: height, bytes: bytes))
        }
        pending.removeAll(keepingCapacity: true)
        return result
    }

    public func preview() throws -> [ImageID: ImageResource] {
        var result: [ImageID: ImageResource] = [:]
        for tile in touchedTiles {
            var image = tiles[tile]!
            image.encodedBytes = try encode(pagePixels(tile), image)
            image.format = .png
            image.sha256 = ImageResource.computeSHA256Hex(image.encodedBytes)
            result[image.id] = image
        }
        return result
    }

    public func patches() throws -> [TilePaintPatch] {
        var result: [TilePaintPatch] = []
        for id in touchedTiles {
            try load(id)
            let source = tiles[id]!
            let known = PaintEncodings.lookup(source.sha256) == source.encodedBytes
            let old = try (reconstructOriginals || !known) ? pixels(source) : nil
            let new = pages[id]!
            var spans: [TilePaintPatch.Span] = []
            for (y, bounds) in dirty[id]! {
                let row = y * size.x
                let indices = (row + bounds.lowerBound)*4..<(row + bounds.upperBound)*4
                let before: ArraySlice<UInt8>
                if let old {
                    before = old[indices]
                } else {
                    guard let row = originals[id]?[y] else { throw paintError("Missing original paint span.") }
                    let start = indices.lowerBound - row.start
                    before = row.bytes[start..<(start + indices.count)]
                }
                if !before.elementsEqual(new[indices]) {
                    spans.append(.init(start: indices.lowerBound, old: Array(before), new: Array(new[indices])))
                }
            }
            if spans.isEmpty { continue }
            var canonical = known
            if !known, let old {
                let encoded = try encode(old, source)
                canonical = encoded == source.encodedBytes
                if canonical {
                    PaintEncodings.remember(encoded, hash: ImageResource.computeSHA256Hex(encoded))
                }
            }
            let png = try encode(new, source)
            let hash = ImageResource.computeSHA256Hex(png)
            PaintEncodings.remember(png, hash: hash)
            result.append(.init(id: source.id, width: source.width, height: source.height,
                                oldHash: source.sha256, newHash: hash, oldFormat: source.format,
                                original: canonical ? nil : source.encodedBytes, spans: spans))
        }
        return result
    }
}

public extension TilePaintStroke {
    /// Copy only the channels changed by the brush into adjacent unoccupied
    /// texels. Rasterize the dirty rectangle plus the margin, never the full atlas.
    func bleed(mesh: MeshHandle, margin: Int = 4) throws {
        guard margin > 0, !dirty.isEmpty else { return }
        guard margin <= 16, let map = mesh.uvCoordinates(layerID: mesh.activeUVLayerID) else {
            throw paintError("Select an edit UV map and a gutter of up to 16 px.")
        }
        let display = try mesh.triangulateDisplay().get().displayMesh
        defer { withExtendedLifetime(display) {} }
        let triangles = display.indices
        let dimensions = SIMD2<Float>(Float(size.x), Float(size.y))
        for tile in touchedTiles {
            guard let rows = dirty[tile], let start = rows.keys.min(), let end = rows.keys.max(),
                  let left = rows.values.map(\.lowerBound).min(), let right = rows.values.map(\.upperBound).max() else { continue }
            let x0 = max(0, left-margin), y0 = max(0, start-margin)
            let w = min(size.x, right+margin)-x0, h = min(size.y, end+1+margin)-y0
            let offset = SIMD2<Float>(Float((tile-1001)%10), Float((tile-1001)/10))
            func position(_ index: Int) -> SIMD2<Float> {
                let value = map[Int(triangles[index])]
                return (value-offset)*dimensions - SIMD2<Float>(Float(x0),Float(y0))
            }
            func edge(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
                (b.x-a.x)*(p.y-a.y) - (b.y-a.y)*(p.x-a.x)
            }
            var mask = [UInt8](repeating: 0, count: w*h)
            for i in stride(from: 0, to: triangles.count, by: 3) {
                let a = position(i), b = position(i+1), c = position(i+2)
                let area = edge(c,a,b)
                guard area.isFinite, abs(area) > 1e-8 else { continue }
                let lo = simd_max(simd_min(a,simd_min(b,c)), .zero)
                let hi = simd_min(simd_max(a,simd_max(b,c)), SIMD2<Float>(Float(w),Float(h)))
                guard lo.x < hi.x, lo.y < hi.y else { continue }
                for y in Int(lo.y)..<Int(ceil(hi.y)) {
                    for x in Int(lo.x)..<Int(ceil(hi.x)) {
                        let p = SIMD2<Float>(Float(x)+0.5,Float(y)+0.5)
                        if edge(p,a,b)*area >= 0 && edge(p,b,c)*area >= 0 && edge(p,c,a)*area >= 0 {
                            mask[y*w+x] = 1
                        }
                    }
                }
            }
            try load(tile)
            for y in y0..<(y0 + h) { capture(tile, row: y, columns: x0..<(x0 + w)) }
            let baseline = try reconstructOriginals ? pixels(tiles[tile]!) : nil
            func original(_ j: Int) -> UInt8 {
                if let baseline { return baseline[j] }
                let row = originals[tile]![j / (4 * size.x)]!
                return row.bytes[j - row.start]
            }
            func byteIndex(_ i: Int) -> Int { ((i/w+y0)*size.x + i%w+x0)*4 }
            // Limit the initial frontier to changed boundary samples.
            var queue: [Int] = []
            for i in mask.indices where mask[i] == 1 {
                let x = i%w, y = i/w
                if x > 0 && x+1 < w && y > 0 && y+1 < h &&
                    mask[i-1] == 1 && mask[i+1] == 1 && mask[i-w] == 1 && mask[i+w] == 1 { continue }
                let j = byteIndex(i)
                if (0..<4).contains(where: { pages[tile]![j+$0] != original(j+$0) }) { queue.append(i) }
            }
            for _ in 0..<margin {
                if queue.isEmpty { break }
                var next: [Int] = []
                for i in queue {
                    let x = i%w, y = i/w, src = byteIndex(i)
                    for ny in max(0,y-1)...min(y+1,h-1) {
                        for nx in max(0,x-1)...min(x+1,w-1) {
                            let dst = ny*w+nx
                            guard mask[dst] == 0 else { continue }
                            let j = byteIndex(dst)
                            let channels = mask[i]
                            var changed: UInt8 = 0
                            for k in 0..<4 {
                                let value = pages[tile]![src+k]
                                guard channels == 1 ? value != original(src+k) : (channels & (2 << k)) != 0 else { continue }
                                pages[tile]![j+k] = value
                                changed |= 2 << k
                            }
                            mask[dst] = changed
                            next.append(dst)
                            let py = ny+y0, px = nx+x0
                            let old = dirty[tile]?[py] ?? px..<(px+1)
                            dirty[tile, default: [:]][py] = min(old.lowerBound,px)..<max(old.upperBound,px+1)
                        }
                    }
                }
                queue = next
            }
        }
    }
}
