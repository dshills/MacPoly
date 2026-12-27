import CryptoKit
import Foundation
import PolyCore
import simd

/// Keep constants scalar until a consumer asks for a full column. Dense fields
/// store only the native value type, including one byte per boolean.
enum FieldColumn: Sendable, Equatable, Codable {
    case uniform(NodeValue)
    case floats([Double])
    case ints([Int])
    case bools([Bool])
    case vectors([SIMD3<Double>])
    case colors([SIMD4<Double>])

    var isUniform: Bool {
        if case .uniform = self { return true }
        return false
    }

    var count: Int? {
        switch self {
        case .uniform: nil
        case .floats(let x): x.count
        case .ints(let x): x.count
        case .bools(let x): x.count
        case .vectors(let x): x.count
        case .colors(let x): x.count
        }
    }

    subscript(_ i: Int) -> NodeValue {
        switch self {
        case .uniform(let x): x
        case .floats(let x): .float(x[i])
        case .ints(let x): .int(x[i])
        case .bools(let x): .bool(x[i])
        case .vectors(let x): .vec3(x[i])
        case .colors(let x): .color(x[i])
        }
    }

    /// A copy of some rows, without a hold on the whole column.
    func rows(_ range: Range<Int>) -> Self {
        switch self {
        case .uniform: self
        case .floats(let x): .floats(Array(x[range]))
        case .ints(let x): .ints(Array(x[range]))
        case .bools(let x): .bools(Array(x[range]))
        case .vectors(let x): .vectors(Array(x[range]))
        case .colors(let x): .colors(Array(x[range]))
        }
    }

    var type: GeometryFieldType? {
        switch self {
        case .uniform(let x): x.fieldType
        case .floats: .float
        case .ints: .int
        case .bools: .bool
        case .vectors: .vec3
        case .colors: .color
        }
    }

    /// Hash the storage type and extent as well as the payload. Uniform columns
    /// stay scalar, and dense columns never become a second full-size buffer.
    func updateSimulationHash(_ hash: inout SHA256) throws {
        hash.update(data: Data("\(type?.rawValue ?? "unknown"):\(count ?? -1):".utf8))
        switch self {
        case .uniform(let value):
            hash.update(data: try SimulationIdentity.encode(value))
        case .floats(let values): try Self.hashRows(values, into: &hash)
        case .ints(let values): try Self.hashRows(values, into: &hash)
        case .bools(let values): try Self.hashRows(values, into: &hash)
        case .colors(let values): try Self.hashRows(values, into: &hash)
        case .vectors(let values):
            // The fourth lane of SIMD3 is unspecified.
            for start in stride(from: 0, to: values.count, by: 2048) {
                let end = min(start + 2048, values.count)
                try Self.hashRows(values[start..<end].map { SIMD4($0, 0) }, into: &hash)
            }
        }
    }

    static func hashRows<T>(_ values: [T], into hash: inout SHA256) throws {
        try values.withUnsafeBytes { bytes in
            for start in stride(from: 0, to: bytes.count, by: 65536) {
                try Task.checkCancellation()
                let end = min(start + 65536, bytes.count)
                hash.update(bufferPointer: UnsafeRawBufferPointer(rebasing: bytes[start..<end]))
            }
        }
    }

    func valid(count expected: Int, type expectedType: GeometryFieldType?) -> Bool {
        guard type == expectedType, count == nil || count == expected else { return false }
        return (0..<(count ?? 1)).allSatisfy { self[$0].isFiniteValue }
    }

    func doubles(count: Int) -> [Double]? {
        switch self {
        case .uniform(let n): n.floatValue.map { Array(repeating: $0, count: count) }
        case .floats(let v): v
        case .ints(let v): v.map(Double.init)
        default: nil
        }
    }

    static func make(_ type: GeometryFieldType, count: Int, uniform: Bool = false,
                     body: (Int) throws -> NodeValue) throws -> Self {
        func get(_ i: Int) throws -> NodeValue {
            if i & 16383 == 0 { try Task.checkCancellation() }
            let value = try body(i)
            guard value.isFiniteValue, value.fieldType == type else {
                throw PolyCoreError.invalidOperation("Field generated an invalid \(type.rawValue) at index \(i).")
            }
            return value
        }
        if uniform { return .uniform(try get(0)) }
        switch type {
        case .float: return .floats(try (0..<count).map { try get($0).floatValue! })
        case .int: return .ints(try (0..<count).map { try get($0).intValue! })
        case .bool: return .bools(try (0..<count).map { try get($0).boolValue! })
        case .vec3: return .vectors(try (0..<count).map { try get($0).vec3Value! })
        case .color: return .colors(try (0..<count).map { try get($0).colorValue! })
        }
    }
}

public struct GeometryFieldCheckpoint: Sendable, Codable, Equatable {
    public let frame: Int
    let signature: Data
    let states: [String: FieldColumn]

    init(frame: Int, signature: Data, states: [String: FieldColumn]) {
        self.frame = frame
        self.signature = signature
        self.states = states
    }

    private enum Keys: String, CodingKey { case version, frame, signature, states, checksum }

    // Detect accidental edits and truncated state. This is not a trust boundary.
    private func checksum() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var hash = SHA256()
        hash.update(data: signature)
        hash.update(data: Data(String(frame).utf8))
        hash.update(data: try encoder.encode(states))
        return Data(hash.finalize())
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let version = try c.decode(Int.self, forKey: .version)
        frame = try c.decode(Int.self, forKey: .frame)
        signature = try c.decode(Data.self, forKey: .signature)
        guard version == 1, (0...10_000_000).contains(frame), signature.count == 32 else {
            throw PolyCoreError.invalidOperation("Unsupported or invalid simulation checkpoint.")
        }
        states = try c.decode([String: FieldColumn].self, forKey: .states)
        guard states.count <= 1024, states.values.allSatisfy({ ($0.count ?? 0) <= 16_000_000 }),
              try checksum() == c.decode(Data.self, forKey: .checksum) else {
            throw PolyCoreError.invalidOperation("Invalid simulation checkpoint data.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(1, forKey: .version)
        try c.encode(frame, forKey: .frame)
        try c.encode(signature, forKey: .signature)
        try c.encode(states, forKey: .states)
        try c.encode(checksum(), forKey: .checksum)
    }
}

public struct GeometryFieldResult: Sendable {
    public let ids: [UInt64]
    public let domain: GeometryFieldDomain
    public let checkpoint: GeometryFieldCheckpoint
    public let evaluatedNodes: Int
    public let reusedExpressions: Int
    let columns: [String: FieldColumn]

    public var columnNames: [String] { columns.keys.sorted() }
    public var sortedIndices: [Int] { ids.indices.sorted { ids[$0] < ids[$1] } }

    public func value(_ column: String, at index: Int) -> NodeValue? {
        guard ids.indices.contains(index) else { return nil }
        return columns[column]?[index]
    }

    public var selection: [Bool]? { booleans("selection") }

    func booleans(_ name: String) -> [Bool]? {
        switch columns[name] {
        case .bools(let x): x
        case .uniform(.bool(let x)): Array(repeating: x, count: ids.count)
        default: nil
        }
    }

    func numbers(_ name: String) -> [Double]? { columns[name]?.doubles(count: ids.count) }

    func vectors(_ name: String) -> [SIMD3<Double>]? {
        switch columns[name] {
        case .vectors(let x): x
        case .uniform(.vec3(let x)): Array(repeating: x, count: ids.count)
        default: nil
        }
    }

    public var density: [Double]? { columns["density"]?.doubles(count: ids.count) }
    public var scale: [Double]? { columns["scale"]?.doubles(count: ids.count) }

    public var color: [SIMD4<Double>]? {
        switch columns["color"] {
        case .colors(let x): x
        case .uniform(.color(let x)): Array(repeating: x, count: ids.count)
        default: nil
        }
    }
}
