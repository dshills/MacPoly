import XCTest
import PolyCore
import PolyAutomation
@testable import PolyMCP

final class CADLinkToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    private let fixed = UUID().uuidString, knob = UUID().uuidString, link = UUID().uuidString

    private func source(at url: URL, revision: String, linkID: String? = nil) throws {
        let text = """
        {"version":1,"linkID":"\(linkID ?? link)","revision":"\(revision)","units":"mm","up":"Z",
         "parts":[
           {"id":"\(fixed)","name":"Plate","editable":false,"positions":[0,0,0,10,0,0,0,10,0,0,0,10],
            "indices":[0,2,1,0,1,3,0,3,2,1,2,3],
            "finish":{"color":[0.4,0.5,0.6],"metallic":0.1,"roughness":0.4,"opacity":1}},
           {"id":"\(knob)","name":"Knob","editable":true,"positions":[20,0,0,30,0,0,20,10,0,20,0,10],
            "indices":[0,2,1,0,1,3,0,3,2,1,2,3],
            "finish":{"color":[0.1,0.5,0.6],"metallic":0.1,"roughness":0.4,"opacity":1},
            "sculpt":{"axis":[0,0,1],"weights":[0,0,0,1],"limitMM":1,"basis":[0,0,0,0,0,0,0,0,0,0,0,0,0.1,0.2,0.3,0.4]}}
         ],"frames":[]}
        """
        try Data(text.utf8).write(to: url)
    }

    @discardableResult
    private func call(_ name: String, _ args: [String: JSONValue] = [:], fails: Bool = false,
                      line: UInt = #line) async throws -> JSONValue {
        let result = await tools.callTool(name: name, arguments: args)
        XCTAssertEqual(result.isError, fails, "\(name) \(result.content)", line: line)
        guard case .text(let text)? = result.content.first else { throw PolyCoreError.invalidOperation("Missing MCP reply.") }
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    func testIndependentControls() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("Base.cadlink")
        try source(at: path, revision: UUID().uuidString)
        try await call("cad_link_load", ["path": .string(path.path)])
        let values = JSONValue.array([.double(-1), .double(0.5), .double(1), .double(-0.5)])
        for invalid: [String: JSONValue] in [
            ["id": .string(fixed), "controlsMM": values],
            ["id": .string(knob), "controlsMM": values, "amountMM": .int(0)],
            ["id": .string(knob), "controlsMM": .array([.int(0)])],
            ["id": .string(knob), "controlsMM": .array([.int(0),.int(0),.int(2),.int(0)])]
        ] {
            try await call("cad_link_sculpt", invalid, fails: true)
        }
        try await call("cad_link_sculpt", ["id": .string(knob), "controlsMM": values])
        try source(at: path, revision: UUID().uuidString)
        let fresh = try await call("cad_link_refresh", ["path": .string(path.path)])
        let part = try XCTUnwrap(fresh["parts"]?.arrayValue?.last)
        XCTAssertEqual(part["controlsMM"]?.arrayValue?.compactMap(\.doubleValue), [-1,0.5,1,-0.5])
        XCTAssertNil(part["sculptAmountMM"])
        let snapshot = await host.readSnapshot()
        let review = try JSONDecoder().decode(JSONValue.self, from: snapshot.cadReturnData())
        let edited = try XCTUnwrap(review["edits"]?.arrayValue?.first?["positions"]?.arrayValue)
        XCTAssertEqual(try XCTUnwrap(edited.last?.doubleValue), 10.1, accuracy: 1e-9)
        let reset = try await call("cad_link_sculpt", ["id": .string(knob), "amountMM": .int(0)])
        XCTAssertEqual(reset["parts"]?.arrayValue?.last?["sculptAmountMM"]?.doubleValue, 0)
    }

    func testRoundTripThroughTools() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("Part.cadlink"), output = folder.appendingPathComponent("Review.cadreturn")
        let input = ["path": JSONValue.string(path.path)], target = ["path": JSONValue.string(output.path)]
        try source(at: path, revision: UUID().uuidString)
        let initial = try await call("cad_link_status")
        XCTAssertEqual(initial["linked"]?.boolValue, false)
        try await call("cad_link_refresh", input, fails: true)
        let loaded = try await call("cad_link_load", input)
        XCTAssertEqual(loaded["linkID"]?.stringValue, link)
        XCTAssertEqual(loaded["parts"]?.arrayValue?.count, 2)
        let before = await host.readSnapshot()
        let same = try await call("cad_link_refresh", input)
        XCTAssertEqual(same["changed"]?.boolValue, false)
        try await call("cad_link_load", input, fails: true)
        try await call("cad_link_finish", ["id": .string(fixed)], fails: true)
        try await call("cad_link_finish", ["id": .string(fixed), "color": .array([.int(1)])], fails: true)
        try await call("cad_link_finish", ["id": .string(fixed), "opacity": .double(1.2)], fails: true)
        try await call("cad_link_return", input, fails: true)
        try await call("cad_link_sculpt", ["id": .string(fixed), "amountMM": .double(0.1)], fails: true)
        try await call("cad_link_sculpt", ["id": .string(knob), "amountMM": .double(1.2)], fails: true)
        try source(at: path, revision: UUID().uuidString, linkID: UUID().uuidString)
        try await call("cad_link_refresh", input, fails: true)
        let unmodified = await host.readSnapshot()
        XCTAssertEqual(before.revision, unmodified.revision)

        try await call("cad_link_finish", ["id": .string(fixed), "metallic": .double(0.8)])
        try await call("cad_link_sculpt", ["id": .string(knob), "amountMM": .double(0.2)])
        try await call("cad_link_sculpt", ["id": .string(knob), "amountMM": .double(0.5)])
        let revision = UUID().uuidString
        try source(at: path, revision: revision)
        let refreshed = try await call("cad_link_refresh", input)
        XCTAssertEqual(refreshed["revision"]?.stringValue, revision)
        let parts = try XCTUnwrap(refreshed["parts"]?.arrayValue)
        let plate = try XCTUnwrap(parts.first { $0["id"]?.stringValue == fixed })
        XCTAssertEqual(plate["finishOverridden"]?.boolValue, true)
        XCTAssertEqual(try XCTUnwrap(plate["finish"]?["metallic"]?.doubleValue), 0.8, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(plate["finish"]?["roughness"]?.doubleValue), 0.4, accuracy: 0.00001)
        let control = try XCTUnwrap(parts.first { $0["id"]?.stringValue == knob })
        XCTAssertEqual(try XCTUnwrap(control["sculptAmountMM"]?.doubleValue), 0.5, accuracy: 0.00001)
        let saved = try await call("cad_link_return", target)
        XCTAssertEqual(saved["path"]?.stringValue, output.path)
        let data = try Data(contentsOf: output)
        let edits = try JSONDecoder().decode(JSONValue.self, from: data)
        XCTAssertEqual(edits["revision"]?.stringValue, revision)
        XCTAssertEqual(edits["edits"]?.arrayValue?.count, 2)
        let moved = try XCTUnwrap(edits["edits"]?.arrayValue?.first { $0["id"]?.stringValue == knob })
        XCTAssertEqual(try XCTUnwrap(moved["positions"]?.arrayValue?.last?.doubleValue), 10.5, accuracy: 0.00001)
        try await call("cad_link_return", target, fails: true)
        XCTAssertEqual(try Data(contentsOf: output), data)
        _ = try await host.undo()
        let status = try await call("cad_link_status")
        XCTAssertEqual(status["revision"], loaded["revision"])
    }

    func testStudioSetsCameraAndLeavesReviewIntact() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".cadlink")
        defer { try? FileManager.default.removeItem(at: path) }
        try source(at: path, revision: UUID().uuidString)
        try await call("cad_link_studio", fails: true)
        try await call("cad_link_load", ["path": .string(path.path)])
        try await call("cad_link_sculpt", ["id": .string(knob), "amountMM": .double(0.25)])
        try await call("cad_link_finish", ["id": .string(fixed), "metallic": .double(0.72)])
        let before = await host.readSnapshot()
        try await call("cad_link_studio", ["view": .string("unknown")], fails: true)
        try await call("cad_link_studio", ["view": .string("profile")])
        let studio = await host.readSnapshot()
        XCTAssertTrue(studio.hasCADStudio && studio.calibratedLighting)
        XCTAssertNotNil(studio.renderSettings.activeCameraID)
        XCTAssertEqual(studio.renderSettings.width, studio.renderSettings.height)
        XCTAssertEqual(studio.images.count, 2)
        XCTAssertEqual(try studio.cadReturnData(), try before.cadReturnData())
        try await call("cad_link_studio", fails: true)
        _ = try await host.undo()
        let original = await host.readSnapshot()
        XCTAssertFalse(original.hasCADStudio)
        XCTAssertEqual(original.semanticHash(), before.semanticHash())
    }

    func testDiscoveryAndScriptConfinement() throws {
        let scripts = MCPScriptTools(folder: nil, isConfined: true)
        for tool in ["cad_link_load", "cad_link_refresh", "cad_link_return"] {
            XCTAssertNotNil(MCPToolGuide.byName[tool])
            XCTAssertThrowsError(try scripts.prepare(tool, settings: Data("{}".utf8))) {
                XCTAssertEqual(($0 as? ScriptError)?.code, .notPermitted)
            }
        }
        XCTAssertEqual(MCPToolGuide.annotations(for: "cad_link_status")["readOnlyHint"]?.boolValue, true)
        XCTAssertEqual(MCPToolGuide.annotations(for: "cad_link_return")["readOnlyHint"]?.boolValue, false)
        for tool in ["cad_link_status", "cad_link_finish", "cad_link_sculpt", "cad_link_studio"] {
            XCTAssertNotNil(MCPToolGuide.byName[tool])
            XCTAssertTrue(ConfinedTools.allowed.contains(tool))
        }
    }
}
