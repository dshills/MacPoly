import XCTest
import PolyCore
@testable import PolyMCP

final class StepNoteToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ name: String, _ settings: String, error: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let args = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: name, arguments: args)
        XCTAssertEqual(result.isError, error, "\(result.content)", line: line)
        guard case .text(let reply)? = result.content.first else { throw PolyCoreError.invalidOperation("No answer") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(reply.utf8))
    }

    func testAdviceDoesNotMoveThePartAndReturnsAfterRepair() async throws {
        try await call("object_add_primitive", #"{"name":"Stand","kind":"cube","size":[0.4,1,0.4],"translation":[0,0.5,0]}"#)
        let made = try await call("object_add_primitive", #"{"name":"Shelf","kind":"cube","size":[2,0.2,1],"translation":[0,1.2,0]}"#)
        let note = try XCTUnwrap(made["stepNotes"]?.arrayValue?.first)
        XCTAssertEqual(note["kind"]?.stringValue, "gap")
        XCTAssertEqual(note["objectIDs"]?.arrayValue?.count, 2)
        XCTAssertTrue(note["advice"]?.stringValue?.contains("[0, -0.1, 0]") == true)
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects.values.first { $0.name == "Shelf" }?.transform.translation.y, 1.2)
        let moved = try await call("object_transform", #"{"object":"Shelf","translation":[0,1.19,0]}"#)
        XCTAssertNil(moved["stepNotes"])
        let repaired = try await call("object_transform", #"{"object":"Shelf","translation":[0,1.1,0]}"#)
        XCTAssertNil(repaired["stepNotes"])
        let back = try await call("object_transform", #"{"object":"Shelf","translation":[0,1.18,0]}"#)
        XCTAssertEqual(back["stepNotes"]?.arrayValue?.first?["kind"]?.stringValue, "gap")
    }

    func testOneCheckAfterAllStepsAndNoChangeToUndo() async throws {
        let result = try await call("build_steps", #"{"label":"One stand","steps":[{"op":"object.add","name":"Stand","primitive":"cube"},{"op":"object.transform","id":"Stand","translation":[0,0.5,0],"scale":[1,1,1]},{"op":"object.add","name":"Twin","primitive":"cube"},{"op":"object.transform","id":"Twin","translation":[0,0.5,0],"scale":[1,1,1]}]}"#)
        XCTAssertTrue(result["stepNotes"]?.arrayValue?.contains { $0["kind"]?.stringValue == "stacked" } == true, "\(result)")
        _ = try await host.undo()
        let after = await host.readSnapshot()
        XCTAssertTrue(after.objects.isEmpty)
    }

    func testMissedCutEvenWhenTheCutterIsRemoved() async throws {
        try await call("object_add_primitive", #"{"name":"Block","kind":"cube","size":1,"translation":[0,0.5,0]}"#)
        try await call("object_add_primitive", #"{"name":"Drill","kind":"cylinder","height":0.5,"radius":0.1,"translation":[0,1.35,0]}"#)
        let result = try await call("mesh_boolean", #"{"objectA":"Block","objectB":"Drill","operation":"difference","deleteB":true}"#)
        XCTAssertEqual(result["stepNotes"]?.arrayValue?.first?["kind"]?.stringValue, "cutNothing", "\(result)")
        let scene = await host.readSnapshot()
        XCTAssertEqual(scene.objects.count, 1)
    }

    func testDifferenceModifierFlagsDisjointCuttersOnly() async throws {
        try await call("object_add_primitive", #"{"name":"Block","kind":"cube","size":1,"translation":[0,0.5,0]}"#)
        try await call("object_add_primitive", #"{"name":"Drill","kind":"cube","size":0.2,"translation":[1,0.5,0]}"#)
        let result = try await call("modifier_add", #"{"object":"Block","kind":"boolean","operation":"difference","target":"Drill"}"#)
        XCTAssertEqual(result["stepNotes"]?.arrayValue?.first?["kind"]?.stringValue, "cutNothing", "\(result)")
        let placed = try await call("object_transform", #"{"object":"Drill","translation":[0.48,0.5,0]}"#)
        XCTAssertNil(placed["stepNotes"])
        let back = try await call("object_transform", #"{"object":"Drill","translation":[1,0.5,0]}"#)
        XCTAssertEqual(back["stepNotes"]?.arrayValue?.first?["kind"]?.stringValue, "cutNothing")
    }

    func testNoWarningsForIntermediatePositionsInABatch() async throws {
        let result = try await call("build_steps", #"{"label":"Place parts","steps":[{"op":"object.add","name":"First","primitive":"cube"},{"op":"object.add","name":"Second","primitive":"cube"},{"op":"object.transform","id":"Second","translation":[4,0,0]}]}"#)
        XCTAssertNil(result["stepNotes"], "Only the final positions matter.")
    }

    func testFailureAndReadOnlyCallsDoNotReportEarlierWarnings() async throws {
        let added = try await call("object_add_primitive", #"{"name":"Block","kind":"cube","size":1,"translation":[0,0.55,0]}"#)
        XCTAssertEqual(added["stepNotes"]?.arrayValue?.first?["kind"]?.stringValue, "floating")
        let bad = try await call("object_transform", #"{"object":"Missing","translation":[1,2,3]}"#, error: true)
        XCTAssertNil(bad["stepNotes"])
        let inspected = try await call("scene_inspect", "{}")
        XCTAssertNil(inspected["stepNotes"])
    }
}
