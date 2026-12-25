import Foundation
import simd

/// The picture on lace: scallops with a corded edge, a flower of holes in each, and a row of small holes along the seam. A material tints it.
/// Holes are a third there: too little to show, and enough that ink lines follow only the outer edge.
public enum LacePicture {
    public static let name = "Lace Edge"
    public static let image: ImageResource? = {
        guard case .success(let png) = MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels()), width: width, height: height) else { return nil }
        return ImageResource(name: name, format: .png, width: width, height: height, encodedBytes: png)
    }()
    static let width = 512, height = 256
    /// How wide one picture is, in heights.
    static let shape = 2.0
    /// Two scallops in one picture.
    static func pixels() -> [UInt8] {
        var result = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                // One scallop reaches from -1 to 1, and v goes from the seam at 0 to its tip at 1.
                let u = (Double(x) + 0.5) / Double(width) * 2, v = (Double(y) + 0.5) / Double(height), a = (u - u.rounded(.down)) * 2 - 1
                let rim = 0.52 + 0.45 * max(0, 1 - a * a).squareRoot(), far = hypot(a * 0.5, v - 0.50)
                var isCloth = v < rim
                let isInside = isCloth
                func hole(_ x: Double, _ y: Double, _ size: Double) { if hypot((a - x) * 0.5, v - y) < size { isCloth = false } }
                for k in 0..<6 { let t = Double(k) / 6 * 2 * .pi; hole(sin(t) * 0.36, 0.52 + cos(t) * 0.18, 0.062) }
                for k in 0..<4 { hole(-0.75 + 0.5 * Double(k), 0.16, 0.050) }
                hole(-0.86, 0.42, 0.055)
                hole(0.86, 0.42, 0.055)
                // Threads are raised at the rim and around the flower.
                let cord = min(abs(rim - v - 0.035), abs(far - 0.285) + 0.01, abs(v - 0.27)), light = 0.86 + 0.14 * max(0, 1 - cord / 0.03), i = (y * width + x) * 4
                for k in 0..<3 { result[i + k] = UInt8(light * 255) }
                result[i + 3] = isCloth ? 255 : isInside ? 84 : 0
            }
        }
        return result
    }
}
