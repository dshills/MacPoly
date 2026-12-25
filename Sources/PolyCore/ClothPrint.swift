import Foundation
import simd

/// Pictures printed on gathered cloth. Each one holds two bands, the upper for the long first layer and the lower for the others. A band is twice as wide as a layer of cloth is long, fits together at its sides and has white ground, which a material tints.
public enum ClothPrint: String, Sendable, CaseIterable, Codable, Identifiable {
    case none, cardSuits, trim, dots, stripes, checks

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .none: "Plain"
        case .cardSuits: "Card Suits"
        case .trim: "Gold Trim"
        case .dots: "Dots"
        case .stripes: "Stripes"
        case .checks: "Checks"
        }
    }
    var name: String { "\(title) Print" }
    /// How wide a picture is, in lengths of the layer.
    static let shape = 2.0
    static let width = 2048, height = 2048
    /// How far down the layer the figures are.
    static let figures = 0.60
    /// The figures end here, and the trim begins.
    static let zone = 0.82
    var hasFigures: Bool { self == .cardSuits }
    /// How wide the place of one figure is, in lengths of the layer, and how many different ones there are.
    static func cell(isTop: Bool) -> Double { isTop ? 0.5 : 1 }
    static func kinds(isTop: Bool) -> Int { isTop ? 1 : 2 }
    /// Where a place on a layer lies in the picture. It keeps off the line between the bands.
    static func down(_ t: Double, isTop: Bool) -> Double { (isTop ? 0 : 0.5) + 0.5 * max(0.004, min(0.996, t)) }

    private static let made = Pictures()
    /// Each one is drawn once, because it never changes.
    private final class Pictures: @unchecked Sendable {
        private let lock = NSLock()
        private var all = [ClothPrint: ImageResource]()
        func picture(_ print: ClothPrint) -> ImageResource? {
            lock.lock()
            defer { lock.unlock() }
            if let known = all[print] { return known }
            guard case .success(let png) = MeshHandle.encodeRGBA8ToPNG(rgba8: Data(print.pixels()), width: ClothPrint.width, height: ClothPrint.height) else { return nil }
            let image = ImageResource(name: print.name, format: .png, width: ClothPrint.width, height: ClothPrint.height, encodedBytes: png)
            all[print] = image
            return image
        }
    }
    public var image: ImageResource? { self == .none ? nil : Self.made.picture(self) }

    /// How far a place is outside of a heart, a club, a diamond or a spade that reaches from about -1 to 1. Up is positive.
    private static func suit(_ kind: Int, _ x: Double, _ y: Double) -> Double {
        let x = abs(x)
        func round(_ cx: Double, _ cy: Double, _ r: Double) -> Double { hypot(x - cx, y - cy) - r }
        func heart(_ y: Double) -> Double {
            // Two round tops over a point.
            let y = y * 0.92 + 0.62, x = x * 0.92
            if y + x > 1 { return hypot(x - 0.25, y - 0.75) - 0.35355 }
            let low = max(x + y, 0) * 0.5
            return (x - y > 0 ? 1.0 : -1) * min(hypot(x, y - 1), hypot(x - low, y - low))
        }
        func stem() -> Double { max(x - (0.09 + 0.22 * max(0, -y - 0.45)), max(y + 0.1, -y - 0.95)) }
        switch kind {
        case 0: return heart(y)
        case 1: return min(min(round(0, 0.45, 0.40), round(0.44, -0.18, 0.40)), min(round(0, 0, 0.22), stem()))
        case 2: return (x / 0.68 + abs(y) / 0.95 - 1) * 0.55
        default: return min(heart(-y - 0.08), stem())
        }
    }

    func pixels() -> [UInt8] {
        let width = Self.width, height = Self.height, red = SIMD3(0.56, 0.055, 0.085), black = SIMD3(0.10, 0.075, 0.085), gold = SIMD3(0.80, 0.62, 0.36)
        var result = [UInt8](repeating: 255, count: width * height * 4)
        result.withUnsafeMutableBufferPointer { buffer in
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: height) { row in
                let band = height / 2, isTop = row < band, v = (Double(row % band) + 0.5) / Double(band)
                for column in 0..<width {
                    // One length of the layer is 1 in both directions.
                    let u = (Double(column) + 0.5) / Double(band)
                    var color = SIMD3(1.0, 1.0, 1.0)
                    func ink(_ far: Double, _ tint: SIMD3<Double>, _ strength: Double = 1) {
                        let cover = max(0, min(1, 0.5 - far * Double(band))) * strength
                        color += (tint - color) * cover
                    }
                    /// A curling vine with a line below it, along the hem.
                    func vine() {
                        let wave = (u * 4).truncatingRemainder(dividingBy: 1), side = wave < 0.5 ? 1.0 : -1, x = (wave * 2).truncatingRemainder(dividingBy: 1) - 0.5
                        ink(abs(v - 0.955) - 0.0045, gold, 0.85)
                        ink(abs(v - 0.895 - 0.022 * cos(wave * 2 * .pi)) - 0.0055, gold, 0.85)
                        let cx = x * 0.125, cy = v - 0.895 - side * 0.006, far = hypot(cx, cy), turn = atan2(cy * side, cx)
                        ink(max(abs(far - 0.011 - 0.0026 * (turn + .pi)) - 0.0045, far - 0.030), gold, 0.85)
                    }
                    switch self {
                    case .none: break
                    case .cardSuits:
                        vine()
                        // Hearts on the first layer, and now and then a club, a diamond or a spade on the others.
                        let wide = Self.cell(isTop: isTop), at = u / wide, n = Int(at), kind = isTop ? 0 : n + 1, x = (at - at.rounded(.down) - 0.5) * wide, size = isTop ? 0.15 : 0.19
                        ink(Self.suit(kind, x / size, (Self.figures - v) / size) * size, kind % 2 == 0 ? red : black)
                    case .trim: vine()
                    case .dots:
                        let row = (v * 8).rounded(.down), x = (u * 8 + (Int(row) % 2 == 0 ? 0 : 0.5)).truncatingRemainder(dividingBy: 1) - 0.5, y = v * 8 - row - 0.5
                        ink((hypot(x, y) - 0.20) / 8, red)
                    case .stripes: ink((abs((u * 8).truncatingRemainder(dividingBy: 1) - 0.5) - 0.25) / 8, red)
                    case .checks:
                        ink((abs((u * 8).truncatingRemainder(dividingBy: 1) - 0.5) - 0.25) / 8, red, 0.5)
                        ink((abs((v * 8).truncatingRemainder(dividingBy: 1) - 0.5) - 0.25) / 8, red, 0.5)
                    }
                    let i = (row * width + column) * 4
                    for k in 0..<3 { out[i + k] = UInt8(max(0, min(255, color[k] * 255))) }
                }
            }
        }
        return result
    }
}
