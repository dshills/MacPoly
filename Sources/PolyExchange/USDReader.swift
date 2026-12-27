import Darwin
import Foundation
import PolyCore
import simd

/// One prim of a text layer. Values stay in the file until someone asks for them.
final class USDPrim {
    enum Specifier { case define, over, abstract }

    struct Property {
        let type: Substring
        var value: Range<Int>?
        /// Values by time, in braces.
        var samples: Range<Int>?
        var target: Range<Int>?
        var metadata = [String: Range<Int>]()
    }

    let specifier: Specifier
    let type: String
    let name: String
    let path: String
    fileprivate(set) weak var parent: USDPrim?
    var metadata = [String: Range<Int>]()
    var properties = [String: Property]()
    var children = [USDPrim]()

    fileprivate init(_ specifier: Specifier, type: String, name: String, parent: USDPrim?) {
        self.specifier = specifier
        self.type = type
        self.name = name
        self.parent = parent
        path = parent.map { $0.path + "/" + name } ?? ""
    }
}

/// USD paths distinguish spellings that Swift String compares as canonically equal.
/// Keep the prim's own string storage and compare and hash its UTF-8 bytes.
struct USDPrimIndex {
    private struct Path: Hashable {
        let spelling: String

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.spelling.utf8.elementsEqual(rhs.spelling.utf8)
        }

        func hash(into hasher: inout Hasher) {
            var text = spelling
            text.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        }
    }

    private var storage = [Path: USDPrim]()
    var count: Int { storage.count }
    var values: some Collection<USDPrim> { storage.values }
    subscript(_ path: String) -> USDPrim? { storage[Path(spelling: path)] }

    fileprivate mutating func record(_ prim: USDPrim) {
        let path = Path(spelling: prim.path)
        if prim.specifier == .define || storage[path] == nil { storage[path] = prim }
    }
}

/// Reads the text form of a USD layer. System tools turn every other form into this one.
/// Works on bytes, because converted scenes run to hundreds of megabytes.
struct USDReader {
    let data: Data
    let root = USDPrim(.define, type: "", name: "", parent: nil)
    private(set) var prims = USDPrimIndex()
    /// Paths between single @ marks, in file order.
    private(set) var assets = [Range<Int>]()
    private(set) var descriptiveAssets = Set<Range<Int>>()
    /// The layer needs opinions from other layers, or chooses between several.
    private(set) var isComposed = false
    /// Parts that come in several versions.
    private(set) var variantSets = [(path: String, name: String, options: [String])]()

    static let maximumPrims = 1_000_000

    init(_ source: Data) throws {
        data = source.startIndex == 0 ? source : Data(source)
        guard data.starts(with: "#usda 1.0".utf8) else { throw ExchangeError.invalidInput("Expected a USD text layer.", line: 1) }
        let parser = try data.withUnsafeBytes { bytes -> Parser in
            var parser = Parser(bytes: bytes.bindMemory(to: UInt8.self))
            do { try parser.layer(root) } catch Parser.Problem.syntax(let text) {
                let line = 1 + bytes.prefix(parser.at).reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
                throw ExchangeError.invalidInput(text, line: line)
            }
            return parser
        }
        prims = parser.prims
        isComposed = parser.isComposed
        variantSets = parser.variantSets
        assets = parser.assets
        descriptiveAssets = parser.descriptiveAssets
    }

    // MARK: - Values

    private func with<T>(_ range: Range<Int>, _ body: (UnsafeBufferPointer<UInt8>) throws -> T) rethrows -> T {
        try data.withUnsafeBytes { try body(UnsafeBufferPointer(rebasing: $0.bindMemory(to: UInt8.self)[range])) }
    }

    func text(_ range: Range<Int>) -> String { with(range) { String(decoding: $0, as: UTF8.self) } }

    /// Read a single string token, including the triple quotes usdcat uses for multiline names.
    func quotedString(_ range: Range<Int>) -> String? {
        var bytes = data[range]
        guard let quote = bytes.first, quote == 34 || quote == 39 else { return nil }
        let width = bytes.starts(with: [quote, quote, quote]) ? 3 : 1
        guard bytes.count >= 2 * width, bytes.suffix(width).allSatisfy({ $0 == quote }) else { return nil }
        bytes = bytes.dropFirst(width).dropLast(width)
        var result = [UInt8]()
        while let byte = bytes.popFirst() {
            guard byte == 92 else { result.append(byte); continue }
            guard let code = bytes.popFirst() else { return nil }
            switch code {
            case 34, 39, 92: result.append(code)
            case 110: result.append(10) // \n
            case 114: result.append(13) // \r
            case 116: result.append(9)  // \t
            case 120: // \xHH
                guard bytes.count >= 2, let value = UInt8(String(decoding: bytes.prefix(2), as: UTF8.self), radix: 16) else { return nil }
                result.append(value)
                bytes = bytes.dropFirst(2)
            default: return nil
            }
        }
        return String(bytes: result, encoding: .utf8)
    }

    /// Everything between the first pair of these marks.
    func enclosed(_ range: Range<Int>, _ open: Character, _ close: Character) -> String? { all(range, open, close, limit: 1).first }

    func all(_ range: Range<Int>, _ open: Character, _ close: Character, limit: Int = .max) -> [String] {
        with(range) { bytes in
            var result = [String](), start: Int?
            for (i, byte) in bytes.enumerated() {
                if let from = start {
                    if byte == close.asciiValue { result.append(String(decoding: bytes[from..<i], as: UTF8.self)); start = nil }
                } else if byte == open.asciiValue {
                    guard result.count < limit else { break }
                    start = i + 1
                }
            }
            return result
        }
    }

    /// Calls `body` with each number in order, inf and nan included. Other words count as nothing.
    private func scan(_ range: Range<Int>, _ body: (Double) -> Void) {
        with(range) { bytes in
            var i = 0
            let end = bytes.count
            while i < end {
                let byte = bytes[i]
                if byte >= 48 && byte <= 57 || byte == 45 || byte == 46 || byte == 43 {
                    body(Self.number(bytes, &i))
                } else if byte | 32 >= 97, byte | 32 <= 122 {
                    let start = i
                    while i < end, bytes[i] | 32 >= 97, bytes[i] | 32 <= 122 { i += 1 }
                    if i - start == 3 {
                        let b0 = bytes[start] | 32, b1 = bytes[start + 1] | 32, b2 = bytes[start + 2] | 32
                        if b0 == 105 && b1 == 110 && b2 == 102 { body(.infinity) }       // "inf"
                        else if b0 == 110 && b1 == 97 && b2 == 110 { body(.nan) }       // "nan"
                    }
                } else { i += 1 }
            }
        }
    }

    private static let powers: [Double] = (0...22).map { pow(10, Double($0)) }

    private static func number(_ bytes: UnsafeBufferPointer<UInt8>, _ i: inout Int) -> Double {
        let start = i, end = bytes.count
        var negative = false, digits: UInt64 = 0, count = 0, exponent = 0
        if bytes[i] == 45 || bytes[i] == 43 { negative = bytes[i] == 45; i += 1 }
        var fraction = false, seen = false
        while i < end {
            let c = bytes[i]
            if c >= 48 && c <= 57 {
                seen = true
                if count < 19 {
                    digits = digits &* 10 &+ UInt64(c &- 48)
                    if digits != 0 { count += 1 }
                    if fraction { exponent -= 1 }
                } else if !fraction { exponent += 1 }
            } else if c == 46, !fraction { fraction = true } else { break }
            i += 1
        }
        guard seen else {
            // A lone sign, as in -inf or +inf.
            let wordStart = i
            while i < end, bytes[i] | 32 >= 97, bytes[i] | 32 <= 122 { i += 1 }
            if i - wordStart == 3,
               (bytes[wordStart] | 32) == 105,
               (bytes[wordStart + 1] | 32) == 110,
               (bytes[wordStart + 2] | 32) == 102 {
                return negative ? -.infinity : .infinity
            }
            i = max(i, start + 1)
            return .nan
        }
        if i < end, bytes[i] | 32 == 101 {
            var j = i + 1, minus = false, value = 0
            if j < end, bytes[j] == 45 || bytes[j] == 43 { minus = bytes[j] == 45; j += 1 }
            if j < end, bytes[j] >= 48, bytes[j] <= 57 {
                while j < end, bytes[j] >= 48, bytes[j] <= 57 { value = min(9999, value * 10 + Int(bytes[j] - 48)); j += 1 }
                exponent += minus ? -value : value
                i = j
            }
        }
        // Exact as long as both parts fit a double.
        if digits <= 1 << 53, abs(exponent) <= 22 {
            let value = exponent < 0 ? Double(digits) / powers[-exponent] : Double(digits) * powers[exponent]
            return negative ? -value : value
        }
        return Double(String(decoding: bytes[start..<i], as: UTF8.self)) ?? .nan
    }

    func numbers(_ range: Range<Int>, limit: Int = 64) -> [Double] {
        var result = [Double]()
        scan(range) { if result.count < limit { result.append($0) } }
        return result
    }

    /// Between two and four bytes per number is the least that text can take.
    func integers(_ range: Range<Int>) -> [Int] {
        var result = [Int]()
        result.reserveCapacity(range.count / 4)
        scan(range) { result.append($0.isFinite && abs($0) < 1e15 ? Int($0) : -1) }
        return result
    }

    func triples(_ range: Range<Int>) -> [SIMD3<Double>] {
        var result = [SIMD3<Double>](), part = SIMD3<Double>.zero, k = 0
        result.reserveCapacity(range.count / 24)
        scan(range) {
            part[k] = $0
            k += 1
            if k == 3 { result.append(part); k = 0 }
        }
        return result
    }

    func pairs(_ range: Range<Int>) -> [SIMD2<Float>] {
        var result = [SIMD2<Float>](), first: Double?
        result.reserveCapacity(range.count / 16)
        scan(range) {
            if let x = first { result.append([Float(x), Float($0)]); first = nil } else { first = $0 }
        }
        return result
    }

    /// The value at the first time in a set of samples.
    func firstSample(_ range: Range<Int>) -> Range<Int>? { samples(range, limit: 1).first?.value }

    /// The values of a set of samples with their times, in the order of the file. Times without a value are left out.
    func samples(_ range: Range<Int>, limit: Int = .max) -> [(time: Double, value: Range<Int>)] {
        data.withUnsafeBytes { bytes in
            var parser = Parser(bytes: bytes.bindMemory(to: UInt8.self)), result = [(time: Double, value: Range<Int>)]()
            parser.at = range.lowerBound + 1
            while result.count < limit {
                parser.space()
                let start = parser.at
                while parser.at < range.upperBound, parser.bytes[parser.at] != 58 { parser.at += 1 }
                guard parser.at < range.upperBound - 1, let time = numbers(start..<parser.at, limit: 1).first else { break }
                parser.at += 1
                parser.space()
                guard let value = try? parser.value() else { break }
                if time.isFinite, value.count != 4 || !parser.bytes[value].elementsEqual("None".utf8) { result.append((time, value)) }
            }
            return result
        }
    }

    /// Whether two values are written the same way.
    func same(_ a: Range<Int>, _ b: Range<Int>) -> Bool {
        a.count == b.count && data.withUnsafeBytes { memcmp($0.baseAddress! + a.lowerBound, $0.baseAddress! + b.lowerBound, a.count) == 0 }
    }
}

// MARK: - Grammar

private struct Parser {
    enum Problem: Error { case syntax(String) }

    let bytes: UnsafeBufferPointer<UInt8>
    var at = 0
    var prims = USDPrimIndex()
    var assets = [Range<Int>]()
    var descriptiveAssets = Set<Range<Int>>()
    var isComposed = false
    var variantSets = [(path: String, name: String, options: [String])]()

    init(bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    private var next: UInt8 { at < bytes.count ? bytes[at] : 0 }

    private func fail(_ text: String) -> Problem { .syntax(text) }

    /// Skips blanks, separators, line ends and comments.
    mutating func space(lines: Bool = true) {
        while at < bytes.count {
            switch bytes[at] {
            case 32, 9: at += 1
            case 10, 13, 59, 44:
                guard lines else { return }
                at += 1
            case 35:
                while at < bytes.count, bytes[at] != 10 { at += 1 }
            default: return
            }
        }
    }

    private static func isWord(_ c: UInt8) -> Bool {
        c >= 97 && c <= 122 || c >= 65 && c <= 90 || c >= 48 && c <= 58 || c == 95 || c == 46 || c >= 128
    }

    private mutating func word() -> Range<Int> {
        let start = at
        while at < bytes.count, Self.isWord(bytes[at]) { at += 1 }
        // Array types end in a pair of brackets.
        if at > start, next == 91, at + 1 < bytes.count, bytes[at + 1] == 93 { at += 2 }
        return start..<at
    }

    private func find(_ byte: UInt8, _ range: Range<Int>) -> Int? {
        guard !range.isEmpty, let base = bytes.baseAddress, let hit = memchr(base + range.lowerBound, Int32(byte), range.count) else { return nil }
        return UnsafeRawPointer(hit) - UnsafeRawPointer(base)
    }

    private func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    /// Moves past quoted text, whose start is `at`.
    private mutating func quoted() throws {
        let mark = next
        let triple = at + 2 < bytes.count && bytes[at + 1] == mark && bytes[at + 2] == mark
        at += triple ? 3 : 1
        while at < bytes.count {
            if bytes[at] == 92 { at += 2; continue }
            if bytes[at] == mark {
                if !triple { at += 1; return }
                if at + 2 < bytes.count, bytes[at + 1] == mark, bytes[at + 2] == mark { at += 3; return }
            }
            at += 1
        }
        throw fail("USD text never closes its quotation mark.")
    }

    /// A prim path in <> or a file path in @@.
    private mutating func path() throws {
        let close: UInt8 = next == 64 ? 64 : 62, start = at + 1
        at += 1
        while at < bytes.count, bytes[at] != close, bytes[at] != 10 { at += 1 }
        guard next == close else { throw fail("A USD path is incomplete.") }
        at += 1
        guard close == 64 else { return }
        if start == at - 1 {
            guard next != 64 else { throw fail("USD file paths in triple marks are not supported.") }
            return
        }
        guard !bytes[start..<(at - 1)].contains(96) else { throw fail("USD path expressions are not supported.") }
        guard assets.count < 100_000 else { throw fail("The USD file names too many other files.") }
        assets.append(start..<(at - 1))
    }

    mutating func value() throws -> Range<Int> {
        let start = at
        switch next {
        case 34, 39: try quoted()
        case 64, 60: try path()
        case 40, 91, 123:
            // Lists of numbers are most of a scene. They end at the first bracket.
            if next == 91, let end = find(93, start..<bytes.count), [34, 39, 35, 60, 64].allSatisfy({ find($0, start..<end) == nil }), find(91, (start + 1)..<end) == nil {
                at = end + 1
                return start..<at
            }
            var depth = 0
            while at < bytes.count {
                switch bytes[at] {
                case 40, 91, 123: depth += 1; at += 1
                case 41, 93, 125:
                    depth -= 1
                    at += 1
                    if depth == 0 { return start..<at }
                case 34, 39: try quoted()
                case 64, 60: try path()
                case 35:
                    while at < bytes.count, bytes[at] != 10 { at += 1 }
                default: at += 1
                }
            }
            throw fail("A USD value never closes its bracket.")
        default:
            while at < bytes.count, Self.isWord(bytes[at]) || bytes[at] == 45 || bytes[at] == 43 { at += 1 }
            guard at > start else { throw fail("A USD value is missing.") }
        }
        return start..<at
    }

    /// Entries in round brackets after a layer, prim or property.
    private mutating func metadata() throws -> [String: Range<Int>] {
        guard next == 40 else { return [:] }
        at += 1
        var result = [String: Range<Int>]()
        while true {
            space()
            guard at < bytes.count else { throw fail("USD metadata never closes its bracket.") }
            if next == 41 { at += 1; return result }
            if next == 34 || next == 39 { try quoted(); continue }
            var key = 0..<0
            while next != 61, next != 41, at < bytes.count, next != 10 {
                let part = word()
                guard !part.isEmpty else { throw fail("USD metadata is malformed.") }
                key = part
                space(lines: false)
            }
            guard next == 61 else { continue }
            at += 1
            space()
            let name = string(key)
            let firstAsset = assets.count
            var range = try value()
            // An assetInfo identifier often points back at the containing model.
            // It is descriptive metadata, never a layer to open.
            if name == "assetInfo" { descriptiveAssets.formUnion(assets[firstAsset...]) }
            // A single external reference can select a prim below the file's root.
            // Keep that target with the arc for variant discovery. Only the @file@
            // portion is an asset to be staged under the authorized root.
            if (name == "references" || name == "payload"), bytes[range.lowerBound] == 64 {
                space(lines: false)
                if next == 60 {
                    try path()
                    range = range.lowerBound..<at
                }
            }
            result[name] = range
        }
    }

    private mutating func noteArcs(_ metadata: [String: Range<Int>]) throws {
        // Clips name their files in plain text, out of reach of the folder check.
        guard metadata["clips"] == nil else { throw fail("USD value clips are not supported.") }
        for key in ["subLayers", "inherits", "specializes", "variantSets", "variants", "payload"] where metadata[key] != nil { isComposed = true }
        // References within the layer are followed here. Others need the converter.
        if let range = metadata["references"], bytes[range].contains(64) { isComposed = true }
    }

    mutating func layer(_ root: USDPrim) throws {
        while at < bytes.count, bytes[at] != 10 { at += 1 }
        space()
        root.metadata = try metadata()
        try noteArcs(root.metadata)
        try body(root, depth: 0)
        guard at >= bytes.count else { throw fail("USD text has an extra closing bracket.") }
    }

    /// Everything inside a prim, up to its closing bracket.
    private mutating func body(_ prim: USDPrim, depth: Int) throws {
        guard depth < 128 else { throw fail("USD hierarchy is too deep.") }
        while true {
            space()
            guard at < bytes.count else {
                if depth == 0 { return }
                throw fail("A USD prim never closes its bracket.")
            }
            if next == 125 {
                if depth > 0 { at += 1 }
                return
            }
            let first = word()
            guard !first.isEmpty else { throw fail("USD text is malformed.") }
            switch first.count > 10 ? "" : string(first) {
            case "def": try child(.define, of: prim, depth: depth)
            case "over": try child(.over, of: prim, depth: depth)
            case "class": try child(.abstract, of: prim, depth: depth)
            case "variantSet":
                isComposed = true
                space()
                let start = at + 1
                try quoted()
                let name = string(start..<max(start, at - 1))
                space()
                guard next == 61 else { throw fail("A USD variant set is malformed.") }
                at += 1
                space()
                variantSets.append((prim.path, name, try options()))
            case "reorder":
                while at < bytes.count, bytes[at] != 61 { at += 1 }
                at += 1
                space()
                _ = try value()
            default: try property(first, of: prim)
            }
        }
    }

    /// The names of the versions in a variant set. Their contents are left to the converter.
    private mutating func options() throws -> [String] {
        guard next == 123 else { throw fail("A USD variant set is malformed.") }
        at += 1
        var names = [String]()
        while true {
            space()
            if next == 125 { at += 1; return names }
            guard next == 34 || next == 39 else { throw fail("A USD variant set is malformed.") }
            let start = at + 1
            try quoted()
            let name = string(start..<max(start, at - 1))
            if name.wholeMatch(of: /[\w|.\-]+/) != nil { names.append(name) }
            space()
            if next == 40 { _ = try value(); space() }
            guard next == 123 else { throw fail("A USD variant is malformed.") }
            _ = try value()
        }
    }

    private mutating func child(_ specifier: USDPrim.Specifier, of parent: USDPrim, depth: Int) throws {
        space(lines: false)
        let type = string(word())
        space(lines: false)
        guard next == 34 || next == 39 else { throw fail("A USD prim has no name.") }
        let quoteByte = next
        let isTriple = at + 2 < bytes.count && bytes[at + 1] == quoteByte && bytes[at + 2] == quoteByte
        let quoteLen = isTriple ? 3 : 1
        let start = at + quoteLen
        try quoted()
        guard prims.count < USDReader.maximumPrims else { throw fail("The USD file has too many prims.") }
        if prims.count % 256 == 0 { try Task.checkCancellation() }
        let nameEnd = max(start, at - quoteLen)
        let prim = USDPrim(specifier, type: type, name: string(start..<nameEnd), parent: parent)
        space()
        prim.metadata = try metadata()
        try noteArcs(prim.metadata)
        space()
        guard next == 123 else { throw fail("The USD prim ‘\(prim.name)’ has no contents.") }
        at += 1
        parent.children.append(prim)
        prims.record(prim)
        try body(prim, depth: depth + 1)
    }

    private mutating func property(_ first: Range<Int>, of prim: USDPrim) throws {
        var type = first, name = first
        while true {
            space(lines: false)
            let part = word()
            if part.isEmpty { break }
            (type, name) = (name, part)
        }
        var key = string(name), range: Range<Int>?
        if next == 61 {
            at += 1
            space()
            range = try value()
            space(lines: false)
        }
        let details = try metadata()
        var kind = USDPrim.Property(type: "")
        for (suffix, path) in [(".timeSamples", \USDPrim.Property.samples), (".connect", \USDPrim.Property.target)] where key.hasSuffix(suffix) {
            key.removeLast(suffix.count)
            kind = prim.properties[key] ?? .init(type: Substring(string(type)))
            kind[keyPath: path] = range
            prim.properties[key] = kind
            return
        }
        kind = prim.properties[key] ?? .init(type: Substring(string(type)))
        if let range, range.count != 4 || string(range) != "None" { kind.value = range }
        kind.metadata.merge(details) { $1 }
        prim.properties[key] = kind
    }
}
