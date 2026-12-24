import Foundation

/// How alike two finished pictures look, from 1 for identical downwards (SSIM on sRGB luma, 11 × 11 Gaussian window).
/// Speed targets call a picture clean when it scores at least 0.98 against a much longer render of the same scene.
public enum ImageSimilarity {
    public static let clean = 0.98

    /// Both pictures are tightly packed 8-bit sRGB RGBA. Returns nil when a size does not match the bytes.
    /// `reduction` averages blocks of that many pixels first, which compares light and shape and forgives fine grain.
    public static func score(_ a: [UInt8], _ b: [UInt8], width: Int, height: Int, reduction: Int = 1) -> Double? {
        guard width > 0, height > 0, reduction > 0, a.count == width * height * 4, b.count == a.count else { return nil }
        let w = width / reduction, h = height / reduction
        guard w >= 11, h >= 11 else { return nil }
        let x = luma(a, width: width, reduction: reduction, w: w, h: h)
        let y = luma(b, width: width, reduction: reduction, w: w, h: h)
        func blurred(_ value: (Int) -> Float) -> [Float] { blur((0..<w * h).map(value), w: w, h: h) }
        let mx = blurred { x[$0] }, my = blurred { y[$0] }
        let xx = blurred { x[$0] * x[$0] }, yy = blurred { y[$0] * y[$0] }, xy = blurred { x[$0] * y[$0] }
        let c1: Float = 0.01 * 0.01, c2: Float = 0.03 * 0.03
        var sum = 0.0
        for i in mx.indices {
            let vx = xx[i] - mx[i] * mx[i], vy = yy[i] - my[i] * my[i], cov = xy[i] - mx[i] * my[i]
            let top = (2 * mx[i] * my[i] + c1) * (2 * cov + c2)
            sum += Double(top / ((mx[i] * mx[i] + my[i] * my[i] + c1) * (vx + vy + c2)))
        }
        return sum / Double(mx.count)
    }

    private static func luma(_ pixels: [UInt8], width: Int, reduction n: Int, w: Int, h: Int) -> [Float] {
        var out = [Float](repeating: 0, count: w * h)
        pixels.withUnsafeBufferPointer { p in
            for row in 0..<h * n {
                for column in 0..<w * n {
                    let i = (row * width + column) * 4
                    out[row / n * w + column / n] += 0.2126 * Float(p[i]) + 0.7152 * Float(p[i + 1]) + 0.0722 * Float(p[i + 2])
                }
            }
        }
        let scale = 1 / (255 * Float(n * n))
        return out.map { $0 * scale }
    }

    private static let kernel: [Float] = {
        let raw = (-5...5).map { exp(-Float($0 * $0) / (2 * 1.5 * 1.5)) }
        let total = raw.reduce(0, +)
        return raw.map { $0 / total }
    }()

    /// Keeps only pixels whose whole window lies inside the picture.
    private static func blur(_ source: [Float], w: Int, h: Int) -> [Float] {
        let iw = w - 10, ih = h - 10
        var across = [Float](repeating: 0, count: iw * h), out = [Float](repeating: 0, count: iw * ih)
        kernel.withUnsafeBufferPointer { k in
            source.withUnsafeBufferPointer { s in
                across.withUnsafeMutableBufferPointer { d in
                    for y in 0..<h { for t in 0..<11 { for x in 0..<iw { d[y * iw + x] += k[t] * s[y * w + x + t] } } }
                }
            }
            across.withUnsafeBufferPointer { s in
                out.withUnsafeMutableBufferPointer { d in
                    for y in 0..<ih { for t in 0..<11 { for x in 0..<iw { d[y * iw + x] += k[t] * s[(y + t) * iw + x] } } }
                }
            }
        }
        return out
    }
}
