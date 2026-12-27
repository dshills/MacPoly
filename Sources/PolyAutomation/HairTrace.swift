import Foundation
@_spi(Automation) import PolyCore
import simd

/// Where the head stands in a picture, so that guides can be drawn over that picture and land on the head from the same side.
public struct HairTrace: Decodable, Sendable, Equatable {
    /// The middle of the head in the picture, in pixels from its upper left corner.
    public var center: SIMD2<Double>
    /// The height of the head in the picture, from chin to crown without the hair, in pixels.
    public var size: Double
    /// How the head stands, in degrees. `turn` looks to the right of the picture, `nod` looks down and `lean` tips toward the right of the picture.
    public var turn = 0.0, nod = 0.0, lean = 0.0

    public init(center: SIMD2<Double>, size: Double, turn: Double = 0, nod: Double = 0, lean: Double = 0) { (self.center, self.size, self.turn, self.nod, self.lean) = (center, size, turn, nod, lean) }

    static let keys = ["center", "size", "turn", "nod", "lean"]

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        if let extra = c.allKeys.map(\.stringValue).filter({ !Self.keys.contains($0) }).min() { throw AutomationError("The picture has no setting '\(extra.prefix(64))'. It has \(Self.keys.joined(separator: ", ")).") }
        guard let place = try c.decodeIfPresent([Double].self, forKey: Key("center")), place.count == 2, let size = try c.decodeIfPresent(Double.self, forKey: Key("size")) else {
            throw AutomationError("The picture needs center, two numbers in pixels, and size, the height of the head from chin to crown in pixels.")
        }
        func degrees(_ key: String, _ most: Double) throws -> Double {
            let value = try c.decodeIfPresent(Double.self, forKey: Key(key)) ?? 0
            guard value.isFinite, abs(value) <= most else { throw AutomationError("\(key) of the picture must be from \(Int(-most)) to \(Int(most)) degrees.") }
            return value
        }
        guard place.allSatisfy(\.isFinite), size.isFinite, size >= 8 else { throw AutomationError("The size of the head in the picture must be at least 8 pixels.") }
        self.init(center: [place[0], place[1]], size: size, turn: try degrees("turn", 180), nod: try degrees("nod", 90), lean: try degrees("lean", 180))
    }

    /// From the head, with x to its left, y up and z to its face, to the picture, with x to the right, y up and z to whoever looks at it.
    private var stand: simd_quatd {
        simd_quatd(angle: -lean * .pi / 180, axis: [0, 0, 1]) * simd_quatd(angle: nod * .pi / 180, axis: [1, 0, 0]) * simd_quatd(angle: turn * .pi / 180, axis: [0, 1, 0])
    }

    /// A pixel at a depth toward whoever looks at the picture, counted from the middle of the head.
    func place(_ x: Double, _ y: Double, depth: Double) -> SIMD3<Double> { stand.inverse.act([(x - center.x) / size, (center.y - y) / size, depth]) }

    /// The first place under a pixel that lies `lift` over the skin. Beside the head it is the place that comes closest.
    func place(_ x: Double, _ y: Double, over head: HairHead, lift: Double) -> SIMD3<Double> {
        let back = stand.inverse
        func gap(_ depth: Double) -> (Double, SIMD3<Double>) {
            let at = back.act([(x - center.x) / size, (center.y - y) / size, depth]), far = max(simd_length(at), 1e-9)
            return (far - head.radius(at / far) - lift, at)
        }
        var best = (Double.infinity, SIMD3<Double>.zero), depth = 1.2
        while depth > -0.6 {
            let now = gap(depth)
            if now.0 <= 0 {
                // Between this step and the one before lies the place itself.
                var (near, away) = (depth, depth + 0.02)
                for _ in 0..<12 { let half = (near + away) / 2; if gap(half).0 <= 0 { near = half } else { away = half } }
                return gap(near).1
            }
            if now.0 < best.0 { best = now }
            depth -= 0.02
        }
        return best.1
    }

    /// The guides of a layer from lines over the picture. A point is [x, y], [x, y, lift] or [x, y, lift, depth].
    func guides(_ lines: [[[Double]]], over head: HairHead) throws -> [[SIMD3<Double>]] {
        try lines.map { line in
            try line.map { point in
                guard (2...4).contains(point.count), point.allSatisfy(\.isFinite) else { throw AutomationError("Each traced point is [x, y], [x, y, lift] or [x, y, lift, depth].") }
                if point.count == 4 { return place(point[0], point[1], depth: point[3]) }
                let lift = point.count == 3 ? point[2] : 0.1
                guard (0...2).contains(lift) else { throw AutomationError("The lift of a traced point must be from 0 to 2 heads.") }
                return place(point[0], point[1], over: head, lift: lift)
            }
        }
    }
}

extension HairLayerEdit {
    /// Turns lines over a picture into guides around a head.
    public static func laid(_ edits: [HairLayerEdit], from picture: HairTrace?, on head: () throws -> HairHead) throws -> [HairLayerEdit] {
        guard edits.contains(where: { $0.traced != nil }) else { return edits }
        guard let picture else { throw AutomationError("Traced guides need picture, which says where the head stands in it.") }
        let head = try head()
        return try edits.map { edit in
            guard let traced = edit.traced else { return edit }
            guard edit.guides == nil else { throw AutomationError("\(edit.name): give guides or traced, not both.") }
            var next = edit
            (next.guides, next.traced) = (try picture.guides(traced, over: head), nil)
            return next
        }
    }
}
