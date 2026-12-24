import CoreGraphics
import Foundation
import ImageIO
import PolyGeometry
import simd

/// Pictures that ship with the app. Each is generated once and repeats without a seam.
public enum SculptStampPattern: String, CaseIterable, Codable, Sendable, Hashable {
    case pores, cracks, scales, fabric, rock, skin

    public var displayName: String {
        switch self {
        case .pores: "Pores"
        case .cracks: "Cracks"
        case .scales: "Scales"
        case .fabric: "Fabric"
        case .rock: "Rock"
        case .skin: "Skin"
        }
    }

    public var picture: StampPicture { Self.made[self]! }

    private static let made = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.make()) })

    private func make() -> StampPicture {
        let size = 256
        var pixels = [Float](repeating: 0, count: size * size)
        for y in 0..<size { for x in 0..<size {
            let p = SIMD2(Double(x) + 0.5, Double(y) + 0.5) / Double(size)
            pixels[y * size + x] = Float(min(1, max(0, value(p))))
        } }
        return try! StampPicture(name: displayName, width: size, height: size, pixels: pixels)
    }

    private func value(_ p: SIMD2<Double>) -> Double {
        switch self {
        case .pores:
            // Raised skin with round pits of different size.
            let near = Self.cells(p, 9, seed: 3)
            return Self.ramp(0.10, 0.34 + 0.14 * near.id, near.first)
        case .cracks:
            let bent = p + 0.02 * SIMD2(Self.fractal(p, 6, seed: 5) - 0.5, Self.fractal(p, 6, seed: 9) - 0.5)
            let cell = Self.cells(bent, 5, seed: 11)
            return Self.ramp(0.02, 0.14, cell.second - cell.first)
        case .scales:
            // Rows of overlapping rounds. The row below covers the end of the one above.
            let rows = 8.0
            var best = 0.0
            for step in 0..<3 {
                let row = floor(p.y * rows) - Double(step)
                let shift = row.truncatingRemainder(dividingBy: 2) == 0 ? 0 : 0.5
                let x = p.x * rows / 2 * 1.5 + shift
                let local = SIMD2((x - floor(x) - 0.5) * 2, p.y * rows - row)
                let reach = (local.x * local.x) + (local.y / 1.9) * (local.y / 1.9)
                if reach < 1 { best = max(best, (0.45 + 0.55 * local.y / 1.9) * Self.ramp(0, 0.12, 1 - reach)) }
            }
            return best
        case .fabric:
            let n = 16.0, x = p.x * n, y = p.y * n
            let over = (Int(floor(x)) + Int(floor(y))) % 2 == 0
            let across = sin(.pi * (x - floor(x))), along = sin(.pi * (y - floor(y)))
            return over ? across.squareRoot() * (0.55 + 0.45 * along) : along.squareRoot() * (0.55 + 0.45 * across)
        case .rock:
            let ridge = 1 - abs(2 * Self.fractal(p, 5, seed: 21) - 1)
            return 0.65 * ridge * ridge + 0.5 * Self.fractal(p, 9, seed: 33) * ridge
        case .skin:
            let large = Self.cells(p, 14, seed: 41), small = Self.cells(p, 31, seed: 47)
            return 0.7 * Self.ramp(0.0, 0.30, large.second - large.first) + 0.3 * Self.ramp(0, 0.35, small.second - small.first)
        }
    }

    private static func ramp(_ low: Double, _ high: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - low) / (high - low)))
        return t * t * (3 - 2 * t)
    }

    private static func random(_ x: Int, _ y: Int, _ seed: Int) -> Double {
        var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 974_634_777)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Double(h) / 4_294_967_296
    }

    private static func cells(_ p: SIMD2<Double>, _ n: Int, seed: Int) -> (first: Double, second: Double, id: Double) {
        let q = p * Double(n), base = SIMD2(floor(q.x), floor(q.y))
        var first = Double.infinity, second = Double.infinity, id = 0.0
        for dy in -1...1 { for dx in -1...1 {
            let cx = Int(base.x) + dx, cy = Int(base.y) + dy, wx = ((cx % n) + n) % n, wy = ((cy % n) + n) % n
            let at = SIMD2(Double(cx) + 0.15 + 0.7 * random(wx, wy, seed), Double(cy) + 0.15 + 0.7 * random(wx, wy, seed + 1))
            let d = simd_distance(q, at)
            if d < first { second = first; first = d; id = random(wx, wy, seed + 2) } else if d < second { second = d }
        } }
        return (first, second, id)
    }

    private static func fractal(_ p: SIMD2<Double>, _ base: Int, seed: Int) -> Double {
        var sum = 0.0, weight = 0.5, n = base
        for octave in 0..<4 {
            let q = p * Double(n), x = floor(q.x), y = floor(q.y), f = q - SIMD2(x, y)
            let s = f * f * (3 - 2 * f)
            func at(_ dx: Int, _ dy: Int) -> Double { random((Int(x) + dx) % n, (Int(y) + dy) % n, seed + octave) }
            let low = at(0, 0) + (at(1, 0) - at(0, 0)) * s.x, high = at(0, 1) + (at(1, 1) - at(0, 1)) * s.x
            sum += weight * (low + (high - low) * s.y)
            weight *= 0.5
            n *= 2
        }
        return sum / 0.9375
    }
}

/// One grayscale picture, white high and black flat.
public struct StampPicture: Sendable, Hashable {
    public static let maximumSide = 1024
    public let name: String
    public let width: Int
    public let height: Int
    public let pixels: [Float]

    public init(name: String, width: Int, height: Int, pixels: [Float]) throws {
        guard width > 0, height > 0, width <= Self.maximumSide, height <= Self.maximumSide, pixels.count == width * height,
              pixels.allSatisfy({ $0.isFinite }) else {
            throw PolyCoreError.invalidOperation("A stamp needs a picture of at most \(Self.maximumSide) by \(Self.maximumSide) pixels.")
        }
        self.name = name
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Reads any picture that macOS can open. A large one is scaled down while it is decoded, so memory stays bounded.
    public init(contentsOf url: URL) throws {
        let failure = PolyCoreError.invalidOperation("\(url.lastPathComponent) cannot be read as a picture.")
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= 256 << 20 else { throw PolyCoreError.invalidOperation("The stamp picture is larger than 256 MB.") }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let details = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = details[kCGImagePropertyPixelWidth] as? Int, let h = details[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { throw failure }
        guard w <= 32768, h <= 32768, w * h <= 268_435_456 else {
            throw PolyCoreError.invalidOperation("The stamp picture has more than 268 million pixels.")
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: Self.maximumSide,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { throw failure }
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height)
        // Clear parts stay black, which leaves the surface alone.
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw failure }
        try self.init(name: url.deletingPathExtension().lastPathComponent, width: width, height: height, pixels: bytes.map { Float($0) / 255 })
    }
}

/// The kernel's copy of a picture, shared by every session of a stroke.
final class SculptStampHandle: @unchecked Sendable {
    let rawRef: PGSculptStampRef

    init(_ picture: StampPicture) throws {
        var ref: PGSculptStampRef?
        let status = picture.pixels.withUnsafeBufferPointer {
            pg_sculpt_stamp_create($0.baseAddress, UInt32(picture.width), UInt32(picture.height), &ref)
        }
        guard status == PG_OK, let ref else { throw makeGeometryError(status, diagnostics: [], fallback: "Cannot prepare the stamp") }
        rawRef = ref
    }

    deinit { pg_sculpt_stamp_release(rawRef) }
}
