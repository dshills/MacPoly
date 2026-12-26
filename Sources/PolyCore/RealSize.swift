import Foundation

/// Lays a material's pictures over an object at their true size in meters.
/// Without it, a material follows the object's UV map as before.
public struct RealSize: Sendable, Hashable, Codable {
    /// How the pictures are spread so that nothing comes back at a regular distance.
    public enum Spread: String, CaseIterable, Sendable, Codable, Hashable {
        /// Plain repeat, for weaves and grids that have to line up.
        case `repeat`
        /// Overlapping patches from random places, for stone, bark, soil and rust.
        case scatter
        /// Boards next to each other: `count` boards across, each from a random place.
        case boards
        /// Rows of bricks: `count` rows up and `along` bricks in a row.
        case rows

        var code: UInt32 {
            switch self {
            case .repeat: 0
            case .scatter: 1
            case .boards: 2
            case .rows: 3
            }
        }
    }

    /// Width of one picture in meters.
    public var meters: Double
    /// Preserve the proportions of a rectangular tile when its width changes.
    /// Absent for square pictures and projects made before rectangular tiles.
    public var heightToWidth: Double?
    public var spread: Spread
    public var count: Int
    public var along: Int
    /// The pattern has a direction, like wood, and follows the longer side of the object.
    public var followsLength: Bool
    /// Degrees, clockwise.
    public var turn: Double
    /// Follow the UV map instead of the object's sides, for characters and other
    /// moving shapes. The value is how many meters the whole UV square covers.
    public var unwrapped: Double?
    /// The material is a worn copy. Its emission picture then holds the color of dust, dirt and bare edges, and its
    /// occlusion picture their roughness and strength. Both follow the UV map and lie over the pattern, which keeps its detail.
    public var covered: Bool

    public init(meters: Double, heightToWidth: Double? = nil, spread: Spread = .repeat, count: Int = 1, along: Int = 1,
                followsLength: Bool = false, turn: Double = 0, unwrapped: Double? = nil, covered: Bool = false) {
        self.meters = meters
        self.heightToWidth = heightToWidth
        self.spread = spread
        self.count = count
        self.along = along
        self.followsLength = followsLength
        self.turn = turn
        self.unwrapped = unwrapped
        self.covered = covered
    }

    public static let meterRange = 0.0001...1_000.0
    public static let countRange = 1...4_000

    public func validate() throws {
        guard Self.meterRange.contains(meters), (-360.0...360.0).contains(turn),
              unwrapped.map(Self.meterRange.contains) ?? true else {
            throw PolyCoreError.invalidOperation("A real size must be between 0.1 mm and 1 km, turned by at most 360 degrees.")
        }
        if let ratio = heightToWidth, !(1e-7...1e7).contains(ratio) {
            throw PolyCoreError.invalidOperation("The picture’s height-to-width ratio is out of range.")
        }
        guard Self.countRange.contains(count), Self.countRange.contains(along),
              spread != .rows || count.isMultiple(of: 2) else {
            throw PolyCoreError.invalidOperation("Use 1 to 4,000 boards or bricks, and an even number of brick rows.")
        }
    }

    /// Four pairs for the shaders. `extent` is the mesh's own size, before the object's scale.
    public func record(extent: SIMD3<Double>, packedOcclusion: Bool = false) -> [SIMD2<UInt32>] {
        let flags: UInt32 = (followsLength ? 1 : 0) | (unwrapped == nil ? 0 : 2) | (covered ? 4 : 0) | (packedOcclusion ? 8 : 0)
        func bits(_ value: Double) -> UInt32 { Float(value).bitPattern }
        return [
            SIMD2(bits(meters), spread.code | flags << 4 | UInt32(count) << 8 | UInt32(along) << 20),
            SIMD2(bits(extent.x), bits(extent.y)),
            SIMD2(bits(extent.z), bits(unwrapped ?? 1)),
            SIMD2(bits(turn * .pi / 180), bits(meters * (heightToWidth ?? 1))),
        ]
    }
}
