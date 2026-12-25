import Foundation
import PolyCore
import simd

/// Collects what a graph reads: renders from a film source, pictures from the project.
public enum CompositeFilms {
    /// `base` describes the shot that is being rendered. Its size must be the canvas of the resolved graph. With a region in `base`, only
    /// that part of the renders is made. `picture` may answer from a cache.
    public static func gather(_ requirements: [CompositeRequirement], base: FrameFilmRequest, from films: any FrameFilmSource,
                              picture: ((ImageID) throws -> LinearFilm)? = nil,
                              cancelled: @Sendable () -> Bool = { false }) throws -> [CompositeInput: LinearFilm] {
        // Several names may stand for the same render, which is then made once with everything they need.
        var renders = [Render: CompositeRequirement]()
        for needed in requirements {
            guard let key = Render(needed) else { continue }
            var all = renders[key] ?? needed
            all.passes.formUnion(needed.passes)
            all.masks.formUnion(needed.masks)
            renders[key] = all
        }
        var rendered = [Render: LinearFilm](), made = [CompositeInput: LinearFilm]()
        for needed in requirements {
            guard !cancelled() else { throw CancellationError() }
            let film: LinearFilm
            if let key = Render(needed) {
                if let known = rendered[key] { film = known } else {
                    film = try films.film(request(for: renders[key]!, base: base), cancelled: cancelled)
                    rendered[key] = film
                }
            } else if case .picture(let id)? = needed.binding {
                guard needed.passes.isSubset(of: ["Combined"]), needed.masks.isEmpty else {
                    throw CompositeError("Pictures have colors only. Choose a render for the source ‘\(needed.source)’, or disconnect its other passes.")
                }
                film = try picture?(id) ?? CompositeIO.film(picture: id, of: base.snapshot, width: base.width, height: base.height)
            } else {
                throw CompositeError("Nothing is chosen for the source ‘\(needed.source)’ of the compositing graph. Choose a render or a picture.")
            }
            guard film.width == base.width, film.height == base.height else { throw CompositeError("‘\(needed.source)’ has another size than the picture.") }
            made[CompositeInput(needed.source, frameOffset: needed.frameOffset)] = film
        }
        return made
    }

    /// What makes two renders the same.
    struct Render: Hashable {
        let scene: SceneID?, layer: ViewLayerID?, camera: ObjectID?, frameOffset: Int

        init?(_ needed: CompositeRequirement) {
            guard case .render(let scene, let layer, let camera)? = needed.binding else { return nil }
            self.scene = scene
            self.layer = layer
            self.camera = camera
            frameOffset = needed.frameOffset
        }
        var isShot: Bool { scene == nil && layer == nil && camera == nil && frameOffset == 0 }
    }

    /// The shot, changed to the scene, layer, camera and frame of one source.
    public static func request(for needed: CompositeRequirement, base: FrameFilmRequest) throws -> FrameFilmRequest {
        guard case .render(let scene, let layer, let camera)? = needed.binding else { return base }
        var request = try base.reading(scene: scene, layer: layer, camera: camera)
        if needed.frameOffset != 0 {
            request.tick = base.tick(offset: needed.frameOffset)
            request.packet = nil
        }
        request.needs = needed.passes.subtracting(["Combined"])
        request.masks = needed.masks
        return request
    }

    /// The whole picture in the middle, with nothing around it.
    static func fitted(_ film: LinearFilm, width: Int, height: Int) throws -> LinearFilm {
        guard film.width != width || film.height != height else { return film }
        let source = try CompositePlanes(film, .init("Picture")).tile(.init(x: 0, y: 0, width: film.width, height: film.height)).pixels
        let scale = max(Double(film.width) / Double(width), Double(film.height) / Double(height))
        // Colors are premultiplied and linear, so averages are right and edges stay clean.
        let place: @Sendable (Int, Int) -> SIMD4<Float>
        if scale > 1 {
            let samples = min(128, max(2, Int(scale.rounded(.up)) * 2))
            @Sendable func place1(_ i: Int, _ sample: Int, _ size: Int, _ full: Int) -> Int {
                Int(((Double(i) + (Double(sample) + 0.5) / Double(samples) - Double(size) / 2) * scale + Double(full) / 2).rounded(.down))
            }
            let columns = (0..<width).map { x in (0..<samples).map { place1(x, $0, width, film.width) }.filter { $0 >= 0 && $0 < film.width } }
            let rows = (0..<height).map { y in (0..<samples).map { place1(y, $0, height, film.height) }.filter { $0 >= 0 && $0 < film.height } }
            place = { x, y in
                var sum = SIMD4<Float>.zero
                for row in rows[y] { for column in columns[x] { sum += source[row * film.width + column] } }
                return sum / Float(samples * samples)
            }
        } else {
            // Enlarging blends the nearest four pixels.
            func blend(_ size: Int, _ full: Int) -> [(first: Int, second: Int, part: Float)?] {
                (0..<size).map { i in
                    let at = (Double(i) + 0.5 - Double(size) / 2) * scale + Double(full) / 2
                    guard at > 0, at < Double(full) else { return nil }
                    let low = (at - 0.5).rounded(.down)
                    return (max(0, Int(low)), min(full - 1, Int(low) + 1), Float(at - 0.5 - low))
                }
            }
            let columns = blend(width, film.width), rows = blend(height, film.height)
            place = { x, y in
                guard let c = columns[x], let r = rows[y] else { return .zero }
                func across(_ row: Int) -> SIMD4<Float> {
                    let a = source[row * film.width + c.first]
                    return a + (source[row * film.width + c.second] - a) * c.part
                }
                let top = across(r.first)
                return top + (across(r.second) - top) * r.part
            }
        }
        var pixels = [SIMD4<Float>](repeating: .zero, count: width * height)
        pixels.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: height) { y in for x in 0..<width { out[y * width + x] = place(x, y) } }
        }
        return CompositeIO.film(width: width, height: height, pixels: pixels)
    }
}
