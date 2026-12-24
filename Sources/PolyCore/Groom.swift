import Foundation
import simd
import CryptoKit

/// Root coordinates are local to a stable, ordered triangle of the emitter.
/// Vertex and corner identifiers both participate, so reused face numbers
/// cannot silently attach the guide to a replacement face.
public struct GroomRoot: Sendable, Hashable {
    public let faceID: UInt64
    public let cornerIDs: SIMD3<UInt64>
    public let vertexIDs: SIMD3<UInt64>
    public let barycentric: SIMD3<Double>
    public let restPoint: SIMD3<Double>
}

public struct GroomGuide: Sendable, Hashable, Identifiable {
    public let id: UInt64
    public internal(set) var root: GroomRoot
    /// Root excluded. Points are offsets in the bound tangent frame.
    public internal(set) var points: [SIMD3<Float>]
    public internal(set) var radius: Float
    public internal(set) var density: Float
}

public struct GroomResource: Sendable, Equatable {
    public let guides: [GroomGuide]
    public let children: Int
    public let clump: Float
    public let materialSlot: UInt32
    public let shape: GroomShape
    public let contentHash: String
    public let segmentCount: Int

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.contentHash == rhs.contentHash }

    /// Leave out the shape to keep it.
    public func configured(children: Int, clump: Float, materialSlot: UInt32, shape: GroomShape? = nil) throws -> Self {
        try Self(guides: guides, children: children, clump: clump, materialSlot: materialSlot, shape: shape ?? self.shape)
    }

    init(guides: [GroomGuide], children: Int, clump: Float, materialSlot: UInt32, shape: GroomShape = .plain) throws {
        guard (0...100_000).contains(guides.count), (0...16).contains(children), (0...1).contains(clump),
              materialSlot < 65_536, shape.isValid else { throw GroomError.invalidSettings }
        var previous: UInt64 = 0
        var count = 0
        for guide in guides {
            let root = guide.root
            let bary = root.barycentric
            guard guide.id > previous, root.faceID != 0, root.restPoint.isFinite,
                  Set([root.vertexIDs.x, root.vertexIDs.y, root.vertexIDs.z]).count == 3,
                  Set([root.cornerIDs.x, root.cornerIDs.y, root.cornerIDs.z]).count == 3,
                  (0..<3).allSatisfy({ root.vertexIDs[$0] > 0 && root.cornerIDs[$0] > 0 }),
                  bary.isFinite, simd_reduce_min(bary) >= -1e-10, abs(simd_reduce_add(bary) - 1) < 1e-9,
                  (1...32).contains(guide.points.count), (0...1).contains(guide.density),
                  (1e-7...100).contains(guide.radius),
                  guide.points.allSatisfy({ simd_length_squared($0) <= 1e12 }) else {
                throw GroomError.invalidGuide(guide.id)
            }
            count += shape.segments(guide.points.count) * (children + 1)
            previous = guide.id
        }
        guard count <= 500_000 else { throw GroomError.segmentBudget }
        self.guides = guides
        self.children = children
        self.clump = clump
        self.materialSlot = materialSlot
        self.shape = shape
        self.segmentCount = count
        let bytes = Self.pack(guides, children, clump, materialSlot, shape)
        contentHash = SHA256.hash(data: bytes).hexText
    }
}

public enum GroomError: Error, LocalizedError, Equatable {
    case noGuides, invalidSettings, segmentBudget, invalidGuide(UInt64), noSurface, invalidRoot(UInt64)
    case rebindFailed(UInt64, Double), corruptData
    public var errorDescription: String? {
        switch self {
        case .noGuides: "Add guides to this empty groom first."
        case .invalidSettings: "Provide 1–100,000 guides, 1–32 segments, positive dimensions, 0–16 children and clump in 0–1."
        case .segmentBudget: "Reduce the number of children, guides or segments to at most 500,000 total segments."
        case .invalidGuide(let id): "Guide \(id) has invalid control points, radius, density or root coordinates."
        case .noSurface: "The groom needs a mesh surface with at least one valid triangle."
        case .invalidRoot(let id): "Guide \(id) lost its bound triangle. Rebind the groom or undo the topology change."
        case .rebindFailed(let id, let distance): "Guide \(id) could not be rebound within \(distance) m. No roots changed."
        case .corruptData: "Invalid groom payload or unsupported format."
        }
    }
}

// Stable little-endian records. Sizes are independent of SIMD padding, and
// decode validates all counts before allocating guides or control points.
public extension GroomResource {
    func encoded() -> Data { Self.pack(guides, children, clump, materialSlot, shape) }

    private static func pack(_ guides: [GroomGuide], _ children: Int, _ clump: Float, _ slot: UInt32, _ shape: GroomShape) -> Data {
        var data = Data()
        data.reserveCapacity(guides.count * 192 + 20)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        // Hair without a shape keeps its older form, byte for byte.
        put(UInt32(shape == .plain ? 0x3147524D : 0x3247524D))
        put(UInt32(guides.count))
        put(UInt32(children)); put(clump.bitPattern); put(slot)
        if shape != .plain { put(shape.curl.bitPattern); put(shape.frizz.bitPattern); put(shape.braid.bitPattern) }
        for guide in guides {
            let root = guide.root
            put(guide.id); put(root.faceID)
            for i in 0..<3 { put(root.cornerIDs[i]); put(root.vertexIDs[i]) }
            for i in 0..<3 { put(root.barycentric[i].bitPattern); put(root.restPoint[i].bitPattern) }
            put(guide.radius.bitPattern); put(guide.density.bitPattern); put(UInt32(guide.points.count))
            for point in guide.points {
                put(point.x.bitPattern); put(point.y.bitPattern); put(point.z.bitPattern)
            }
        }
        return data
    }

    init(encoded data: Data) throws {
        guard data.count <= 20_000_000 else { throw GroomError.corruptData }
        self = try data.withUnsafeBytes { bytes -> GroomResource in
            var offset = 0
            func take<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
                let size = MemoryLayout<T>.size
                guard offset + size <= bytes.count else { throw GroomError.corruptData }
                defer { offset += size }
                return T(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: type))
            }
            let form = try take(UInt32.self)
            guard form == 0x3147524D || form == 0x3247524D else { throw GroomError.corruptData }
            let count = try Int(take(UInt32.self))
            let children = try Int(take(UInt32.self))
            let clump = try Float(bitPattern: take(UInt32.self))
            let slot = try take(UInt32.self)
            let shape = form == 0x3147524D ? GroomShape.plain
                : try GroomShape(curl: Float(bitPattern: take(UInt32.self)), frizz: Float(bitPattern: take(UInt32.self)), braid: Float(bitPattern: take(UInt32.self)))
            guard (0...100_000).contains(count), count * 136 <= bytes.count - offset,
                  children <= 16 else { throw GroomError.corruptData }
            var guides = [GroomGuide]()
            guides.reserveCapacity(count)
            for _ in 0..<count {
                let id = try take(UInt64.self), face = try take(UInt64.self)
                var corners = SIMD3<UInt64>.zero, vertices = SIMD3<UInt64>.zero
                var bary = SIMD3<Double>.zero, rest = SIMD3<Double>.zero
                for i in 0..<3 {
                    corners[i] = try take(UInt64.self)
                    vertices[i] = try take(UInt64.self)
                }
                for i in 0..<3 {
                    bary[i] = try Double(bitPattern: take(UInt64.self))
                    rest[i] = try Double(bitPattern: take(UInt64.self))
                }
                let radius = try Float(bitPattern: take(UInt32.self)), density = try Float(bitPattern: take(UInt32.self))
                let n = try Int(take(UInt32.self))
                guard (1...32).contains(n) else { throw GroomError.corruptData }
                var points = [SIMD3<Float>]()
                points.reserveCapacity(n)
                for _ in 0..<n {
                    let x = try Float(bitPattern: take(UInt32.self))
                    let y = try Float(bitPattern: take(UInt32.self))
                    let z = try Float(bitPattern: take(UInt32.self))
                    points.append(SIMD3(x, y, z))
                }
                let root = GroomRoot(faceID: face, cornerIDs: corners, vertexIDs: vertices,
                                     barycentric: bary, restPoint: rest)
                guides.append(GroomGuide(id: id, root: root, points: points, radius: radius, density: density))
            }
            guard offset == bytes.count else { throw GroomError.corruptData }
            return try GroomResource(guides: guides, children: children, clump: clump, materialSlot: slot, shape: shape)
        }
    }
}
