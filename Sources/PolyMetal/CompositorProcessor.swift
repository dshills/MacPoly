import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import PolyCore

// MARK: - V9.5 High-Performance Parallel Post-Render Node Compositor Processor

public struct CompositorResult: Sendable {
    public let width: Int
    public let height: Int
    public let rgba8: [UInt8]
    public let pngData: Data
    public let elapsedMilliseconds: Double
}

public enum CompositorProcessor {
    /// Decodes a PNG buffer, executes all enabled `CompositorNode`s using 14-core parallel fused kernels
    /// and O(1)-per-pixel sliding-window separable glare, and re-encodes crisp sRGB PNG output.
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

        let enabledNodes = pipeline.enabled ? pipeline.nodes.filter(\.enabled) : []
        if !enabledNodes.isEmpty {
            let pixelCount = width * height
            var buf = [Float](repeating: 0, count: pixelCount * 4)
            let inv255: Float = 1.0 / 255.0

            // Parallel UInt8 -> Float32 unpack
            rgba.withUnsafeBufferPointer { srcPtr in
                buf.withUnsafeMutableBufferPointer { dstPtr in
                    let src = srcPtr.baseAddress!
                    let dst = dstPtr.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        let rowStart = y * width * 4
                        let rowEnd = rowStart + width * 4
                        var i = rowStart
                        while i < rowEnd {
                            dst[i] = Float(src[i]) * inv255
                            i += 1
                        }
                    }
                }
            }

            // Fuse runs of point-wise grading nodes into single multi-core passes!
            var idx = 0
            while idx < enabledNodes.count {
                if isPointwise(enabledNodes[idx].kind) {
                    var end = idx + 1
                    while end < enabledNodes.count && isPointwise(enabledNodes[end].kind) {
                        end += 1
                    }
                    applyFusedPointwise(&buf, width: width, height: height, nodes: Array(enabledNodes[idx..<end]))
                    idx = end
                } else {
                    switch enabledNodes[idx].kind {
                    case .glareBloom(let threshold, let intensity, let radius):
                        applyGlareBloomSliding(&buf, width: width, height: height, threshold: Float(threshold), intensity: Float(intensity), radius: max(1, min(20, radius)))
                    case .sharpen(let intensity):
                        applySharpenParallel(&buf, width: width, height: height, intensity: Float(intensity))
                    case .lensDistortion(let barrel, let dispersion):
                        applyLensDistortionParallel(&buf, width: width, height: height, barrel: Float(barrel), dispersion: Float(dispersion))
                    default:
                        break
                    }
                    idx += 1
                }
            }

            // Parallel Float32 -> UInt8 pack
            buf.withUnsafeBufferPointer { srcPtr in
                rgba.withUnsafeMutableBufferPointer { dstPtr in
                    let src = srcPtr.baseAddress!
                    let dst = dstPtr.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        let rowStart = y * width * 4
                        let rowEnd = rowStart + width * 4
                        var i = rowStart
                        while i < rowEnd {
                            let v = src[i]
                            let clamped = v <= 0 ? 0 : (v >= 1 ? 255 : Int(v * 255.0 + 0.5))
                            dst[i] = UInt8(clamped)
                            i += 1
                        }
                    }
                }
            }
        }

        let outPNG = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba, width: width, height: height, transparentBackground: false)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        return CompositorResult(width: width, height: height, rgba8: rgba, pngData: outPNG, elapsedMilliseconds: elapsedMs)
    }

    @inline(__always)
    private static func isPointwise(_ kind: CompositorNodeKind) -> Bool {
        switch kind {
        case .exposureContrast, .colorBalance, .hueSaturation, .vignette: return true
        case .glareBloom, .sharpen, .lensDistortion: return false
        }
    }

    // MARK: - Fused 14-Core Single-Pass Point-Wise Kernel

    private enum CompiledPointOp: Sendable {
        case exposureContrast(expMul: Float, contrast: Float)
        case colorBalance(lift: SIMD3<Float>, invGamma: SIMD3<Float>, gain: SIMD3<Float>)
        case hueSaturation(hueShift: Float, sat: Float, val: Float)
        case vignette(intensity: Float, invSoft: Float, innerR: Float)
    }

    private static func applyFusedPointwise(_ buf: inout [Float], width: Int, height: Int, nodes: [CompositorNode]) {
        let ops: [CompiledPointOp] = nodes.compactMap { node in
            switch node.kind {
            case .exposureContrast(let ev, let c):
                return .exposureContrast(expMul: pow(2.0, Float(ev)), contrast: Float(c))
            case .colorBalance(let lift, let gamma, let gain):
                return .colorBalance(
                    lift: SIMD3<Float>(Float(lift.x), Float(lift.y), Float(lift.z)),
                    invGamma: SIMD3<Float>(1.0 / max(0.1, Float(gamma.x)), 1.0 / max(0.1, Float(gamma.y)), 1.0 / max(0.1, Float(gamma.z))),
                    gain: SIMD3<Float>(Float(gain.x), Float(gain.y), Float(gain.z))
                )
            case .hueSaturation(let h, let s, let v):
                return .hueSaturation(hueShift: Float(h) / 360.0, sat: Float(s), val: Float(v))
            case .vignette(let inten, let soft):
                guard inten > 1e-4 else { return nil }
                let s = max(0.1, Float(soft))
                return .vignette(intensity: Float(inten), invSoft: 1.0 / s, innerR: 1.0 - s)
            default:
                return nil
            }
        }
        guard !ops.isEmpty else { return }

        let invW = 2.0 / Float(width)
        let invH = 2.0 / Float(height)
        buf.withUnsafeMutableBufferPointer { raw in
            let ptr = raw.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in
                let ny = (Float(y) + 0.5) * invH - 1.0
                let ny2 = ny * ny
                var b = y * width * 4
                for x in 0..<width {
                    var r = ptr[b]
                    var g = ptr[b + 1]
                    var bl = ptr[b + 2]

                    for op in ops {
                        switch op {
                        case .exposureContrast(let expMul, let contrast):
                            r = max(0.0, min(4.0, (r * expMul - 0.5) * contrast + 0.5))
                            g = max(0.0, min(4.0, (g * expMul - 0.5) * contrast + 0.5))
                            bl = max(0.0, min(4.0, (bl * expMul - 0.5) * contrast + 0.5))

                        case .colorBalance(let lift, let invG, let gain):
                            r = pow(max(0.0, r * gain.x + lift.x), invG.x)
                            g = pow(max(0.0, g * gain.y + lift.y), invG.y)
                            bl = pow(max(0.0, bl * gain.z + lift.z), invG.z)

                        case .hueSaturation(let hueShift, let sat, let val):
                            let maxC = max(r, max(g, bl))
                            let minC = min(r, min(g, bl))
                            let delta = maxC - minC
                            if abs(hueShift) < 1e-5 {
                                // Fast luma-preserving saturation + value path (avoids HSV trig/branching!)
                                let nv = max(0.0, maxC * val)
                                let sNew = maxC > 1e-6 ? max(0.0, min(2.0, (delta / maxC) * sat)) : 0.0
                                if delta > 1e-6 {
                                    let scale = (nv * sNew) / delta
                                    let base = nv * (1.0 - sNew)
                                    r = max(0.0, (r - minC) * scale + base)
                                    g = max(0.0, (g - minC) * scale + base)
                                    bl = max(0.0, (bl - minC) * scale + base)
                                } else {
                                    r = nv; g = nv; bl = nv
                                }
                            } else {
                                var h: Float = 0.0
                                if delta > 1e-6 {
                                    if maxC == r { h = ((g - bl) / delta).truncatingRemainder(dividingBy: 6.0) }
                                    else if maxC == g { h = (bl - r) / delta + 2.0 }
                                    else { h = (r - g) / delta + 4.0 }
                                    h /= 6.0
                                    if h < 0 { h += 1.0 }
                                }
                                var nh = (h + hueShift).truncatingRemainder(dividingBy: 1.0)
                                if nh < 0 { nh += 1.0 }
                                let ns = maxC > 1e-6 ? max(0.0, min(2.0, (delta / maxC) * sat)) : 0.0
                                let nv = max(0.0, maxC * val)
                                let c = nv * ns
                                let xVal = c * (1.0 - abs((nh * 6.0).truncatingRemainder(dividingBy: 2.0) - 1.0))
                                let m = nv - c
                                switch Int(floor(nh * 6.0)) % 6 {
                                case 0: r = c + m; g = xVal + m; bl = m
                                case 1: r = xVal + m; g = c + m; bl = m
                                case 2: r = m; g = c + m; bl = xVal + m
                                case 3: r = m; g = xVal + m; bl = c + m
                                case 4: r = xVal + m; g = m; bl = c + m
                                default: r = c + m; g = m; bl = xVal + m
                                }
                            }

                        case .vignette(let intensity, let invSoft, let innerR):
                            let nx = (Float(x) + 0.5) * invW - 1.0
                            let d = sqrt(nx * nx + ny2)
                            let t = max(0.0, min(1.0, (d - innerR) * invSoft))
                            let gain = max(0.0, 1.0 - (t * t * (3.0 - 2.0 * t)) * intensity)
                            r *= gain; g *= gain; bl *= gain
                        }
                    }

                    ptr[b] = r
                    ptr[b + 1] = g
                    ptr[b + 2] = bl
                    b += 4
                }
            }
        }
    }

    // MARK: - O(1)-Per-Pixel Sliding-Window Parallel Separable Glare / Bloom

    private static func applyGlareBloomSliding(_ buf: inout [Float], width: Int, height: Int, threshold: Float, intensity: Float, radius: Int) {
        guard intensity > 1e-4 else { return }
        let dw = max(1, width / 2)
        let dh = max(1, height / 2)
        var bright = [Float](repeating: 0, count: dw * dh * 3)
        var temp = [Float](repeating: 0, count: dw * dh * 3)

        // Parallel 2x bright-pass downsample
        buf.withUnsafeBufferPointer { srcPtr in
            bright.withUnsafeMutableBufferPointer { dstPtr in
                let src = srcPtr.baseAddress!
                let dst = dstPtr.baseAddress!
                DispatchQueue.concurrentPerform(iterations: dh) { y in
                    let sy = min(height - 1, y * 2)
                    var di = y * dw * 3
                    for x in 0..<dw {
                        let sx = min(width - 1, x * 2)
                        let si = (sy * width + sx) * 4
                        let r = src[si], g = src[si + 1], b = src[si + 2]
                        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
                        if lum > threshold {
                            let excess = (lum - threshold) / max(lum, 1e-4)
                            dst[di] = r * excess; dst[di + 1] = g * excess; dst[di + 2] = b * excess
                        }
                        di += 3
                    }
                }
            }
        }

        // 2 passes of O(1)-per-pixel sliding-window separable box blur (parallel across rows/columns!)
        let r = max(1, radius / 2)
        let invSpan = 1.0 / Float(r * 2 + 1)
        for _ in 0..<2 {
            // Horizontal sliding window (parallel per scanline)
            bright.withUnsafeBufferPointer { srcPtr in
                temp.withUnsafeMutableBufferPointer { dstPtr in
                    let src = srcPtr.baseAddress!
                    let dst = dstPtr.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: dh) { y in
                        let rowBase = y * dw * 3
                        var sr: Float = 0, sg: Float = 0, sb: Float = 0
                        for k in -r...r {
                            let cx = max(0, min(dw - 1, k))
                            let i = rowBase + cx * 3
                            sr += src[i]; sg += src[i + 1]; sb += src[i + 2]
                        }
                        for x in 0..<dw {
                            let outI = rowBase + x * 3
                            dst[outI] = sr * invSpan; dst[outI + 1] = sg * invSpan; dst[outI + 2] = sb * invSpan
                            let remX = max(0, x - r)
                            let addX = min(dw - 1, x + r + 1)
                            let ri = rowBase + remX * 3
                            let ai = rowBase + addX * 3
                            sr += src[ai] - src[ri]
                            sg += src[ai + 1] - src[ri + 1]
                            sb += src[ai + 2] - src[ri + 2]
                        }
                    }
                }
            }
            // Vertical sliding window (parallel per column)
            temp.withUnsafeBufferPointer { srcPtr in
                bright.withUnsafeMutableBufferPointer { dstPtr in
                    let src = srcPtr.baseAddress!
                    let dst = dstPtr.baseAddress!
                    let stride = dw * 3
                    DispatchQueue.concurrentPerform(iterations: dw) { x in
                        let colBase = x * 3
                        var sr: Float = 0, sg: Float = 0, sb: Float = 0
                        for k in -r...r {
                            let cy = max(0, min(dh - 1, k))
                            let i = cy * stride + colBase
                            sr += src[i]; sg += src[i + 1]; sb += src[i + 2]
                        }
                        for y in 0..<dh {
                            let outI = y * stride + colBase
                            dst[outI] = sr * invSpan; dst[outI + 1] = sg * invSpan; dst[outI + 2] = sb * invSpan
                            let remY = max(0, y - r)
                            let addY = min(dh - 1, y + r + 1)
                            let ri = remY * stride + colBase
                            let ai = addY * stride + colBase
                            sr += src[ai] - src[ri]
                            sg += src[ai + 1] - src[ri + 1]
                            sb += src[ai + 2] - src[ri + 2]
                        }
                    }
                }
            }
        }

        // Parallel additive composite back into full-res buffer
        bright.withUnsafeBufferPointer { bPtr in
            buf.withUnsafeMutableBufferPointer { dstPtr in
                let bp = bPtr.baseAddress!
                let dst = dstPtr.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    let dy = min(dh - 1, y >> 1)
                    let bRow = dy * dw * 3
                    var si = y * width * 4
                    for x in 0..<width {
                        let bi = bRow + min(dw - 1, x >> 1) * 3
                        dst[si] += bp[bi] * intensity
                        dst[si + 1] += bp[bi + 1] * intensity
                        dst[si + 2] += bp[bi + 2] * intensity
                        si += 4
                    }
                }
            }
        }
    }

    // MARK: - 14-Core Parallel Sharpen & Lens Distortion

    private static func applySharpenParallel(_ buf: inout [Float], width: Int, height: Int, intensity: Float) {
        guard intensity > 1e-4, width >= 3, height >= 3 else { return }
        let src = buf
        let rowStride = width * 4
        src.withUnsafeBufferPointer { sPtr in
            buf.withUnsafeMutableBufferPointer { dPtr in
                let sp = sPtr.baseAddress!
                let dp = dPtr.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height - 2) { rowOff in
                    let y = rowOff + 1
                    var c = y * rowStride + 4
                    for _ in 1..<(width - 1) {
                        for ch in 0..<3 {
                            let center = sp[c + ch]
                            let avg = 0.25 * (sp[c - 4 + ch] + sp[c + 4 + ch] + sp[c - rowStride + ch] + sp[c + rowStride + ch])
                            dp[c + ch] = max(0.0, center + (center - avg) * intensity)
                        }
                        c += 4
                    }
                }
            }
        }
    }

    private static func applyLensDistortionParallel(_ buf: inout [Float], width: Int, height: Int, barrel: Float, dispersion: Float) {
        guard abs(barrel) > 1e-5 || abs(dispersion) > 1e-5 else { return }
        let src = buf
        let fw = Float(width)
        let fh = Float(height)
        let invW = 2.0 / fw
        let invH = 2.0 / fh
        let maxX = width - 1
        let maxY = height - 1

        src.withUnsafeBufferPointer { sPtr in
            buf.withUnsafeMutableBufferPointer { dPtr in
                let sp = sPtr.baseAddress!
                let dp = dPtr.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    let ny = (Float(y) + 0.5) * invH - 1.0
                    let ny2 = ny * ny
                    var dstIdx = y * width * 4
                    for x in 0..<width {
                        let nx = (Float(x) + 0.5) * invW - 1.0
                        let r2 = nx * nx + ny2
                        let s0 = 1.0 + (barrel + dispersion) * r2
                        let s1 = 1.0 + barrel * r2
                        let s2 = 1.0 + (barrel - dispersion) * r2

                        let sx0 = max(0, min(maxX, Int((nx * s0 * 0.5 + 0.5) * fw)))
                        let sy0 = max(0, min(maxY, Int((ny * s0 * 0.5 + 0.5) * fh)))
                        let sx1 = max(0, min(maxX, Int((nx * s1 * 0.5 + 0.5) * fw)))
                        let sy1 = max(0, min(maxY, Int((ny * s1 * 0.5 + 0.5) * fh)))
                        let sx2 = max(0, min(maxX, Int((nx * s2 * 0.5 + 0.5) * fw)))
                        let sy2 = max(0, min(maxY, Int((ny * s2 * 0.5 + 0.5) * fh)))

                        dp[dstIdx] = sp[(sy0 * width + sx0) * 4]
                        dp[dstIdx + 1] = sp[(sy1 * width + sx1) * 4 + 1]
                        dp[dstIdx + 2] = sp[(sy2 * width + sx2) * 4 + 2]
                        dstIdx += 4
                    }
                }
            }
        }
    }
}
