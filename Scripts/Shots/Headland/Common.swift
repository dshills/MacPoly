// Saltwind • an original coastal tracking shot, in meters and seconds.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import simd

typealias V = SIMD3<Double>
let pi = Double.pi
let tau = pi * 2
let fps = 24
let end = 191
func sat(_ x: Double) -> Double { max(0, min(1, x)) }
func ease(_ x: Double) -> Double {
    let u = sat(x)
    return u * u * (3 - 2 * u)
}
func blend(_ a: V, _ b: V, _ t: Double) -> V { a + (b - a) * t }
var seed: UInt64 = 19746
func rand() -> Double {
    seed = 6_364_136_223_846_793_005 &* seed &+ 1_442_695_040_888_963_407
    return Double(seed >> 32) / 4_294_967_296
}
func file(_ s: String) -> URL {
    URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(s)
}
func gust(_ t: Double) -> Double {
    0.48 + 0.24 * sin(2.15 * t - 1.6) + 0.17 * sin(3.4 * t + 1.8) + 0.10 * sin(5.3 * t)
}
