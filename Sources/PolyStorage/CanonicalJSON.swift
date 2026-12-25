import Foundation
import simd
import PolyCore

// MARK: - Canonical JSON Value

/// Lossless, strict, Sendable JSON value preserving exact integer and finite floating-point representations.
public enum CanonicalJSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case int64(Int64)
    case uint64(UInt64)
    case double(Double)
    case string(String)
    case array([CanonicalJSONValue])
    case object([String: CanonicalJSONValue])

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var int64Value: Int64? {
        switch self {
        case .int64(let v): return v
        case .uint64(let u): return u <= UInt64(Int64.max) ? Int64(u) : nil
        default: return nil
        }
    }

    public var intValue: Int? {
        guard let v = int64Value else { return nil }
        return Int(exactly: v)
    }

    public var uint64Value: UInt64? {
        switch self {
        case .uint64(let u): return u
        case .int64(let i): return i >= 0 ? UInt64(i) : nil
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d.isFinite ? d : nil
        case .int64(let i): return Double(i)
        case .uint64(let u): return Double(u)
        default: return nil
        }
    }

    public var arrayValue: [CanonicalJSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var objectValue: [String: CanonicalJSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    // MARK: - Decimal String Helpers for 64-bit Ticks & Element IDs (DOC-01)

    public static func decimalString(_ value: Int64) -> CanonicalJSONValue {
        .string(String(value))
    }

    public static func decimalString(_ value: UInt64) -> CanonicalJSONValue {
        .string(String(value))
    }

    /// Strictly parses canonical base-10 signed 64-bit integer strings (`^(0|-?[1-9][0-9]{0,18})$`).
    public static func parseInt64DecimalString(_ s: String) -> Int64? {
        guard !s.isEmpty else { return nil }
        let bytes = Array(s.utf8)
        var start = 0
        if bytes[0] == 0x2D { // '-'
            guard bytes.count >= 2 else { return nil }
            if bytes[1] == 0x30 { return nil } // reject "-0" or "-01"
            start = 1
        } else if bytes[0] == 0x30 {
            return bytes.count == 1 ? 0 : nil // reject "01"
        }
        for i in start..<bytes.count {
            guard bytes[i] >= 0x30 && bytes[i] <= 0x39 else { return nil }
        }
        return Int64(s)
    }

    /// Strictly parses canonical base-10 unsigned 64-bit integer strings (`^(0|[1-9][0-9]{0,19})$`).
    public static func parseUInt64DecimalString(_ s: String) -> UInt64? {
        guard !s.isEmpty else { return nil }
        let bytes = Array(s.utf8)
        if bytes[0] == 0x30 {
            return bytes.count == 1 ? 0 : nil
        }
        for b in bytes {
            guard b >= 0x30 && b <= 0x39 else { return nil }
        }
        return UInt64(s)
    }

    // MARK: - Vector Helpers

    public static func vec3(_ v: SIMD3<Double>) -> CanonicalJSONValue {
        .array([.double(v.x), .double(v.y), .double(v.z)])
    }

    public static func vec4(_ v: SIMD4<Double>) -> CanonicalJSONValue {
        .array([.double(v.x), .double(v.y), .double(v.z), .double(v.w)])
    }

    public static func quat(_ q: Quatd) -> CanonicalJSONValue {
        .array([.double(q.x), .double(q.y), .double(q.z), .double(q.w)])
    }

    public func asVec3(member: String, path: String) throws -> SIMD3<Double> {
        guard case .array(let arr) = self, arr.count == 3 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Expected 3-element number array at \(path).")
        }
        guard let x = arr[0].doubleValue, let y = arr[1].doubleValue, let z = arr[2].doubleValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Expected finite numbers in vec3 at \(path).")
        }
        return SIMD3<Double>(x, y, z)
    }

    public func asVec4(member: String, path: String) throws -> SIMD4<Double> {
        guard case .array(let arr) = self, arr.count == 4 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Expected 4-element number array at \(path).")
        }
        guard let x = arr[0].doubleValue, let y = arr[1].doubleValue,
              let z = arr[2].doubleValue, let w = arr[3].doubleValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Expected finite numbers in vec4 at \(path).")
        }
        return SIMD4<Double>(x, y, z, w)
    }

    public func asQuat(member: String, path: String) throws -> Quatd {
        let v = try asVec4(member: member, path: path)
        return Quatd(x: v.x, y: v.y, z: v.z, w: v.w)
    }
}

// MARK: - Strict UTF-8 Validator (RFC 3629)

public enum StrictUTF8Validator {
    /// Returns `true` iff `data` is strictly valid UTF-8 (no overlong sequences, no surrogates, no > U+10FFFF).
    public static func isValidUTF8(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            let count = bytes.count
            var i = 0
            while i < count {
                let b0 = bytes[i]
                if b0 <= 0x7F {
                    i += 1
                } else if b0 >= 0xC2 && b0 <= 0xDF {
                    guard i + 1 < count else { return false }
                    let b1 = bytes[i + 1]
                    guard (b1 & 0xC0) == 0x80 else { return false }
                    i += 2
                } else if b0 == 0xE0 {
                    guard i + 2 < count else { return false }
                    let b1 = bytes[i + 1], b2 = bytes[i + 2]
                    guard b1 >= 0xA0 && b1 <= 0xBF && (b2 & 0xC0) == 0x80 else { return false }
                    i += 3
                } else if (b0 >= 0xE1 && b0 <= 0xEC) || (b0 >= 0xEE && b0 <= 0xEF) {
                    guard i + 2 < count else { return false }
                    let b1 = bytes[i + 1], b2 = bytes[i + 2]
                    guard (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 else { return false }
                    i += 3
                } else if b0 == 0xED {
                    // Exclude UTF-16 surrogates U+D800..U+DFFF (b1 must be 0x80..0x9F)
                    guard i + 2 < count else { return false }
                    let b1 = bytes[i + 1], b2 = bytes[i + 2]
                    guard b1 >= 0x80 && b1 <= 0x9F && (b2 & 0xC0) == 0x80 else { return false }
                    i += 3
                } else if b0 == 0xF0 {
                    guard i + 3 < count else { return false }
                    let b1 = bytes[i + 1], b2 = bytes[i + 2], b3 = bytes[i + 3]
                    guard b1 >= 0x90 && b1 <= 0xBF && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 else { return false }
                    i += 4
                } else if b0 >= 0xF1 && b0 <= 0xF3 {
                    guard i + 3 < count else { return false }
                    let b1 = bytes[i + 1], b2 = bytes[i + 2], b3 = bytes[i + 3]
                    guard (b1 & 0xC0) == 0x80 && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 else { return false }
                    i += 4
                } else if b0 == 0xF4 {
                    guard i + 3 < count else { return false }
                    let b1 = bytes[i + 1], b2 = bytes[i + 2], b3 = bytes[i + 3]
                    guard b1 >= 0x80 && b1 <= 0x8F && (b2 & 0xC0) == 0x80 && (b3 & 0xC0) == 0x80 else { return false }
                    i += 4
                } else {
                    return false
                }
            }
            return true
        }
    }
}

// MARK: - Strict RFC 8259 JSON Parser (Rejects Duplicate Keys, Invalid UTF-8, Over-Depth, Non-Finite)

public enum CanonicalJSONParser {
    /// Parses untrusted JSON bytes strictly per `DOC-02`:
    /// enforces byte limit, strict UTF-8, max nesting depth, and rejects duplicate object keys.
    public static func parse(
        data: Data,
        memberName: String = "<json>",
        limits: StorageLimits = .default
    ) throws -> CanonicalJSONValue {
        if data.count > limits.maxJSONMemberBytes {
            throw StorageError.limitExceeded(
                kind: "jsonMemberBytes",
                measured: UInt64(data.count),
                limit: UInt64(limits.maxJSONMemberBytes),
                member: memberName
            )
        }
        guard StrictUTF8Validator.isValidUTF8(data) else {
            throw StorageError.invalidUTF8(member: memberName)
        }
        let bytes = Array(data)
        var parser = ByteJSONParser(bytes: bytes, memberName: memberName, maxDepth: limits.maxJSONNestingDepth)
        let value = try parser.parseRoot()
        return value
    }

    public static func parseObject(
        data: Data,
        memberName: String = "<json>",
        limits: StorageLimits = .default
    ) throws -> [String: CanonicalJSONValue] {
        let value = try parse(data: data, memberName: memberName, limits: limits)
        guard case .object(let dict) = value else {
            throw StorageError.schemaValidationFailed(member: memberName, detail: "Expected top-level JSON object.")
        }
        return dict
    }

    /// Validates raw JSON bytes strictly and decodes a `Decodable` type.
    public static func validateAndDecode<T: Decodable>(
        _ type: T.Type,
        from data: Data,
        memberName: String = "<json>",
        limits: StorageLimits = .default
    ) throws -> T {
        _ = try parse(data: data, memberName: memberName, limits: limits)
        let decoder = JSONDecoder()
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw StorageError.schemaValidationFailed(member: memberName, detail: error.localizedDescription)
        }
    }
}

/// One step down into a JSON value. Messages spell the whole way out, such as `$.objects[3].name`.
private enum JSONStep {
    case key(String)
    case index(Int)
}

extension [JSONStep] {
    fileprivate var path: String {
        reduce(into: "$") { text, step in
            switch step {
            case .key(let key): text += "." + key
            case .index(let index): text += "[\(index)]"
            }
        }
    }
}

private struct ByteJSONParser {
    let bytes: [UInt8]
    let count: Int
    let memberName: String
    let maxDepth: Int
    var index: Int = 0
    var depth: Int = 0
    var trail: [JSONStep] = []
    /// Only errors read this. A big scene has a million values, so none of them carries its own path.
    var path: String { trail.path }

    init(bytes: [UInt8], memberName: String, maxDepth: Int) {
        self.bytes = bytes
        self.count = bytes.count
        self.memberName = memberName
        self.maxDepth = maxDepth
    }

    mutating func parseRoot() throws -> CanonicalJSONValue {
        skipWhitespace()
        guard index < count else {
            throw StorageError.malformedJSON(member: memberName, detail: "Empty JSON input.")
        }
        let value = try parseValue()
        skipWhitespace()
        if index < count {
            throw StorageError.malformedJSON(member: memberName, detail: "Unexpected trailing byte at offset \(index).")
        }
        return value
    }

    private mutating func skipWhitespace() {
        while index < count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0A, 0x0D:
                index += 1
            default:
                return
            }
        }
    }

    private mutating func parseValue() throws -> CanonicalJSONValue {
        skipWhitespace()
        guard index < count else {
            throw StorageError.malformedJSON(member: memberName, detail: "Unexpected end of JSON at \(path).")
        }
        switch bytes[index] {
        case 0x7B: // '{'
            return try parseObject()
        case 0x5B: // '['
            return try parseArray()
        case 0x22: // '"'
            return .string(try parseString())
        case 0x74: // 't'
            try consumeLiteral([0x74, 0x72, 0x75, 0x65], name: "true")
            return .bool(true)
        case 0x66: // 'f'
            try consumeLiteral([0x66, 0x61, 0x6C, 0x73, 0x65], name: "false")
            return .bool(false)
        case 0x6E: // 'n'
            try consumeLiteral([0x6E, 0x75, 0x6C, 0x6C], name: "null")
            return .null
        case 0x2D, 0x30...0x39:
            return try parseNumber()
        default:
            throw StorageError.malformedJSON(
                member: memberName,
                detail: "Unexpected character 0x\(String(bytes[index], radix: 16)) at \(path) (offset \(index))."
            )
        }
    }

    private mutating func parseObject() throws -> CanonicalJSONValue {
        depth += 1
        if depth > maxDepth {
            throw StorageError.limitExceeded(
                kind: "jsonNestingDepth",
                measured: UInt64(depth),
                limit: UInt64(maxDepth),
                member: memberName
            )
        }
        defer { depth -= 1 }

        index += 1 // consume '{'
        skipWhitespace()

        var dict: [String: CanonicalJSONValue] = [:]
        if index < count && bytes[index] == 0x7D { // '}'
            index += 1
            return .object(dict)
        }

        while true {
            skipWhitespace()
            guard index < count && bytes[index] == 0x22 else {
                throw StorageError.malformedJSON(member: memberName, detail: "Expected string key in object at \(path).")
            }
            let key = try parseString()
            if dict[key] != nil {
                throw StorageError.duplicateJSONKey(member: memberName, key: key, path: path)
            }

            skipWhitespace()
            guard index < count && bytes[index] == 0x3A else { // ':'
                throw StorageError.malformedJSON(member: memberName, detail: "Expected ':' after key '\(key)' at \(path).")
            }
            index += 1

            trail.append(.key(key))
            let value = try parseValue()
            trail.removeLast()
            dict[key] = value

            skipWhitespace()
            guard index < count else {
                throw StorageError.malformedJSON(member: memberName, detail: "Unterminated JSON object at \(path).")
            }
            if bytes[index] == 0x2C { // ','
                index += 1
                continue
            } else if bytes[index] == 0x7D { // '}'
                index += 1
                return .object(dict)
            } else {
                throw StorageError.malformedJSON(member: memberName, detail: "Expected ',' or '}' in object at \(path).")
            }
        }
    }

    private mutating func parseArray() throws -> CanonicalJSONValue {
        depth += 1
        if depth > maxDepth {
            throw StorageError.limitExceeded(
                kind: "jsonNestingDepth",
                measured: UInt64(depth),
                limit: UInt64(maxDepth),
                member: memberName
            )
        }
        defer { depth -= 1 }

        index += 1 // consume '['
        skipWhitespace()

        var elements: [CanonicalJSONValue] = []
        if index < count && bytes[index] == 0x5D { // ']'
            index += 1
            return .array(elements)
        }

        var elementIndex = 0
        while true {
            trail.append(.index(elementIndex))
            let value = try parseValue()
            trail.removeLast()
            elements.append(value)
            elementIndex += 1

            skipWhitespace()
            guard index < count else {
                throw StorageError.malformedJSON(member: memberName, detail: "Unterminated JSON array at \(path).")
            }
            if bytes[index] == 0x2C { // ','
                index += 1
                continue
            } else if bytes[index] == 0x5D { // ']'
                index += 1
                return .array(elements)
            } else {
                throw StorageError.malformedJSON(member: memberName, detail: "Expected ',' or ']' in array at \(path).")
            }
        }
    }

    private mutating func parseString() throws -> String {
        index += 1 // consume '"'
        let start = index

        // Fast path for unescaped strings
        var scan = index
        var hasEscape = false
        while scan < count {
            let b = bytes[scan]
            if b == 0x22 { // '"'
                if !hasEscape {
                    let result = String(decoding: bytes[start..<scan], as: UTF8.self)
                    index = scan + 1
                    return result
                }
                break
            } else if b == 0x5C { // '\'
                hasEscape = true
                break
            } else if b < 0x20 {
                throw StorageError.malformedJSON(member: memberName, detail: "Unescaped control character in string at \(path).")
            }
            scan += 1
        }

        // Slow path with escape handling
        var outBytes: [UInt8] = []
        if scan > start {
            outBytes.append(contentsOf: bytes[start..<scan])
        }
        index = scan

        while index < count {
            let b = bytes[index]
            if b == 0x22 { // '"'
                index += 1
                return String(decoding: outBytes, as: UTF8.self)
            } else if b == 0x5C { // '\'
                index += 1
                guard index < count else {
                    throw StorageError.malformedJSON(member: memberName, detail: "Unterminated escape sequence in string at \(path).")
                }
                let esc = bytes[index]
                index += 1
                switch esc {
                case 0x22: outBytes.append(0x22) // \"
                case 0x5C: outBytes.append(0x5C) // \\
                case 0x2F: outBytes.append(0x2F) // \/
                case 0x62: outBytes.append(0x08) // \b
                case 0x66: outBytes.append(0x0C) // \f
                case 0x6E: outBytes.append(0x0A) // \n
                case 0x72: outBytes.append(0x0D) // \r
                case 0x74: outBytes.append(0x09) // \t
                case 0x75: // \uXXXX
                    let codeUnit = try parseHex4()
                    let scalarValue: UInt32
                    if codeUnit >= 0xD800 && codeUnit <= 0xDBFF {
                        // High surrogate must be followed by \uXXXX low surrogate
                        guard index + 6 <= count,
                              bytes[index] == 0x5C,
                              bytes[index + 1] == 0x75 else {
                            throw StorageError.malformedJSON(member: memberName, detail: "Lone UTF-16 high surrogate in string at \(path).")
                        }
                        index += 2
                        let lowUnit = try parseHex4()
                        guard lowUnit >= 0xDC00 && lowUnit <= 0xDFFF else {
                            throw StorageError.malformedJSON(member: memberName, detail: "Invalid UTF-16 surrogate pair in string at \(path).")
                        }
                        scalarValue = 0x10000 + ((UInt32(codeUnit - 0xD800) << 10) | UInt32(lowUnit - 0xDC00))
                    } else if codeUnit >= 0xDC00 && codeUnit <= 0xDFFF {
                        throw StorageError.malformedJSON(member: memberName, detail: "Unexpected UTF-16 low surrogate in string at \(path).")
                    } else {
                        scalarValue = UInt32(codeUnit)
                    }
                    guard let scalar = UnicodeScalar(scalarValue) else {
                        throw StorageError.malformedJSON(member: memberName, detail: "Invalid Unicode scalar in string at \(path).")
                    }
                    for utf8Byte in String(scalar).utf8 {
                        outBytes.append(utf8Byte)
                    }
                default:
                    throw StorageError.malformedJSON(member: memberName, detail: "Invalid escape character in string at \(path).")
                }
            } else if b < 0x20 {
                throw StorageError.malformedJSON(member: memberName, detail: "Unescaped control character in string at \(path).")
            } else {
                outBytes.append(b)
                index += 1
            }
        }

        throw StorageError.malformedJSON(member: memberName, detail: "Unterminated string literal at \(path).")
    }

    private mutating func parseHex4() throws -> UInt16 {
        guard index + 4 <= count else {
            throw StorageError.malformedJSON(member: memberName, detail: "Truncated \\uXXXX escape at \(path).")
        }
        var value: UInt16 = 0
        for _ in 0..<4 {
            let b = bytes[index]
            index += 1
            let nibble: UInt16
            if b >= 0x30 && b <= 0x39 {
                nibble = UInt16(b - 0x30)
            } else if b >= 0x41 && b <= 0x46 {
                nibble = UInt16(b - 0x41 + 10)
            } else if b >= 0x61 && b <= 0x66 {
                nibble = UInt16(b - 0x61 + 10)
            } else {
                throw StorageError.malformedJSON(member: memberName, detail: "Invalid hex digit in \\uXXXX escape at \(path).")
            }
            value = (value << 4) | nibble
        }
        return value
    }

    private mutating func consumeLiteral(_ expected: [UInt8], name: String) throws {
        guard index + expected.count <= count else {
            throw StorageError.malformedJSON(member: memberName, detail: "Truncated literal '\(name)' at \(path).")
        }
        for i in 0..<expected.count {
            if bytes[index + i] != expected[i] {
                throw StorageError.malformedJSON(member: memberName, detail: "Invalid literal (expected '\(name)') at \(path).")
            }
        }
        index += expected.count
    }

    private mutating func parseNumber() throws -> CanonicalJSONValue {
        let start = index
        var isNegative = false
        var isFloat = false

        if bytes[index] == 0x2D { // '-'
            isNegative = true
            index += 1
            guard index < count else {
                throw StorageError.malformedJSON(member: memberName, detail: "Incomplete negative number at \(path).")
            }
        }

        // Integer part
        if bytes[index] == 0x30 { // '0'
            index += 1
            if index < count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
                throw StorageError.malformedJSON(member: memberName, detail: "Leading zero in JSON number at \(path).")
            }
        } else if bytes[index] >= 0x31 && bytes[index] <= 0x39 {
            index += 1
            while index < count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
                index += 1
            }
        } else {
            throw StorageError.malformedJSON(member: memberName, detail: "Invalid number syntax at \(path).")
        }

        // Fraction part
        if index < count && bytes[index] == 0x2E { // '.'
            isFloat = true
            index += 1
            guard index < count && bytes[index] >= 0x30 && bytes[index] <= 0x39 else {
                throw StorageError.malformedJSON(member: memberName, detail: "Expected digit after decimal point at \(path).")
            }
            while index < count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
                index += 1
            }
        }

        // Exponent part
        if index < count && (bytes[index] == 0x65 || bytes[index] == 0x45) { // 'e' or 'E'
            isFloat = true
            index += 1
            if index < count && (bytes[index] == 0x2B || bytes[index] == 0x2D) {
                index += 1
            }
            guard index < count && bytes[index] >= 0x30 && bytes[index] <= 0x39 else {
                throw StorageError.malformedJSON(member: memberName, detail: "Expected digit in exponent at \(path).")
            }
            while index < count && bytes[index] >= 0x30 && bytes[index] <= 0x39 {
                index += 1
            }
        }

        let token = String(decoding: bytes[start..<index], as: UTF8.self)
        if !isFloat {
            if isNegative {
                if let i64 = Int64(token) {
                    return .int64(i64)
                }
            } else {
                if let i64 = Int64(token) {
                    return .int64(i64)
                }
                if let u64 = UInt64(token) {
                    return .uint64(u64)
                }
            }
        }

        guard let dbl = Double(token), dbl.isFinite else {
            throw StorageError.nonFiniteNumber(member: memberName, path: path)
        }
        return .double(dbl == 0.0 ? 0.0 : dbl)
    }
}

// MARK: - Canonical UTF-8 JSON Encoder

/// Encodes `CanonicalJSONValue` as deterministic UTF-8 JSON with sorted object keys and finite numbers (`DOC-01`).
public enum CanonicalJSONEncoder {
    public static func encode(
        _ value: CanonicalJSONValue,
        memberName: String = "<json>",
        limits: StorageLimits = .default
    ) throws -> Data {
        var buffer: [UInt8] = []
        buffer.reserveCapacity(1024)
        var trail: [JSONStep] = []
        try writeValue(value, to: &buffer, memberName: memberName, trail: &trail, depth: 0, maxDepth: limits.maxJSONNestingDepth)
        if buffer.count > limits.maxJSONMemberBytes {
            throw StorageError.limitExceeded(
                kind: "jsonMemberBytes",
                measured: UInt64(buffer.count),
                limit: UInt64(limits.maxJSONMemberBytes),
                member: memberName
            )
        }
        return Data(buffer)
    }

    private static func writeValue(
        _ value: CanonicalJSONValue,
        to out: inout [UInt8],
        memberName: String,
        trail: inout [JSONStep],
        depth: Int,
        maxDepth: Int
    ) throws {
        switch value {
        case .null:
            out.append(contentsOf: [0x6E, 0x75, 0x6C, 0x6C]) // null
        case .bool(let b):
            if b {
                out.append(contentsOf: [0x74, 0x72, 0x75, 0x65]) // true
            } else {
                out.append(contentsOf: [0x66, 0x61, 0x6C, 0x73, 0x65]) // false
            }
        case .int64(let i):
            out.append(contentsOf: String(i).utf8)
        case .uint64(let u):
            out.append(contentsOf: String(u).utf8)
        case .double(let d):
            guard d.isFinite else {
                throw StorageError.nonFiniteNumber(member: memberName, path: trail.path)
            }
            let normalized = (d == 0.0) ? 0.0 : d
            out.append(contentsOf: formatFiniteDouble(normalized).utf8)
        case .string(let s):
            writeString(s, to: &out)
        case .array(let elements):
            let nextDepth = depth + 1
            if nextDepth > maxDepth {
                throw StorageError.limitExceeded(
                    kind: "jsonNestingDepth",
                    measured: UInt64(nextDepth),
                    limit: UInt64(maxDepth),
                    member: memberName
                )
            }
            out.append(0x5B) // '['
            for (idx, elem) in elements.enumerated() {
                if idx > 0 { out.append(0x2C) } // ','
                trail.append(.index(idx))
                try writeValue(elem, to: &out, memberName: memberName, trail: &trail, depth: nextDepth, maxDepth: maxDepth)
                trail.removeLast()
            }
            out.append(0x5D) // ']'
        case .object(let dict):
            let nextDepth = depth + 1
            if nextDepth > maxDepth {
                throw StorageError.limitExceeded(
                    kind: "jsonNestingDepth",
                    measured: UInt64(nextDepth),
                    limit: UInt64(maxDepth),
                    member: memberName
                )
            }
            out.append(0x7B) // '{'
            let sortedKeys = dict.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            for (idx, key) in sortedKeys.enumerated() {
                if idx > 0 { out.append(0x2C) } // ','
                writeString(key, to: &out)
                out.append(0x3A) // ':'
                trail.append(.key(key))
                try writeValue(dict[key]!, to: &out, memberName: memberName, trail: &trail, depth: nextDepth, maxDepth: maxDepth)
                trail.removeLast()
            }
            out.append(0x7D) // '}'
        }
    }

    private static func formatFiniteDouble(_ d: Double) -> String {
        if d == 0.0 { return "0" }
        // If it is an exact integer within safe exact-double range, emit without trailing ".0" when clean,
        // otherwise Swift's String(d) emits shortest exact IEEE-754 round-trippable decimal.
        if d.rounded(.towardZero) == d && abs(d) < 9_007_199_254_740_992.0 {
            return String(Int64(d))
        }
        return String(d)
    }

    private static func writeString(_ s: String, to out: inout [UInt8]) {
        out.append(0x22) // '"'
        for byte in s.utf8 {
            switch byte {
            case 0x22: // '"'
                out.append(0x5C); out.append(0x22)
            case 0x5C: // '\'
                out.append(0x5C); out.append(0x5C)
            case 0x08: // '\b'
                out.append(0x5C); out.append(0x62)
            case 0x0C: // '\f'
                out.append(0x5C); out.append(0x66)
            case 0x0A: // '\n'
                out.append(0x5C); out.append(0x6E)
            case 0x0D: // '\r'
                out.append(0x5C); out.append(0x72)
            case 0x09: // '\t'
                out.append(0x5C); out.append(0x74)
            case 0x00..<0x20:
                let hex = String(format: "\\u%04x", byte)
                out.append(contentsOf: hex.utf8)
            default:
                out.append(byte)
            }
        }
        out.append(0x22) // '"'
    }
}

extension CanonicalJSONValue {
    /// True when every object member here also exists at the same place in `known`.
    func hasOnlyKeys(of known: CanonicalJSONValue) -> Bool {
        switch (self, known) {
        case (.object(let a), .object(let b)): return a.allSatisfy { key, value in b[key].map(value.hasOnlyKeys(of:)) ?? false }
        case (.array(let a), .array(let b)): return a.count == b.count && zip(a, b).allSatisfy { $0.hasOnlyKeys(of: $1) }
        default: return true
        }
    }
}
