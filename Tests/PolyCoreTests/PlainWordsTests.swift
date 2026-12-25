import PolyCore
import XCTest

/// What a person reads in the Library and in Help.
final class PlainWordsTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func testEveryExampleIsDescribed() throws {
        let files = try FileManager.default.contentsOfDirectory(at: root.appending(path: "Examples"), includingPropertiesForKeys: nil)
        let projects = Set(files.filter { $0.pathExtension == "macpoly" }.map { $0.deletingPathExtension().lastPathComponent })
        XCTAssertFalse(projects.isEmpty)
        XCTAssertEqual(projects, Set(ExampleDescriptions.all.keys))
        XCTAssertEqual(Set(ExampleDescriptions.all.values.map(\.title)).count, projects.count, "Two examples have the same title.")
        for (name, example) in ExampleDescriptions.all {
            for word in ["Showcase", "MCP", "Blender", "Parity", "Shader", "HDRI", "C++", "!"] {
                XCTAssertFalse("\(example.title) \(example.detail)".localizedCaseInsensitiveContains(word), "\(name) says \(word)")
            }
        }
    }

    func testTheManualReadsAsBlocks() {
        let blocks = HelpManual.blocks("""
            # Title

            One line
            and its end.
            - An item
            2. A step

            | Key | What |
            | --- | :-: |
            | `F` | Frame |

            ```sh
            macpoly  --help
            ```
            ---
            """)
        XCTAssertEqual(blocks.map(\.kind), [.heading(1), .text, .item("•"), .item("2."), .row, .row, .code, .rule])
        XCTAssertEqual(blocks[1].text, "One line and its end.")
        XCTAssertEqual(blocks[5].text, "`F`\u{1}Frame")
        XCTAssertEqual(blocks[6].text, "macpoly  --help")
        XCTAssertEqual(blocks.map(\.id), Array(0..<8))
    }

    func testLinksToOtherPagesKeepOnlyTheirWords() {
        let text = HelpManual.styled("See [Cloth](CLOTH.md) and [the site](https://example.com), **now**")
        XCTAssertEqual(String(text.characters), "See Cloth and the site, now")
        XCTAssertEqual(text.runs.compactMap(\.link).map(\.absoluteString), ["https://example.com"])
    }

    func testTheManualIsWhole() throws {
        let manual = try String(contentsOf: root.appending(path: "docs/HELP.md"), encoding: .utf8)
        let blocks = HelpManual.blocks(manual)
        XCTAssertGreaterThan(blocks.count, 150)
        XCTAssertFalse(blocks.contains { $0.text.hasPrefix("#") || $0.text.hasPrefix("|") || $0.kind != .code && $0.text.contains("```") })
        for old in ["LSCM", "Parity Showcase", "rejected in 1.0", "planned for a future release"] { XCTAssertFalse(manual.contains(old), old) }
    }
}
