import CoreGraphics
import Foundation
import PolyCore
import PolyMetal
import simd

/// Turns the linear result of the canvas into a picture for the screen, fast enough to follow a slider.
enum CompositeDisplay {
    struct Look: Sendable, Equatable {
        var exposure = 0.0
        var toneMapper = ToneMapperMode.aces
        var profile: FilmColorConfiguration?

        init() {}
        init(_ scene: DocumentSnapshot) {
            exposure = scene.environment.exposureStops
            toneMapper = scene.environment.postProcess.toneMapper
            profile = scene.filmColor
        }
    }

    /// Pictures get the exposure and tone mapping of the scene. Masks and distances are shown as they are.
    static func image(_ tile: CompositeTile, look: Look?) -> CGImage? {
        let width = tile.region.width, height = tile.region.height
        guard width > 0, height > 0, tile.pixels.count == width * height else { return nil }
        let bytes: [UInt8]
        if let look, let profile = look.profile { bytes = profile.displayRGBA8(tile.pixels, premultiplied: true) } else {
            let gain = Float(exp2(look?.exposure ?? 0)), mapper = look?.toneMapper
            bytes = [UInt8](unsafeUninitializedCapacity: width * height * 4) { buffer, count in
                nonisolated(unsafe) let out = buffer.baseAddress!
                tile.pixels.withUnsafeBufferPointer { source in
                    nonisolated(unsafe) let pixels = source.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        for i in y * width..<(y + 1) * width {
                            let p = pixels[i], alpha = min(1, max(0, p.w))
                            var c = p.w > 0 ? SIMD3(p.x, p.y, p.z) / p.w : .zero
                            if let mapper { c = mapped(simd_max(c, .zero) * gain, mapper) }
                            out[i * 4] = Self.sRGB(c.x)
                            out[i * 4 + 1] = Self.sRGB(c.y)
                            out[i * 4 + 2] = Self.sRGB(c.z)
                            out[i * 4 + 3] = UInt8(alpha * 255 + 0.5)
                        }
                    }
                }
                count = width * height * 4
            }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// The display curve in 4096 steps of the square root, which is finer than 8 bits everywhere.
    private static let curve: [UInt8] = (0...4096).map { i in
        let v = pow(Double(i) / 4096, 2)
        return UInt8((v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) * 255 + 0.5)
    }

    private static func sRGB(_ x: Float) -> UInt8 {
        guard x > 0 else { return 0 } // also not a number
        return curve[Int(min(1, x).squareRoot() * 4096 + 0.5)]
    }

    /// The same curves as in the shaders of both renderers.
    static func mapped(_ c: SIMD3<Float>, _ mapper: ToneMapperMode) -> SIMD3<Float> {
        switch mapper {
        case .aces:
            return simd_clamp((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14), .zero, .one)
        case .agx:
            let into = simd_float3x3([0.842479062253094, 0.0423282422610123, 0.0423756549057051], [0.0784335999999992, 0.878468636469772, 0.0784336],
                                     [0.0792237451477643, 0.0791661274605434, 0.879142973793104])
            let back = simd_float3x3([1.19687900512017, -0.0528968517574562, -0.0529716355144438], [-0.0980208811401368, 1.15190312990417, -0.0980434501171241],
                                     [-0.0990297440797205, -0.0989611768448433, 1.15107367264116])
            let low: Float = -12.47393, high: Float = 4.026069, v = into * simd_max(c, SIMD3(repeating: 1e-10))
            let x = (simd_clamp(SIMD3(log2(v.x), log2(v.y), log2(v.z)), SIMD3(repeating: low), SIMD3(repeating: high)) - low) / (high - low)
            let x2 = x * x, x4 = x2 * x2
            var y = 15.5 * x4 * x2
            y -= 40.14 * x4 * x
            y += 31.96 * x4
            y -= 6.868 * x2 * x
            y += 0.4298 * x2
            y += 0.1191 * x
            y -= SIMD3(repeating: 0.00232)
            let z = simd_max(back * y, .zero)
            return simd_clamp(SIMD3(pow(z.x, 2.32), pow(z.y, 2.32), pow(z.z, 2.32)), .zero, .one)
        case .neutral:
            let start: Float = 0.76, least = c.min()
            var color = simd_max(c - (least < 0.08 ? least - 6.25 * least * least : 0.04), .zero)
            let peak = color.max()
            guard peak >= start else { return simd_clamp(color, .zero, .one) }
            let d = 1 - start, top = 1 - d * d / (peak + d - start)
            color *= top / max(peak, 1e-6)
            let g = 1 - 1 / (0.15 * (peak - top) + 1)
            return simd_clamp(simd_mix(color, SIMD3(repeating: top), SIMD3(repeating: g)), .zero, .one)
        }
    }

    /// A small copy of a film for the pictures on cards and looks. Light is averaged, distances and numbers are picked.
    static func small(_ film: LinearFilm, width: Int, height: Int) -> LinearFilm {
        guard film.width != width || film.height != height, width > 0, height > 0 else { return film }
        var out = LinearFilm(width: width, height: height, metadata: film.metadata)
        func at(_ i: Int, _ part: Double, _ size: Int, _ full: Int) -> Int { min(full - 1, Int((Double(i) + part) * Double(full) / Double(size))) }
        let columns = (0..<width).map { x in [1.0 / 6, 0.5, 5.0 / 6].map { at(x, $0, width, film.width) } }
        let rows = (0..<height).map { y in [1.0 / 6, 0.5, 5.0 / 6].map { at(y, $0, height, film.height) * film.width } }
        func picked<T>(_ values: [T]) -> [T] { (0..<width * height).map { values[rows[$0 / width][1] + columns[$0 % width][1]] } }
        for (name, plane) in film.channels {
            let smooth = !name.contains("Depth") && !name.contains("Normal") && !name.contains("Crypto")
            func averaged(_ read: (Int) -> Float) -> [Float] {
                (0..<width * height).map { i in
                    var sum: Float = 0
                    for row in rows[i / width] { for column in columns[i % width] { sum += read(row + column) } }
                    return sum / 9
                }
            }
            switch plane {
            case .uint(let values): out.channels[name] = .uint(picked(values))
            case .half(let values): out.channels[name] = smooth ? .float(averaged { Float(values[$0]) }) : .half(picked(values))
            case .float(let values): out.channels[name] = .float(smooth ? averaged { values[$0] } : picked(values))
            }
        }
        return out
    }
}

extension FilmRegion {
    /// A part of a picture, given from 0 to 1, in whole pixels. Nil when it is all of it.
    init?(part: CGRect?, width: Int, height: Int) {
        guard let part, width > 0, height > 0 else { return nil }
        let left = min(width - 1, max(0, Int((part.minX * CGFloat(width)).rounded()))), top = min(height - 1, max(0, Int((part.minY * CGFloat(height)).rounded())))
        let right = min(width, max(left + 1, Int((part.maxX * CGFloat(width)).rounded()))), bottom = min(height, max(top + 1, Int((part.maxY * CGFloat(height)).rounded())))
        guard right - left < width || bottom - top < height else { return nil }
        self.init(x: left, y: top, width: right - left, height: bottom - top)
    }
}

extension CGRect {
    /// Two corners in any order, inside the picture and large enough to see.
    static func part(from a: CGPoint, to b: CGPoint) -> CGRect {
        func limited(_ x: CGFloat) -> CGFloat { min(1, max(0, x)) }
        let left = min(0.98, limited(min(a.x, b.x))), top = min(0.98, limited(min(a.y, b.y)))
        return CGRect(x: left, y: top, width: max(0.02, limited(max(a.x, b.x)) - left), height: max(0.02, limited(max(a.y, b.y)) - top))
    }
}
