// Run with swift Scripts/Distributed/SamplerVectors.swift. No project, SDK for a
// GPU or external package is needed. Keep the reference independent of PolyMetal.
import Foundation

private let seed: UInt32 = 0x9e37_79b9

private func pcg(_ value: UInt32) -> UInt32 {
    let state = value &* 747_796_405 &+ 2_891_336_453
    let word = ((state >> ((state >> 28) + 4)) ^ state) &* 277_803_737
    return word ^ (word >> 22)
}

private func jitter(_ x: UInt32, _ y: UInt32, _ sample: UInt32) -> SIMD2<Float> {
    let hash = pcg(x &* 1_973 &+ y &* 9_277 &+ seed &* 26_699 &+ 911)
    let shift = SIMD2(Float(hash & 0xffff), Float(hash >> 16)) / 65_536
    let step = SIMD2<Float>(0.7548776662466927, 0.5698402909980532)
    let point = shift + Float(sample + 1) * step
    return point - point.rounded(.down)
}

private func state(_ x: UInt32, _ y: UInt32, _ sample: UInt32) -> UInt32 {
    pcg(x &+ y &* 4_099 &+ sample &* 104_729 &+ seed &* 65_537 &+ 17)
}

// Inputs and expected binary32 values were computed independently with integer
// arithmetic and explicit rounding after each multiply and add. Last column holds
// the low 24 bits of successive PCG outputs, before division by 2^24.
private typealias Vector = (pixelAndSample: SIMD3<UInt32>, jitter: SIMD2<Float>, state: UInt32, draws: SIMD3<UInt32>)
private let vectors: [Vector] = [
    (.init(0, 0, 0), .init(0.20550024509429932, 0.049805521965026855), 0x9a46e4e2, .init(11459771, 4618884, 2355313)),
    (.init(2, 1, 0), .init(0.9225565195083618, 0.7330025434494019), 0x5d43e05a, .init(14547618, 910006, 10522362)),
    (.init(37, 9, 15), .init(0.38489723205566406, 0.3689250946044922), 0xfc21c8fa, .init(3199308, 15010438, 12841180)),
    (.init(37, 9, 16), .init(0.13977527618408203, 0.9387655258178711), 0x0b0e2a1d, .init(13046281, 4144354, 10367264)),
    (.init(327, 211, 63), .init(0.14263153076171875, 0.18312835693359375), 0xe4f22cc3, .init(1867571, 207720, 13702142)),
    (.init(3839, 2159, 4095), .init(0.009765625, 0.56884765625), 0x35c46bca, .init(9081006, 15245591, 10617929))
]

for test in vectors {
    let p = test.pixelAndSample
    let r2 = jitter(p.x, p.y, p.z)
    var rng = state(p.x, p.y, p.z)
    precondition(r2 == test.jitter && rng == test.state, "Address mismatch at \(p)")
    print("\(p.x),\(p.y) sample \(p.z) jitter \(r2.x),\(r2.y) state \(String(rng, radix: 16))")
    for dimension in 0..<3 {
        rng = pcg(rng)
        let draw = Float(rng & 0xff_ffff) / 16_777_216
        precondition(draw == Float(test.draws[dimension]) / 16_777_216, "Bad draw \(dimension) at \(p)")
    }
}

// White point light of intensity 4 at distance 2, camera and lamp on the normal,
// gray dielectric of base color 0.5. A diffuse-only implementation fails this.
private func onAxisDirect(_ intensity: Float, distance: Float) -> Float {
    let alpha: Float = 0.5 * 0.5
    let f0: Float = (1.5 - 1) / (1.5 + 1)
    let fresnel = f0 * f0
    let distribution = 1 / (Float.pi * alpha * alpha)
    let diffuse = 0.5 * (1 - fresnel) / Float.pi
    return (diffuse + distribution * fresnel / 4) * intensity / max(distance * distance, 1e-4)
}
precondition(abs(onAxisDirect(4, distance: 2) - 0.20371832715762606) <= 1e-7)
precondition(abs(onAxisDirect(4, distance: 4) - 0.050929581789406515) <= 1e-7)

// Exercise the first unequal final block and uninterrupted sample addressing.
for samples in [1, 15, 16, 17, 33, 64, 4095, 4096] {
    var total = 0
    var combined: Float = 0
    while total < samples {
        let n = min(16, samples - total)
        var mean: Float = 0
        for local in 0..<n {
            let absolute = Float(total + local)
            mean += (absolute - mean) / Float(local + 1)
        }
        combined += (mean - combined) * (Float(n) / Float(total + n))
        total += n
    }
    precondition(abs(combined - Float(samples - 1) / 2) <= 0.00025)
}
print("Passed \(vectors.count) sampler vectors, 2 direct light probes and 8 block reductions.")
