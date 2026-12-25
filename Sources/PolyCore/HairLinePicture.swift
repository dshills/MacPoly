import Foundation

/// The picture on drawn hair: fine dark lines and quiet tones that run along a lock, as from a pen. A material tints it, so one picture fits every color.
/// The lines fade before both ends, so that the picture can follow itself along a braid.
public enum HairLinePicture {
    public static let name = "Hair Lines"
    /// Drawn once, because it never changes.
    public static let image: ImageResource? = {
        guard case .success(let png) = MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels()), width: width, height: size) else { return nil }
        return ImageResource(name: name, format: .png, width: width, height: size, encodedBytes: png)
    }()
    static let size = 1024
    /// Locks that lie side by side in the picture, and links of a braid to their right.
    static let strips = 4, links = 4, columns = strips + links
    static let width = size / strips * columns

    /// How bright each place is, from 0 to 1.
    static func light() -> [Float] {
        var light = [Float](repeating: 0.98, count: width * size)
        var random: UInt64 = 0xA24B_AED4_963E_E407
        func next(_ range: ClosedRange<Float> = 0...1) -> Float {
            random ^= random << 13; random ^= random >> 7; random ^= random << 17
            return range.lowerBound + (range.upperBound - range.lowerBound) * Float(random >> 40) / Float(1 << 24)
        }
        let wide = size / strips
        for strip in 0..<columns {
            let left = strip * wide
            /// A stroke that swells and ends in points. `soft` is how far its edge fades.
            func stroke(_ at: Float, from: Float, to: Float, thick: Float, shade: Float, soft: Float) {
                let sway = next(-15...15), phase = next(0...6.28)
                for y in 0..<size {
                    let v = Float(y) / Float(size), t = (v - from) / (to - from)
                    guard t > 0, t < 1 else { continue }
                    let x = at * Float(wide) + sway * (sin(phase + v * 3.4) - sin(phase)), half = thick * pow(sin(.pi * pow(t, 0.8)), 0.6)
                    for column in max(0, Int(x - half - soft - 1))...min(wide - 1, max(0, Int(x + half + soft + 1))) {
                        let far = abs(Float(column) + 0.5 - x), cover = max(0, min(1, (half - far) / soft + 0.5)) * min(1, half)
                        guard cover > 0 else { continue }
                        let i = y * width + left + column
                        light[i] += (light[i] * shade - light[i]) * cover
                    }
                }
            }
            // On a link of a braid the lines run from its round beginning to the point where it dives below the others.
            if strip >= strips {
                for k in 0..<3 { stroke((Float(k) + next(0.3...0.7)) / 3, from: next(-0.1...0.05), to: next(0.95...1.05), thick: next(9...18), shade: k % 2 == 0 ? next(0.74...0.84) : 1.03, soft: 9) }
                for k in 0..<5 { stroke(0.08 + 0.84 * (Float(k) + next(0.3...0.7)) / 5, from: next(0.06...0.24), to: next(0.92...1.04), thick: next(2.2...4.2), shade: next(0.36...0.50), soft: 1.6) }
                for k in 0..<4 { let from = next(0.12...0.4); stroke(0.08 + 0.84 * (Float(k) + next(0.1...0.9)) / 4, from: from, to: min(1, from + next(0.35...0.6)), thick: next(1.0...1.8), shade: next(0.52...0.68), soft: 1.3) }
                continue
            }
            // Broad, quiet tones first, then lines from wide to fine.
            for k in 0..<5 { stroke((Float(k) + next(0.2...0.8)) / 5, from: next(-0.05...0.25), to: next(0.7...1), thick: next(7...17), shade: k % 2 == 0 ? next(0.70...0.82) : 1.03, soft: 7) }
            for k in 0..<3 { stroke((Float(k) + next(0.2...0.8)) / 3, from: next(0.05...0.55), to: next(0.78...0.99), thick: next(1.6...3.4), shade: next(0.42...0.56), soft: 1.4) }
            for k in 0..<4 { let from = next(0.03...0.7); stroke((Float(k) + next(0.1...0.9)) / 4, from: from, to: min(0.98, from + next(0.2...0.5)), thick: next(0.8...1.5), shade: next(0.58...0.74), soft: 1.2) }
        }
        for y in 0..<size {
            let v = Float(y) / Float(size)
            for x in 0..<width {
                // Roots lie in shadow, which ends in points between the lines. The edges of a strip are dark, for strands that press on each other.
                let across = Float(x % wide) / Float(wide), teeth = 0.13 + 0.07 * sin(across * 41) * sin(across * 23 + Float(x / wide)), root = max(0, min(1, (teeth - v) / 0.07 + 0.5))
                let side = max(0, min(1, (0.050 - min(across, 1 - across)) / 0.020 + 0.5))
                // A link lies in shadow where it dives.
                if x >= size { light[y * width + x] *= (1 - 0.35 * max(0, min(1, (v - 0.72) / 0.28)) - 0.15 * max(0, 1 - v / 0.10)) * (1 - 0.50 * side); continue }
                light[y * width + x] *= (1 - 0.30 * root) * (1 - 0.50 * side)
            }
        }
        return light.map { min(1, $0) }
    }

    private static func pixels() -> [UInt8] {
        light().flatMap { value -> [UInt8] in
            // Darker places turn warmer, from gold to brown, and never olive.
            func channel(_ power: Float) -> UInt8 {
                let linear = pow(value, power)
                return UInt8(max(0, min(255, (linear <= 0.0031308 ? linear * 12.92 : 1.055 * pow(linear, 1 / 2.4) - 0.055) * 255 + 0.5)))
            }
            return [channel(0.85), channel(1.25), channel(1.7), 255]
        }
    }
}
