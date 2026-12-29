import Foundation

typealias V = SIMD3<Double>
let origin = V(0, 1.72 - 0.14 * 1.72, 0)
func ease(_ lo: Double, _ hi: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - lo) / (hi - lo)))
    return t * t * (3 - 2 * t)
}
func bell(_ x: Double) -> Double { exp(-x * x) }
