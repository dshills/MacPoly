import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import PolyCore

// MARK: - V9.5 Post-Render Node Compositor Processor

public struct CompositorResult: Sendable {
    public let width: Int
    public let height: Int
    public let rgba8: [UInt8]
    public let pngData: Data
    public let elapsedMilliseconds: Double
}

public enum CompositorProcessor {
    /// Decodes a PNG buffer, runs every enabled `CompositorNode` in sequence, and re-encodes crisp sRGB PNG output.
    public static func process(pngData: Data, pipeline: CompositorPipeline) throws -> CompositorResult {
        let startTime = CFAbsoluteTimeGetCurrent()
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PolyMetalError.imageEncodingFailed("Compositor could not decode input PNG image.")
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else {
            throw PolyMetalError.imageEncodingFailed("Compositor received empty image.")
        }

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw PolyMetalError.imageEncodingFailed("Compositor failed to allocate RGBA context.")
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let pixelCount = width * height
        var buf = [Float](repeating: 0, count: pixelCount * 4)
        let inv255: Float = 1.0 / 255.0
        for i in 0..<(pixelCount * 4) {
            buf[i] = Float(rgba[i]) * inv255
        }

        if pipeline.enabled {
            for node in pipeline.nodes where node.enabled {
                switch node.kind {
                case .exposureContrast(let ev, let contrast):
                    applyExposureContrast(&buf, count: pixelCount, ev: Float(ev), contrast: Float(contrast))
                case .colorBalance(let lift, let gamma, let gain):
                    applyColorBalance(&buf, count: pixelCount, lift: SIMD3<Float>(Float(lift.x), Float(lift.y), Float(lift.z)), gamma: SIMD3<Float>(Float(gamma.x), Float(gamma.y), Float(gamma.z)), gain: SIMD3<Float>(Float(gain.x), Float(gain.y), Float(gain.z)))
                case .hueSaturation(let hueDeg, let sat, let val):
                    applyHueSaturation(&buf, count: pixelCount, hueDeg: Float(hueDeg), sat: Float(sat), val: Float(val))
                case .glareBloom(let threshold, let intensity, let radius):
                    applyGlareBloom(&buf, width: width, height: height, threshold: Float(threshold), intensity: Float(intensity), radius: max(1, min(20, radius)))
                case .sharpen(let intensity):
                    applySharpen(&buf, width: width, height: height, intensity: Float(intensity))
                case .lensDistortion(let barrel, let dispersion):
                    applyLensDistortion(&buf, width: width, height: height, barrel: Float(barrel), dispersion: Float(dispersion))
                case .vignette(let intensity, let softness):
                    applyVignette(&buf, width: width, height: height, intensity: Float(intensity), softness: Float(softness))
                }
            }
        }

        for i in 0..<(pixelCount * 4) {
            let clamped = max(0.0, min(1.0, buf[i]))
            rgba[i] = UInt8((clamped * 255.0).rounded())
        }

        let outPNG = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: width, height: height, transparentBackground: false)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        return CompositorResult(width: width, height: height, rgba8: rgba, pngData: outPNG, elapsedMilliseconds: elapsedMs)
    }

    // MARK: - Individual Compositor Node Kernels

    private static func applyExposureContrast(_ buf: inout [Float], count: Int, ev: Float, contrast: Float) {
        let expMul = pow(2.0, ev)
        for i in 0..<count {
            let b = i * 4
            for c in 0..<3 {
                var v = buf[b + c] * expMul
                v = (v - 0.5) * contrast + 0.5
                buf[b + c] = max(0.0, min(4.0, v))
            }
        }
    }

    private static func applyColorBalance(_ buf: inout [Float], count: Int, lift: SIMD3<Float>, gamma: SIMD3<Float>, gain: SIMD3<Float>) {
        let invGamma = SIMD3<Float>(
            1.0 / max(0.1, gamma.x),
            1.0 / max(0.1, gamma.y),
            1.0 / max(0.1, gamma.z)
        )
        for i in 0..<count {
            let b = i * 4
            let r = max(0.0, buf[b + 0] * gain.x + lift.x)
            let g = max(0.0, buf[b + 1] * gain.y + lift.y)
            let bl = max(0.0, buf[b + 2] * gain.z + lift.z)
            buf[b + 0] = pow(r, invGamma.x)
            buf[b + 1] = pow(g, invGamma.y)
            buf[b + 2] = pow(bl, invGamma.z)
        }
    }

    private static func applyHueSaturation(_ buf: inout [Float], count: Int, hueDeg: Float, sat: Float, val: Float) {
        let hueShift = hueDeg / 360.0
        for i in 0..<count {
            let b = i * 4
            let r = buf[b + 0], g = buf[b + 1], bl = buf[b + 2]
            let maxC = max(r, max(g, bl))
            let minC = min(r, min(g, bl))
            let delta = maxC - minC

            var h: Float = 0.0
            if delta > 1e-6 {
                if maxC == r {
                    h = ((g - bl) / delta).truncatingRemainder(dividingBy: 6.0)
                } else if maxC == g {
                    h = (bl - r) / delta + 2.0
                } else {
                    h = (r - g) / delta + 4.0
                }
                h /= 6.0
                if h < 0 { h += 1.0 }
            }
            let s = maxC > 1e-6 ? (delta / maxC) : 0.0
            var nh = (h + hueShift).truncatingRemainder(dividingBy: 1.0)
            if nh < 0 { nh += 1.0 }
            let ns = max(0.0, min(2.0, s * sat))
            let nv = max(0.0, maxC * val)

            // HSV -> RGB
            let c = nv * ns
            let x = c * (1.0 - abs((nh * 6.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
            let m = nv - c
            let (rr, gg, bb): (Float, Float, Float)
            let sector = Int(floor(nh * 6.0)) % 6
            switch sector {
            case 0: (rr, gg, bb) = (c, x, 0)
            case 1: (rr, gg, bb) = (x, c, 0)
            case 2: (rr, gg, bb) = (0, c, x)
            case 3: (rr, gg, bb) = (0, x, c)
            case 4: (rr, gg, bb) = (x, 0, c)
            default: (rr, gg, bb) = (c, 0, x)
            }
            buf[b + 0] = max(0.0, rr + m)
            buf[b + 1] = max(0.0, gg + m)
            buf[b + 2] = max(0.0, bb + m)
        }
    }

    private static func applyGlareBloom(_ buf: inout [Float], width: Int, height: Int, threshold: Float, intensity: Float, radius: Int) {
        guard intensity > 1e-4 else { return }
        // Downsample 2x bright-pass for ultra-fast smooth separable Gaussian glare!
        let dw = max(1, width / 2)
        let dh = max(1, height / 2)
        var bright = [Float](repeating: 0, count: dw * dh * 3)
        for y in 0..<dh {
            let sy = min(height - 1, y * 2)
            for x in 0..<dw {
                let sx = min(width - 1, x * 2)
                let si = (sy * width + sx) * 4
                let lum = 0.2126 * buf[si] + 0.7152 * buf[si + 1] + 0.0722 * buf[si + 2]
                if lum > threshold {
                    let excess = (lum - threshold) / max(lum, 1e-4)
                    let di = (y * dw + x) * 3
                    bright[di + 0] = buf[si + 0] * excess
                    bright[di + 1] = buf[si + 1] * excess
                    bright[di + 2] = buf[si + 2] * excess
                }
            }
        }
        // Separable box-approximated Gaussian blur (2 passes H + V)
        let r = max(1, radius / 2)
        var temp = [Float](repeating: 0, count: dw * dh * 3)
        let invSpan = 1.0 / Float(r * 2 + 1)
        for _ in 0..<2 {
            // Horizontal
            for y in 0..<dh {
                for x in 0..<dw {
                    var sr: Float = 0, sg: Float = 0, sb: Float = 0
                    for k in -r...r {
                        let cx = max(0, min(dw - 1, x + k))
                        let idx = (y * dw + cx) * 3
                        sr += bright[idx]; sg += bright[idx + 1]; sb += bright[idx + 2]
                    }
                    let di = (y * dw + x) * 3
                    temp[di] = sr * invSpan; temp[di + 1] = sg * invSpan; temp[di + 2] = sb * invSpan
                }
            }
            // Vertical
            for y in 0..<dh {
                for x in 0..<dw {
                    var sr: Float = 0, sg: Float = 0, sb: Float = 0
                    for k in -r...r {
                        let cy = max(0, min(dh - 1, y + k))
                        let idx = (cy * dw + x) * 3
                        sr += temp[idx]; sg += temp[idx + 1]; sb += temp[idx + 2]
                    }
                    let di = (y * dw + x) * 3
                    bright[di] = sr * invSpan; bright[di + 1] = sg * invSpan; bright[di + 2] = sb * invSpan
                }
            }
        }
        // Additive composite back at full resolution
        for y in 0..<height {
            let dy = min(dh - 1, y / 2)
            for x in 0..<width {
                let dx = min(dw - 1, x / 2)
                let bi = (dy * dw + dx) * 3
                let si = (y * width + x) * 4
                buf[si + 0] += bright[bi + 0] * intensity
                buf[si + 1] += bright[bi + 1] * intensity
                buf[si + 2] += bright[bi + 2] * intensity
            }
        }
    }

    private static func applySharpen(_ buf: inout [Float], width: Int, height: Int, intensity: Float) {
        guard intensity > 1e-4, width >= 3, height >= 3 else { return }
        let src = buf
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let c = (y * width + x) * 4
                let l = (y * width + (x - 1)) * 4
                let r = (y * width + (x + 1)) * 4
                let u = ((y - 1) * width + x) * 4
                let d = ((y + 1) * width + x) * 4
                for ch in 0..<3 {
                    let avg = 0.25 * (src[l + ch] + src[r + ch] + src[u + ch] + src[d + ch])
                    buf[c + ch] = max(0.0, src[c + ch] + (src[c + ch] - avg) * intensity)
                }
            }
        }
    }

    private static func applyLensDistortion(_ buf: inout [Float], width: Int, height: Int, barrel: Float, dispersion: Float) {
        guard abs(barrel) > 1e-5 || abs(dispersion) > 1e-5 else { return }
        let src = buf
        let fw = Float(width)
        let fh = Float(height)
        for y in 0..<height {
            let ny = (Float(y) + 0.5) / fh * 2.0 - 1.0
            for x in 0..<width {
                let nx = (Float(x) + 0.5) / fw * 2.0 - 1.0
                let r2 = nx * nx + ny * ny
                let dstIdx = (y * width + x) * 4
                let scales: [Float] = [
                    1.0 + (barrel + dispersion) * r2,
                    1.0 + barrel * r2,
                    1.0 + (barrel - dispersion) * r2
                ]
                for ch in 0..<3 {
                    let sx = Int(((nx * scales[ch] * 0.5 + 0.5) * fw).rounded())
                    let sy = Int(((ny * scales[ch] * 0.5 + 0.5) * fh).rounded())
                    let cx = max(0, min(width - 1, sx))
                    let cy = max(0, min(height - 1, sy))
                    buf[dstIdx + ch] = src[(cy * width + cx) * 4 + ch]
                }
            }
        }
    }

    private static func applyVignette(_ buf: inout [Float], width: Int, height: Int, intensity: Float, softness: Float) {
        guard intensity > 1e-4 else { return }
        let fw = Float(width)
        let fh = Float(height)
        let soft = max(0.1, softness)
        for y in 0..<height {
            let ny = (Float(y) + 0.5) / fh * 2.0 - 1.0
            for x in 0..<width {
                let nx = (Float(x) + 0.5) / fw * 2.0 - 1.0
                let d = sqrt(nx * nx + ny * ny)
                let t = max(0.0, min(1.0, (d - (1.0 - soft)) / soft))
                let smooth = t * t * (3.0 - 2.0 * t)
                let gain = max(0.0, 1.0 - smooth * intensity)
                let idx = (y * width + x) * 4
                buf[idx + 0] *= gain
                buf[idx + 1] *= gain
                buf[idx + 2] *= gain
            }
        }
    }
}
