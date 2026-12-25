import Foundation
import simd

/// Light scattered once by air, haze and ozone around the Earth, plus an estimate of the light scattered again.
/// Values are linear sRGB. The brightness of the day is evened out, so a low sun gives a glowing sky and not a dark one.
public struct ScatteredSky: Sendable {
    private static let ground = 6_360_000.0, top = 6_420_000.0
    private static let rayleigh = SIMD3(5.802e-6, 13.558e-6, 33.1e-6), ozone = SIMD3(0.650e-6, 1.881e-6, 0.085e-6)
    private static let rows = 64, columns = 48

    public let toSun: SIMD3<Double>
    /// Color and strength of direct sunlight. White light of 1 stands for a high sun in clear air.
    public let sunlight: SIMD3<Double>
    private let mie: Double
    private let table: [SIMD3<Float>]
    private let flatSun: SIMD3<Double>
    private let night: Double
    private let moonlight: SIMD3<Double>

    public init(_ sky: SunSky) {
        self.init(toSun: sky.directionToSun, haze: sky.haze, night: sky.nightAmount, moonlight: sky.moonlight)
    }

    public init(toSun: SIMD3<Double>, haze: Double, night: Double = 0, moonlight: SIMD3<Double> = .zero) {
        self.toSun = toSun
        self.night = night
        self.moonlight = moonlight
        mie = Self.mie(haze)
        let flat = SIMD3(toSun.x, 0, toSun.z)
        flatSun = simd_length(flat) > 1e-9 ? simd_normalize(flat) : SIMD3(0, 0, -1)

        // Evens out the day: keeps part of the real change in brightness only.
        let level = Self.level(height: toSun.y)
        sunlight = Self.sunlight(toSun: toSun, haze: haze)

        var cells = [SIMD3<Float>](repeating: .zero, count: Self.rows * Self.columns)
        let mie = mie, sunHeight = toSun.y, sunFlat = (max(0, 1 - toSun.y * toSun.y)).squareRoot()
        cells.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: Self.rows) { row in
                // More rows near the horizon, where the colors change fastest.
                let place = Double(row) / Double(Self.rows - 1), y = place * place
                for column in 0..<Self.columns {
                    let turn = Double(column) / Double(Self.columns - 1) * .pi
                    let cosine = y * sunHeight + (max(0, 1 - y * y)).squareRoot() * sunFlat * cos(turn)
                    out[row * Self.columns + column] = SIMD3<Float>(Self.scatter(up: y, cosine: cosine, sunHeight: sunHeight, mie: mie) * level * 15)
                }
            }
        }
        table = cells
    }

    /// Direct sunlight alone, which is quick to work out.
    public static func sunlight(toSun: SIMD3<Double>, haze: Double) -> SIMD3<Double> {
        guard toSun.y > -0.0145 else { return .zero }
        let direct = transmittance(from: ground + 2, along: toSun.y, mie: mie(haze)), noon = transmittance(from: ground + 2, along: 1, mie: 4e-6)
        return direct / noon.max() * level(height: toSun.y) * disc(toSun.y)
    }

    private static func mie(_ haze: Double) -> Double { 2e-6 + 42e-6 * haze * haze }

    /// Color of the sky, or of the ground below the horizon, without the disc of the sun.
    public func color(_ direction: SIMD3<Double>) -> SIMD3<Double> {
        guard direction.y < 0 else { return sky(direction) }
        // The ground takes the light of the sky just above the horizon, so there is no seam.
        let near = sky(SIMD3(direction.x, 0, direction.z)), fade = min(1, -direction.y * 7)
        let lit = (sky(SIMD3(0, 1, 0)) * 0.9 + (sunlight * max(0, toSun.y) + moonlight * max(0, -toSun.y)) * 0.75) * SIMD3(0.30, 0.27, 0.23)
        return near + (lit - near) * (fade * fade * (3 - 2 * fade))
    }

    /// Color with the disc of the sun, for the picture behind the scene.
    public func colorWithSun(_ direction: SIMD3<Double>, discDegrees: Double = 0.8) -> SIMD3<Double> {
        let base = color(direction)
        guard direction.y > -0.01 else { return base }
        let angle = acos(min(1, max(-1, simd_dot(direction, toSun)))) * 180 / .pi
        let edge = min(1, max(0, (discDegrees - angle) / 0.35 + 0.5))
        return base + sunlight * (22 * edge)
    }

    private func sky(_ direction: SIMD3<Double>) -> SIMD3<Double> {
        let y = min(1, max(0, direction.y))
        let flat = SIMD3(direction.x, 0, direction.z), length = simd_length(flat)
        let cosine = length > 1e-9 ? min(1, max(-1, simd_dot(flat / length, flatSun))) : 1
        let r = y.squareRoot() * Double(Self.rows - 1), c = acos(cosine) / .pi * Double(Self.columns - 1)
        let r0 = min(Int(r), Self.rows - 2), c0 = min(Int(c), Self.columns - 2)
        let fr = Float(r - Double(r0)), fc = Float(c - Double(c0))
        func cell(_ row: Int, _ column: Int) -> SIMD3<Float> { table[row * Self.columns + column] }
        let low = simd_mix(cell(r0, c0), cell(r0, c0 + 1), SIMD3(repeating: fc)), high = simd_mix(cell(r0 + 1, c0), cell(r0 + 1, c0 + 1), SIMD3(repeating: fc))
        // Starlight, so that night is never pure black.
        let dark = SIMD3<Double>(simd_mix(low, high, SIMD3(repeating: fr))) + SIMD3(0.003, 0.005, 0.012)
        return night > 0 ? dark + nightBlue(direction, up: y) * night : dark
    }

    /// Moonlit air: deep blue overhead, paler toward the horizon and around the moon.
    private func nightBlue(_ direction: SIMD3<Double>, up: Double) -> SIMD3<Double> {
        let high = SIMD3(0.004, 0.010, 0.032), low = SIMD3(0.024, 0.040, 0.082), air = pow(1 - up, 3)
        let near = pow(max(0, -simd_dot(direction, toSun)), 10)
        return (high + (low - high) * air) * (1 + 1.1 * near)
    }

    /// The disc sinks below the horizon over about half a degree.
    private static func disc(_ height: Double) -> Double { min(1, max(0, (height + 0.0145) / 0.012)) }

    /// 1 for a high sun, rising a little as it sets and falling again through dusk into night.
    private static func level(height: Double) -> Double {
        let day = 1 + 0.9 * exp(-max(0, height) * 6)
        return height >= 0 ? day : day * exp(height * 5) * (1 + min(8, -height * 40))
    }

    private static func distance(_ radius: Double, _ cosine: Double, to shell: Double) -> Double {
        let inside = radius * radius * (cosine * cosine - 1) + shell * shell
        return inside < 0 ? -1 : -radius * cosine + inside.squareRoot()
    }

    private static func densities(_ height: Double) -> SIMD3<Double> {
        SIMD3(exp(-height / 8000), exp(-height / 1200), max(0, 1 - abs(height - 25_000) / 15_000))
    }

    private static func extinction(_ depth: SIMD3<Double>, mie: Double) -> SIMD3<Double> {
        let total = rayleigh * depth.x + SIMD3(repeating: mie * 1.11 * depth.y) + ozone * depth.z
        return SIMD3(exp(-total.x), exp(-total.y), exp(-total.z))
    }

    /// Light left after crossing the air from `radius` toward a direction with this cosine to straight up.
    private static func transmittance(from radius: Double, along cosine: Double, mie: Double) -> SIMD3<Double> {
        // Rays that dip a little below the horizon still pass over the edge of the Earth. Deeper ones do not.
        let lowest = radius * (max(0, 1 - cosine * cosine)).squareRoot()
        var shadow = 1.0
        if cosine < 0, lowest < ground { shadow = max(0, 1 - (ground - lowest) / 9000); if shadow == 0 { return .zero } }
        let length = distance(radius, cosine, to: top), steps = 12
        guard length > 0 else { return SIMD3(1, 1, 1) }
        var depth = SIMD3<Double>.zero
        for i in 0..<steps {
            // Short steps where the air is dense.
            let a = pow(Double(i) / Double(steps), 2) * length, b = pow(Double(i + 1) / Double(steps), 2) * length, t = (a + b) / 2
            let height = max(0, (radius * radius + t * t + 2 * radius * t * cosine).squareRoot() - ground)
            depth += densities(height) * (b - a)
        }
        return extinction(depth, mie: mie) * shadow
    }

    private static func scatter(up: Double, cosine: Double, sunHeight: Double, mie: Double) -> SIMD3<Double> {
        let start = ground + 200, length = distance(start, up, to: top), steps = 24
        let rayleighPhase = 3 / (16 * Double.pi) * (1 + cosine * cosine)
        let g = 0.78, miePhase = 3 / (8 * Double.pi) * (1 - g * g) * (1 + cosine * cosine) / ((2 + g * g) * pow(1 + g * g - 2 * g * cosine, 1.5))
        var depth = SIMD3<Double>.zero, sum = SIMD3<Double>.zero
        let sunFlat = (max(0, 1 - sunHeight * sunHeight)).squareRoot(), flat = (max(0, 1 - up * up)).squareRoot()
        let turn = sunFlat * flat > 1e-9 ? (cosine - up * sunHeight) / (sunFlat * flat) : 0
        for i in 0..<steps {
            let a = pow(Double(i) / Double(steps), 2) * length, b = pow(Double(i + 1) / Double(steps), 2) * length, t = (a + b) / 2
            // The point in a frame with up along y and the view along x.
            let x = flat * t, y = start + up * t, radius = (x * x + y * y).squareRoot()
            let density = densities(max(0, radius - ground)), step = b - a
            let seen = extinction(depth + density * (step / 2), mie: mie)
            depth += density * step
            let sunUp = (x * sunFlat * turn + y * sunHeight) / radius
            let lit = transmittance(from: radius, along: sunUp, mie: mie)
            // Light that arrives after more than one turn comes from everywhere.
            // It is as warm as the sunlight that started it, and turns blue as the sun sinks away.
            let warm = SIMD3(lit.x.squareRoot(), lit.y.squareRoot(), lit.z.squareRoot())
            let again = SIMD3(0.034, 0.036, 0.040) * (warm * 0.75 + SIMD3(0.13, 0.16, 0.24)) * exp(min(0, sunUp) * 14)
            let air = rayleigh * density.x, dust = SIMD3(repeating: mie * density.y)
            let once = lit * (air * rayleighPhase + dust * miePhase), more = again * (air + dust) * 0.55
            sum += seen * (once + more) * step
        }
        return sum
    }
}
