import Foundation

/// Reads the server's own source to list the settings that each tool looks at, through every function it passes them to.
struct HandlerSettings {
    private struct Function { let body: Substring; let holders: Set<String> }
    private var functions: [String: [Function]] = [:]
    private(set) var tools: [String: Set<String>] = [:]

    init(folder: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        let sources = try files.map { try String(contentsOf: $0, encoding: .utf8) }
        for source in sources {
            for match in source.matches(of: /func (\w+)(?:<[^>]*>)?(?=\()/) {
                guard let inputs = Self.balanced(source, from: match.range.upperBound, "(", ")"),
                      let open = source[inputs.endIndex...].firstIndex(of: "{"), let body = Self.balanced(source, from: open, "{", "}") else { continue }
                // The last word before the colon is the name used inside.
                let holders = Set(inputs.matches(of: /(\w+)\s*:\s*\[String\s*:\s*JSONValue\]/).map { String($0.1) })
                functions[String(match.1), default: []].append(Function(body: body, holders: holders))
            }
        }
        for dispatcher in functions["callTool"] ?? [] {
            // One case can name several tools, and its work ends where the next case starts.
            let cases = dispatcher.body.matches(of: /case ((?:"\w+"(?:,\s*)?)+):/)
            for (index, match) in cases.enumerated() {
                let end = index + 1 < cases.count ? cases[index + 1].range.lowerBound : dispatcher.body.endIndex
                var visited = Set<String>()
                let found = reads(dispatcher.body[match.range.upperBound..<end], holders: ["arguments"], visited: &visited)
                for name in match.1.matches(of: /"(\w+)"/) { tools[String(name.1), default: []].formUnion(found) }
            }
        }
    }

    private func reads(_ body: Substring, holders: Set<String>, visited: inout Set<String>) -> Set<String> {
        guard !holders.isEmpty else { return [] }
        let holder = try! Regex("\\b(?:" + holders.sorted().joined(separator: "|") + ")\\b")
        var found = Set(body.matches(of: try! Regex("\\b(?:" + holders.sorted().joined(separator: "|") + ")\\[\"(\\w+)\"\\]", as: (Substring, Substring).self)).map { String($0.1) })
        for call in body.matches(of: /\b(\w+)(?=\()/) {
            guard let known = functions[String(call.1)], let inputs = Self.balanced(body.base, from: call.range.upperBound, "(", ")") else { continue }
            // Only what is handed over directly counts, not what an inner call receives.
            let direct = Self.withoutInner(inputs)
            guard direct.contains(holder) else { continue }
            // Helpers such as requireString("name", in: args).
            for text in direct.matches(of: /(?:^|[(,]\s*)"(\w+)"/) { found.insert(String(text.1)) }
            guard visited.insert(String(call.1)).inserted else { continue }
            for function in known { found.formUnion(reads(function.body, holders: function.holders, visited: &visited)) }
        }
        return found
    }

    private static func withoutInner(_ inputs: Substring) -> String {
        var depth = 0, result = ""
        for letter in inputs {
            if letter == ")" || letter == "]" || letter == "}" { depth -= 1 }
            if depth <= 1 { result.append(letter) }
            if letter == "(" || letter == "[" || letter == "{" { depth += 1 }
        }
        return result
    }

    /// The text from an opening bracket to the one that closes it, without being fooled by brackets in text and comments.
    private static func balanced(_ text: String, from start: String.Index, _ open: Character, _ close: Character) -> Substring? {
        var depth = 0, index = start, quoted = false
        while index < text.endIndex {
            let letter = text[index]
            if letter == "\\", quoted { index = text.index(index, offsetBy: 2, limitedBy: text.endIndex) ?? text.endIndex; continue }
            if letter == "\"" { quoted.toggle() }
            if !quoted {
                if letter == "/", text[index...].hasPrefix("//") { index = text[index...].firstIndex(of: "\n") ?? text.endIndex; continue }
                if letter == open { depth += 1 }
                if letter == close { depth -= 1; if depth == 0 { return text[start...index] } }
            }
            index = text.index(after: index)
        }
        return nil
    }
}
