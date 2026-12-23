import Foundation
import PolyCore
import PolyEvaluation

/// The last step of every render: exposure, tone mapping, look and grain, then 8-bit display colors.
/// A film that skips the graph must come out byte for byte like today's render.
public protocol FilmResolving: Sendable {
    func png(_ film: LinearFilm, packet: RenderPacket, transparent: Bool) throws -> Data
}

/// Stands in until the renderers share their resolve step. It refuses, because any other conversion would not match a normal render.
public struct UnavailableFilmResolve: FilmResolving {
    public init() {}
    public func png(_ film: LinearFilm, packet: RenderPacket, transparent: Bool) throws -> Data {
        throw CompositeError("Composited pictures cannot be finished with this project's exposure and tone mapping yet.")
    }
}
