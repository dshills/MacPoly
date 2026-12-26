import XCTest
import PolyCore
@testable import PolyMCP

/// An animal in one call, the way an agent asks for it.
final class AnimalToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> JSONValue {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        XCTAssertEqual(result.isError, fails, "\(tool): \(result.content)", line: line)
        guard case .text(let text) = result.content.first else { throw PolyCoreError.invalidOperation("No reply") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testAnAgentMakesAFoxAndChangesIt() async throws {
        let made = try await call("animal_add", ##"{"name":"Fox","animal":"dog","height":0.4,"tail":0.8,"tailWidth":2.2,"ears":0.22,"colors":{"coat":"#c4622d","belly":"#f2e6d6"},"translation":[1,0,2],"turnDegrees":90}"##)
        XCTAssertEqual(made["clips"]?.arrayValue?.compactMap { $0["move"]?.stringValue }, ["idle", "walk", "trot", "run", "turnLeft", "turnRight"])
        let check = try await call("motion_check", #"{"skeleton":"Fox"}"#)
        XCTAssertEqual(check["ok"]?.boolValue, true, "\(check)")
        let before = await host.readSnapshot(), id = try XCTUnwrap(before.objects.values.first { $0.name == "Fox" }).id
        let taller = try await call("animal_shape", #"{"skeleton":"Fox","legs":0.6}"#), after = await host.readSnapshot()
        XCTAssertNotNil(taller["metersPerSecond"]?["walk"]?.doubleValue)
        let body = try XCTUnwrap(after.animal(id)).record.body
        XCTAssertEqual(body.shape.legs, 0.6)
        XCTAssertEqual(body.shape.tail, 0.8, "what is left out stays")
        XCTAssertEqual(body.height, 0.4)
        _ = try await host.undo()
        let undone = await host.readSnapshot()
        XCTAssertEqual(undone.semanticHash(), before.semanticHash())
        try await call("animal_moves", #"{"skeleton":"Fox","moves":["walk"],"speed":1.3,"replace":true}"#)
    }

    func testWrongCallsChangeNothing() async throws {
        try await call("animal_add", #"{"name":"Rex","moves":["idle"]}"#)
        try await call("character_add", #"{"name":"Hero","moves":["idle"]}"#)
        let before = await host.readSnapshot()
        for (tool, settings) in [("animal_add", #"{"name":"A","animal":"dragon"}"#), ("animal_add", #"{"name":"A","legs":2}"#), ("animal_add", #"{"name":"A","legs":"long"}"#), ("animal_add", ##"{"name":"A","colors":{"wings":"#ffffff"}}"##),
                                 ("animal_moves", #"{"skeleton":"Rex","moves":["idle"]}"#), ("animal_moves", #"{"skeleton":"Hero"}"#), ("animal_shape", #"{"skeleton":"Hero","legs":0.5}"#), ("character_moves", #"{"skeleton":"Rex"}"#)] {
            try await call(tool, settings, fails: true)
        }
        let after = await host.readSnapshot()
        XCTAssertEqual(after.semanticHash(), before.semanticHash())
    }
}
