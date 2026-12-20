import Foundation

/// Native text-system offsets are UTF-16. Treat CRLF as one break and include
/// the empty last line after a terminal newline, as in the console parser.
public struct TextLineMap: Sendable {
    public enum Style: Sendable { case keyword, string, number, comment }
    public private(set) var starts = [0]
    public private(set) var tokens: [(NSRange, Style)] = []
    public let length: Int

    public init(_ body: String, colorPython: Bool = false) {
        let units = Array(body.utf16)
        length = units.count
        for i in units.indices where units[i] == 10 || (units[i] == 13 && (i+1 == length || units[i+1] != 10)) {
            starts.append(i+1)
        }
        guard colorPython, length <= 32768 else { return }
        let keywords: Set<String> = ["import","for","in","bpy","range","print","len","str","True","False","None",
                                     "if","else","elif","from","as","while","try","except","class","def","return"]
        func word(_ c: UInt16) -> Bool { (65...90).contains(c) || (97...122).contains(c) || c == 95 }
        func digit(_ c: UInt16) -> Bool { (48...57).contains(c) }
        var i = 0
        while i < length {
            let start = i, c = units[i]
            i += 1
            var style: Style?
            if c == 35 {
                while i < length && units[i] != 10 && units[i] != 13 { i += 1 }
                style = .comment
            } else if c == 39 || c == 34 {
                while i < length && units[i] != 10 && units[i] != 13 {
                    let char = units[i]
                    i += 1
                    if char == c { break }
                    if char == 92 && i < length { i += 1 }
                }
                style = .string
            } else if digit(c) {
                while i < length && (digit(units[i]) || units[i] == 46) { i += 1 }
                style = .number
            } else if word(c) {
                while i < length && (word(units[i]) || digit(units[i])) { i += 1 }
                if keywords.contains(String(decoding:units[start..<i],as:UTF16.self)) { style = .keyword }
            }
            if let style { tokens.append((NSRange(location:start,length:i-start),style)) }
        }
    }

    public func number(at offset: Int) -> Int {
        var lo = 0, hi = starts.count
        while lo < hi {
            let mid = (lo+hi)/2
            if starts[mid] <= offset { lo = mid+1 } else { hi = mid }
        }
        return max(1,lo)
    }

    public func range(line: Int) -> NSRange? {
        guard line > 0 && line <= starts.count else { return nil }
        let start = starts[line-1]
        return NSRange(location:start,length:(line == starts.count ? length : starts[line]) - start)
    }
}
