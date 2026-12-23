import Foundation
import PolyEvaluation

/// The last step of every render: exposure, tone mapping, look and grain, then 8-bit display colors.
/// A film that skips the graph must come out byte for byte like today's render.
public protocol FilmResolving: Sendable {
    /// With a region, everything outside it is transparent. The film must reach far enough beyond it for screen effects.
    func png(_ film: LinearFilm, packet: RenderPacket, transparent: Bool, region: FilmRegion?) throws -> Data
}
