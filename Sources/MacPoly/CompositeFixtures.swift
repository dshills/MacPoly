#if DEBUG || canImport(XCTest)
import Foundation
import PolyCore
import PolyMetal
import simd

/// Balls on a floor under an evening sky, worked out without a renderer. Tests and pictures of the interface composite these.
final class FixtureFilms: FrameFilmSource, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [FrameFilmRequest] = []
    var requests: [FrameFilmRequest] { lock.withLock { asked } }
    /// Fails like a render that this engine cannot make.
    var refusal: String?

    private struct Ball { let center: SIMD3<Float>, radius: Float, color: SIMD3<Float>, glow: Float }
    private static let balls = [
        Ball(center: [0, 1, 5], radius: 1, color: [0.85, 0.16, 0.10], glow: 0), Ball(center: [-2.3, 0.7, 7.5], radius: 0.7, color: [0.10, 0.42, 0.75], glow: 0),
        Ball(center: [2.4, 1.3, 9.5], radius: 1.3, color: [0.92, 0.66, 0.18], glow: 0), Ball(center: [1.25, 0.28, 3.8], radius: 0.28, color: [1, 0.86, 0.6], glow: 7),
        Ball(center: [-5, 1.6, 18], radius: 1.6, color: [0.25, 0.55, 0.32], glow: 0)
    ]

    func film(_ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm {
        lock.withLock { asked.append(request) }
        if let refusal { throw CompositeError(refusal) }
        let width = request.width, height = request.height
        var film = LinearFilm(width: width, height: height)
        let meshes = request.snapshot.objectOrder.filter { request.snapshot.objects[$0]?.kind.meshData != nil }
        /// Balls stand for the objects of the scene, in order.
        func isIn(_ mask: CompositeMaskRequest, _ ball: Int?) -> Float {
            guard let ball, !meshes.isEmpty else { return 0 }
            let object = meshes[ball % meshes.count]
            let ids = [object.rawValue] + (request.snapshot.objects[object]?.kind.meshData?.materialSlots.compactMap { $0?.rawValue } ?? [])
            return ids.contains { id in mask.objects.contains { $0.rawValue == id } || mask.materials.contains { $0.rawValue == id } } ? 1 : 0
        }
        var planes = (0..<9).map { _ in [Float](repeating: 0, count: width * height) }
        var hits = [Int?](repeating: nil, count: width * height)
        let scale = 0.62 / Float(min(width, height)) * 2, light = simd_normalize(SIMD3<Float>(-0.5, 0.7, -0.45))
        for y in 0..<height {
            if cancelled() { throw CancellationError() }
            for x in 0..<width {
                let ray = simd_normalize(SIMD3<Float>((Float(x) + 0.5 - Float(width) / 2) * scale, (Float(height) / 2 - Float(y) - 0.5) * scale - 0.08, 1))
                let eye = SIMD3<Float>(0, 1.5, -1)
                func hit(_ from: SIMD3<Float>, _ ray: SIMD3<Float>) -> (Float, Int)? {
                    var best: (Float, Int)?
                    for (i, ball) in Self.balls.enumerated() {
                        let to = ball.center - from, along = simd_dot(to, ray), gap = simd_length_squared(to) - along * along
                        guard along > 0, gap < ball.radius * ball.radius else { continue }
                        let distance = along - (ball.radius * ball.radius - gap).squareRoot()
                        if distance > 0.001, distance < best?.0 ?? .infinity { best = (distance, i) }
                    }
                    return best
                }
                let sky = SIMD3<Float>(0.08, 0.14, 0.32) + SIMD3<Float>(0.95, 0.42, 0.16) * exp(-max(0, ray.y) * 7) * 0.7
                var color = sky, normal = SIMD3<Float>.zero, depth: Float = 0, surface = SIMD3<Float>.zero
                let i = y * width + x, ball = hit(eye, ray), floor = ray.y < -0.001 ? -eye.y / ray.y : .infinity
                if let ball, ball.0 < floor {
                    let point = eye + ray * ball.0
                    normal = simd_normalize(point - Self.balls[ball.1].center)
                    (depth, surface) = (ball.0 * ray.z, Self.balls[ball.1].color)
                    let shine = pow(max(0, simd_dot(simd_reflect(ray, normal), light)), 60) * 2.5
                    color = surface * (max(0, simd_dot(normal, light)) * 1.25 + 0.16 + 0.10 * normal.y) + SIMD3(repeating: shine) + surface * Self.balls[ball.1].glow
                    hits[i] = ball.1
                } else if floor < 60 {
                    let point = eye + ray * floor, dark = (Int(point.x.rounded(.down)) + Int(point.z.rounded(.down))) & 1 == 0
                    (normal, depth, surface) = ([0, 1, 0], floor * ray.z, SIMD3(repeating: dark ? 0.12 : 0.30))
                    color = surface * (hit(point + normal * 0.001, light) == nil ? 1.05 : 0.22)
                    color += (sky - color) * min(1, floor / 60)
                }
                for (plane, value) in [color.x, color.y, color.z, depth, normal.x, normal.y, normal.z, surface.x, surface.y].enumerated() { planes[plane][i] = value }
            }
        }
        for (name, plane) in zip(["Combined.R", "Combined.G", "Combined.B", "Depth.Z", "Normal.X", "Normal.Y", "Normal.Z", "Albedo.R", "Albedo.G"], planes) {
            film.channels["ViewLayer.\(name)"] = .float(plane)
        }
        film.channels["ViewLayer.Combined.A"] = .float([Float](repeating: 1, count: width * height))
        film.channels["ViewLayer.Albedo.B"] = .float(planes[8])
        for name in ["Vector.X", "Vector.Y", "Vector.Z", "Vector.W"] { film.channels["ViewLayer.\(name)"] = .float([Float](repeating: 0, count: width * height)) }
        for mask in request.masks { film.channels["ViewLayer.\(mask.pass).X"] = .float(hits.map { isIn(mask, $0) }) }
        return film
    }
}
#endif
