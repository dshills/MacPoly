import Foundation

/// The manual that comes with the app, taken apart so that it can be set in type instead of shown with its marks.
enum HelpManual {
    enum Kind: Equatable { case heading(Int), text, item(String), row, code, rule }

    struct Block: Identifiable, Equatable {
        let id: Int
        let kind: Kind
        let text: String
    }

    static func load() -> [Block] {
        let places = [Bundle.main.url(forResource: "HELP", withExtension: "md", subdirectory: "Docs"),
                      URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("docs/HELP.md")]
        return places.compactMap { $0 }.lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first.map(blocks) ?? []
    }

    /// Bold words and keys. Links to other pages of the project lead nowhere in the app, so only their words stay.
    static func styled(_ text: String) -> AttributedString {
        guard var styled = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        for run in styled.runs where run.link.map({ $0.scheme != "https" }) == true { styled[run.range].link = nil }
        return styled
    }

    static func blocks(_ markdown: String) -> [Block] {
        var found: [(Kind, String)] = [], paragraph: [String] = [], code: [String]?
        func finish() {
            if !paragraph.isEmpty { found.append((.text, paragraph.joined(separator: " "))) }
            paragraph = []
        }
        for line in markdown.components(separatedBy: "\n") {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") {
                if let lines = code { found.append((.code, lines.joined(separator: "\n"))); code = nil } else { finish(); code = [] }
            } else if code != nil {
                code?.append(line)
            } else if text.isEmpty {
                finish()
            } else if text == "---" {
                finish(); found.append((.rule, ""))
            } else if let marks = text.firstMatch(of: /^(#{1,6}) +/) {
                finish(); found.append((.heading(marks.1.count), String(text[marks.range.upperBound...])))
            } else if text.hasPrefix("- ") {
                finish(); found.append((.item("•"), String(text.dropFirst(2))))
            } else if let number = text.firstMatch(of: /^(\d+\.) +/) {
                finish(); found.append((.item(String(number.1)), String(text[number.range.upperBound...])))
            } else if text.hasPrefix("|") {
                finish()
                let cells = text.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                // The line of dashes under the head of a table says nothing to a reader.
                if !cells.allSatisfy({ $0.allSatisfy { "-:".contains($0) } }) { found.append((.row, cells.joined(separator: "\u{1}"))) }
            } else {
                paragraph.append(text.hasPrefix("> ") ? String(text.dropFirst(2)) : text)
            }
        }
        if let code { found.append((.code, code.joined(separator: "\n"))) }
        finish()
        return found.enumerated().map { Block(id: $0.offset, kind: $0.element.0, text: $0.element.1) }
    }
}
