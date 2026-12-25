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
        // About a quarter of a million places are plenty.
        let step = max(1, Int((Double(width * height) / 262_144).squareRoot()))
        return rgba.withUnsafeBufferPointer { p in
            func slope(_ x: Int, _ y: Int) -> SIMD2<Double>? {
                let i = (y * width + x) * 4, z = Double(p[i + 2]) - 127.5
                return z < 20 ? nil : SIMD2(Double(p[i]) - 127.5, Double(p[i + 1]) - 127.5) / z
            }
            var down = 0.0, up = 0.0, count = 0
            for y in stride(from: 1, to: height - 1, by: step) {
                for x in stride(from: 1, to: width - 1, by: step) {
                    guard let left = slope(x - 1, y), let right = slope(x + 1, y), let above = slope(x, y - 1), let below = slope(x, y + 1) else { continue }
                    let across = right.y - left.y, along = below.x - above.x
                    // One hard edge must not outvote a whole surface.
                    down += min(1, abs(along - across))
                    up += min(1, abs(along + across))
                    count += 1
                }
            }
            // Rounding to 256 steps alone gives both sums about this much.
            guard count > 64, max(down, up) > Double(count) * 0.004 else { return nil }
            return down < up * 0.75 ? .down : up < down * 0.75 ? .up : nil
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
