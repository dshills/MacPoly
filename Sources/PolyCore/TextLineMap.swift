import Foundation

/// Native text-system offsets are UTF-16. Treat CRLF as one break and include
/// the empty last line after a terminal newline, as in the console parser.
public struct TextLineMap: Sendable {
    public enum Style: Sendable { case keyword, string, number, comment }
    /// The languages with colored text.
    public enum Language: Sendable { case python, typescript, go, c, cpp, rust }
    public private(set) var starts = [0]
    public private(set) var tokens: [(NSRange, Style)] = []
    public let length: Int
    /// The columns of spaces and tabs at the start of each line. A tab goes to the next fourth column.
    public private(set) var indentation: [Int] = []

    public init(_ body: String, colorPython: Bool = false) { self.init(body, language: colorPython ? .python : nil) }

    public init(_ body: String, language: Language?) {
        let units = Array(body.utf16)
        length = units.count
        for i in units.indices where units[i] == 10 || (units[i] == 13 && (i+1 == length || units[i+1] != 10)) {
            starts.append(i+1)
        }
        indentation = starts.map { start in
            var columns = 0
            for unit in units[start...] {
                if unit == 32 { columns += 1 } else if unit == 9 { columns += 4 - columns % 4 } else { break }
            }
            return columns
        }
        guard let language, length <= 32768 else { return }
        let keywords: Set<String> = switch language {
        case .python: ["import","for","in","bpy","range","print","len","str","True","False","None","with","and","or","not",
                       "if","else","elif","from","as","while","try","except","class","def","return"]
        case .typescript: ["import","export","from","const","let","var","function","return","async","await","if","else","for","of","in","while","do","switch",
                           "case","default","break","continue","new","class","extends","interface","type","as","try","catch","finally","throw","typeof",
                           "this","null","undefined","true","false"]
        case .go: ["package","import","func","return","var","const","type","struct","map","range","for","if","else","switch",
                   "case","default","break","continue","defer","go","nil","true","false"]
        case .c, .cpp:
            ["if","else","for","while","do","switch","case","default","break","continue","return","struct","enum","union","typedef",
                  "static","const","void","char","int","long","float","double","unsigned","bool","sizeof","true","false","NULL",
             "class","namespace","using","template","auto","new","delete","public","private","try","catch","throw","nullptr","constexpr","this"]
        case .rust: ["fn","let","mut","const","static","if","else","for","in","while","loop","match","break","continue","return","struct","enum",
                     "impl","trait","type","use","mod","pub","self","Self","as","move","ref","where","unsafe","dyn","true","false","None","Some","Ok","Err"]
        }
        func word(_ c: UInt16) -> Bool { (65...90).contains(c) || (97...122).contains(c) || c == 95 }
        func digit(_ c: UInt16) -> Bool { (48...57).contains(c) }
        var i = 0
        while i < length {
            let start = i, c = units[i]
            i += 1
            var style: Style?
            if language == .python ? c == 35 : c == 47 && i < length && units[i] == 47 {
                while i < length && units[i] != 10 && units[i] != 13 { i += 1 }
                style = .comment
            } else if language != .python && c == 47 && i < length && units[i] == 42 {
                i += 1
                while i < length && !(units[i] == 47 && units[i-1] == 42 && i > start+2) { i += 1 }
                i = min(i+1,length)
                style = .comment
            } else if (language == .go || language == .typescript) && c == 96 {
                // Text between backquotes can hold line breaks.
                while i < length && units[i] != 96 { i += language == .typescript && units[i] == 92 ? 2 : 1 }
                i = min(i+1,length)
                style = .string
            } else if language == .rust && c == 39 && !(i+1 < length && (units[i] == 92 || units[i+1] == 39)) {
                // The name of a lifetime, such as 'a.
            } else if c == 39 || c == 34 {
                while i < length && ((units[i] != 10 && units[i] != 13) || (language == .rust && c == 34)) {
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
