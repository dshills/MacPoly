import Foundation
import PolyCore
import simd

/// Collects what a graph reads: renders from a film source, pictures from the project.
public enum CompositeFilms {
    /// `base` describes the shot that is being rendered. Its size must be the canvas of the resolved graph.
    public static func gather(_ requirements: [CompositeRequirement], base: FrameFilmRequest, from films: any FrameFilmSource,
                              cancelled: @Sendable () -> Bool = { false }) throws -> [CompositeInput: LinearFilm] {
        var made = [CompositeInput: LinearFilm]()
        for needed in requirements {
            guard !cancelled() else { throw CancellationError() }
            let film: LinearFilm
            switch needed.binding {
            case .picture(let id):
                guard let image = base.snapshot.images[id] else { throw CompositeError("The picture ‘\(needed.source)’ is no longer in the project. Choose another one.") }
                guard needed.passes.isSubset(of: ["Combined"]), needed.masks.isEmpty else { throw CompositeError("‘\(needed.source)’ is a picture. Distance and other passes need a render.") }
                film = try fitted(CompositeIO.image(image.encodedBytes), width: base.width, height: base.height)
            case .render: film = try films.film(request(for: needed, base: base), cancelled: cancelled)
            case nil: throw CompositeError("Choose what the source ‘\(needed.source)’ stands for: a render or a picture.")
            }
            guard film.width == base.width, film.height == base.height else { throw CompositeError("‘\(needed.source)’ has another size than the picture.") }
            made[CompositeInput(needed.source, frameOffset: needed.frameOffset)] = film
        }
        return made
    }

    /// The shot, changed to the scene, layer, camera and frame of one source.
    public static func request(for needed: CompositeRequirement, base: FrameFilmRequest) throws -> FrameFilmRequest {
        guard case .render(let scene, let layer, let camera)? = needed.binding else { return base }
        var request = base
        request.needs = needed.passes.subtracting(["Combined"])
        request.masks = needed.masks
        if scene != nil || layer != nil {
            guard var layout = request.snapshot.sceneLayout else { throw CompositeError("‘\(needed.source)’ uses a scene or view layer that is no longer in the project.") }
            if let scene {
                guard layout.scenes.contains(where: { $0.id == scene }) else { throw CompositeError("The scene of ‘\(needed.source)’ is no longer in the project.") }
                layout.activeSceneID = scene
            }
            if let layer {
                guard layout.activeScene?.layers.contains(where: { $0.id == layer }) == true else { throw CompositeError("The view layer of ‘\(needed.source)’ is no longer in its scene.") }
                layout.updateScene { $0.activeLayerID = layer }
            }
            request.snapshot.sceneLayout = layout
        }
        if let camera {
            guard request.snapshot.objects[camera]?.kind.cameraData != nil else { throw CompositeError("The camera of ‘\(needed.source)’ is no longer in the project.") }
            request.camera = camera
        }
        if needed.frameOffset != 0 {
            if let clip = request.clip.flatMap({ request.snapshot.clips[$0] }) {
                request.tick = clip.tick(atFrame: clip.nearestFrame(atTick: base.tick) + needed.frameOffset)
            } else { request.tick = base.tick + TimeClock.frameToTicks(frame: needed.frameOffset, fps: 24) }
            request.tick = max(0, request.tick)
        }
        return request
    }

    /// The whole picture in the middle, with nothing around it.
    static func fitted(_ film: LinearFilm, width: Int, height: Int) throws -> LinearFilm {
        guard film.width != width || film.height != height else { return film }
        let source = try CompositePlanes(film, .init("Picture")).tile(.init(x: 0, y: 0, width: film.width, height: film.height)).pixels
        let scale = max(Double(film.width) / Double(width), Double(film.height) / Double(height)), samples = min(16, max(2, Int(scale.rounded(.up)) * 2))
        @Sendable func place(_ i: Int, _ sample: Int, _ size: Int, _ full: Int) -> Int {
            Int(((Double(i) + (Double(sample) + 0.5) / Double(samples) - Double(size) / 2) * scale + Double(full) / 2).rounded(.down))
        }
        let columns = (0..<width).map { x in (0..<samples).map { place(x, $0, width, film.width) } }
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        pixels.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in
                let rows = (0..<samples).map { place(y, $0, height, film.height) }.filter { $0 >= 0 && $0 < film.height }
                for x in 0..<width {
                    var sum = SIMD4<Float>.zero
                    for row in rows { for column in columns[x] where column >= 0 && column < film.width { sum += source[row * film.width + column] } }
                    out[y * width + x] = sum / Float(samples * samples)
                }
            }
        }
        return CompositeIO.film(width: width, height: height, pixels: pixels)
    }
}
