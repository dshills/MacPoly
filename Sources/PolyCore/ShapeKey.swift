import Foundation
import simd

/// One named change of a mesh's shape, such as a smile. The base shape is the mesh itself.
public struct ShapeKey: Sendable, Hashable, Identifiable {
    /// The widest range a key can have.
    public static let limits = -10.0...10.0

    public let id: ShapeKeyID
    public var name: String
    /// How much of the key shows, inside `range`.
    public var weight: Double
    /// Position offsets by persistent vertex ID. A key built on another key holds only its own difference.
    public var vertexDeltas: [UInt64: SIMD3<Double>]
    public var range: ClosedRange<Double>
    /// Switched off without losing its weight or keyframes.
    public var isMuted: Bool
    /// Shown alone and in full. At most one key of a mesh.
    public var isSolo: Bool
    /// The key this one was built on. Nil for the base shape.
    public var basis: ShapeKeyID?
    /// Where the key works. Nil for the whole mesh.
    public var area: ShapeKeyArea?

    public init(id: ShapeKeyID = ShapeKeyID(), name: String, weight: Double = 0, vertexDeltas: [UInt64: SIMD3<Double>] = [:],
                range: ClosedRange<Double> = 0...1, isMuted: Bool = false, isSolo: Bool = false, basis: ShapeKeyID? = nil,
                area: ShapeKeyArea? = nil) {
        self.id = id
        self.name = name
        self.range = range
        self.weight = weight.isNaN ? range.lowerBound : max(range.lowerBound, min(range.upperBound, weight))
        self.vertexDeltas = vertexDeltas
        self.isMuted = isMuted
        self.isSolo = isSolo
        self.basis = basis
        self.area = area
    }

    public func limited(_ value: Double) -> Double { max(range.lowerBound, min(range.upperBound, value)) }

    /// Whether older versions of MacPoly would misread this key.
    public var usesShapeTools: Bool { range != 0...1 || isMuted || isSolo || basis != nil || area != nil }

    /// Makes room for a value from another program instead of cutting it off.
    public mutating func widen(toInclude value: Double) {
        guard value.isFinite else { return }
        let v = max(Self.limits.lowerBound, min(Self.limits.upperBound, value))
        range = min(range.lowerBound, v)...max(range.upperBound, v)
    }
}

extension ShapeKey: Codable {
    private enum CodingKeys: String, CodingKey { case id, name, weight, vertexDeltas, minimum, maximum, muted, solo, basis, area }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let low = try c.decodeIfPresent(Double.self, forKey: .minimum) ?? 0, high = try c.decodeIfPresent(Double.self, forKey: .maximum) ?? 1
        guard low < high, Self.limits.contains(low), Self.limits.contains(high) else {
            throw DecodingError.dataCorruptedError(forKey: .minimum, in: c, debugDescription: "Invalid shape key range.")
        }
        self.init(id: try c.decode(ShapeKeyID.self, forKey: .id), name: try c.decode(String.self, forKey: .name),
                  weight: try c.decode(Double.self, forKey: .weight),
                  vertexDeltas: try c.decode([UInt64: SIMD3<Double>].self, forKey: .vertexDeltas), range: low...high,
                  isMuted: try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false,
                  isSolo: try c.decodeIfPresent(Bool.self, forKey: .solo) ?? false,
                  basis: try c.decodeIfPresent(ShapeKeyID.self, forKey: .basis),
                  area: try c.decodeIfPresent(ShapeKeyArea.self, forKey: .area))
    }

    /// Settings at their default are left out, so plain keys keep the bytes they always had.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(weight, forKey: .weight)
        try c.encode(vertexDeltas, forKey: .vertexDeltas)
        if range.lowerBound != 0 { try c.encode(range.lowerBound, forKey: .minimum) }
        if range.upperBound != 1 { try c.encode(range.upperBound, forKey: .maximum) }
        if isMuted { try c.encode(true, forKey: .muted) }
        if isSolo { try c.encode(true, forKey: .solo) }
        try c.encodeIfPresent(basis, forKey: .basis)
        try c.encodeIfPresent(area, forKey: .area)
    }
}

/// A slider or a pad beside a face. Moving its knob sets several shape keys at once.
public struct FaceControl: Sendable, Hashable, Codable, Identifiable {
    public enum Direction: String, Sendable, Codable, CaseIterable {
        case up, down, left, right
        public var isVertical: Bool { self == .up || self == .down }
        public func amount(_ value: SIMD2<Double>) -> Double {
            switch self {
            case .up: max(0, value.y)
            case .down: max(0, -value.y)
            case .right: max(0, value.x)
            case .left: max(0, -value.x)
            }
        }
    }
    public struct Link: Sendable, Hashable, Codable {
        public var shapeKeyID: ShapeKeyID
        public var direction: Direction
        /// The weight the key gets when the knob is all the way out.
        public var amount: Double
        public init(_ shapeKeyID: ShapeKeyID, _ direction: Direction, amount: Double = 1) {
            self.shapeKeyID = shapeKeyID
            self.direction = direction
            self.amount = amount
        }
    }

    public let id: UUID
    public var name: String
    /// Where the control sits, in the object's own space.
    public var position: SIMD3<Double>
    public var links: [Link]
    /// Where the knob is, from -1 to 1 on each axis.
    public var value: SIMD2<Double>

    public init(id: UUID = UUID(), name: String, position: SIMD3<Double>, links: [Link], value: SIMD2<Double> = .zero) {
        self.id = id
        self.name = name
        self.position = position
        self.links = links
        self.value = value
    }

    /// The knob only travels toward directions that do something.
    public var reach: (x: ClosedRange<Double>, y: ClosedRange<Double>) {
        func has(_ d: Direction) -> Double { links.contains { $0.direction == d } ? 1 : 0 }
        return (-has(.left)...has(.right), -has(.down)...has(.up))
    }

    public func limited(_ value: SIMD2<Double>) -> SIMD2<Double> {
        let r = reach
        return [max(r.x.lowerBound, min(r.x.upperBound, value.x)), max(r.y.lowerBound, min(r.y.upperBound, value.y))]
    }
}

public extension Array where Element == ShapeKey {
    func key(_ id: ShapeKeyID) -> ShapeKey? { first { $0.id == id } }

    func uniqueName(_ base: String, except: ShapeKeyID? = nil) -> String {
        let used = Set(filter { $0.id != except }.map(\.name))
        if !used.contains(base) { return base }
        var i = 2
        while used.contains("\(base) \(i)") { i += 1 }
        return "\(base) \(i)"
    }

    /// The key and everything it is built on, nearest first.
    func chain(_ id: ShapeKeyID) -> [ShapeKey] {
        var result = [ShapeKey](), next: ShapeKeyID? = id
        while let current = next, !result.contains(where: { $0.id == current }), let key = key(current) {
            result.append(key)
            next = key.basis
        }
        return result
    }

    /// Offsets from the base shape with the key fully on, including what it is built on.
    func fullShape(_ id: ShapeKeyID) -> [UInt64: SIMD3<Double>] {
        let chain = chain(id)
        guard var result = chain.first?.vertexDeltas else { return [:] }
        for key in chain.dropFirst() { result.merge(key.vertexDeltas, uniquingKeysWith: +) }
        return result
    }

    /// The weights that count after muting and soloing.
    func effective(_ weights: [Double]) -> [Double] {
        if let solo = firstIndex(where: \.isSolo) { return indices.map { $0 == solo ? 1 : 0 } }
        guard contains(where: \.isMuted) else { return weights }
        return zip(self, weights).map { $0.isMuted ? 0 : $1 }
    }

    func validateShapeKeys() throws {
        func fail(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        guard count <= 1024 else { throw fail("A mesh can have 1,024 shape keys.") }
        guard Set(map(\.id)).count == count else { throw fail("Two shape keys share one identity.") }
        guard filter(\.isSolo).count <= 1 else { throw fail("Only one shape key can be shown alone.") }
        for key in self {
            guard !key.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, key.name.utf8.count <= 256 else { throw fail("Give the shape key a name.") }
            guard key.range.lowerBound < key.range.upperBound, ShapeKey.limits.contains(key.range.lowerBound), ShapeKey.limits.contains(key.range.upperBound) else {
                throw fail("The range of ‘\(key.name)’ has to lie between -10 and 10.")
            }
            guard key.weight.isFinite, key.range.contains(key.weight) else { throw fail("‘\(key.name)’ is outside its range.") }
            guard key.vertexDeltas.values.allSatisfy(\.isFinite) else { throw fail("‘\(key.name)’ holds invalid positions.") }
            guard let basis = key.basis else { continue }
            guard let last = chain(key.id).last else { continue }
            guard self.key(basis) != nil, last.basis == nil else { throw fail("‘\(key.name)’ cannot be built on a key that is built on it.") }
        }
    }
}
