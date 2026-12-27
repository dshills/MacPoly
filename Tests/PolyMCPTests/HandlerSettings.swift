import Foundation

/// Reads the server's own source to list the settings that each tool looks at, through every function it passes them to.
struct HandlerSettings {
    private struct Function { let body: Substring; let holders: Set<String>; let file: Int }
    private var functions: [String: [Function]] = [:]
    private(set) var tools: [String: Set<String>] = [:]

    init(folder: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        let sources = try files.map { try String(contentsOf: $0, encoding: .utf8) }
        for (file, source) in sources.enumerated() {
            for match in source.matches(of: /func (\w+)(?:<[^>]*>)?(?=\()/) {
                guard let inputs = Self.balanced(source, from: match.range.upperBound, "(", ")"),
                      let open = source[inputs.endIndex...].firstIndex(of: "{"), let body = Self.balanced(source, from: open, "{", "}") else { continue }
                // The last word before the colon is the name used inside.
                let holders = Set(inputs.matches(of: /(\w+)\s*:\s*\[String\s*:\s*JSONValue\]/).map { String($0.1) })
                functions[String(match.1), default: []].append(Function(body: body, holders: holders, file: file))
            }
        }
        for dispatcher in (functions["callTool"] ?? []) + (functions["runTool"] ?? []) {
            // One case can name several tools, and its work ends where the next case starts.
            let cases = dispatcher.body.matches(of: /case ((?:"\w+"(?:,\s*)?)+):/)
            let names = Set(cases.flatMap { $0.1.matches(of: /"(\w+)"/).map { String($0.1) } })
            for (index, match) in cases.enumerated() {
                let end = index + 1 < cases.count ? cases[index + 1].range.lowerBound : dispatcher.body.endIndex
                for name in match.1.matches(of: /"(\w+)"/) {
                    var visited = Set<String>()
                    let work = dispatcher.body[match.range.upperBound..<end]
                    tools[String(name.1), default: []].formUnion(reads(work, holders: ["arguments"], file: dispatcher.file, tool: String(name.1), among: names, visited: &visited))
                }
            }
        }
    }

    private func reads(_ body: Substring, holders: Set<String>, file: Int, tool: String, among names: Set<String>, visited: inout Set<String>) -> Set<String> {
        guard !holders.isEmpty else { return [] }
        let body = Self.only(tool, among: names, in: body)
        let holder = try! Regex("\\b(?:" + holders.sorted().joined(separator: "|") + ")\\b")
        var found = Set(body.matches(of: try! Regex("\\b(?:" + holders.sorted().joined(separator: "|") + ")\\[\"(\\w+)\"\\]", as: (Substring, Substring).self)).map { String($0.1) })
        for call in body.matches(of: /\b(\w+)(?=\()/) {
            // `.change(` after a bracket or a space is an enum value, not a function.
            let before = body[..<call.range.lowerBound].suffix(2)
            guard before.last != "." || before.first.map({ $0.isLetter || $0.isNumber || "_)]?!".contains($0) }) ?? false else { continue }
            guard let known = functions[String(call.1)], let inputs = Self.balanced(body.base, from: call.range.upperBound, "(", ")") else { continue }
            // Only what is handed over directly counts, not what an inner call receives.
            let direct = Self.withoutInner(inputs)
            guard direct.contains(holder) else { continue }
            // Helpers such as requireString("name", in: args).
            for text in direct.matches(of: /(?:^|[(,]\s*)"(\w+)"/) { found.insert(String(text.1)) }
            guard visited.insert(String(call.1)).inserted else { continue }
            // Files can have private helpers of the same name.
            let near = known.filter { $0.file == file }
            for function in near.isEmpty ? known : near {
                found.formUnion(reads(function.body, holders: function.holders, file: function.file, tool: tool, among: names, visited: &visited))
            }
        }
        return found
    }

    /// Some tools share a handler that picks by the tool's name. This leaves out the work of the others.
    private static func only(_ tool: String, among names: Set<String>, in body: Substring) -> Substring {
        // A dictionary subscript such as totals[key, default: 0] does not end the switch.
        let cases = body.matches(of: /case ((?:"\w+"(?:,\s*)?)+):|(?m:^[ \t]*default:)/).map { match in
            (range: match.range, names: match.1.map { $0.matches(of: /"(\w+)"/).map { String($0.1) } })
        }
        guard let first = cases.firstIndex(where: { $0.names.map { !$0.isEmpty && names.isSuperset(of: $0) } ?? false }) else { return body }
        let mine = cases.contains { $0.names?.contains(tool) ?? false }
        var result = String(body[..<cases[first].range.lowerBound]), index = first
        while index < cases.count {
            let here = cases[index], isLast = index + 1 == cases.count || here.names == nil
            // The end of the switch is not marked, so its last entry counts as one line.
            let end = isLast ? body[here.range.upperBound...].firstIndex(of: "\n") ?? body.endIndex : cases[index + 1].range.lowerBound
            if here.names?.contains(tool) ?? !mine { result += body[here.range.lowerBound..<end] }
            index += 1
            if isLast { result += body[end...]; break }
        }
        return Substring(result)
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
