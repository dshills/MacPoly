import Foundation

/// Hides the steps that soft backdrops show with 8 bits a channel.
///
/// Every pixel moves by less than half a level. The amount depends only on the place in the whole picture, so a picture comes out the
/// same every time and in every tile, and colors that already are a whole level stay exact. Only for finished pictures: never use it
/// for passes, normal maps or other data. The shaders `ptFineDither` and `fineDither` do the same on the GPU.
///
/// 118 and 81 make the pattern as fine as it can be, so that no grain shows, and even over small areas. It repeats every 128 pixels
/// across, which keeps the PNG files of flat backdrops small.
public struct FineDither: Sendable {
    let left, top, width: Int

    /// `width` is the width of the rows that are converted, `left` and `top` say where they start in the whole picture.
    public init(width: Int, left: Int = 0, top: Int = 0) {
        self.width = max(width, 1)
        self.left = left
        self.top = top
    }

    /// In levels of 8 bits, between -0.5 and 0.5.
    @inline(__always)
    public func shift(_ index: Int) -> Float {
        let x = UInt32(truncatingIfNeeded: left + index % width), y = UInt32(truncatingIfNeeded: top + index / width)
        let place = (x &* 118 &+ y &* 81) & 255
        return (Float(place) + 0.5) / 256 - 0.5
    }
}

public extension ColorService {
    @inline(__always)
    static func linearToUInt8(_ value: Float, shift: Float) -> UInt8 {
        let clamped = max(0, min(1, value.isFinite ? value : 0))
        return UInt8(max(0, min(255, clamped * 255 + shift + 0.5)))
    }

    @inline(__always)
    static func linearToSRGB8(_ value: Float, shift: Float) -> UInt8 {
        linearToUInt8(linearToSRGB(value), shift: shift)
    }
}
