import AppKit
import PolyCore
import simd

/// Draws the canvas background and thousands of lines and key marks into one opaque picture. Core Graphics needs hundreds of
/// milliseconds for 64 curves, so a drag could not follow the pointer. Lines run from left to right, like every curve over time,
/// and vertical stripes are drawn in parallel.
struct CanvasRaster {
    struct Shade { fileprivate var r: UInt32, g: UInt32, b: UInt32, a: UInt32 }

    private struct Line { let points: Range<Int>, shade: Shade, half: Float, dash: Float }
    private struct Stamp { let mask: Int, at: SIMD2<Float>, shade: Shade }
    private struct Box { let rect: CGRect, shade: Shade }
    private enum Mark { case box(Box), line(Line), stamp(Stamp) }
    private struct MaskKey: Hashable { let mode: InterpolationMode, radius: CGFloat, ring: CGFloat }
    /// `start` is the place of its cover in one shared list.
    private struct Mask { let half: Int, start: Int }

    /// The place of the picture on the canvas, in points.
    let area: CGRect
    private let wantedScale: CGFloat
    private let ground: Shade
    private let space: CGColorSpace
    private var points = [SIMD2<Float>]()
    private var marks = [Mark]()
    private var masks = [MaskKey](), maskIndex = [MaskKey: Int]()
    /// How far all lines run, in points.
    private var ink: CGFloat = 0
    /// More than this takes too long to draw at full detail while the pointer moves.
    private static let mostInk: CGFloat = 300_000

    init?(_ area: CGRect, for context: CGContext, ground: NSColor) {
        let matrix = context.ctm, scale = min(max(hypot(matrix.a, matrix.b), 0.5), 4)
        guard area.width >= 1, area.height >= 1, area.width * scale < 32_768, area.height * scale < 32_768 else { return nil }
        self.area = area
        wantedScale = scale
        // In the colors of the destination, so that drawing the picture needs no conversion.
        if let wanted = context.colorSpace, wanted.model == .rgb, wanted.supportsOutput { space = wanted }
        else { space = CGColorSpace(name: CGColorSpace.sRGB)! }
        self.ground = Self.shade(ground.withAlphaComponent(1), space)
    }

    func shade(_ color: NSColor) -> Shade { Self.shade(color, space) }

    private static func shade(_ color: NSColor, _ space: CGColorSpace) -> Shade {
        guard let c = color.cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components, c.count == 4 else { return Shade(r: 0, g: 0, b: 0, a: 0) }
        func part(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return Shade(r: part(c[0] * c[3]), g: part(c[1] * c[3]), b: part(c[2] * c[3]), a: part(c[3]))
    }

    private func place(_ p: CGPoint) -> SIMD2<Float> {
        SIMD2(Float(min(max(p.x - area.minX, -1e6), 1e6)), Float(min(max(p.y - area.minY, -1e6), 1e6)))
    }

    mutating func fill(_ rect: CGRect, _ shade: Shade) {
        let part = rect.intersection(area)
        guard !part.isEmpty else { return }
        marks.append(.box(Box(rect: part.offsetBy(dx: -area.minX, dy: -area.minY), shade: shade)))
    }

    /// `path` runs from left to right. `dash` is the length of a dash and of the gap after it,
    /// measured along x, or along y where the line is steep.
    mutating func line(_ path: [CGPoint], _ shade: Shade, width: CGFloat, dash: CGFloat = 0) {
        guard path.count > 1 else { return }
        let start = points.count
        let bottom = Float(area.height)
        var last = place(path[0]), length: Float = 0
        for p in path {
            var q = place(p)
            q.x = max(q.x, last.x)
            length += q.x - last.x + abs(min(max(q.y, 0), bottom) - min(max(last.y, 0), bottom))
            last = q
            points.append(q)
        }
        ink += CGFloat(length)
        marks.append(.line(Line(points: start..<points.count, shade: shade, half: Float(width / 2), dash: Float(dash))))
    }

    /// The shape of a key says what happens until the next one. `ring` draws only an outline of that width.
    mutating func mark(_ mode: InterpolationMode, at p: CGPoint, radius: CGFloat, ring: CGFloat = 0, _ shade: Shade) {
        guard area.insetBy(dx: -20, dy: -20).contains(p) else { return }
        let key = MaskKey(mode: mode, radius: radius, ring: ring)
        let index: Int
        if let known = maskIndex[key] { index = known } else {
            index = masks.count
            masks.append(key)
            maskIndex[key] = index
        }
        marks.append(.stamp(Stamp(mask: index, at: place(p), shade: shade)))
    }

    /// Distance to the outline: a diamond, a rounded square or a circle.
    private static func mask(_ mode: InterpolationMode, _ radius: CGFloat, _ ring: CGFloat, into all: inout [UInt8]) -> Mask {
        let half = Int((radius + ring).rounded(.up)) + 2, side = half * 2 + 1
        var cover = [UInt8](repeating: 0, count: side * side)
        for row in 0..<side {
            for column in 0..<side {
                let x = abs(CGFloat(column - half)), y = abs(CGFloat(row - half)), distance: CGFloat
                switch mode {
                case .linear: distance = (x + y - radius) * 0.7071
                case .step:
                    let corner = radius * 0.25, inner = radius * 0.78 - corner
                    distance = hypot(max(x - inner, 0), max(y - inner, 0)) - corner + min(max(x, y) - inner, 0)
                case .cubicHermite: distance = hypot(x, y) - radius * 0.88
                }
                let amount = ring > 0 ? ring / 2 + 0.5 - abs(distance) : 0.5 - distance
                cover[row * side + column] = UInt8(min(max(amount, 0), 1) * 255)
            }
        }
        defer { all += cover }
        return Mask(half: half, start: all.count)
    }

    // MARK: Drawing

    /// Paints everything in the order it was added. `isMoving` allows less detail for very long lines.
    func draw(in context: CGContext, isMoving: Bool = false) {
        // Fewer pixels are drawn once and then doubled, because Core Graphics is slow at stretching pictures.
        let doubles = isMoving && ink > Self.mostInk && wantedScale >= 2 ? 2 : 1, scale = wantedScale / CGFloat(doubles)
        let small = (width: Int((area.width * scale).rounded(.up)), height: Int((area.height * scale).rounded(.up)))
        let width = small.width * doubles, height = small.height * doubles
        guard let pixels = PixelMemory.shared.take(width * height * 4) else { return }
        let output = Target(pixels: pixels.assumingMemoryBound(to: UInt32.self), width: width, height: height)
        var spare: UnsafeMutableRawPointer?
        if doubles > 1 { spare = PixelMemory.shared.take(small.width * small.height * 4) }
        defer { if let spare { PixelMemory.shared.give(spare, small.width * small.height * 4) } }
        if doubles > 1, spare == nil { PixelMemory.shared.give(pixels, width * height * 4); return }
        let target = spare.map { Target(pixels: $0.assumingMemoryBound(to: UInt32.self), width: small.width, height: small.height) } ?? output
        let stripes = max(1, min(16, small.width / 80)), ground = ground
        var cover = [UInt8]()
        let masks = masks.map { Self.mask($0.mode, $0.radius * scale, $0.ring * scale, into: &cover) }
        points.withUnsafeBufferPointer { points in
            marks.withUnsafeBufferPointer { marks in
                masks.withUnsafeBufferPointer { masks in
                    cover.withUnsafeBufferPointer { cover in
                        let input = Input(points: points, marks: marks, masks: masks, cover: cover, scale: Float(scale))
                        DispatchQueue.concurrentPerform(iterations: stripes) { stripe in
                            let columns = (target.width * stripe / stripes)..<(target.width * (stripe + 1) / stripes)
                            Self.paint(input, ground, columns, target)
                            if doubles > 1 { Self.double(target, output, columns) }
                        }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(dataInfo: nil, data: pixels, size: width * height * 4, releaseData: { _, data, size in PixelMemory.shared.give(UnsafeMutableRawPointer(mutating: data), size) }) else {
            PixelMemory.shared.give(pixels, width * height * 4)
            return
        }
        let layout = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: layout,
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        context.saveGState()
        context.clip(to: area)
        context.interpolationQuality = .none
        // The picture is opaque and fits the pixels, so nothing below it has to be read.
        context.setBlendMode(.copy)
        // The canvas is flipped, pictures are not.
        let size = CGSize(width: CGFloat(width) / wantedScale, height: CGFloat(height) / wantedScale)
        context.translateBy(x: area.minX, y: area.minY + size.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
    }

    /// Stripes never share a pixel, and the input does not change while they are drawn.
    private struct Target: @unchecked Sendable { let pixels: UnsafeMutablePointer<UInt32>, width: Int, height: Int }
    private struct Input: @unchecked Sendable { let points: UnsafeBufferPointer<SIMD2<Float>>, marks: UnsafeBufferPointer<Mark>, masks: UnsafeBufferPointer<Mask>, cover: UnsafeBufferPointer<UInt8>, scale: Float }

    private static func paint(_ input: Input, _ ground: Shade, _ columns: Range<Int>, _ target: Target) {
        let empty = 0xFF00_0000 | ground.r << 16 | ground.g << 8 | ground.b
        for y in 0..<target.height { (target.pixels + y * target.width + columns.lowerBound).update(repeating: empty, count: columns.count) }
        let left = Float(columns.lowerBound), right = Float(columns.upperBound)
        for mark in input.marks {
            switch mark {
            case .box(let box): paint(box, input.scale, columns, target)
            case .line(let line): paint(line, input.points, input.scale, columns, target)
            case .stamp(let stamp):
                let mask = input.masks[stamp.mask], x = stamp.at.x * input.scale, reach = Float(mask.half + 1)
                if x + reach > left, x - reach < right { paint(stamp, mask, input.cover, input.scale, columns, target) }
            }
        }
    }

    private static func double(_ from: Target, _ to: Target, _ columns: Range<Int>) {
        for y in 0..<from.height {
            let source = from.pixels + y * from.width, first = to.pixels + 2 * y * to.width
            for x in columns {
                first[2 * x] = source[x]
                first[2 * x + 1] = source[x]
            }
            (first + to.width + 2 * columns.lowerBound).update(from: first + 2 * columns.lowerBound, count: 2 * columns.count)
        }
    }

    @inline(__always) private static func blend(_ pixel: UnsafeMutablePointer<UInt32>, _ shade: Shade, _ cover: UInt32) {
        if cover == 255, shade.a == 255 {
            pixel.pointee = 0xFF00_0000 | shade.r << 16 | shade.g << 8 | shade.b
            return
        }
        // Cover and alpha as 0...256, so that a full one replaces the pixel exactly.
        let c = cover + (cover >> 7), keep = 256 - (((shade.a + (shade.a >> 7)) * c) >> 8), old = pixel.pointee
        func part(_ shift: UInt32, _ new: UInt32) -> UInt32 { min(255, (new * c + ((old >> shift) & 255) * keep) >> 8) << shift }
        pixel.pointee = part(0, shade.b) | part(8, shade.g) | part(16, shade.r) | part(24, shade.a)
    }

    private static func paint(_ box: Box, _ scale: Float, _ columns: Range<Int>, _ target: Target) {
        let s = CGFloat(scale), x0 = Int((box.rect.minX * s).rounded()), y0 = Int((box.rect.minY * s).rounded())
        // A thin line keeps at least one pixel.
        let x1 = min(columns.upperBound, max(x0 + 1, Int((box.rect.maxX * s).rounded()))), y1 = min(target.height, max(y0 + 1, Int((box.rect.maxY * s).rounded())))
        let from = max(columns.lowerBound, x0)
        guard from < x1, y0 < y1 else { return }
        for y in y0..<y1 {
            let row = target.pixels + y * target.width
            if box.shade.a == 255 {
                (row + from).update(repeating: 0xFF00_0000 | box.shade.r << 16 | box.shade.g << 8 | box.shade.b, count: x1 - from)
            } else {
                for x in from..<x1 { blend(row + x, box.shade, 255) }
            }
        }
    }

    private static func paint(_ stamp: Stamp, _ mask: Mask, _ all: UnsafeBufferPointer<UInt8>, _ scale: Float, _ columns: Range<Int>, _ target: Target) {
        let at = stamp.at * scale, side = mask.half * 2 + 1, left = Int(at.x.rounded(.down)) - mask.half, top = Int(at.y.rounded(.down)) - mask.half
        let x0 = max(columns.lowerBound, left), x1 = min(columns.upperBound, left + side), y0 = max(0, top), y1 = min(target.height, top + side)
        guard x0 < x1, y0 < y1 else { return }
        for y in y0..<y1 {
            let row = target.pixels + y * target.width, from = mask.start + (y - top) * side - left
            for x in x0..<x1 where all[from + x] > 0 { blend(row + x, stamp.shade, UInt32(all[from + x])) }
        }
    }

    private static func paint(_ line: Line, _ all: UnsafeBufferPointer<SIMD2<Float>>, _ scale: Float, _ columns: Range<Int>, _ target: Target) {
        let line = Line(points: line.points, shade: line.shade, half: line.half * scale, dash: line.dash * scale)
        let reach = line.half + 1, left = Float(columns.lowerBound) - reach, right = Float(columns.upperBound) + reach
        // The first piece that ends inside the stripe.
        var low = line.points.lowerBound + 1, high = line.points.upperBound
        while low < high {
            let middle = (low + high) / 2
            if all[middle].x * scale < left { low = middle + 1 } else { high = middle }
        }
        var wasSteep: Bool?
        while low < line.points.upperBound {
            let a = all[low - 1] * scale, b = all[low] * scale
            if a.x > right { break }
            let isSteep = abs(b.y - a.y) > b.x - a.x
            // Neighbors share no pixel, except where a steep piece meets a flat one.
            let next = low + 1 < line.points.upperBound ? abs(all[low + 1].y * scale - b.y) > all[low + 1].x * scale - b.x : nil
            piece(a, b, isSteep, before: wasSteep != isSteep, after: next != isSteep, line, columns, target)
            wasSteep = isSteep
            low += 1
        }
    }

    @inline(__always) private static func isGap(_ at: Int, _ dash: Float) -> Bool { dash > 0 && Int(Float(at) / dash) & 1 == 1 }

    private static func piece(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ isSteep: Bool, before: Bool, after: Bool, _ line: Line, _ columns: Range<Int>, _ target: Target) {
        let half = line.half, d = b - a
        if isSteep {
            // Row by row.
            let down = d.y > 0, slope = d.x / d.y, narrow = 1 / (1 + slope * slope).squareRoot(), reach = (half + 0.5) / narrow
            let extraTop: Float = (down ? before : after) ? half : 0, extraBottom: Float = (down ? after : before) ? half : 0
            let y0 = max(0, (min(a.y, b.y) - extraTop - 0.5).rounded(.up)), y1 = min(Float(target.height), (max(a.y, b.y) + extraBottom - 0.5).rounded(.up))
            guard y0 < y1 else { return }
            for y in Int(y0)..<Int(y1) where !isGap(y, line.dash) {
                let centre = a.x + slope * (Float(y) + 0.5 - a.y)
                let from = max(columns.lowerBound, Int((centre - reach - 0.5).rounded(.up))), to = min(columns.upperBound, Int((centre + reach + 0.5).rounded(.down)))
                guard from < to else { continue }
                let row = target.pixels + y * target.width
                for x in from..<to {
                    let cover = min(half + 0.5 - abs(Float(x) + 0.5 - centre) * narrow, 1)
                    if cover > 0 { blend(row + x, line.shade, UInt32(cover * 255)) }
                }
            }
        } else {
            guard d.x > 0 else { return }
            let slope = d.y / d.x, narrow = 1 / (1 + slope * slope).squareRoot(), reach = (half + 0.5) / narrow
            let x0 = max(Float(columns.lowerBound), (a.x - (before ? half : 0) - 0.5).rounded(.up)), x1 = min(Float(columns.upperBound), (b.x + (after ? half : 0) - 0.5).rounded(.up))
            guard x0 < x1 else { return }
            for x in Int(x0)..<Int(x1) where !isGap(x, line.dash) {
                let centre = a.y + slope * (Float(x) + 0.5 - a.x)
                let from = Int(max(0, (centre - reach - 0.5).rounded(.up))), to = Int(min(Float(target.height), max(0, (centre + reach + 0.5).rounded(.down))))
                guard from < to else { continue }
                var pixel = target.pixels + from * target.width + x
                for y in from..<to {
                    let cover = min(half + 0.5 - abs(Float(y) + 0.5 - centre) * narrow, 1)
                    if cover > 0 { blend(pixel, line.shade, UInt32(cover * 255)) }
                    pixel += target.width
                }
            }
        }
    }
}

/// Keeps the memory of the last pictures. Asking the system for new memory for every move costs several milliseconds.
private final class PixelMemory: @unchecked Sendable {
    static let shared = PixelMemory()
    private let lock = NSLock()
    private var free: [(pointer: UnsafeMutableRawPointer, size: Int)] = []

    func take(_ size: Int) -> UnsafeMutableRawPointer? {
        lock.lock()
        defer { lock.unlock() }
        if let i = free.firstIndex(where: { $0.size == size }) { return free.remove(at: i).pointer }
        return malloc(size)
    }

    func give(_ pointer: UnsafeMutableRawPointer, _ size: Int) {
        lock.lock()
        defer { lock.unlock() }
        free.append((pointer, size))
        if free.count > 3 { Darwin.free(free.removeFirst().pointer) }
    }
}
