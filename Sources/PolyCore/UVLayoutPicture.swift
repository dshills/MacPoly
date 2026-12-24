import CoreGraphics
import Foundation
import ImageIO
import simd

/// The layout of one tile as a picture to paint over in another app.
public enum UVLayoutPicture {
    public static let sizes = 64...8192

    /// A PNG with a clear background, a faint fill and lines in the given color.
    public static func png(_ layout: UVLayout, size: Int, tile: Int = 1001, filled: Bool = true,
                           color: SIMD3<Double> = .zero) throws -> Data {
        guard sizes.contains(size) else { throw PolyCoreError.invalidOperation("Choose a picture size from \(sizes.lowerBound) to \(sizes.upperBound) pixels.") }
        guard (1001...2000).contains(tile) else { throw PolyCoreError.invalidOperation("Choose a tile from 1001 to 2000.") }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw PolyCoreError.invalidOperation("There is not enough memory for a picture of this size.")
        }
        let origin = SIMD2(Float((tile - 1001) % 10), Float((tile - 1001) / 10)), side = CGFloat(size)
        // V points down in the map and up in the context.
        func place(_ p: UInt32) -> CGPoint {
            let q = layout.points[Int(p)] - origin
            return CGPoint(x: CGFloat(q.x) * side, y: side - CGFloat(q.y) * side)
        }
        let rgb = simd_clamp(color, .zero, .one)
        func ink(_ alpha: CGFloat) -> CGColor { CGColor(colorSpace: space, components: [rgb.x, rgb.y, rgb.z, alpha])! }
        if filled {
            context.setFillColor(ink(0.12))
            for f in layout.facePieces.indices {
                let corners = layout.corners(of: f)
                guard corners.count >= 3 else { continue }
                context.addLines(between: corners.map { place(layout.cornerPoints[$0]) })
                context.closePath()
                context.fillPath(using: .evenOdd)
            }
        }
        for border in [false, true] {
            context.setStrokeColor(ink(border ? 1 : 0.6))
            context.setLineWidth(max(1, side / 2048) * (border ? 2 : 1))
            var segments = [CGPoint]()
            for line in layout.lines where line.border == border {
                segments += [place(line.a), place(line.b)]
                // The time for one stroke grows with the square of its lines.
                if segments.count >= 48 { context.strokeLineSegments(between: segments); segments.removeAll(keepingCapacity: true) }
            }
            if !segments.isEmpty { context.strokeLineSegments(between: segments) }
        }
        guard let image = context.makeImage() else { throw PolyCoreError.invalidOperation("The picture could not be made.") }
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else {
            throw PolyCoreError.invalidOperation("The picture could not be made.")
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw PolyCoreError.invalidOperation("The picture could not be made.") }
        return data as Data
    }
}
