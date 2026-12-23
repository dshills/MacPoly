import Foundation
import PolyCore

public extension CompositeIO {
    /// A picture of the project, as large as fits into the canvas, in its middle. Around it the film is transparent.
    static func film(picture id: ImageID, of snapshot: DocumentSnapshot, width: Int, height: Int) throws -> LinearFilm {
        guard let image = snapshot.images[id] else {
            throw CompositeError("The compositing graph reads a picture that is no longer in the project. Choose another picture for that source.")
        }
        func broken() -> CompositeError { CompositeError("The picture ‘\(image.name)’ is missing or damaged. Replace it, or choose another picture for that source.") }
        guard !image.isMissingOrCorrupt, !image.encodedBytes.isEmpty else { throw broken() }
        var pixels: [SIMD4<Float>]
        let size: (width: Int, height: Int)
        if image.format == .hdr {
            guard let hdr = try? HDRILoader.decodeRadianceHDR(data: image.encodedBytes) else { throw broken() }
            size = (hdr.width, hdr.height)
            let values = hdr.float32RGBA
            guard values.count == size.width * size.height * 4 else { throw broken() }
            pixels = (0..<size.width * size.height).map { SIMD4(values[$0 * 4], values[$0 * 4 + 1], values[$0 * 4 + 2], 1) }
        } else {
            guard let film = try? self.image(image.encodedBytes), film.width > 0, film.height > 0 else { throw broken() }
            size = (film.width, film.height)
            pixels = try CompositePlanes(film, .init("Picture")).tile(FilmRegion(x: 0, y: 0, width: size.width, height: size.height)).pixels
        }
        guard size != (width, height) else { return film(width: width, height: height, pixels: pixels) }
        let factor = min(Double(width) / Double(size.width), Double(height) / Double(size.height))
        let wide = min(width, max(1, Int((Double(size.width) * factor).rounded()))), high = min(height, max(1, Int((Double(size.height) * factor).rounded())))
        // Colors are premultiplied and linear here, so averages are right and edges stay clean.
        let columns = weights(from: size.width, to: wide), rows = weights(from: size.height, to: high)
        var narrow = [SIMD4<Float>](repeating: .zero, count: wide * size.height)
        for y in 0..<size.height {
            for x in 0..<wide { for (i, w) in columns[x] { narrow[y * wide + x] += pixels[y * size.width + i] * w } }
        }
        pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        let left = (width - wide) / 2, top = (height - high) / 2
        for y in 0..<high {
            for (i, w) in rows[y] { for x in 0..<wide { pixels[(top + y) * width + left + x] += narrow[i * wide + x] * w } }
        }
        return film(width: width, height: height, pixels: pixels)
    }

    /// For each new position, the old ones it averages. Enlarging blends neighbors, shrinking covers everything.
    private static func weights(from old: Int, to new: Int) -> [[(Int, Float)]] {
        let step = Double(old) / Double(new), reach = max(1, step)
        return (0..<new).map { i in
            let center = (Double(i) + 0.5) * step - 0.5
            let used = max(0, Int((center - reach).rounded(.up)))...min(old - 1, Int((center + reach).rounded(.down)))
            let raw = used.map { ($0, max(0, 1 - abs(Double($0) - center) / reach)) }
            let sum = raw.reduce(0) { $0 + $1.1 }
            return raw.compactMap { $0.1 > 0 ? ($0.0, Float($0.1 / sum)) : nil }
        }
    }
}
