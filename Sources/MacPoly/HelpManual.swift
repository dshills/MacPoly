import Foundation

/// The manual that comes with the app, taken apart so that it can be set in type instead of shown with its marks.
enum HelpManual {
    enum Kind: Equatable, Sendable { case heading(Int), text, item(String), picture(String), row, code, rule }

    struct Block: Identifiable, Sendable, Equatable {
        let id: Int
        let kind: Kind
        let text: String
    }

    // Resolve links against a virtual project root. A local link never launches a file URL.
    static func styled(_ text: String, page: String? = nil) -> AttributedString {
        guard var styled = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return AttributedString(text) }
        for run in styled.runs {
            guard let link = run.link, link.scheme != "https" else { continue }
            styled[run.range].link = page.flatMap { resolve(link.absoluteString, on: $0) }
        }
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
            } else if let image = text.wholeMatch(of: /^!\[([^\]]*)\]\(([^)]+)\)$/) {
                finish()
                found.append((.picture(String(image.2)), String(image.1)))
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

extension HelpManual {
    static let home = "docs/README.md"
    static let academy = "docs/studio/academy/README.md"
    static let gallery = "Examples/README.md"

    static func resolve(_ value: String, on page: String) -> URL? {
        guard let base = URL(string: "studio-guide://local/" + page),
              let relative = URL(string: value), relative.scheme == nil, relative.host == nil,
              let url = URL(string: value, relativeTo: base)?.absoluteURL.standardized,
              url.host == "local", !url.pathComponents.contains("..") else { return nil }
        return url
    }

    static func anchor(_ title: String) -> String {
        String(title.lowercased().filter { $0.isLetter || $0.isNumber || " _-".contains($0) })
            .replacingOccurrences(of: " ", with: "-")
    }

    static func context(workspace: String, tool: String) -> String {
        let names = ["sculpt": "sculpt", "uvMaterials": "surface", "animate": "motion", "render": "film"]
        if let chapter = names[workspace] { return "docs/studio/reference/\(chapter).md" }
        switch tool {
        case "Extrude", "Inset", "Bevel", "Loop Cut": return "docs/HELP.md#modeling-edit-mode"
        case "Move", "Rotate", "Scale": return "docs/HELP.md#transforms--precision"
        default: return "docs/studio/reference/model.md"
        }
    }

    struct Page: Identifiable, Sendable {
        let id: String
        let title: String
        let source: String

        init(id: String, source: String) {
            self.id = id
            self.source = source
            self.title = source.split(separator: "\n").first(where: { $0.hasPrefix("# ") })
                .map { String($0.dropFirst(2)) } ?? id
        }
    }

    struct Library: Sendable {
        let pages: [String: Page]

        init(root: URL) {
            let manager = FileManager.default
            var index = [String: Page]()
            // Avoid traversing thousands of images and package contents in the evidence folders.
            for folder in ["", "studio", "studio/reference", "studio/academy"] {
                let directory = root.appendingPathComponent(folder)
                for file in (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
                    where file.pathExtension == "md" {
                    let id = ["docs", folder, file.lastPathComponent].filter { !$0.isEmpty }.joined(separator: "/")
                    if let text = try? String(contentsOf: file, encoding: .utf8) {
                        index[id] = Page(id: id, source: text)
                    }
                }
            }
            pages = index
        }

        func search(_ query: String) -> [Page] {
            let terms = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
            guard !terms.isEmpty else { return [] }
            return pages.values.filter { page in
                terms.allSatisfy { page.source.localizedCaseInsensitiveContains($0) }
            }.sorted { a, b in
                func rank(_ page: Page) -> Int {
                    if page.title.localizedCaseInsensitiveContains(query) { return 0 }
                    if page.id.hasPrefix("docs/studio/") { return 1 }
                    return page.id.hasPrefix("docs/PARITY") ? 3 : 2
                }
                return (rank(a), a.title, a.id) < (rank(b), b.title, b.id)
            }
        }
    }
}

extension HelpManual {
    // Only known bundled assets are opened locally. Repository links use HTTPS.
    static func asset(_ url: URL, resources: URL? = Bundle.main.resourceURL) -> URL? {
        guard let resources, url.scheme == "studio-guide", url.host == "local" else { return nil }
        let path = String(url.path.dropFirst())
        let file: URL
        switch path {
        case "Fixtures/Parity/cad/Before.cadlink", "docs/milestones/Clockwork.macpoly", "docs/milestones/Clockwork.mp4":
            file = resources.appendingPathComponent("Examples/Academy/" + url.lastPathComponent)
        default:
            if path.hasPrefix("Examples/"), url.pathExtension == "macpoly", url.pathComponents.count == 3 {
                file = resources.appendingPathComponent(path)
            } else if path.hasPrefix("docs/"), ["webp","jpg","png","mp4"].contains(url.pathExtension) {
                file = resources.appendingPathComponent("Docs/" + path.dropFirst(5))
            } else { return nil }
        }
        let root = resources.resolvingSymlinksInPath().path + "/"
        guard file.resolvingSymlinksInPath().path.hasPrefix(root),
              FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }
}
