import Foundation
import simd

/// The glow around bright areas of a finished picture, with the threshold, strength and reach of the scene's look.
///
/// It measures everything by the height of the picture, so a small and a large render of a scene look the same. The live view uses the same
/// steps on the graphics processor. Large pictures arrive in rows and only leave a small picture of their bright areas behind.
public struct SceneGlow: Sendable, Equatable {
    /// How wide the glow without extra reach is, as a part of the picture's height. The live view of 1,080 rows shows it this wide.
    /// That is a round of step 1 at half the size, with the little softness of making the picture smaller and larger again.
    public static let narrow: Float = 6.8336 / 1080
    /// How wide one round of blur with step 1 is, in pixels of the blurred picture.
    public static let round: Float = 3.38

    public let threshold, intensity, spread, exposure: Float

    /// Nil when the scene has no glow.
    public init?(_ look: PostProcessSettings, exposureStops: Double) {
        guard look.bloomEnabled, look.bloomIntensity > 1e-4 else { return nil }
        threshold = max(Float(look.bloomThreshold), 0.05)
        intensity = Float(look.bloomIntensity)
        spread = Float(look.bloomSpread)
        exposure = Float(exp2(exposureStops))
    }

    /// How far the rounds of blur reach, for a blurred picture that is `scale` times smaller than the full one.
    public static func steps(spread: Float, height: Int, scale: Float) -> [Float] {
        let full = max(spread / 2, narrow) * Float(height) / scale
        // Making the picture smaller and larger again softens it too.
        let wanted = max(full * full - (scale > 1 ? 0.25 : 0), 0.01).squareRoot()
        // A round of a smaller step loses less at its ends, so it is a little wider for its step.
        guard wanted > round * 1.001 else {
            let step = wanted / (3.594 - 0.214 * pow(wanted / round, 4))
            return [abs(step - 1) < 0.002 ? 1 : step]
        }
        // Wider ones double the step, which smooths far without more samples, and stop where the glow has the width that was asked for.
        var steps: [Float] = [1], next: Float = 2, sum: Float = 1
        while round * sum.squareRoot() < wanted, steps.count < 9 {
            steps.append(next)
            sum += next * next
            next *= 2
        }
        // The first rounds stay at 1, so that no pixel is skipped, and the wider ones make up for it. Together they are as wide as was asked for.
        let whole = (wanted / round) * (wanted / round)
        var held = 0
        while true {
            let rest = steps[held...].reduce(Float(0)) { $0 + $1 * $1 }, fit = (max(whole - Float(held), 0) / rest).squareRoot()
            let small = steps.count { $0 * fit < 1 }
            guard small > held, small < steps.count else { return steps.enumerated().map { $0.offset < held ? 1 : $0.element * fit } }
            held = small
        }
    }

    /// The longest side of a picture whose glow is worked out at full size.
    static let small = 1024

    /// How large the glow of a live view or a Quick picture is worked out.
    public static func viewSize(width: Int, height: Int) -> (width: Int, height: Int) {
        max(width, height) > small ? (max(width / 2, 1), max(height / 2, 1)) : (width, height)
    }

    /// Half the size, or less where that would still be large. In a small picture the narrow glow is thinner than two pixels, so it stays whole.
    static func factor(width: Int, height: Int) -> Int {
        guard max(width, height) > small else { return 1 }
        var factor = 2
        while max(width, height) / factor > 2048 { factor *= 2 }
        return factor
    }

    /// How many pixels away light can still add glow. Nothing beyond it changes a pixel, not even in the last bit.
    public func reach(width: Int, height: Int) -> Int {
        let factor = Self.factor(width: width, height: height)
        let rounds = Self.steps(spread: spread, height: height, scale: Float(factor)).reduce(Float(2)) { $0 + 8 * max($1, 1) + 2 }
        return Int(rounds.rounded(.up)) * factor
    }

    /// The bright part of a pixel, with the exposure of the scene.
    func bright(_ mean: SIMD3<Float>) -> SIMD3<Float> {
        let light = simd_max(mean, .zero) * exposure
        let luma = simd_dot(light, SIMD3(0.2126, 0.7152, 0.0722)), knee = threshold * 0.35
        var soft = min(max(luma - threshold + knee, 0), 2 * knee)
        soft = soft * soft / max(4 * knee, 1e-4)
        return simd_min(light * max(max(soft, luma - threshold) / max(luma, 1e-4), 0), SIMD3(repeating: 16))
    }

    /// Adds the glow to a whole picture.
    public func add(to pixels: inout [SIMD4<Float>], width: Int, height: Int) {
        guard width > 0, height > 0, pixels.count == width * height else { return }
        var gatherer = GlowGatherer(self, width: width, height: height)
        gatherer.append(pixels)
        gatherer.finish().add(to: &pixels, from: 0)
    }
}

/// Collects the bright areas of a picture whose rows arrive from top to bottom.
public struct GlowGatherer: Sendable {
    private let glow: SceneGlow
    private let width, height, factor, small, rows: Int
    private var sums: [SIMD3<Float>]
    /// Pixels that have arrived.
    private var count = 0

    public init(_ glow: SceneGlow, width: Int, height: Int) {
        self.glow = glow
        self.width = width
        self.height = height
        factor = SceneGlow.factor(width: width, height: height)
        small = max(width / factor, 1)
        rows = max(height / factor, 1)
        sums = .init(repeating: .zero, count: small * rows)
    }

    /// Takes whole rows.
    public mutating func append(_ pixels: [SIMD4<Float>]) {
        let top = count / width, added = pixels.count / width
        count += pixels.count
        let (width, factor, small, rows) = (width, factor, small, rows)
        // Every worker adds to small rows of its own.
        let first = top / factor, last = min((top + added - 1) / factor, rows - 1)
        guard added > 0, first <= last else { return }
        sums.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let output = buffer.baseAddress!
            pixels.withUnsafeBufferPointer { source in
                nonisolated(unsafe) let input = source.baseAddress!
                DispatchQueue.concurrentPerform(iterations: last - first + 1) { i in
                    let row = first + i
                    for y in max(row * factor, top)..<min((row + 1) * factor, top + added) {
                        for x in 0..<min(small * factor, width) {
                            let p = input[(y - top) * width + x], light = SIMD3(p.x, p.y, p.z)
                            // A pixel that is not a number must not spread.
                            if (light.x + light.y + light.z).isFinite { output[row * small + x / factor] += light }
                        }
                    }
                }
            }
        }
    }

    public func finish() -> GlowPicture {
        let area = Float(min(factor, width) * min(factor, height))
        var light = sums.map { glow.bright($0 / area) }
        if light.contains(where: { $0 != .zero }) {
            for step in SceneGlow.steps(spread: glow.spread, height: height, scale: Float(factor)) {
                light = Self.blurred(light, small, rows, step, down: false)
                light = Self.blurred(light, small, rows, step, down: true)
            }
        }
        return GlowPicture(light: light.map { $0 * (glow.intensity / max(glow.exposure, 1e-4)) }, small: small, rows: rows, factor: factor, width: width, height: height)
    }

    /// One direction of a round, as the live view does it: nine samples, each between two pixels, so that none is skipped.
    private static func blurred(_ light: [SIMD3<Float>], _ width: Int, _ height: Int, _ reach: Float, down: Bool) -> [SIMD3<Float>] {
        let reach = max(reach, 1e-3), apart = max(reach, 1), narrow = min(reach, 1)
        let fall = -0.5 / max(narrow * narrow * 12.917448, 0.05)
        var taps: [(away: Int, part: Float, weight: Float)] = [(0, 0, 1)], total: Float = 1
        for k in stride(from: 1, to: 8, by: 2) {
            let near = exp(Float(k * k) * fall), far = exp(Float((k + 1) * (k + 1)) * fall), weight = near + far
            let away = apart * (Float(k) + far / max(weight, 1e-20))
            for way in [away, -away] {
                let whole = way.rounded(.down)
                taps.append((Int(whole), way - whole, weight))
            }
            total += 2 * weight
        }
        let samples = taps, share = 1 / total
        return Array(unsafeUninitializedCapacity: light.count) { buffer, count in
            nonisolated(unsafe) let output = buffer.baseAddress!
            light.withUnsafeBufferPointer { source in
                nonisolated(unsafe) let input = source.baseAddress!
                DispatchQueue.concurrentPerform(iterations: height) { y in
                    for x in 0..<width {
                        var sum = SIMD3<Float>.zero
                        for tap in samples {
                            let a: SIMD3<Float>, b: SIMD3<Float>
                            if down {
                                a = input[min(max(y + tap.away, 0), height - 1) * width + x]
                                b = input[min(max(y + tap.away + 1, 0), height - 1) * width + x]
                            } else {
                                a = input[y * width + min(max(x + tap.away, 0), width - 1)]
                                b = input[y * width + min(max(x + tap.away + 1, 0), width - 1)]
                            }
                            sum += (a + (b - a) * tap.part) * tap.weight
                        }
                        (output + y * width + x).initialize(to: sum * share)
                    }
                }
            }
            count = light.count
        }
    }
}

/// The finished glow of a picture, much smaller than the picture itself.
public struct GlowPicture: Sendable {
    let light: [SIMD3<Float>]
    let small, rows, factor: Int
    public let width, height: Int

    /// Adds the glow to whole rows of the picture. How much of a pixel is covered stays as it is, since glow is light and covers nothing.
    public func add(to pixels: inout [SIMD4<Float>], from top: Int) {
        let count = pixels.count / width
        let (light, small, rows, width, size) = (light, small, rows, width, Float(factor))
        // By the size of one reduced pixel, since an odd row or column at the end is not in the small picture.
        func place(_ i: Int, _ part: Int) -> (Int, Int, Float) {
            let at = (Float(i) + 0.5) / size - 0.5, whole = at.rounded(.down)
            return (min(max(Int(whole), 0), part - 1), min(max(Int(whole) + 1, 0), part - 1), at - whole)
        }
        let columns = (0..<width).map { place($0, small) }, lines = (0..<count).map { place(top + $0, rows) }
        pixels.withUnsafeMutableBufferPointer { buffer in
            guard count > 0 else { return }
            nonisolated(unsafe) let output = buffer.baseAddress!
            light.withUnsafeBufferPointer { source in
                nonisolated(unsafe) let input = source.baseAddress!
                DispatchQueue.concurrentPerform(iterations: count) { y in
                    let (above, below, down) = lines[y]
                    for x in 0..<width {
                        let (left, right, across) = columns[x]
                        let a = simd_mix(input[above * small + left], input[above * small + right], SIMD3(repeating: across))
                        let b = simd_mix(input[below * small + left], input[below * small + right], SIMD3(repeating: across))
                        output[y * width + x] += SIMD4(simd_mix(a, b, SIMD3(repeating: down)), 0)
                    }
                }
            }
        }
    }

    /// Lets glow show beyond the edge of things in a see-through picture.
    ///
    /// `bytes` is the picture as usual, and `light` is all its light as it looks on black. Where nothing covers a pixel, the light itself decides
    /// how much of it shows. On black the picture then looks as it does with a black background, and on white nothing gets darker.
    public static func uncover(_ bytes: inout [UInt8], light: [UInt8]) {
        guard bytes.count == light.count else { return }
        for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] < 255 {
            let cover = Float(bytes[i + 3]) / 255, rest = 1 - cover
            let glow = SIMD3(Float(light[i]), Float(light[i + 1]), Float(light[i + 2])) / 255
            let alpha = cover + rest * glow.max()
            guard alpha > 0 else { continue }
            let color = (SIMD3(Float(bytes[i]), Float(bytes[i + 1]), Float(bytes[i + 2])) / 255 * cover + glow * rest) / alpha
            for c in 0..<3 { bytes[i + c] = UInt8(min(max(color[c] * 255, 0), 255).rounded()) }
            bytes[i + 3] = UInt8(min(alpha * 255, 255).rounded())
        }
    }
}
