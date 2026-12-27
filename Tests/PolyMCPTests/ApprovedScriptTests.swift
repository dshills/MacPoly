import PolyCore
import PolyAutomation
@testable import PolyMCP
import XCTest

/// A person's lasting yes covers one exact script on one Mac.
@MainActor
final class ApprovedScriptTests: XCTestCase {
    private let suite = "macpoly-approved-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let text = (1...12).map { "step_\($0)()" }.joined(separator: "\n") + "\n"

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func script(_ text: String, _ language: ScriptLanguage = .python, label: String = "Stairs") -> AgentScript {
        AgentScript(text: text, language: language, label: label)
    }

    func testOnlyTheSameScriptIsAllowed() {
        let scripts = ApprovedScripts(defaults: defaults)
        XCTAssertNil(scripts.approval(for: script(text)))
        scripts.allow(script(text), from: "Claude")
        XCTAssertEqual(scripts.approval(for: script(text, label: "Another name"))?.label, "Stairs", "The person's name for it stays.")
        for other in [text + " ", text + "\n", String(text.dropLast()), text.replacingOccurrences(of: "\n", with: "\r\n"),
                      text.replacingOccurrences(of: "step_7", with: "step_8"), text.uppercased(), ""] {
            XCTAssertNil(scripts.approval(for: script(other)), other)
        }
        XCTAssertNil(scripts.approval(for: script(text, .typescript)))
        for limits in [ScriptLimits(seconds: 121), ScriptLimits(outputBytes: 1), ScriptLimits(folderBytes: 1), ScriptLimits(memoryBytes: 1)] {
            XCTAssertNil(scripts.approval(for: script(text), limits: limits), "Other limits need a new yes.")
        }
    }

    func testLettersThatOnlyLookTheSameAreAChange() {
        let scripts = ApprovedScripts(defaults: defaults), one = "print('caf\u{E9}')", two = "print('cafe\u{301}')"
        XCTAssertEqual(one, two, "Swift takes them for equal.")
        scripts.allow(script(one), from: "Claude")
        XCTAssertNil(scripts.approval(for: script(two)))
        XCTAssertEqual(scripts.earlier(than: script(two))?.changes.count, 2)
    }

    func testAllowedScriptsStayOnThisMac() throws {
        ApprovedScripts(defaults: defaults).allow(script(text), from: "Claude")
        XCTAssertNotNil(ApprovedScripts(defaults: defaults).approval(for: script(text)), "It holds after MacPoly starts again.")
        let other = "macpoly-other-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: other)?.removePersistentDomain(forName: other) }
        XCTAssertNil(ApprovedScripts(defaults: UserDefaults(suiteName: other)!).approval(for: script(text)), "Another Mac asks.")
        // Settings that were tampered with allow nothing: the text has to match its fingerprint.
        let key = try XCTUnwrap(defaults.persistentDomain(forName: suite)?.keys.first), data = try XCTUnwrap(defaults.data(forKey: key))
        let swapped = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "step_7", with: "erase_7")
        defaults.set(Data(swapped.utf8), forKey: key)
        XCTAssertNil(ApprovedScripts(defaults: defaults).approval(for: script(text.replacingOccurrences(of: "step_7", with: "erase_7"))))
        defaults.set(Data("{}".utf8), forKey: key)
        XCTAssertEqual(ApprovedScripts(defaults: defaults).all, [])
    }

    func testTakingItBack() {
        let scripts = ApprovedScripts(defaults: defaults), second = script("print(2)")
        scripts.allow(script(text), from: "Claude")
        scripts.allow(second, from: "Codex")
        scripts.askAgain(about: second)
        XCTAssertNil(scripts.approval(for: second), "A script that the person stopped asks again.")
        scripts.allow(second, from: "Codex")
        XCTAssertNotNil(scripts.approval(for: second))
        XCTAssertEqual(scripts.all.count, 2)
        scripts.remove(ApprovedScripts.fingerprint(of: second))
        XCTAssertNil(ApprovedScripts(defaults: defaults).approval(for: second))
        XCTAssertNotNil(scripts.approval(for: script(text)))
        scripts.removeAll()
        XCTAssertNil(ApprovedScripts(defaults: defaults).approval(for: script(text)))
    }

    private func opening(_ list: String, _ body: String = "scene.add(\"A\")") -> AgentScript {
        script("import macpoly\nwith macpoly.script(\"T\"\(list)) as scene:\n    \(body)\n")
    }

    func testAYesCoversTheListThatWasShown() throws {
        let scripts = ApprovedScripts(defaults: defaults), asked = opening(", needs=[\"document.edit\"]")
        scripts.allow(asked, from: "Claude")
        XCTAssertEqual(scripts.approval(for: asked)?.permissions, [.edit])
        XCTAssertEqual(AgentScriptRun(asked).granted, [.edit])
        XCTAssertEqual(AgentScriptRun(asked, approved: [.edit, .read, .file]).granted, [.edit, .read], "Files are never part of it.")

        let key = try XCTUnwrap(defaults.persistentDomain(forName: suite)?.keys.first), data = try XCTUnwrap(defaults.data(forKey: key))
        func stored(_ list: Any?) throws {
            var all = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            all[0]["permissions"] = list
            defaults.set(try JSONSerialization.data(withJSONObject: all), forKey: key)
        }
        // The same text, but this version of MacPoly finds more or less in it than the one before.
        try stored(["document.edit", "mesh.edit"])
        XCTAssertNotNil(ApprovedScripts(defaults: defaults).approval(for: asked), "A shorter list was part of the yes.")
        for less: [String]? in [["document.read"], [], nil] {
            try stored(less)
            let again = ApprovedScripts(defaults: defaults)
            XCTAssertEqual(again.all.count, 1)
            XCTAssertNil(again.approval(for: asked))
            XCTAssertEqual(again.earlier(than: asked)?.changes, [], "The question can say that the text is the same.")
            again.allow(asked, from: "Claude")
            XCTAssertNotNil(again.approval(for: asked), "One yes is enough.")
        }
    }

    func testAScriptWithoutAClearListIsNotShown() throws {
        XCTAssertNil(opening(", needs=[\"document.edit\"]").unclearNeeds)
        XCTAssertNil(opening("").unclearNeeds, "Without a list it gets what its calls need.")
        XCTAssertNil(opening(", needs=[\"document.edit\", \"tools.run\"]").unclearNeeds)
        for unclear in [opening(", needs=choose()"), opening("", "scene.command(name)"), script("print(1)")] {
            XCTAssertTrue(try XCTUnwrap(unclear.unclearNeeds).contains("plain list"), unclear.text)
        }
        let short = try XCTUnwrap(opening(", needs=[\"document.edit\"]", "scene.add_material(\"Oak\")").unclearNeeds)
        XCTAssertTrue(short.contains("material.edit (line 3, add_material)"), short)
        // A text has a find of its own, so this list is long enough.
        XCTAssertNil(opening(", needs=[\"document.edit\"]", "print(\"a b\".find(\"b\"), scene.add(\"A\"))").unclearNeeds)
        XCTAssertNil(script("#include \"macpoly.hpp\"\nint main() {\n    return macpoly::run(\"T\", macpoly::EditDocument, [](macpoly::Scene &scene) {\n        std::string text = \"ab\";\n        if (text.find(\"b\") == 1) scene.add(\"A\", \"cube\");\n    });\n}\n", .cpp).unclearNeeds)
    }

    func testTheListStaysSmall() {
        let scripts = ApprovedScripts(defaults: defaults), long = String(repeating: "x", count: 60 << 10)
        for number in 0..<30 { scripts.allow(script("\(number)\(long)"), from: "Claude", now: Date(timeIntervalSince1970: Double(number))) }
        XCTAssertLessThanOrEqual(scripts.all.reduce(0) { $0 + $1.text.utf8.count }, 1 << 20)
        XCTAssertNotNil(scripts.approval(for: script("29\(long)")))
        XCTAssertNil(scripts.approval(for: script("0\(long)")))
    }

    func testChangesAreShownLineByLine() throws {
        let scripts = ApprovedScripts(defaults: defaults)
        scripts.allow(script(text), from: "Claude")
        scripts.allow(script("print('something else')\n", label: "Other"), from: "Claude")
        let next = text.replacingOccurrences(of: "step_3()", with: "step_3(9)").replacingOccurrences(of: "step_10()\n", with: "") + "more()\n"
        let found = try XCTUnwrap(scripts.earlier(than: script(next)))
        XCTAssertEqual(found.approval.label, "Stairs")
        XCTAssertEqual(found.changes.map { "\($0.isAdded ? "+" : "-")\($0.line) \($0.text)" }, ["-3 step_3()", "+3 step_3(9)", "-10 step_10()", "+12 more()"])
        XCTAssertEqual(found.changes.map(\.pieces.changed), ["", "9", "step_10()", "more()"], "Only what differs is picked out.")
        XCTAssertNil(scripts.earlier(than: script("entirely()\nnew()\nwork()\nhere()\nnow()\n", label: "New")))
        XCTAssertNil(scripts.earlier(than: script(next, .go)))
    }

    func testChangesThatLookLikeNothingAreShown() throws {
        let scripts = ApprovedScripts(defaults: defaults)
        scripts.allow(script(text), from: "Claude")
        for (next, shown) in [(text.replacingOccurrences(of: "step_5()", with: "step_5()  "), "step_5()\u{B7}\u{B7}"),
                              (text.replacingOccurrences(of: "step_5()\n", with: "step_5()\r\n"), "step_5()\u{240D}"),
                              (text.replacingOccurrences(of: "step_5()", with: "\tstep_5()"), "\u{21E5}   step_5()"),
                              (text.replacingOccurrences(of: "step_5()", with: "step_5(\u{A0})"), "step_5(\u{237D})")] {
            XCTAssertEqual(try XCTUnwrap(scripts.earlier(than: script(next))).changes.last?.shown, shown)
        }
    }

    func testOtherLineEndingsAskAgainAndSaySo() throws {
        let scripts = ApprovedScripts(defaults: defaults), other = text.replacingOccurrences(of: "\n", with: "\r\n")
        scripts.allow(script(text), from: "Claude")
        XCTAssertNil(scripts.approval(for: script(other)), "Every byte counts.")
        for label in ["Stairs", "Another name"] {
            let only = try XCTUnwrap(scripts.earlier(than: script(other, label: label)))
            XCTAssertTrue(only.endings)
            XCTAssertEqual(only.changes, [])
        }
        // A letter that changed along with them is not lost among the returns.
        let both = try XCTUnwrap(scripts.earlier(than: script(other.replacingOccurrences(of: "step_3()", with: "step_3(9)"))))
        XCTAssertTrue(both.endings)
        XCTAssertEqual(both.changes.map { "\($0.isAdded ? "+" : "-")\($0.line) \($0.shown)" }, ["-3 step_3()", "+3 step_3(9)"])
        // And back again.
        scripts.removeAll()
        scripts.allow(script(other), from: "Claude")
        XCTAssertNil(scripts.approval(for: script(text)))
        XCTAssertEqual(scripts.earlier(than: script(text))?.endings, true)
        // One return more is shown where it is.
        XCTAssertEqual(scripts.earlier(than: script(other.replacingOccurrences(of: "step_3()\r", with: "step_3()")))?.endings, false)
    }

    /// What the person reads has to be what runs, in the same order.
    func testMisleadingLettersAreFound() {
        for letter in ["\u{202E}", "\u{2066}", "\u{200F}", "\u{200B}", "\u{FEFF}", "\u{3164}", "\u{1B}", "\u{0B}", "\u{2028}", "\u{E0041}"] {
            XCTAssertNotNil(AgentScript.hidden(in: "a\(letter)b"), letter.unicodeScalars.map { String($0.value, radix: 16) }.joined())
        }
        for letter in ["\u{5D0}", "\u{627}", "\u{FB2A}", "\u{10800}"] { XCTAssertNotNil(AgentScript.turning(in: "a = '\(letter)' # b")) }
        for fine in ["print('caf\u{E9}')", "# \u{4E2D}\u{6587} \u{1F3E0}\u{FE0F}", "\tx = 1\r\n"] {
            XCTAssertNil(AgentScript.hidden(in: fine))
            XCTAssertNil(AgentScript.turning(in: fine))
        }
    }

    func testLookAlikesAreMarked() {
        let found = LookAlike.all(in: "size = 1\ns\u{456}ze = 2\nprint('\u{434}\u{43E}\u{43C}', '\u{4E2D}\u{6587}', \u{430})\ncaf\u{E9}_2 = \u{1F3E0}\n\u{1D41A}b = 3")
        XCTAssertEqual(found.map { "\($0.line) \($0.name) \($0.alphabet)" }, ["2 s\u{456}ze Cyrillic", "3 \u{430} Cyrillic", "5 \u{1D41A}b mathematical"],
                       "Whole words of another language are fine.")
        XCTAssertEqual(found.first?.range, NSRange(location: 9, length: 4))
    }

    func testEscapesAreTheRightOnesForEachLanguage() {
        XCTAssertEqual(ScriptLanguage.allCases.map { $0.escape("\u{5D0}") }, ["\\u05D0", "\\u{5D0}", "\\u05D0", "\\u{5D0}", "\\u05D0", "\\u05D0"])
        XCTAssertEqual(ScriptLanguage.python.escape("\u{10800}"), "\\U00010800")
        XCTAssertEqual(ScriptLanguage.c.escape("\u{1B}"), "\\033")
        XCTAssertEqual(ScriptLanguage.go.escape("\u{1B}"), "\\x1B")
    }

    /// The names of agents' tools say nothing of approvals, and the settings that hold them are out of a script's reach.
    func testNoToolReachesTheList() {
        for tool in MCPToolRegistry.allSchemas {
            XCTAssertFalse(tool.name.contains("approv") || tool.name.contains("allow"), tool.name)
        }
        XCTAssertTrue(MCPScriptTools.schemas.allSatisfy { !$0.name.hasPrefix("script_") }, "A script cannot start another one.")
    }
}
