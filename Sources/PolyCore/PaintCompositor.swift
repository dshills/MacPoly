import Foundation
import os
import PolyGeometry

/// A rectangular subregion of a single block. Its result is packed without row padding.
struct PaintWindow {
    let x, y, width, height: Int
    static let block = Self(x: 0, y: 0, width: PaintBlock.side, height: PaintBlock.side)

    func packed(_ source: PaintPixels) -> PaintPixels {
        if width == PaintBlock.side && y == 0 { return source }
        let made = PaintPixels()
        for j in 0..<height {
            (made.bytes + j * width * 4).initialize(from: source.bytes + ((y + j) * PaintBlock.side + x) * 4, count: width * 4)
        }
        return made
    }
}

/// Lays the layers of a stack over its base maps, block by block. Color mixes in linear light, everything else as stored.
public final class PaintCompositor: @unchecked Sendable {
    /// Pixels of a layer that are still being painted.
    typealias Working = (_ layer: UUID, _ plane: PaintPlane, _ place: PaintPlace) -> PaintPixels?

    private struct Base {
        var blocks: [PaintPlace: PaintBlock] = [:]
    }
    let images: [ImageID: ImageResource]
    private let decoded = OSAllocatedUnfairLock(initialState: [PaintMap: [Int: Base]]())

    public init(images: [ImageID: ImageResource]) { self.images = images }

    /// Decodes a base map once and keeps it packed. Heavy, so call it away from the main thread.
    func prepare(_ stack: PaintStack, map: PaintMap, isCancelled: () -> Bool = { false }) throws {
        for tile in stack.tiles {
            guard let id = stack.base[map]?[tile], decoded.withLock({ $0[map]?[tile] == nil }) else { continue }
            if isCancelled() { throw CancellationError() }
            guard let image = images[id], !image.isMissingOrCorrupt,
                  let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: map == .color), rgba.width > 0, rgba.height > 0 else {
                throw PolyCoreError.invalidOperation("The image ‘\(images[id]?.name ?? "missing")’ below the paint layers could not be read. Relink it first.")
            }
            let side = PaintBlock.side, columns = stack.columns
            let blocks = rgba.bytes.withUnsafeBufferPointer { source in
                paintParallel(stack.rows * columns) { i -> PaintBlock in
                    let made = PaintPixels.filled(0)
                    let left = i % columns * side, top = i / columns * side
                    for y in top..<min(top + side, stack.height) {
                        let row = made.bytes + (y - top) * side * 4
                        if rgba.width == stack.width, rgba.height == stack.height {
                            row.update(from: source.baseAddress! + (y * rgba.width + left) * 4, count: min(side, stack.width - left) * 4)
                            continue
                        }
                        // A map of another size is read at the centers of our texels.
                        let sy = min(rgba.height - 1, (2 * y + 1) * rgba.height / (2 * stack.height))
                        for x in left..<min(left + side, stack.width) {
                            let sx = min(rgba.width - 1, (2 * x + 1) * rgba.width / (2 * stack.width))
                            (row + (x - left) * 4).update(from: source.baseAddress! + (sy * rgba.width + sx) * 4, count: 4)
                        }
                    }
                    return PaintBlock(made)
                }
            }
            let base = Base(blocks: Dictionary(uniqueKeysWithValues: blocks.enumerated().map {
                (PaintPlace(tile: tile, x: $0.offset % columns, y: $0.offset / columns), $0.element)
            }))
            decoded.withLock { $0[map, default: [:]][tile] = base }
        }
    }

    private func base(_ map: PaintMap, _ place: PaintPlace) -> PaintPixels? {
        decoded.withLock { $0[map]?[place.tile]?.blocks[place] }?.pixels
    }

    /// Calls `body` for every visible layer with paint here, bottom first.
    private func each(_ stack: PaintStack, _ plane: PaintPlane, _ place: PaintPlace, _ working: Working?,
                      _ body: (PaintLayer, PaintPixels, PaintPixels?) -> Void) {
        for layer in stack.layers where layer.isVisible && layer.opacity > 0 {
            guard let pixels = working?(layer.id, plane, place) ?? layer.planes[plane]?[place]?.pixels else { continue }
            let mask = layer.hasMask ? working?(layer.id, .mask, place) ?? layer.planes[.mask]?[place]?.pixels : nil
            body(layer, pixels, mask)
        }
    }

    /// Heights of one block, 0.5 where nothing was painted.
    private func heights(_ stack: PaintStack, _ place: PaintPlace, _ working: Working?) -> [Float]? {
        var made: [Float]?
        each(stack, .height, place, working) { layer, pixels, mask in
            if made == nil { made = [Float](repeating: 0.5, count: PaintBlock.texels) }
            pg_paint_blend(&made!, pixels.bytes, mask?.bytes, PG_PAINT_HEIGHT, layer.blend.kernel, Float(layer.opacity), PaintBlock.texels)
        }
        return made
    }

    /// Final RGBA8 texels of one map. Texels past the border of the image are not defined.
    func pixels(_ stack: PaintStack, map: PaintMap, place: PaintPlace, working: Working? = nil,
                window: PaintWindow = .block) -> PaintPixels {
        let out = PaintPixels(), n = window.width * window.height
        let base = base(map, place).map(window.packed)
        // Factors belong to the original unless its look was already turned into images.
        let old = stack.original, made = stack.isBaseMade
        switch map {
        case .color:
            let c = old.baseColorFactor
            let factor: [Float] = made ? [1, 1, 1] : [Float(c.x), Float(c.y), Float(c.z)]
            withUnsafeTemporaryAllocation(of: Float.self, capacity: n * 4) { t in
                pg_paint_read_color(base?.bytes, factor, t.baseAddress, n)
                each(stack, .color, place, working) { layer, pixels, mask in
                    let source = window.packed(pixels), mask = mask.map(window.packed)
                    pg_paint_blend(t.baseAddress, source.bytes, mask?.bytes, PG_PAINT_COLOR, layer.blend.kernel, Float(layer.opacity), n)
                }
                pg_paint_write_color(t.baseAddress, out.bytes, n)
            }
        case .finish:
            let factor: [Float] = made ? [1, 1] : [Float(old.roughnessFactor), Float(old.metallicFactor)]
            withUnsafeTemporaryAllocation(of: Float.self, capacity: n * 2) { t in
                pg_paint_read_finish(base?.bytes, factor, t.baseAddress, n)
                each(stack, .finish, place, working) { layer, pixels, mask in
                    let source = window.packed(pixels), mask = mask.map(window.packed)
                    pg_paint_blend(t.baseAddress, source.bytes, mask?.bytes, PG_PAINT_FINISH, layer.blend.kernel, Float(layer.opacity), n)
                }
                pg_paint_write_finish(t.baseAddress, base?.bytes, out.bytes, n)
            }
        case .normal:
            let field = field(stack, place, working, window)
            let slope = [Float(stack.bump) * Float(stack.width), Float(stack.bump) * Float(stack.height)]
            pg_paint_write_normal(field, base?.bytes, Float(old.normalScale), slope, out.bytes, UInt32(window.width), UInt32(window.height))
        }
        return out
    }

    /// Compose just the requested heights and the one-texel border used by central
    /// differences. A neighboring block contributes a row or column, never its whole area.
    private func field(_ stack: PaintStack, _ place: PaintPlace, _ working: Working?, _ window: PaintWindow) -> [Float] {
        let side = PaintBlock.side, stride = window.width + 2
        let x = place.x * side + window.x, y = place.y * side + window.y
        let left = max(0, x - 1), top = max(0, y - 1)
        let right = min(stack.width, x + window.width + 1), bottom = min(stack.height, y + window.height + 1)
        var made = [Float](repeating: 0.5, count: stride * (window.height + 2))
        made.withUnsafeMutableBufferPointer { field in
            for by in top / side...(bottom - 1) / side {
                let y0 = max(top, by * side), y1 = min(bottom, (by + 1) * side)
                for bx in left / side...(right - 1) / side {
                    let x0 = max(left, bx * side), x1 = min(right, (bx + 1) * side)
                    let key = PaintPlace(tile: place.tile, x: bx, y: by)
                    each(stack, .height, key, working) { layer, pixels, mask in
                        let blend = layer.blend.kernel, opacity = Float(layer.opacity)
                        for j in y0..<y1 {
                            let src = ((j - by * side) * side + x0 - bx * side) * 4
                            let dst = (j - y + 1) * stride + x0 - x + 1
                            pg_paint_blend(field.baseAddress! + dst, pixels.bytes + src, mask?.bytes.advanced(by: src),
                                           PG_PAINT_HEIGHT, blend, opacity, x1 - x0)
                        }
                    }
                }
            }
        }
        // Repeat the last texel at image edges, including a partial final block.
        let width = right - x, height = bottom - y
        for j in 1...min(window.height, height) {
            if x == 0 { made[j * stride] = made[j * stride + 1] }
            if width <= window.width { made[j * stride + width + 1] = made[j * stride + width] }
        }
        for i in 1...min(window.width, width) {
            if y == 0 { made[i] = made[stride + i] }
            if height <= window.height { made[(height + 1) * stride + i] = made[height * stride + i] }
        }
        return made
    }

    /// The visible result as paint, for cloning. Nil where the plane has nothing to copy.
    func visible(_ stack: PaintStack, plane: PaintPlane, place: PaintPlace) -> PaintPixels? {
        switch plane {
        case .color:
            let made = pixels(stack, map: .color, place: place)
            for i in 0..<PaintBlock.texels { made.bytes[i * 4 + 3] = 255 }
            return made
        case .finish:
            let made = pixels(stack, map: .finish, place: place)
            for i in 0..<PaintBlock.texels {
                let p = made.bytes + i * 4
                (p[0], p[1], p[3]) = (p[1], 255, 255)
            }
            return made
        case .height:
            guard let field = heights(stack, place, nil) else { return nil }
            let made = PaintPixels()
            for i in 0..<PaintBlock.texels {
                let v = UInt16(min(1, max(0, field[i])) * 65535 + 0.5), p = made.bytes + i * 4
                (p[0], p[1], p[2], p[3]) = (UInt8(v & 255), UInt8(v >> 8), 255, 0)
            }
            return made
        case .mask: return nil
        }
    }

    /// Blocks whose map pixels change when these blocks of a plane change. Bumps reach one texel further.
    static func affected(_ places: some Sequence<PaintPlace>, map: PaintMap, in stack: PaintStack) -> Set<PaintPlace> {
        var made = Set(places)
        guard map == .normal else { return made }
        for p in made {
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] where (0..<stack.columns).contains(p.x + dx) && (0..<stack.rows).contains(p.y + dy) {
                made.insert(PaintPlace(tile: p.tile, x: p.x + dx, y: p.y + dy))
            }
        }
        return made
    }

    /// Writes one map of one tile. With `old`, only bands that hold a changed block are compressed again.
    func image(_ stack: PaintStack, map: PaintMap, tile: Int, id: ImageID, name: String, old: ImageResource? = nil,
               changed: Set<PaintPlace>? = nil, working: Working? = nil, isCancelled: () -> Bool = { false }) throws -> ImageResource {
        let layout = PaintPNG.Layout(width: stack.width, height: stack.height)
        let kept = changed == nil ? nil : old.flatMap { PaintPNG.parse($0.encodedBytes) }.flatMap { $0.layout == layout ? $0.bands : nil }
        let wanted = kept == nil ? Array(0..<layout.bands) : Set(changed!.filter { $0.tile == tile }.map(\.y)).sorted()
        var bands = kept ?? [PaintPNG.Band](repeating: .init(bytes: Data(), checksum: 1), count: layout.bands)
        // A few bands at a time bound the memory of large maps.
        for group in stride(from: 0, to: wanted.count, by: 8) {
            if isCancelled() { throw CancellationError() }
            let part = Array(wanted[group..<min(group + 8, wanted.count)])
            let made = paintParallel(part.count) { i -> PaintPNG.Band in
                let rows = layout.rows(part[i]), side = PaintBlock.side
                let raw = UnsafeMutablePointer<UInt8>.allocate(capacity: rows * stack.width * 4)
                defer { raw.deallocate() }
                for x in 0..<stack.columns {
                    let block = pixels(stack, map: map, place: PaintPlace(tile: tile, x: x, y: part[i]), working: working)
                    let count = min(side, stack.width - x * side) * 4
                    for y in 0..<rows { (raw + (y * stack.width + x * side) * 4).initialize(from: block.bytes + y * side * 4, count: count) }
                }
                return PaintPNG.band(raw, width: stack.width, rows: rows)
            }
            for (i, band) in zip(part, made) { bands[i] = band }
        }
        return ImageResource(id: id, name: name, format: .png, width: stack.width, height: stack.height,
                             encodedBytes: PaintPNG.file(layout, bands: bands))
    }
}
