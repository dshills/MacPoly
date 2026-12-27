import Foundation
import XCTest
@testable import PolyCore
import PolyAutomation

final class ScriptNeedsTests: XCTestCase {
    private struct Example: Decodable {
        let name, language, script: String
        let permissions, missing: [ExtensionPermission]
        let certain, written: Bool
    }

    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The same scripts serve every language, and everything else that shows a script's list.
    func testReadsWhatEveryLanguageNeeds() throws {
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: Self.root.appending(path: "Scripts/scripting/needs.json")))
        XCTAssertGreaterThan(examples.count, 50)
        for example in examples {
            let needs = ScriptNeeds(text: example.script, language: try XCTUnwrap(ScriptLanguage(rawValue: example.language))), name = "\(example.name) (\(example.language))"
            XCTAssertEqual(needs.permissions, example.permissions, name)
            XCTAssertEqual(needs.missing.map(\.permission), example.missing, name)
            XCTAssertEqual(needs.isCertain, example.certain, name)
            XCTAssertEqual(needs.isWritten, example.written, name)
            let lines = example.script.split(separator: "\n", omittingEmptySubsequences: false)
            for need in needs.list {
                XCTAssertTrue(lines.indices.contains(need.line - 1), name)
                if let call = need.call { XCTAssertTrue(lines[need.line - 1].contains(call), "\(name): \(call) in line \(need.line)") }
            }
        }
    }

    /// text.find("a") is not a reason to ask for the project. scene.find("A") is.
    func testOnlyCallsOnTheProjectAreSure() throws {
        struct Trap: Decodable { let name, language, script: String; let sure: [ExtensionPermission] }
        let traps = try JSONDecoder().decode([Trap].self, from: Data(contentsOf: Self.root.appending(path: "Scripts/scripting/sure.json")))
        XCTAssertGreaterThan(traps.count, 15)
        for trap in traps {
            let needs = ScriptNeeds(text: trap.script, language: try XCTUnwrap(ScriptLanguage(rawValue: trap.language))), name = "\(trap.name) (\(trap.language))"
            XCTAssertEqual(needs.surelyMissing.map(\.permission), trap.sure, name)
            XCTAssertTrue(Set(trap.sure).isSubset(of: needs.missing.map(\.permission)), name)
        }
    }

    func testExampleScriptsListAllTheyUse() throws {
        let folder = Self.root.appending(path: "Examples/Scripting")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { ScriptLanguage(rawValue: $0.pathExtension) != nil }
        XCTAssertGreaterThan(files.count, 12)
        for file in files {
            let needs = ScriptNeeds(text: try String(contentsOf: file, encoding: .utf8), language: try XCTUnwrap(ScriptLanguage(rawValue: file.pathExtension)))
            XCTAssertTrue(needs.isCertain, file.lastPathComponent)
            XCTAssertFalse(needs.list.isEmpty, file.lastPathComponent)
            XCTAssertEqual(needs.missing, [], file.lastPathComponent)
        }
    }

    func testBrokenTextIsReadToItsEnd() {
        for language in ScriptLanguage.allCases {
            for text in ["", "\"", "'", "/*", "\"\"\"", "`${", "r#\"", "R\"x(", "script(", "run((((", ")))", "a.b.c.", "\\", "f\"{", "#", "x = y ="] {
                _ = ScriptNeeds(text: text, language: language)
                _ = ScriptNeeds(text: text + "\n" + text, language: language)
            }
        }
    }

    func testAScriptGetsItsListAndHearsOfAllThatIsMissing() throws {
        func open(_ text: String, asks: [String]?, allows: Set<ExtensionPermission>) throws -> (first: [String: Any], second: [String: Any], asked: [ExtensionPermission]?) {
            var session = ScriptSession(snapshot: .makeEmpty(), selection: .init(), label: "Test", token: "t", needs: ScriptNeeds(text: text, language: .python))
            var asked: [ExtensionPermission]?
            func send(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
                let line = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params] as [String: Any])
                let reply = session.reply(to: line, approve: { if case .permissions(let list) = $0 { asked = list; return Set(list).isSubset(of: allows) }; return false })
                return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(reply)) as? [String: Any])
            }
            var params: [String: Any] = ["token": "t", "protocol": ScriptingAPI.protocolVersion]
            params["permissions"] = asks
            let first = try send("session.open", params)
            let second = try send("session.run", ["commands": [["op": "material.add", "materialID": UUID().uuidString, "name": "Oak"]]])
            return (first, second, asked)
        }
        func message(_ reply: [String: Any]) -> String { (reply["error"] as? [String: Any])?["message"] as? String ?? "" }
        let text = "with macpoly.script(\"T\"%) as scene:\n    scene.add(\"A\")\n    scene.add_material(\"Oak\")\n    scene.tools.render_frame()\n"

        let found = try open(text.replacing("%", with: ""), asks: nil, allows: [.edit, .materialEdit, .tools])
        XCTAssertEqual(found.asked, [.edit, .materialEdit, .tools])
        XCTAssertEqual(message(found.second), "")

        let short = try open(text.replacing("%", with: ", needs=[\"document.edit\"]"), asks: ["document.edit"], allows: [.edit])
        XCTAssertEqual(message(short.first), "")
        XCTAssertTrue(message(short.second).contains("needs the permission material.edit"), message(short.second))
        XCTAssertTrue(message(short.second).contains("It also needs tools.run (line 4)"), message(short.second))

        let more = try open(text.replacing("%", with: ", needs=[\"document.edit\"]"), asks: ["document.edit", "mesh.edit"], allows: [.edit])
        XCTAssertTrue(message(more.first).contains("does not show that it asks for mesh.edit"), message(more.first))
    }

    func testWordsForThePerson() {
        XCTAssertEqual(ScriptNeeds.sentence([.read, .meshRead, .materialEdit]),
                       "It asks to look at objects and shapes, and to add, change and remove materials. You can undo everything it does in one step.")
        XCTAssertEqual(ScriptNeeds.words(.meshEdit), "add, change and remove shapes")
        for permission in ScriptingAPI.permissions { XCTAssertNotEqual(ScriptNeeds.words(permission), permission.rawValue) }
    }
}
