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

extension PlainWordsTests {
    func testGuideSearchFindsBodyTextAndRanksTitles() {
        let library = HelpManual.Library(root: root.appending(path: "docs"))
        XCTAssertEqual(library.search("redirect a marble").first?.id, "docs/studio/academy/marbles.md")
        XCTAssertTrue(library.search("Cobalt Ramp").contains { $0.id.hasSuffix("marbles.md") })
        XCTAssertTrue(library.search("Color depth").contains { $0.id == "docs/REAL_MATERIALS.md" })
        XCTAssertTrue(library.search("  ").isEmpty)
    }

    func testGuideLinkKeepsFragmentsAndResolvesAcrossFolders() throws {
        let label = HelpManual.styled("[Focus](../../HELP.md#frame-a-shot-with-a-camera)",
                                      page: "docs/studio/academy/hummingbird.md")
        let link = try XCTUnwrap(label.runs.compactMap(\.link).first)
        XCTAssertEqual(link.path, "/docs/HELP.md")
        XCTAssertEqual(link.fragment, HelpManual.anchor("Frame a shot with a camera"))
        XCTAssertEqual(HelpManual.resolve("#here", on: "docs/HELP.md")?.path, "/docs/HELP.md")
        XCTAssertNil(HelpManual.resolve("file:///tmp/a", on: HelpManual.home))
        XCTAssertNil(HelpManual.resolve("//host/file", on: HelpManual.home))
        XCTAssertNil(HelpManual.resolve("javascript:alert(1)", on: HelpManual.home))
    }

    func testPicturesAndExamplesResolveOnlyInsideBundle() throws {
        let block = try XCTUnwrap(HelpManual.blocks("![Rotor](shots/animate.webp)").first)
        XCTAssertEqual(block.kind, .picture("shots/animate.webp"))
        XCTAssertEqual(block.text, "Rotor")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("Examples")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("Test.macpoly"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("External.macpoly"), withDestinationURL: root)
        func asset(_ name: String) throws -> URL? {
            let url = try XCTUnwrap(HelpManual.resolve("../Examples/" + name, on: HelpManual.home))
            return HelpManual.asset(url, resources: dir)
        }
        XCTAssertEqual(try asset("Test.macpoly")?.lastPathComponent, "Test.macpoly")
        XCTAssertNil(try asset("External.macpoly"))
        XCTAssertNil(try asset("Missing.macpoly"))
        XCTAssertNil(try asset("Test.command"))
    }

    func testToolHelpHasChapterOrMatchingHeading() throws {
        let library = HelpManual.Library(root: root.appendingPathComponent("docs"))
        for workspace in WorkspaceKind.allCases {
            for tool in ["Move", "Rotate", "Scale", "Extrude", "Inset", "Bevel", "Loop Cut", "Select"] {
                let target = HelpManual.context(workspace: workspace.rawValue, tool: tool).components(separatedBy: "#")
                let page = try XCTUnwrap(library.pages[target[0]])
                if target.count == 2 {
                    XCTAssertTrue(HelpManual.blocks(page.source).contains { HelpManual.anchor($0.text) == target[1] })
                }
            }
        }
    }
}

extension PlainWordsTests {
    func testGalleryRetiresCardsWithoutInvalidatingOldNames() throws {
        let examples = root.appending(path: "Examples")
        let empty = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let entries = ExampleGallery.entries(folders: [examples, examples], local: empty)
        XCTAssertEqual(entries.count, 24)
        XCTAssertEqual(entries.filter { $0.shelf == .featured }.map(\.id),
                       ["RainyLibrary", "HypercarStudioReveal", "Hummingbird", "PerfumeBottle",
                        "LeafKnight", "TurtleReef", "SlowMorning", "CanyonBuggy"])
        XCTAssertEqual(entries.filter { $0.shelf == .learn }.count, 16)
        XCTAssertEqual(Set(ExampleDescriptions.all.keys).subtracting(entries.map(\.id)).count, 49)
        XCTAssertEqual(ExampleDescriptions.names(for: "Chess by Candlelight"), ["GrandChessAtelier"])
        XCTAssertFalse(entries.contains { $0.id == "GrandChessAtelier" })
        XCTAssertTrue(entries.allSatisfy { $0.previewURL != nil })
        XCTAssertEqual(entries.filter { $0.matches("windmill") }.map(\.id), ["Windmill"])
    }

    func testGalleryLocalProjectsAreOrderedAndOptional() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let keys = ExampleGallery.Shelf.allCases.flatMap(\.names)
        XCTAssertEqual(Set(keys).count, 34)
        let retired: Set<String> = ["After the Storm", "Midnight Express", "Velocity"]
        XCTAssertEqual(Set(ExampleGallery.localDetails.keys).subtracting(keys), retired)
        XCTAssertEqual(ExampleGallery.studies, ["The Watchmaker", "The Glasshouse", "The Observatory",
                                                "The Last Bee", "The Cathedral Below", "The Dragon's Library"])
        XCTAssertEqual(ExampleDescriptions.names(for: "The Dragon’s Library"), ["The Dragon's Library"])
        for name in ExampleGallery.localDetails.keys {
            XCTAssertEqual(ExampleDescriptions.names(for: name), [name])
        }
        for name in ["Last Train", "The Observatory", "Windmill", "Unrelated"] + retired.sorted() {
            let project = folder.appending(path: name + ".macpoly")
            try fm.createDirectory(at: project, withIntermediateDirectories: true)
            try Data().write(to: project.appending(path: "manifest.json"))
            if name != "The Observatory" { try Data().write(to: project.appending(path: "scene.json")) }
        }
        for name in retired {
            XCTAssertEqual(ExampleGallery.localPackage(named: name, in: folder)?.lastPathComponent, name + ".macpoly")
        }
        XCTAssertNil(ExampleGallery.localPackage(named: "The Observatory", in: folder))
        XCTAssertNil(ExampleGallery.localPackage(named: "Unrelated", in: folder))
        let visible = ExampleGallery.entries(folders: [], local: folder)
        XCTAssertEqual(visible.map(\.id), ["Last Train"])
        XCTAssertEqual(visible.first?.shelf, .featured)
        XCTAssertTrue(try XCTUnwrap(visible.first).matches("UMBRELLA street"))
    }
}
