import Foundation
import CoreGraphics
import ImageIO

/// CPU counterpart to Metal's sRGB texture conversion. Alpha, masks and other
/// scalar data are always linear. All output image components are straight.
public enum ColorService {
    @inline(__always)
    public static func linearToUInt8(_ value: Float) -> UInt8 {
        let clamped = max(0, min(1, value.isFinite ? value : 0))
        return UInt8(clamped * 255 + 0.5)
    }

    @inline(__always)
    public static func linearToSRGB(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return value <= 0.0031308 ? 12.92 * value : 1.055 * powf(value, 1 / 2.4) - 0.055
    }

    @inline(__always)
    public static func sRGBToLinear(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return value <= 0.04045 ? value / 12.92 : powf((value + 0.055) / 1.055, 2.4)
    }

    @inline(__always)
    public static func linearToSRGB8(_ value: Float) -> UInt8 {
        linearToUInt8(linearToSRGB(value))
    }

    // MARK: - Image Decoding (Exact sRGB vs Linear Data & Straight Alpha Preservation)

    /// Decodes PNG/JPEG bytes into top-left origin straight-alpha 8-bit RGBA.
    /// - When `isSRGB == true`: converts/preserves sRGB encoded bytes so Metal `.rgba8Unorm_srgb`
    ///   decodes them to linear light accurately.
    /// - When `isSRGB == false`: suppresses gamma conversion so raw linear data values
    ///   (normal maps, AO/roughness/metallic maps) survive bit-exact!
    public static func decodeRGBA8(
        data: Data, isSRGB: Bool, width requestedWidth: Int? = nil, height requestedHeight: Int? = nil
    ) -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }

        let width = requestedWidth ?? cgImage.width
        let height = requestedHeight ?? cgImage.height
        let resize = width != cgImage.width || height != cgImage.height
        guard width > 0, height > 0, width <= 8192, height <= 8192,
              cgImage.width <= 8192, cgImage.height <= 8192 else {
            return nil
        }

        // Fast exact path for 8-bit straight RGBA / RGB images when decoding linear data:
        // preserves exact raw bytes without CoreGraphics alpha premultiplication rounding or gamma conversion!
        if !resize, !isSRGB, let direct = extractDirect8BitRGBA(cgImage: cgImage, width: width, height: height) {
            return (direct, width, height)
        }
        if !resize, isSRGB,
           let csName = cgImage.colorSpace?.name,
           csName == CGColorSpace.sRGB,
           let direct = extractDirect8BitRGBA(cgImage: cgImage, width: width, height: height) {
            return (direct, width, height)
        }

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let bytesPerRow = width * 4

        let targetColorSpace: CGColorSpace
        let drawImage: CGImage

        if isSRGB {
            targetColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            drawImage = cgImage
        } else {
            // For linear data maps, match source and destination color spaces to DeviceRGB
            // so CoreGraphics performs zero gamma transformation.
            let devRGB = CGColorSpaceCreateDeviceRGB()
            targetColorSpace = devRGB
            if cgImage.colorSpace?.model == .rgb, let untagged = cgImage.copy(colorSpace: devRGB) {
                drawImage = untagged
            } else {
                drawImage = cgImage
            }
        }

        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        let ok: Bool = pixels.withUnsafeMutableBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: targetColorSpace,
                      bitmapInfo: bitmapInfo.rawValue
                  ) else {
                return false
            }
            ctx.interpolationQuality = resize ? .high : .none
            ctx.draw(drawImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }

        // Unpremultiply alpha so alpha-mask textures retain exact straight RGB & alpha values.
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = pixels[i + 3]
            if a > 0 && a < 255 {
                let scale = 255.0 / Double(a)
                pixels[i] = UInt8(min(255, Int((Double(pixels[i]) * scale).rounded())))
                pixels[i + 1] = UInt8(min(255, Int((Double(pixels[i + 1]) * scale).rounded())))
                pixels[i + 2] = UInt8(min(255, Int((Double(pixels[i + 2]) * scale).rounded())))
            }
        }

        return (pixels, width, height)
    }

    private static func extractDirect8BitRGBA(cgImage: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard cgImage.bitsPerComponent == 8,
              let provider = cgImage.dataProvider,
              let cfData = provider.data else {
            return nil
        }
        let bpp = cgImage.bitsPerPixel
        let srcBytesPerRow = cgImage.bytesPerRow
        let alphaInfo = cgImage.alphaInfo
        let byteOrder = cgImage.bitmapInfo.intersection(.byteOrderMask)
        let is32Little = (byteOrder == .byteOrder32Little)
        let length = CFDataGetLength(cfData)
        guard let srcPtr = CFDataGetBytePtr(cfData), length >= height * srcBytesPerRow else {
            return nil
        }

        if bpp == 32 && cgImage.colorSpace?.model == .rgb && !is32Little && (alphaInfo == .last || alphaInfo == .noneSkipLast) {
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let srcRow = srcPtr.advanced(by: y * srcBytesPerRow)
                let dstBase = y * width * 4
                for x in 0..<width {
                    let s = x * 4
                    let d = dstBase + s
                    out[d] = srcRow[s]
                    out[d + 1] = srcRow[s + 1]
                    out[d + 2] = srcRow[s + 2]
                    out[d + 3] = (alphaInfo == .noneSkipLast) ? 255 : srcRow[s + 3]
                }
            }
            return out
        }

        if bpp == 24 && cgImage.colorSpace?.model == .rgb && alphaInfo == .none {
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let srcRow = srcPtr.advanced(by: y * srcBytesPerRow)
                let dstBase = y * width * 4
                for x in 0..<width {
                    let s = x * 3
                    let d = dstBase + x * 4
                    out[d] = srcRow[s]
                    out[d + 1] = srcRow[s + 1]
                    out[d + 2] = srcRow[s + 2]
                    out[d + 3] = 255
                }
            }
            return out
        }

        if bpp == 8 && cgImage.colorSpace?.model == .monochrome {
            var out = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                let srcRow = srcPtr.advanced(by: y * srcBytesPerRow)
                let dstBase = y * width * 4
                for x in 0..<width {
                    let g = srcRow[x]
                    let d = dstBase + x * 4
                    out[d] = g
                    out[d + 1] = g
                    out[d + 2] = g
                    out[d + 3] = 255
                }
            }
            return out
        }

        return nil
    }
}
