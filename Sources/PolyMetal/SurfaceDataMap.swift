import Foundation
import PolyCore
import simd

/// Metal and roughness as they are stored in an image, for rays on the processor.
///
/// These are plain numbers, not colors. An image that says its values are linear must not be turned into sRGB on the way,
/// which is what a paint canvas does.
struct SurfaceDataMap: Sendable {
    let width: Int, height: Int
    private let bytes: [UInt8]

    init(_ image: ImageResource) throws {
        guard !image.isMissingOrCorrupt, let decoded = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false) else {
            throw PolyCoreError.invalidOperation("Cannot read the image '\(image.name)'.")
        }
        (bytes, width, height) = (decoded.bytes, decoded.width, decoded.height)
    }

    /// Blends the four nearest points, like the graphics chip.
    /// - Parameter tile: One tile of several, which ends at its edges instead of repeating.
    func value(at uv: SIMD2<Float>, tile: Bool = false) -> SIMD4<Float> {
        guard uv.x.isFinite, uv.y.isFinite else { return .one }
        let size = SIMD2(Float(width), Float(height))
        let place = (uv - uv.rounded(.down)) * size - 0.5, corner = place.rounded(.down), part = place - corner
        let x = Int(corner.x), y = Int(corner.y)
        func point(_ x: Int, _ y: Int) -> SIMD4<Float> {
            let column = tile ? min(width - 1, max(0, x)) : (x % width + width) % width
            let row = tile ? min(height - 1, max(0, y)) : (y % height + height) % height
            let i = (row * width + column) * 4
            return SIMD4(Float(bytes[i]), Float(bytes[i + 1]), Float(bytes[i + 2]), Float(bytes[i + 3])) / 255
        }
        let top = simd_mix(point(x, y), point(x + 1, y), SIMD4(repeating: part.x))
        let bottom = simd_mix(point(x, y + 1), point(x + 1, y + 1), SIMD4(repeating: part.x))
        return simd_mix(top, bottom, SIMD4(repeating: part.y))
    }
}
