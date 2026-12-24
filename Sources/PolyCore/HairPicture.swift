import Foundation
import simd

/// The picture on hair cards: light strands that a material tints, with gaps between them and loose ends. It is drawn here, so it is the same everywhere.
public enum HairPicture {
    public static let name = "Hair Strands"
    /// Drawn once, because it never changes.
    public static let image: ImageResource? = {
        guard case .success(let png) = MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels()), width: width, height: height) else { return nil }
        return ImageResource(name: name, format: .png, width: width, height: height, encodedBytes: png)
    }()
    static let width = 1024, height = 512

    /// One solid part on the left for scalps and braids, then four kinds of cards from full to loose.
    static func pixels() -> [UInt8] {
        var light = [Float](repeating: 0.74, count: width * height), cover = [Float](repeating: 0, count: width * height)
        var random: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Float {
            random ^= random << 13; random ^= random >> 7; random ^= random << 17
            return Float(random >> 40) / Float(1 << 24)
        }
        func strand(from x0: Float, to x1: Float, sway: Float, thick: Float, begin: Float = 0, end: Float, shade: Float, alone: Bool) {
            let phase = next() * 6.28, waves = 1 + next() * 1.5
            for y in 0..<height {
                let v = Float(y) / Float(height)
                guard v < end else { break }
                guard v >= begin else { continue }
                let x = x0 + (x1 - x0) * v + sin(phase + v * waves * 6.28) * sway * v, wide = thick * (alone ? 1 : min(1, (end - v) / 0.3 + 0.15, (v - begin) / 0.06 + 0.3))
                for column in max(0, Int(x - wide - 1))...min(width - 1, max(0, Int(x + wide + 1))) {
                    let far = abs(Float(column) + 0.5 - x), in0 = max(0, min(1, wide - far + 0.5))
                    guard in0 > 0 else { continue }
                    let i = y * width + column, round = 1 - 0.28 * (far / max(wide, 0.5)) * (far / max(wide, 0.5)), value = shade * round * (0.80 + 0.20 * min(1, v * 4))
                    light[i] += (value - light[i]) * in0
                    cover[i] = max(cover[i], in0)
                }
            }
        }
        let solid = Int(HairMesh.solidPart * Float(width))
        for y in 0..<height { for x in 0..<solid { cover[y * width + x] = 1 } }
        for _ in 0..<90 {
            let x = next() * Float(solid - 6) + 3
            strand(from: x, to: x, sway: 1, thick: 1.6, end: 1.1, shade: 0.68 + 0.20 * next(), alone: true)
        }
        for y in 0..<height { for x in solid..<(solid + 1) { cover[y * width + x] = 0 } }
        let part = (width - solid) / 4
        for kind in 0..<4 {
            let left = Float(solid + kind * part) + 10, wide = Float(part) - 20, count = [120, 95, 75, 60][kind]
            for k in 0..<count {
                // Strands gather in the middle, and those at the edges end sooner.
                let at = (Float(k) * 0.618).truncatingRemainder(dividingBy: 1), edge = abs(at - 0.5) * 2, x = left + wide * at
                strand(from: x, to: left + wide * (0.5 + (at - 0.5) * (0.92 - 0.1 * Float(kind))), sway: 4 + 3 * Float(kind), thick: 1.5 + 2.2 * next(), begin: 0.09 * next() * next(),
                       end: (1 - 0.28 * edge * edge - 0.22 * next()), shade: 0.70 + 0.24 * next(), alone: false)
            }
        }
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            for k in 0..<3 { result[4 * i + k] = UInt8(max(0, min(255, light[i] * 255))) }
            result[4 * i + 3] = UInt8(max(0, min(255, cover[i] * 255)))
        }
        return result
    }
}
