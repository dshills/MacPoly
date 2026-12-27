import Foundation

/// The words of a script, without comments. Only what `ScriptNeeds` looks at is told apart.
struct ScriptWords {
    enum Kind { case name, text, number, sign }
    struct Word {
        let kind: Kind
        let text: String
        let line: Int
    }

    private(set) var words = [Word]()

    init(_ text: String, _ language: ScriptLanguage) { read(Array(text.unicodeScalars), language, line: 1) }

    private static func isStart(_ c: Unicode.Scalar) -> Bool { c == "_" || c == "$" || c.properties.isAlphabetic }

    private mutating func read(_ all: [Unicode.Scalar], _ language: ScriptLanguage, line first: Int) {
        var at = 0, line = first
        func peek(_ offset: Int = 0) -> Unicode.Scalar? { at + offset < all.count ? all[at + offset] : nil }
        func starts(_ mark: String) -> Bool {
            var i = at
            for c in mark.unicodeScalars { guard i < all.count, all[i] == c else { return false }; i += 1 }
            return true
        }
        func skip(_ count: Int = 1) { for _ in 0..<count where at < all.count { if all[at] == "\n" { line += 1 }; at += 1 } }

        /// Reads to the closing mark. The code inside {} of a text that can hold code is read too.
        func quoted(until end: String, escapes: Bool, code: String? = nil, oneLine: Bool = false) -> (text: String, inside: [(code: [Unicode.Scalar], line: Int)]) {
            var text = String.UnicodeScalarView(), inside = [(code: [Unicode.Scalar], line: Int)]()
            while at < all.count, !starts(end), !(oneLine && all[at] == "\n") {
                if escapes, all[at] == "\\" { text.append(all[at]); skip(); if at < all.count { text.append(all[at]); skip() }; continue }
                if let code, starts(code) {
                    if code == "{", peek(1) == "{" { skip(2); continue }
                    skip(code.unicodeScalars.count)
                    let start = at, begun = line
                    var depth = 1
                    while at < all.count {
                        if all[at] == "{" { depth += 1 } else if all[at] == "}" { depth -= 1 }
                        if depth == 0 { break }
                        skip()
                    }
                    inside.append((Array(all[start..<at]), begun))
                    skip()
                    continue
                }
                text.append(all[at])
                skip()
            }
            skip(oneLine && peek() == "\n" ? 0 : end.unicodeScalars.count)
            return (String(text), inside)
        }
        func add(_ read: (text: String, inside: [(code: [Unicode.Scalar], line: Int)]), _ begun: Int) {
            words.append(Word(kind: .text, text: read.text, line: begun))
            for part in read.inside { self.read(part.code, language, line: part.line) }
        }

        while let c = peek() {
            let begun = line
            if c.properties.isWhitespace { skip(); continue }
            if language == .python ? c == "#" : starts("//") {
                while let next = peek(), next != "\n" { skip() }
                continue
            }
            if language != .python, starts("/*") {
                var depth = 0
                repeat {
                    if starts("/*"), depth == 0 || language == .rust { depth += 1; skip(2) } else if starts("*/") { depth -= 1; skip(2) } else { skip() }
                } while depth > 0 && at < all.count
                continue
            }
            if Self.isStart(c) {
                let start = at
                while let next = peek(), Self.isStart(next) || next.properties.numericType != nil || next.properties.generalCategory == .nonspacingMark { skip() }
                let name = String(String.UnicodeScalarView(all[start..<at])), low = name.lowercased()
                // Letters right before a quote say what kind of text it is.
                if language == .python, let q = peek(), q == "\"" || q == "'", ["r", "b", "u", "f", "t", "rb", "br", "rf", "fr", "rt", "tr"].contains(low) {
                    let mark = starts(String(repeating: Character(q), count: 3)) ? String(repeating: Character(q), count: 3) : String(q)
                    skip(mark.count)
                    add(quoted(until: mark, escapes: true, code: low.contains("f") || low.contains("t") ? "{" : nil, oneLine: mark.count == 1), begun)
                } else if language == .rust, ["r", "br", "cr"].contains(name), peek() == "\"" || peek() == "#" {
                    var marks = 0
                    while peek() == "#" { marks += 1; skip() }
                    if peek() == "\"" { skip(); add(quoted(until: "\"" + String(repeating: "#", count: marks), escapes: false), begun) }
                } else if language == .cpp, name.hasSuffix("R"), ["R", "LR", "uR", "UR", "u8R"].contains(name), peek() == "\"" {
                    skip()
                    let tag = quoted(until: "(", escapes: false).text
                    add(quoted(until: ")" + tag + "\"", escapes: false), begun)
                } else {
                    words.append(Word(kind: .name, text: name, line: begun))
                }
                continue
            }
            if c.properties.numericType != nil {
                let start = at
                while let next = peek(), Self.isStart(next) || next.properties.numericType != nil || (next == "." && peek(1).map { $0.properties.numericType != nil } ?? false)
                        || (next == "'" && language == .cpp) { skip() }
                words.append(Word(kind: .number, text: String(String.UnicodeScalarView(all[start..<at])), line: begun))
                continue
            }
            if c == "\"" || c == "'" || (c == "`" && (language == .typescript || language == .go)) {
                if c == "'", language == .rust, peek(1) != "\\", peek(2) != "'" { skip(); continue }
                let triple = String(repeating: Character(c), count: 3), isTriple = language == .python && starts(triple)
                skip(isTriple ? 3 : 1)
                add(quoted(until: isTriple ? triple : String(c), escapes: !(c == "`" && language == .go), code: c == "`" && language == .typescript ? "${" : nil,
                           oneLine: !isTriple && c != "`" && language != .rust), begun)
                continue
            }
            if c == "/", language == .typescript, words.last.map({ $0.kind == .sign && $0.text != ")" && $0.text != "]" || $0.text == "return" }) ?? true {
                skip()
                var isSet = false
                while let next = peek(), next != "\n", next != "/" || isSet {
                    if next == "[" { isSet = true } else if next == "]" { isSet = false }
                    skip(next == "\\" ? 2 : 1)
                }
                skip()
                words.append(Word(kind: .text, text: "", line: begun))
                continue
            }
            let sign = ["...", "::", "->", "=>", ":=", "==", "!=", "<=", ">=", "+=", "-=", "*=", "/=", "|=", "?."].first(where: starts) ?? String(c)
            words.append(Word(kind: .sign, text: sign, line: begun))
            skip(sign.unicodeScalars.count)
        }
    }
}
