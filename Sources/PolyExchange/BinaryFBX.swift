import Foundation
import simd
import zlib

// Binary FBX records. The reader turns bytes into nodes and nothing else: paths, links
// and scripts never trigger I/O. FBXImporter.swift builds a document from the nodes and
// FBXScene.swift writes scenes with the same records.
enum FBXValue {
    case text(String), int(Int32), id(Int64), real(Double), raw(Data), array(UInt8,Data)

    static func reals(_ values: some Sequence<Double>) -> FBXValue {
        var data = Data()
        for value in values { data.appendLE(value.bitPattern) }
        return .array(100, data)
    }

    static func floats(_ values: some Sequence<Double>) -> FBXValue {
        var data = Data()
        for value in values { data.appendLE(Float(value).bitPattern) }
        return .array(102, data)
    }

    static func ints(_ values: some Sequence<Int>) -> FBXValue {
        var data = Data()
        for value in values { data.appendLE(Int32(truncatingIfNeeded: value)) }
        return .array(105, data)
    }

    static func longs(_ values: some Sequence<Int64>) -> FBXValue {
        var data = Data()
        for value in values { data.appendLE(value) }
        return .array(108, data)
    }

    var number: Double? {
        switch self {
        case .int(let n): return Double(n)
        case .id(let n): return Double(n)
        case .real(let n): return n
        default: return nil
        }
    }

    var integer: Int64? {
        switch self {
        case .int(let n): return Int64(n)
        case .id(let n): return n
        default: return nil
        }
    }

    var string: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    /// Bytes per element of an array record. Nil for a type that holds no numbers.
    static func width(_ kind: UInt8) -> Int? {
        switch kind {
        case 100, 108: return 8
        case 102, 105: return 4
        case 98, 99: return 1
        default: return nil
        }
    }

    private static func load<T, R>(_ data: Data, _ type: T.Type, _ convert: (T) -> R) -> [R] {
        data.withUnsafeBytes { bytes in
            let count = bytes.count / MemoryLayout<T>.stride
            return [R](unsafeUninitializedCapacity: count) { output, used in
                for i in 0..<count {
                    (output.baseAddress! + i).initialize(to: convert(bytes.loadUnaligned(fromByteOffset: i * MemoryLayout<T>.stride, as: T.self)))
                }
                used = count
            }
        }
    }

    var doubles: [Double] {
        guard case .array(let kind, let data) = self else { return [] }
        switch kind {
        case 100: return Self.load(data, UInt64.self) { Double(bitPattern: UInt64(littleEndian: $0)) }
        case 102: return Self.load(data, UInt32.self) { Double(Float(bitPattern: UInt32(littleEndian: $0))) }
        case 105: return Self.load(data, Int32.self) { Double(Int32(littleEndian: $0)) }
        case 108: return Self.load(data, Int64.self) { Double(Int64(littleEndian: $0)) }
        default: return []
        }
    }

    var longs: [Int64] {
        guard case .array(let kind, let data) = self else { return [] }
        switch kind {
        case 105: return Self.load(data, Int32.self) { Int64(Int32(littleEndian: $0)) }
        case 108: return Self.load(data, Int64.self) { Int64(littleEndian: $0) }
        default: return []
        }
    }

    func append(to buffer: inout Data) {
        switch self {
        case .text(let text):
            buffer.append(83)
            buffer.appendLE(UInt32(text.utf8.count))
            buffer.append(contentsOf: text.utf8)
        case .int(let value): buffer.append(73); buffer.appendLE(value)
        case .id(let value): buffer.append(76); buffer.appendLE(value)
        case .real(let value): buffer.append(68); buffer.appendLE(value.bitPattern)
        case .raw(let data):
            buffer.append(82)
            buffer.appendLE(UInt32(data.count))
            buffer.append(data)
        case .array(let kind, let data):
            buffer.append(kind)
            buffer.appendLE(UInt32(data.count / (kind == 100 || kind == 108 ? 8 : 4)))
            buffer.appendLE(UInt32(0))
            buffer.appendLE(UInt32(data.count))
            buffer.append(data)
        }
    }
}

struct FBXNode {
    static let header = Data("Kaydara FBX Binary  \0\u{1a}\0".utf8)
    let name: String
    var properties: [FBXValue]
    var children: [FBXNode]

    init(_ name: String, _ values: [FBXValue] = [], _ children: [FBXNode] = []) {
        self.name = name
        properties = values
        self.children = children
    }

    subscript(_ name: String) -> FBXNode? { children.first { $0.name == name } }

    func append(to buffer: inout Data) {
        let offset = buffer.count
        buffer.appendLE(UInt32(0))
        buffer.appendLE(UInt32(properties.count))
        buffer.appendLE(UInt32(0))
        buffer.append(UInt8(name.utf8.count))
        buffer.append(contentsOf: name.utf8)
        let start = buffer.count
        for property in properties { property.append(to: &buffer) }
        let size = UInt32(buffer.count - start).littleEndian
        withUnsafeBytes(of: size) { buffer.replaceSubrange((offset+8)..<(offset+12), with: $0) }
        for child in children { child.append(to: &buffer) }
        if !children.isEmpty { buffer.append(Data(repeating: 0,count: 13)) }
        let end = UInt32(buffer.count).littleEndian
        withUnsafeBytes(of: end) { buffer.replaceSubrange(offset..<(offset+4), with: $0) }
    }
}

/// Every count, offset and size in the file is untrusted. Nothing is allocated before
/// its size has been checked against the bytes left or the decoding budget.
struct FBXReader {
    static let fileLimit = 512 << 20
    static let recordLimit = 3_000_000
    /// Bulky records that the importer recomputes or has no use for.
    private static let skipped: Set<String> = [
        "Thumbnail", "Tangents", "TangentsW", "Binormals", "BinormalsW", "NormalsW", "Edges", "Smoothing",
        "PreviewDivisionLevels", "ImageData", "References", "Documents"
    ]

    private var input: PolygonCursor
    private var wide = false
    private var bytesLeft = 1 << 30
    private var records = 0
    private var values = 0

    static func read(_ data: Data) throws -> (version: Int, root: FBXNode) {
        if data.prefix(256).range(of: Data("; FBX".utf8)) != nil {
            throw ExchangeError.unsupportedFeature("This is a text FBX file. Save it again as binary FBX 7.4 or 7.5, then import that file.")
        }
        try ProfileMesh.check(data.starts(with: FBXNode.header), "Expected binary FBX.")
        try ProfileMesh.check(data.count <= fileLimit, "FBX files can be up to 512 MB.")
        // Offsets below count from zero.
        var reader = Self(input: .init(data: data.startIndex == 0 ? data : Data(data), offset: FBXNode.header.count))
        let version = Int(try reader.input.read(UInt32.self))
        guard (7300...7700).contains(version) else {
            throw ExchangeError.unsupportedFeature("This file uses FBX \(version / 1000).\(version / 100 % 10). Save it again as binary FBX 7.3 to 7.7.")
        }
        reader.wide = version >= 7500
        return (version, FBXNode("Root", [], try reader.nodes(until: data.count)))
    }

    private init(input: PolygonCursor) { self.input = input }

    private mutating func word() throws -> Int {
        if !wide { return Int(try input.read(UInt32.self)) }
        let n = try input.read(UInt64.self)
        try ProfileMesh.check(n <= UInt64(Self.fileLimit), "Invalid FBX record offset.")
        return Int(n)
    }

    private mutating func take(_ count: Int) throws -> Data {
        try ProfileMesh.check(count <= input.remaining, "Truncated FBX record.")
        defer { input.offset += count }
        return input.data.subdata(in: input.offset..<(input.offset + count))
    }

    private mutating func value() throws -> FBXValue {
        let tag = try input.read(UInt8.self)
        switch tag {
        case 66, 67: return .int(Int32(try input.read(UInt8.self)))
        case 89: return .int(Int32(try input.read(Int16.self)))
        case 73: return .int(try input.read(Int32.self))
        case 76: return .id(try input.read(Int64.self))
        case 68: return .real(Double(bitPattern: try input.read(UInt64.self)))
        case 70: return .real(Double(Float(bitPattern: try input.read(UInt32.self))))
        case 82: return .raw(try take(Int(try input.read(UInt32.self))))
        case 83:
            let n = Int(try input.read(UInt32.self))
            try ProfileMesh.check(n <= 1 << 20, "Oversized FBX text.")
            return .text(String(decoding: try take(n), as: UTF8.self))
        case 98, 99, 100, 102, 105, 108:
            let count = Int(try input.read(UInt32.self)), encoding = try input.read(UInt32.self)
            let length = Int(try input.read(UInt32.self))
            let size = count * (FBXValue.width(tag) ?? 1)
            // Deflate cannot shrink data by more than about 1,032 times.
            try ProfileMesh.check(size <= bytesLeft && length <= input.remaining && (encoding == 0 || size <= length * 1040),
                                  "An FBX array exceeds the file or its memory budget.")
            bytesLeft -= size
            let payload = try take(length)
            if encoding == 0 {
                try ProfileMesh.check(size == length, "An FBX array has the wrong size.")
                return .array(tag, payload)
            }
            try ProfileMesh.check(encoding == 1, "Unsupported FBX array encoding.")
            guard size > 0 else { return .array(tag, Data()) }
            try Task.checkCancellation()
            var data = Data(count: size)
            var written = UInt(size)
            let status = data.withUnsafeMutableBytes { output in
                payload.withUnsafeBytes { source in
                    uncompress(output.bindMemory(to: UInt8.self).baseAddress, &written,
                               source.bindMemory(to: UInt8.self).baseAddress, UInt(length))
                }
            }
            try ProfileMesh.check(status == Z_OK && written == size, "Corrupt compressed FBX array.")
            return .array(tag, data)
        default: throw ExchangeError.unsupportedFeature("Unsupported FBX property encoding.")
        }
    }

    private mutating func nodes(until bound: Int, depth: Int = 0) throws -> [FBXNode] {
        try ProfileMesh.check(depth < 32, "FBX records are nested too deeply.")
        var result = [FBXNode]()
        while input.offset < bound {
            let end = try word(), count = try word(), length = try word()
            let nameLength = Int(try input.read(UInt8.self))
            if end == 0 {
                try ProfileMesh.check(count == 0 && length == 0 && nameLength == 0, "Invalid FBX record.")
                return result
            }
            let name = String(decoding: try take(nameLength), as: UTF8.self)
            records += 1
            if records % 4096 == 0 { try Task.checkCancellation() }
            try ProfileMesh.check(records <= Self.recordLimit, "The FBX file has too many records.")
            try ProfileMesh.check(length <= input.remaining && end >= input.offset + length && end <= bound, "Invalid FBX record offset.")
            if Self.skipped.contains(name) {
                input.offset = end
                result.append(.init(name))
                continue
            }
            // Every value takes at least two bytes.
            try ProfileMesh.check(count <= length / 2, "Invalid FBX property count.")
            values += count
            try ProfileMesh.check(values <= 20_000_000, "The FBX file has too many values.")
            let start = input.offset
            var properties = [FBXValue]()
            for _ in 0..<count { properties.append(try value()) }
            try ProfileMesh.check(input.offset == start + length, "An FBX record has the wrong size.")
            let children = try nodes(until: end, depth: depth + 1)
            try ProfileMesh.check(input.offset == end, "An FBX record has the wrong size.")
            result.append(.init(name, properties, children))
        }
        return result
    }
}
