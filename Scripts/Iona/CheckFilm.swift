// Native CPU controls for the optional local portrait library integration.
// Invoke against testable Debug frameworks, see README.md.
import Foundation
import PolyCore
@testable import PolyMetal

let width = 96, height = 96
let gray = [SIMD4<Float>](repeating: [0.18, 0.18, 0.18, 1], count: width * height)
func view(_ samples: [SIMD4<Float>], stops: Double = 0) throws -> [UInt8] {
    try PortraitFilm.agx(samples, width: width, height: height, stops: stops, cancelled: { false })
}

func rmse(_ pixels: [SIMD4<Float>]) -> Float {
    sqrt(pixels.reduce(Float.zero) { $0 + ($1.x - 0.18) * ($1.x - 0.18) } / Float(pixels.count))
}

func check() throws {
    try PortraitFilm.requireRuntime()
    let mid = try view(gray), high = try view(gray, stops: 1)
    // Blender 5.3 AgX neutral patch. Tolerate one code of rounding error.
    precondition(abs(Int(mid[0]) - 118) <= 1 && abs(Int(high[0]) - 154) <= 1)
    precondition(mid[0] == mid[1] && mid[1] == mid[2] && mid[3] == 255)

    var noise = gray, seed: UInt32 = 10
    for i in noise.indices {
        seed = 1664525 &* seed &+ 1013904223
        let v = 0.18 + (Float(seed >> 16) / 65536 - 0.5) * 0.3
        noise[i] = [v, v, v, 1]
    }
    let raw = FilmHalf(color: noise, albedo: gray,
                       normal: .init(repeating: [0, 0, 1, 0], count: noise.count), depth: [])
    let clean = try PortraitFilm.denoised(raw, raw, share: 0.5, width: width, height: height, cancelled: { false })
    precondition(rmse(clean) < rmse(noise) * 0.4 && clean.allSatisfy { $0.w == 1 })
    // Replaying a fixed noisy buffer isolates the library calls from
    // hardware traversal and the renderer's floating-point reductions.
    let replay = try PortraitFilm.denoised(raw, raw, share: 0.5, width: width, height: height, cancelled: { false })
    let firstDisplay = try view(clean), secondDisplay = try view(replay)
    precondition(firstDisplay == secondDisplay)
    var bad = gray
    bad[41].x = .nan
    precondition((try? view(bad)) == nil)
    bad[41] = .zero
    precondition((try? view(bad)) == nil)
    precondition((try? PortraitFilm.agx(gray, width: width, height: height, stops: 0, cancelled: { true })) == nil)
    print("PASS AgX", mid[0], high[0], "OIDN RMSE", rmse(noise), rmse(clean), "invalid inputs and cancellation")
}

do {
    try check()
} catch {
    print("Portrait controls failed:", error)
    exit(1)
}
