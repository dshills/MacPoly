import Foundation
import simd

/// Which way green points in a relief picture, also called a normal map.
///
/// MacPoly reads green as pointing down the image. glTF, USD and most downloads point it up.
/// Read the wrong way, light from above falls on a bump as if it came from below, so bumps look like dents.
public enum ReliefDirection: String, Sendable, Codable, CaseIterable {
    case down, up

    /// The direction that the picture itself shows, or nil when it does not say.
    ///
    /// The slopes belong to one surface, so going right and then down climbs as much as going down and then right.
    /// That holds only when green is read the right way. Flat pictures and straight grooves fit both ways.
    public static func shown(by rgba: [UInt8], width: Int, height: Int) -> Self? {
        guard width > 4, height > 4, rgba.count == width * height * 4 else { return nil }
        // Slopes of the surface along the picture. Steep places are cut off, because there a rounded blue says little.
        var slopes = [SIMD2<Float>](unsafeUninitializedCapacity: width * height) { out, count in
            rgba.withUnsafeBufferPointer { p in
                for i in 0..<width * height {
                    (out.baseAddress! + i).initialize(to: SIMD2(Float(p[i * 4]) - 127.5, Float(p[i * 4 + 1]) - 127.5) / max(20, Float(p[i * 4 + 2]) - 127.5))
                }
            }
            count = width * height
        }
        // The noise of a JPEG hides faint relief. Averaging four places at a time removes the noise first.
        var w = width, h = height, best: (down: Double, up: Double)?
        while w > 16, h > 16 {
            if let found = mismatch(slopes, w, h), best.map({ min(found.down, found.up) / max(found.down, found.up) < min($0.down, $0.up) / max($0.down, $0.up) }) ?? true { best = found }
            slopes = halved(slopes, w, h)
            (w, h) = (w / 2, h / 2)
        }
        guard let best else { return nil }
        return best.down < best.up * 0.7 ? .down : best.up < best.down * 0.7 ? .up : nil
    }

    /// How badly the slopes fit together with green pointing down and up. Nothing when there is hardly any relief.
    private static func mismatch(_ slopes: [SIMD2<Float>], _ width: Int, _ height: Int) -> (down: Double, up: Double)? {
        // About a quarter of a million places are plenty.
        let step = max(1, Int((Double(width * height) / 262_144).squareRoot()))
        return slopes.withUnsafeBufferPointer { p in
            var down = 0.0, up = 0.0, count = 0
            for y in stride(from: 1, to: height - 1, by: step) {
                for x in stride(from: 1, to: width - 1, by: step) {
                    let i = y * width + x, across = p[i + 1].y - p[i - 1].y, along = p[i + width].x - p[i - width].x
                    // One hard edge must not outvote a whole surface.
                    down += Double(min(1, abs(along - across)))
                    up += Double(min(1, abs(along + across)))
                    count += 1
                }
            }
            return count > 64 && max(down, up) > Double(count) * 0.003 ? (down, up) : nil
        }
    }

    private static func halved(_ v: [SIMD2<Float>], _ width: Int, _ height: Int) -> [SIMD2<Float>] {
        let w = width / 2, h = height / 2
        return v.withUnsafeBufferPointer { p in
            [SIMD2<Float>](unsafeUninitializedCapacity: w * h) { out, count in
                for y in 0..<h {
                    for x in 0..<w {
                        let i = y * 2 * width + x * 2
                        (out.baseAddress! + y * w + x).initialize(to: (p[i] + p[i + 1] + p[i + width] + p[i + width + 1]) / 4)
                    }
                }
                count = w * h
            }
        }
    }

    public static func shown(by image: ImageResource) -> Self? {
        guard image.format != .hdr, !image.isMissingOrCorrupt, let found = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false) else { return nil }
        return shown(by: found.bytes, width: found.width, height: found.height)
    }
}

extension ImageResource {
    /// The same relief with green pointing the other way, as a PNG, because saving a JPEG again would roughen it.
    public func turningRelief() throws -> ImageResource {
        guard format != .hdr, !isMissingOrCorrupt, let found = ColorService.decodeRGBA8(data: encodedBytes, isSRGB: false) else {
            throw PolyCoreError.invalidOperation("Relink or replace the relief picture ‘\(name)’. It cannot be read.")
        }
        var pixels = found.bytes, isClear = false
        pixels.withUnsafeMutableBufferPointer { p in
            for i in stride(from: 0, to: p.count, by: 4) {
                p[i + 1] = 255 - p[i + 1]
                if p[i + 3] < 255 { isClear = true }
            }
        }
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: found.width, height: found.height, isSRGB: false, preserveAlpha: isClear).get()
        return ImageResource(name: name, format: .png, width: found.width, height: found.height, encodedBytes: png)
    }
}
