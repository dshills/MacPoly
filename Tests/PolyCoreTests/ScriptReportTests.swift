import XCTest
@testable import PolyCore
import PolyAutomation

final class ScriptReportTests: XCTestCase {
    func testErrorsAndOutputNeverPushEachOtherOutOfTheLog() {
        let error = Data("File \"script.py\", line 2 é\n".utf8), line = Data("line\n".utf8)
        for first in [true, false] {
            var log = ScriptLog(limit: 1000)
            if first { log.add(.error, error) }
            for _ in 0..<5000 { log.add(.output, line) }
            if !first { log.add(.error, error) }
            XCTAssertTrue(log.isCut)
            XCTAssertEqual(log.errors, String(decoding: error, as: UTF8.self))
            XCTAssertEqual(log.text.utf8.count, 1000)
            XCTAssertEqual(log.pieces.count, 2)
            XCTAssertEqual(log.pieces.first?.stream, first ? .error : .output, "The order stays.")
        }
        // Errors without end leave room for the newest output, and keep their own end.
        var log = ScriptLog(limit: 1000)
        log.add(.output, Data(repeating: 111, count: 5000))
        for i in 0..<5000 { log.add(.error, Data("error \(i)\n".utf8)) }
        XCTAssertEqual(log.errors.utf8.count, 750)
        XCTAssertTrue(log.errors.hasSuffix("error 4999\n"))
        XCTAssertEqual(log.text.utf8.count, 1000)
        // Both mixed, and one piece larger than everything.
        for i in 0..<5000 { log.add(i % 2 == 0 ? .output : .error, line) }
        XCTAssertEqual(log.text.utf8.count, 1000)
        XCTAssertLessThan(log.pieces.count, 200)
        log.add(.error, Data(repeating: 101, count: 9000))
        XCTAssertEqual(log.errors, String(repeating: "e", count: 750))
        // Short output is kept whole.
        var short = ScriptLog(limit: 1000)
        short.add(.output, line)
        short.add(.error, error)
        XCTAssertFalse(short.isCut)
        XCTAssertEqual(short.pieces.map(\.stream), [.output, .error])
    }

    private func run(_ commands: String, on snapshot: DocumentSnapshot) throws -> DocumentSnapshot {
        let request = Data(#"{"version":1,"commands":[\#(commands)]}"#.utf8)
        let plan = try AutomationRegistry.prepare(request, snapshot: snapshot, selection: .init())
        let history = TransactionHistory(initialSnapshot: snapshot)
        if let command = plan.command { _ = history.commit(command: command) }
        return history.committedSnapshot
    }

    func testChangesAreCountedInPlainWords() throws {
        let empty = DocumentSnapshot.makeDefault()
        let ids = (0..<2).map { _ in ObjectID().uuidString }
        let two = try run(ids.map { #"{"op":"object.add","id":"\#($0)","meshID":"\#(MeshID().uuidString)","name":"A","primitive":"cube"}"# }
            .joined(separator: ","), on: empty)
        XCTAssertEqual(ScriptReport.changes(from: empty, to: empty), "Finished. Nothing in the project changed.")
        XCTAssertTrue(ScriptReport.changes(from: empty, to: two).hasPrefix("Added 2 objects"))
        let moved = try run(#"{"op":"object.transform","id":"\#(ids[0])","translation":[1,2,3]}"#, on: two)
        XCTAssertEqual(ScriptReport.changes(from: two, to: moved), "Changed 1 object.")
        // The object itself stays the same when only its shape changes.
        let shaped = try run(#"{"op":"mesh.edit","id":"\#(ids[1])","operation":"subdivide","target":"all"}"#, on: moved)
        XCTAssertEqual(ScriptReport.changes(from: moved, to: shaped), "Changed 1 object.")
        let gone = try run(#"{"op":"object.remove","ids":["\#(ids[0])"]}"#, on: shaped)
        XCTAssertEqual(ScriptReport.changes(from: shaped, to: gone), "Removed 1 object.")
    }

    func testFindsTheFailingLine() {
        let python = """
        Traceback (most recent call last):
          File "/tmp/x/stool.py", line 9, in <module>
            build()
          File "/tmp/x/stool.py", line 4, in build
            scene.add("x")
          File "/Apps/macpoly/script.py", line 200, in add
        ValueError: no
        """
        XCTAssertEqual(ScriptReport.line(in: python, file: "stool.py"), 4)
        XCTAssertEqual(ScriptReport.line(in: "# command-line-arguments\n./stool.go:12:3: undefined: x\n./stool.go:20:1: y", file: "stool.go"), 12)
        XCTAssertEqual(ScriptReport.line(in: "goroutine 1:\n\t/tmp/x/stool.go:31 +0x1d", file: "stool.go"), 31)
        XCTAssertEqual(ScriptReport.line(in: "/x/stool.c:4:7: warning: unused\n/x/stool.c:9:1: error: no", file: "stool.c"), 9)
        XCTAssertEqual(ScriptReport.line(in: "thread 'main' panicked at /x/stool.rs:7:5:\nboom", file: "stool.rs"), 7)
        XCTAssertNil(ScriptReport.line(in: "footstool.go:3: no", file: "stool.go"))
        XCTAssertNil(ScriptReport.line(in: "failed", file: "stool.py"))
        // An agent's script has the same name as a file of MacPoly's own library.
        let own = """
        Traceback (most recent call last):
          File "/private/var/folders/x/T/macpoly-script-r4Ey9t/script.py", line 4, in <module>
          File "/Applications/MacPoly.app/Contents/Resources/Scripting/Python/macpoly/script.py", line 104, in _wait
        macpoly.script.ScriptError: This script may not read the project.
        """
        XCTAssertEqual(ScriptReport.line(in: own, file: "script.py"), 4)
    }

    func testMeasuresIndentation() {
        XCTAssertEqual(TextLineMap("a\n    b\n\tc\r\n  \td\n\t e\n   ").indentation, [0, 4, 4, 4, 5, 3])
        XCTAssertEqual(TextLineMap("").indentation, [0])
        XCTAssertEqual(TextLineMap("a\n").indentation, [0, 0])
    }

    func testColorsGo() {
        let source = "// note\nfunc a() { x := `b\nc`; return 1 }"
        let words = TextLineMap(source, language: .go).tokens.map { ((source as NSString).substring(with: $0.0), $0.1) }
        XCTAssertEqual(words.map(\.0), ["// note", "func", "`b\nc`", "return", "1"])
        XCTAssertEqual(words.map(\.1), [.comment, .keyword, .string, .keyword, .number])
        XCTAssertEqual(TextLineMap("/*/ if\n1 */ 2", language: .go).tokens.map(\.0), [NSRange(location: 0, length: 11), NSRange(location: 12, length: 1)])
        // An unfinished string reaches the end and no further.
        XCTAssertEqual(TextLineMap("`ab", language: .go).tokens.map(\.0), [NSRange(location: 0, length: 3)])
        XCTAssertTrue(TextLineMap("a / b", language: .go).tokens.isEmpty)
    }

    func testColorsRustAndC() {
        func words(_ source: String, _ language: TextLineMap.Language) -> [String] {
            TextLineMap(source, language: language).tokens.map { (source as NSString).substring(with: $0.0) }
        }
        XCTAssertEqual(words("fn f<'a>(x: &'a str) { ('b', '\\n', \"a\nb\") } // c", .rust), ["fn", "'b'", "'\\n'", "\"a\nb\"", "// c"])
        XCTAssertEqual(words("fn f(x: &'", .rust), ["fn"])
        XCTAssertEqual(words("/* a\n*/ int x = 'c'; # 2", .c), ["/* a\n*/", "int", "'c'", "2"])
        XCTAssertEqual(words("auto x = \"a", .cpp), ["auto", "\"a"])
    }
}
