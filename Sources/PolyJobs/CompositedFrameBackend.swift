import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal

/// Runs the project's compositing graph between a renderer and its resolve step, when the graph is used in renders.
public final class CompositedFrameBackend: FrameRenderBackend {
    private let engine: any FrameRenderBackend
    private let films: any FrameFilmSource
    private let resolve: any FilmResolving
    public var rendererBuild: String { engine.rendererBuild }

    public init(wrapping engine: any FrameRenderBackend, films: any FrameFilmSource = TracedFilmSource(), resolve: any FilmResolving = UnavailableFilmResolve()) {
        self.engine = engine
        self.films = films
        self.resolve = resolve
    }

    /// Without the project there is no graph, so this is the plain render.
    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool) throws -> Data {
        try engine.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel, transparentBackground: transparentBackground)
    }

    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool,
                            cancellationToken: RenderCancellationToken) throws -> Data {
        try engine.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                               transparentBackground: transparentBackground, cancellationToken: cancellationToken)
    }

    public func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int, cancellationToken: RenderCancellationToken) throws -> Data {
        guard request.snapshot.compositeGraph?.isActive == true else {
            return try engine.renderFrame(request: request, packet: packet, samplesPerPixel: samplesPerPixel, cancellationToken: cancellationToken)
        }
        throw CompositeError("Renders cannot use the compositing graph yet. Turn off Use in Renders to render without it.")
    }
}
