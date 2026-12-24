import Foundation
import simd

/// Reads the structure of an Alembic file (the Ogawa kind) and finds samples when they are asked for.
/// The file stays on disk. Only the parts that are used come into memory, so its length does not matter.
final class AlembicArchive {
    enum Kind { case compound, scalar, array }

    /// When the samples of a property happen.
    struct Sampling {
        /// Seconds between two rounds of `times`. Nil when every time is listed.
        let cycle: Double?
        let times: [Double]
        var isUniform: Bool { cycle != nil && times.count == 1 }

        func time(_ index: Int) -> Double {
            guard let cycle else { return times[min(max(0, index), times.count - 1)] }
            return times[index % times.count] + Double(index / times.count) * cycle
        }
    }

    struct Property {
        let name: String
        let metadata: [String: String]
        let kind: Kind
        /// Number type of the format, and how many numbers make one value.
        let type: Int
        let extent: Int
        let count: Int
        /// Samples before `first` equal the first one. Samples from `last` on equal the last one.
        let first: Int
        let last: Int
        let sampling: Sampling
        fileprivate let children: [UInt64]
        fileprivate let place: UInt64

        /// Whether the value is ever different.
        var varies: Bool { kind != .compound && last > 0 && count > 1 }
        fileprivate func stored(_ index: Int) -> Int {
            if index <= 0 || last == 0 || index < first { return 0 }
            return min(index, last) - first + 1
        }
        /// The samples at which something changes, with the last one that is still like the first.
        var changes: ClosedRange<Int> { varies ? max(0, first - 1)...last : 0...0 }
    }

    final class Object {
        let name: String
        let path: String
        let metadata: [String: String]
        fileprivate let place: UInt64
        init(name: String, path: String, metadata: [String: String], place: UInt64) { (self.name, self.path, self.metadata, self.place) = (name, path, metadata, place) }

        /// Such as `Xform` or `PolyMesh`.
        var schema: String {
            let full = metadata["schema"] ?? ""
            return full.hasPrefix("AbcGeom_") ? String(full.dropFirst(8).prefix { $0 != "_" }) : full
        }
    }

    static let isDataBit: UInt64 = 1 << 63
    static let maximumObjects = 100_000

    private(set) var metadata: [String: String]
    private(set) var top: Object
    private let data: Data
    private var samplings = [Sampling](), shared = [[String: String]]()
    private var count = 0

    init(_ data: Data) throws {
        self.data = data
        if data.starts(with: [0x89, 0x48, 0x44, 0x46]) {
            throw ExchangeError.invalidInput("This is an old kind of Alembic file (HDF5). Save it again in the current kind (Ogawa), which every Alembic program can write.")
        }
        guard data.count >= 16, data.starts(with: "Ogawa".utf8) else { throw ExchangeError.invalidInput("This is not an Alembic file.") }
        guard data[data.startIndex + 5] == 0xff else { throw ExchangeError.invalidInput("The Alembic file is not finished. The program that writes it may still be running, or it stopped early.") }
        guard data[data.startIndex + 6] == 0, data[data.startIndex + 7] == 1 else { throw ExchangeError.unsupportedFeature("The Alembic file has a newer format.") }
        (metadata, top) = ([:], Object(name: "", path: "", metadata: [:], place: 0))
        let root = try group(try number(8), below: UInt64(data.count))
        guard root.count >= 6, root[2] & Self.isDataBit == 0 else { throw Self.damaged }
        for i in [0, 1, 3, 4, 5] where root[i] & Self.isDataBit == 0 { throw Self.damaged }
        guard try bytes(root[0]).count == 4 else { throw Self.damaged }

        let named = Self.dictionary(try bytes(root[3]))
        var cursor = Cursor(try bytes(root[4]))
        while !cursor.isAtEnd {
            _ = try cursor.integer(4)
            let cycle = Double(bitPattern: try cursor.integer(8)), n = Int(try cursor.integer(4))
            guard n > 0, n <= 10_000_000, n * 8 <= cursor.rest else { throw Self.damaged }
            let times = try (0..<n).map { _ in Double(bitPattern: try cursor.integer(8)) }
            guard times.allSatisfy({ $0.isFinite && abs($0) <= 1e9 }), zip(times, times.dropFirst()).allSatisfy({ $0 <= $1 }), cycle > 0 else { throw Self.damaged }
            samplings.append(Sampling(cycle: cycle < 1e9 ? cycle : nil, times: times))
        }
        guard !samplings.isEmpty else { throw Self.damaged }
        shared = [[:]]
        cursor = Cursor(try bytes(root[5]))
        while !cursor.isAtEnd { shared.append(Self.dictionary(try cursor.data(Int(try cursor.integer(1))))) }
        // Set again now that the tables are read.
        metadata = named
        top = Object(name: "", path: "", metadata: [:], place: root[2])
    }

    static let damaged = ExchangeError.invalidInput("The Alembic file is damaged. Copy or export it again.")

    // MARK: - Objects and properties

    func children(_ object: Object) throws -> [Object] {
        let list = try group(object.place, below: nil)
        guard list.count >= 2, let last = list.last, last & Self.isDataBit != 0 else { return [] }
        let header = try bytes(last)
        // The end holds two check sums.
        guard header.count >= 32 else { return [] }
        var cursor = Cursor(header.prefix(header.count - 32)), result = [Object](), index = 1
        while !cursor.isAtEnd {
            let name = try cursor.text(Int(try cursor.integer(4))), code = Int(try cursor.integer(1))
            let metadata = code == 255 ? Self.dictionary(try cursor.data(Int(try cursor.integer(4)))) : try table(code)
            count += 1
            guard index < list.count - 1, count <= Self.maximumObjects else { throw count > Self.maximumObjects ? ExchangeError.invalidInput("The Alembic file has more than 100,000 objects.") : Self.damaged }
            guard list[index] & Self.isDataBit == 0, list[index] < object.place else { throw Self.damaged }
            result.append(Object(name: name, path: object.path + "/" + name, metadata: metadata, place: list[index]))
            index += 1
        }
        return result
    }

    func properties(_ object: Object) throws -> [String: Property] {
        guard let first = try group(object.place, below: nil).first, first & Self.isDataBit == 0 else { return [:] }
        return try properties(at: first)
    }

    func properties(_ compound: Property?) throws -> [String: Property] {
        guard let compound, compound.kind == .compound else { return [:] }
        return try properties(at: compound.place)
    }

    private func properties(at place: UInt64) throws -> [String: Property] {
        let list = try group(place, below: nil)
        guard let last = list.last, last & Self.isDataBit != 0 else { return [:] }
        var cursor = Cursor(try bytes(last)), result = [String: Property](), index = 0
        while !cursor.isAtEnd {
            let info = Int(try cursor.integer(4)), width = 1 << ((info >> 2) & 3)
            guard width <= 4, index < list.count - 1, list[index] & Self.isDataBit == 0, list[index] < place || list[index] == 0 else { throw Self.damaged }
            func read() throws -> Int { Int(try cursor.integer(width)) }
            var count = 0, first = 0, end = 0, sampling = 0
            if info & 3 != 0 {
                count = try read()
                if info & 0x200 != 0 { first = try read(); end = try read() } else if info & 0x800 == 0 { first = 1; end = count - 1 }
                if info & 0x100 != 0 { sampling = try read() }
            }
            let name = try cursor.text(try read()), code = (info >> 20) & 255
            let metadata = code == 255 ? Self.dictionary(try cursor.data(try read())) : try table(code)
            guard samplings.indices.contains(sampling), first >= 0, end <= max(0, count - 1), first <= end || end <= 0 else { throw Self.damaged }
            let kind: Kind = info & 3 == 0 ? .compound : info & 3 == 1 ? .scalar : .array
            result[name] = Property(name: name, metadata: metadata, kind: kind, type: (info >> 4) & 15, extent: max(1, (info >> 12) & 255), count: count,
                                    first: first, last: max(0, end), sampling: samplings[sampling],
                                    children: kind == .compound ? [] : try group(list[index], below: nil), place: list[index])
            index += 1
        }
        return result
    }

    // MARK: - Values

    private static let widths = [1, 1, 1, 2, 2, 4, 4, 8, 8, 2, 4, 8]

    /// The bytes of one sample, without its check sum.
    private func sample(_ property: Property, _ index: Int) throws -> Data {
        guard property.kind != .compound, property.count > 0 else { return Data() }
        let place = property.stored(index) * (property.kind == .array ? 2 : 1)
        guard property.children.indices.contains(place) else { throw Self.damaged }
        let all = try bytes(property.children[place])
        guard all.count >= 16 else { return Data() }
        return all.dropFirst(16)
    }

    func numbers(_ property: Property?, _ index: Int = 0) throws -> [Double] {
        guard let property, property.type < Self.widths.count else { return [] }
        let raw = try sample(property, index), width = Self.widths[property.type]
        guard raw.count % width == 0 else { throw Self.damaged }
        return raw.withUnsafeBytes { p in
            (0..<raw.count / width).map { i in
                let at = i * width
                switch property.type {
                case 0, 1: return Double(p[at])
                case 2: return Double(Int8(bitPattern: p[at]))
                case 3: return Double(UInt16(littleEndian: p.loadUnaligned(fromByteOffset: at, as: UInt16.self)))
                case 4: return Double(Int16(littleEndian: p.loadUnaligned(fromByteOffset: at, as: Int16.self)))
                case 5: return Double(UInt32(littleEndian: p.loadUnaligned(fromByteOffset: at, as: UInt32.self)))
                case 6: return Double(Int32(littleEndian: p.loadUnaligned(fromByteOffset: at, as: Int32.self)))
                case 7: return Double(UInt64(littleEndian: p.loadUnaligned(fromByteOffset: at, as: UInt64.self)))
                case 8: return Double(Int64(littleEndian: p.loadUnaligned(fromByteOffset: at, as: Int64.self)))
                case 9: return Double(Float16(bitPattern: UInt16(littleEndian: p.loadUnaligned(fromByteOffset: at, as: UInt16.self))))
                case 10: return Double(Float(bitPattern: UInt32(littleEndian: p.loadUnaligned(fromByteOffset: at, as: UInt32.self))))
                default: return Double(bitPattern: UInt64(littleEndian: p.loadUnaligned(fromByteOffset: at, as: UInt64.self)))
                }
            }
        }
    }

    func integers(_ property: Property?, _ index: Int = 0) throws -> [Int] { try numbers(property, index).map { $0.isFinite && abs($0) < 1e15 ? Int($0) : -1 } }

    /// Points in single precision, the usual case, are read without a detour.
    func triples(_ property: Property?, _ index: Int = 0) throws -> [SIMD3<Double>] {
        guard let property else { return [] }
        guard property.type == 10 else {
            let n = try numbers(property, index)
            return stride(from: 0, to: n.count - n.count % 3, by: 3).map { SIMD3(n[$0], n[$0 + 1], n[$0 + 2]) }
        }
        let raw = try sample(property, index)
        guard raw.count % 12 == 0 else { throw Self.damaged }
        return raw.withUnsafeBytes { p in
            (0..<raw.count / 12).map { i in
                func value(_ axis: Int) -> Double { Double(Float(bitPattern: UInt32(littleEndian: p.loadUnaligned(fromByteOffset: i * 12 + axis * 4, as: UInt32.self)))) }
                return SIMD3(value(0), value(1), value(2))
            }
        }
    }

    func text(_ property: Property?) throws -> String? {
        guard let property, property.type == 12 else { return nil }
        return String(data: try sample(property, 0).prefix { $0 != 0 }, encoding: .utf8)
    }

    // MARK: - Bytes

    private struct Cursor {
        private let data: Data
        private var offset: Int
        init(_ data: Data) { self.data = data; offset = data.startIndex }
        var isAtEnd: Bool { offset >= data.endIndex }
        var rest: Int { data.endIndex - offset }

        mutating func integer(_ width: Int) throws -> UInt64 {
            guard width <= rest else { throw AlembicArchive.damaged }
            defer { offset += width }
            return (0..<width).reduce(0) { $0 | UInt64(data[offset + $1]) << (UInt64($1) * 8) }
        }

        mutating func data(_ count: Int) throws -> Data {
            guard count >= 0, count <= rest else { throw AlembicArchive.damaged }
            defer { offset += count }
            return data[offset..<offset + count]
        }

        mutating func text(_ count: Int) throws -> String { String(decoding: try data(count), as: UTF8.self) }
    }

    private func table(_ code: Int) throws -> [String: String] {
        guard shared.indices.contains(code) else { throw Self.damaged }
        return shared[code]
    }

    private static func dictionary(_ data: Data) -> [String: String] {
        var result = [String: String]()
        for part in String(decoding: data, as: UTF8.self).split(separator: ";") {
            guard let equal = part.firstIndex(of: "=") else { continue }
            result[String(part[..<equal])] = String(part[part.index(after: equal)...])
        }
        return result
    }

    private func number(_ offset: UInt64) throws -> UInt64 {
        guard offset <= UInt64(data.count), UInt64(data.count) - offset >= 8 else { throw Self.damaged }
        return data.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: Int(offset), as: UInt64.self)) }
    }

    /// Everything in a group was written before the group itself, so following places can never go round in circles.
    private func group(_ place: UInt64, below limit: UInt64?) throws -> [UInt64] {
        guard place != 0 else { return [] }
        guard limit.map({ place < $0 }) ?? true else { throw Self.damaged }
        let n = try number(place)
        guard n <= (UInt64(data.count) - place - 8) / 8 else { throw Self.damaged }
        return data.withUnsafeBytes { p in (0..<Int(n)).map { UInt64(littleEndian: p.loadUnaligned(fromByteOffset: Int(place) + 8 + $0 * 8, as: UInt64.self)) } }
    }

    private func bytes(_ child: UInt64) throws -> Data {
        guard child & Self.isDataBit != 0 else { throw Self.damaged }
        let place = child & ~Self.isDataBit
        guard place != 0 else { return Data() }
        let n = try number(place)
        guard n <= UInt64(data.count) - place - 8 else { throw Self.damaged }
        let start = data.startIndex + Int(place) + 8
        return data[start..<start + Int(n)]
    }
}
