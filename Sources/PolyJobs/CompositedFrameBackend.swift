import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal

/// Runs the project's compositing graph between a renderer and its resolve step, when the graph is used in renders.
public final class CompositedFrameBackend: FrameRenderBackend, @unchecked Sendable {
    private let engine: any FrameRenderBackend
    private let compositor: CompositeRenderer

    public var rendererBuild: String { engine.rendererBuild }
    public var engineKind: RenderEngineKind { engine.engineKind }
    public var tracing: PathTracerSettings { engine.tracing }
    public var engineName: String { engine.engineName }
    public var largestSide: Int { engine.largestSide }

    public init(wrapping engine: any FrameRenderBackend, films: any FrameFilmSource, resolve: any FilmResolving) {
        self.engine = engine
        compositor = CompositeRenderer(films: films, resolve: resolve)
    }

    public convenience init(wrapping engine: any FrameRenderBackend, source: SceneFilmSource = SceneFilmSource()) {
        self.init(wrapping: engine, films: source, resolve: source)
    }

    /// Even Quick counts first hits with the undenoised Metal tracer. Use the same resolved
    /// requirements as CompositeFilms, including other cameras and neighboring frames.
    static func maskRevision(_ graph: CompositeGraph?, width: Int, height: Int) -> String? {
        guard let graph, graph.isActive == true else { return nil }
        let canvas = CompositeCanvas(width: width, height: height, pixelAspect: graph.canvas.pixelAspect)
        guard let resolved = try? graph.resolution(for: canvas),
              resolved.requirements.contains(where: { need in
                  guard case .render? = need.binding else { return false }
                  return !need.masks.isEmpty
              }) else { return nil }
        return PathTracedFrameRenderBackend.visibilityRevision(.init(enableDenoiser: false))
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

    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool,
                            cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data {
        try engine.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                               transparentBackground: transparentBackground, cancellationToken: cancellationToken, progress: progress)
    }

    public func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int, cancellationToken: RenderCancellationToken,
                            progress: (Double) -> Void) throws -> Data {
        guard let graph = request.snapshot.compositeGraph, graph.isActive == true else {
            return try engine.renderFrame(request: request, packet: packet, samplesPerPixel: samplesPerPixel, cancellationToken: cancellationToken, progress: progress)
        }
        let png = try cancellationToken.whileRunning {
            let read = request.completed(for: engine, packet: packet, samplesPerPixel: samplesPerPixel)
            return try compositor.png(graph, of: read) { cancellationToken.isCancelled || Task.isCancelled }
        }
        // The caller also wants the raw passes of the engine, which only its own render makes.
        if engine.tracing.enableAOVExport {
            _ = try engine.renderFrame(request: request, packet: packet, samplesPerPixel: samplesPerPixel, cancellationToken: cancellationToken, progress: { _ in })
        }
        return png
    }

    /// The result of the graph in linear light, with the engine and settings of the request, which must hold its packet.
    func film(_ request: FrameFilmRequest, cancellationToken: RenderCancellationToken) throws -> LinearFilm {
        guard let graph = request.snapshot.compositeGraph, request.packet != nil else { throw CompositeError("There is nothing to composite.") }
        return try cancellationToken.whileRunning { try compositor.film(graph, of: request) { cancellationToken.isCancelled || Task.isCancelled } }
    }
}

extension FrameFilmRequest {
    /// With what the renderer decides.
    func completed(for engine: any FrameRenderBackend, packet: RenderPacket, samplesPerPixel: Int) -> Self {
        var result = self
        result.engine = engine.engineKind
        result.tracing = engine.tracing
        result.tracing.enableAOVExport = false
        result.samplesPerPixel = samplesPerPixel
        result.packet = packet
        return result
    }
}

extension SceneFilmSource {
    /// A render without the graph, through linear light. For regions and motion blur, which the engines' direct routes do not have.
    public func png(_ request: FrameFilmRequest, packet: RenderPacket, cancelled: @Sendable () -> Bool) throws -> Data {
        var read = request
        if request.engine == .pathTracer {
            read.region = request.region?.grown(by: MetalPathTracer.displayReach(packet, width: request.width, height: request.height), width: request.width, height: request.height)
        }
        let film = try film(read, cancelled: cancelled)
        guard !cancelled() else { throw CancellationError() }
        return try png(film, packet: packet, transparent: request.isTransparent, region: request.region)
    }
}

extension RenderCancellationToken {
    /// Jobs expect their own error when the work stops early.
    func whileRunning<T>(_ work: () throws -> T) throws -> T {
        do {
            guard !isCancelled && !Task.isCancelled else { throw CancellationError() }
            return try work()
        } catch is CancellationError {
            throw RenderJobError.cancelled
        } catch PolyMetalError.noMetalDevice {
            throw RenderJobError.noMetalDevice
        }
    }
}
