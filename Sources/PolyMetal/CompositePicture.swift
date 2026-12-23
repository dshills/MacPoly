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
        let whole: LinearFilm
        if image.format == .hdr {
            guard let hdr = try? HDRILoader.decodeRadianceHDR(data: image.encodedBytes) else { throw broken() }
            let values = hdr.float32RGBA
            guard hdr.width > 0, hdr.height > 0, values.count == hdr.width * hdr.height * 4 else { throw broken() }
            whole = film(width: hdr.width, height: hdr.height, pixels: (0..<hdr.width * hdr.height).map { SIMD4(values[$0 * 4], values[$0 * 4 + 1], values[$0 * 4 + 2], 1) })
        } else {
            guard let decoded = try? self.image(image.encodedBytes), decoded.width > 0, decoded.height > 0 else { throw broken() }
            whole = decoded
        }
        return try CompositeFilms.fitted(whole, width: width, height: height)
    }
}
