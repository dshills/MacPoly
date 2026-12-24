import PolyCore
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
        XCTAssertNil(scripts.earlier(than: script("entirely()\nnew()\nwork()\nhere()\nnow()\n", label: "New")))
        XCTAssertNil(scripts.earlier(than: script(next, .go)))
    }

    /// The names of agents' tools say nothing of approvals, and the settings that hold them are out of a script's reach.
    func testNoToolReachesTheList() {
        for tool in MCPToolRegistry.allSchemas {
            XCTAssertFalse(tool.name.contains("approv") || tool.name.contains("allow"), tool.name)
        }
        XCTAssertTrue(MCPScriptTools.schemas.allSatisfy { !$0.name.hasPrefix("script_") }, "A script cannot start another one.")
    }
}
