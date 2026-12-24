import Foundation

/// Brush tips made here from noise. White paints fully, black not at all.
public enum PaintTip: String, CaseIterable, Sendable, Identifiable {
    case round, square, chalk, bristle, sponge, speckle, splatter, scratches

    public var id: String { rawValue }
    public var displayName: String { rawValue.capitalized }
    public static let side = 256

    /// Turning along the stroke suits tips with a direction.
    public var followsStroke: Bool { self == .bristle || self == .scratches }
    /// How hard the round falloff around the tip starts out.
    public var hardness: Double { self == .round ? 0.5 : self == .square ? 1 : 0.85 }

    private static let made: [PaintTip: PaintPicture] = Dictionary(uniqueKeysWithValues: PaintTip.allCases.compactMap { tip in
        tip == .round ? nil : (tip, tip.draw())
    })
    /// Nil for the round tip, which needs no picture.
    public var picture: PaintPicture? { Self.made[self] }

    private static func hash(_ x: Int, _ y: Int, _ seed: UInt32) -> Double {
        var h = UInt32(truncatingIfNeeded: x) &* 0x8DA6_B343 ^ UInt32(truncatingIfNeeded: y) &* 0xD816_3841 ^ seed &* 0xCB1A_B31F
        h ^= h >> 16; h = h &* 0x85EB_CA6B; h ^= h >> 13; h = h &* 0xC2B2_AE35; h ^= h >> 16
        return Double(h) / Double(UInt32.max)
    }
    private static func noise(_ x: Double, _ y: Double, _ seed: UInt32) -> Double {
        let i = Int(floor(x)), j = Int(floor(y))
        func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }
        let u = ease(x - floor(x)), v = ease(y - floor(y))
        let a = hash(i, j, seed), b = hash(i + 1, j, seed), c = hash(i, j + 1, seed), d = hash(i + 1, j + 1, seed)
        return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v
    }
    private static func step(_ a: Double, _ b: Double, _ x: Double) -> Double {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * (3 - 2 * t)
    }

    private func draw() -> PaintPicture {
        let n = Self.side
        var bytes = [UInt8](repeating: 255, count: n * n * 4)
        // Drops: center, radius.
        let drops: [(x: Double, y: Double, r: Double)] = (0..<70).map { i in
            let r = sqrt(Self.hash(i, 1, 7)) * 0.92, a = Self.hash(i, 2, 7) * 2 * .pi
            return (r * cos(a), r * sin(a), 0.012 + 0.12 * pow(Self.hash(i, 3, 7), 3) * (1.2 - r))
        }
        // Short lines, mostly along the stroke: center, angle, half length.
        let lines: [(x: Double, y: Double, a: Double, l: Double)] = (0..<46).map { i in
            (Self.hash(i, 1, 9) * 1.8 - 0.9, Self.hash(i, 2, 9) * 1.8 - 0.9, (Self.hash(i, 3, 9) - 0.5) * 0.5, 0.08 + 0.5 * Self.hash(i, 4, 9))
        }
        for row in 0..<n {
            for column in 0..<n {
                let x = (Double(column) + 0.5) / Double(n) * 2 - 1, y = (Double(row) + 0.5) / Double(n) * 2 - 1
                let r = (x * x + y * y).squareRoot()
                var v: Double
                switch self {
                case .round: v = 1
                case .square: v = 1 - Self.step(0.9, 0.98, max(abs(x), abs(y)))
                case .chalk:
                    let grain = 0.55 * Self.noise(x * 22, y * 22, 1) + 0.45 * Self.noise(x * 55, y * 55, 2)
                    v = Self.step(0.38, 0.62, grain + 0.18 * (1 - r)) * (1 - Self.step(0.8, 1, r + 0.12 * Self.noise(x * 9, y * 9, 3)))
                case .bristle:
                    // Streaks run along the stroke, which is the X direction.
                    let streak = 0.7 * Self.noise(4 + x * 0.6, y * 30, 4) + 0.3 * Self.noise(x * 3, y * 70, 5)
                    v = Self.step(0.32, 0.62, streak) * (1 - Self.step(0.82, 1, r + 0.1 * Self.noise(0, y * 16, 6)))
                case .sponge:
                    let holes = 0.6 * Self.noise(x * 7, y * 7, 8) + 0.4 * Self.noise(x * 16, y * 16, 10)
                    v = Self.step(0.4, 0.56, holes) * (1 - Self.step(0.72, 0.98, r + 0.2 * Self.noise(x * 5, y * 5, 11)))
                case .speckle:
                    let cell = 11.0, i = Int(floor(x * cell)), j = Int(floor(y * cell))
                    v = 0
                    for dj in -1...1 { for di in -1...1 {
                        let cx = (Double(i + di) + Self.hash(i + di, j + dj, 12)) / cell, cy = (Double(j + dj) + Self.hash(i + di, j + dj, 13)) / cell
                        let size = 0.05 * Self.hash(i + di, j + dj, 14)
                        if (cx * cx + cy * cy).squareRoot() < 0.94 - size { v = max(v, 1 - Self.step(size * 0.6, size + 0.008, hypot(x - cx, y - cy))) }
                    } }
                case .splatter:
                    v = 1 - Self.step(0.2, 0.3, r + 0.16 * Self.noise(x * 8, y * 8, 15))
                    for d in drops { v = max(v, 1 - Self.step(d.r * 0.75, d.r + 0.008, hypot(x - d.x, y - d.y))) }
                case .scratches:
                    v = 0
                    for l in lines {
                        let dx = x - l.x, dy = y - l.y, along = dx * cos(l.a) + dy * sin(l.a), away = abs(dy * cos(l.a) - dx * sin(l.a))
                        v = max(v, (1 - Self.step(l.l * 0.6, l.l, abs(along))) * (1 - Self.step(0.005, 0.016, away)))
                    }
                    v *= 1 - Self.step(0.85, 1, r)
                }
                let i = (row * n + column) * 4, value = UInt8(min(1, max(0, v)) * 255 + 0.5)
                (bytes[i], bytes[i + 1], bytes[i + 2]) = (value, value, value)
            }
        }
        return PaintPicture(name: displayName, width: n, height: n, rgba: bytes)!
    }
}
