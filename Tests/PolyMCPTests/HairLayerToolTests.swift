import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMCP

final class HairLayerToolTests: XCTestCase {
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

    func testRibbonBraidsSupportResizingAndRemovingTheCrownBow() async throws {
        try await call("character_add", #"{"name":"Alice","detail":"medium","facePreset":"resolute","hair":"ribbonBraids","moves":[]}"#)
        let listed = try await call("character_hair", #"{"character":"Alice"}"#)
        let layers = try XCTUnwrap(listed["layers"]?.arrayValue)
        XCTAssertEqual(layers.last?["kind"]?.stringValue, "bow")
        XCTAssertEqual(layers.first { $0["name"]?.stringValue == "Fringe" }?["smoothing"]?.doubleValue, 0.92)
        try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Fringe","smoothing":1.1}]}"#, fails: true)
        try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Crown Bow","smoothing":0.5}]}"#, fails: true)
        let softened = try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Temple Curls","smoothing":0.6}]}"#)
        XCTAssertEqual(softened["layers"]?.arrayValue?.first { $0["name"]?.stringValue == "Temple Curls" }?["smoothing"]?.doubleValue, 0.6)
        try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Crown Bow","fold":1.1}]}"#, fails: true)
        try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Temple Curls","fold":0.4}]}"#, fails: true)
        let resized = try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Crown Bow","width":0.20,"length":0.7,"twist":0.15,"fold":0.45}]}"#)
        XCTAssertEqual(resized["layers"]?.arrayValue?.last?["fold"]?.doubleValue, 0.45)
        XCTAssertEqual(resized["layers"]?.arrayValue?.last?["width"]?.doubleValue, 0.2)
        let removed = try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Crown Bow","remove":true}]}"#)
        XCTAssertEqual(removed["layers"]?.arrayValue?.count, layers.count - 1)
        XCTAssertTrue(removed["layers"]?.arrayValue?.contains { $0["kind"]?.stringValue == "braid" } == true)
        _ = try await host.undo()
        let restored = try await call("character_hair", #"{"character":"Alice"}"#)
        XCTAssertEqual(resized["layers"], restored["layers"])
    }

    func testDrawListAndChangeLayers() async throws {
        try await call("character_add", #"{"name":"Alice","moves":["idle"]}"#)
        let made = try await call("character_hair", ##"{"character":"Alice","style":"twin_braids","color":"#f2cc80"}"##)
        let names = try XCTUnwrap(made["layers"]?.arrayValue).compactMap { $0["name"]?.stringValue }
        XCTAssertGreaterThan(names.count, 3)
        let before = await host.readSnapshot().revision, listed = try await call("character_hair", #"{"character":"Alice"}"#), after = await host.readSnapshot().revision
        XCTAssertEqual(before, after, "Listing changes nothing")
        XCTAssertEqual(listed["layers"], made["layers"])
        let guides = #"[[[0,0.45,0.1],[0.1,0.3,0.45],[0.12,0,0.5]]]"#
        let changed = try await call("character_hair", #"{"character":"Alice","layers":[{"name":"\#(names[0])","locks":4},{"name":"Extra","guides":\#(guides),"width":0.03}]}"#)
        XCTAssertEqual(changed["layers"]?.arrayValue?.count, names.count + 1)
        XCTAssertEqual(changed["layers"]?.arrayValue?.first?["locks"]?.intValue, 4)
        _ = try await host.undo()
        let back = await host.readSnapshot().objects.values.compactMap(\.hair).first?.layers?.count
        XCTAssertEqual(back, names.count, "One undo step")
    }

    func testHairSwingsInTheClipsAndOneUndoTakesAllOfItBack() async throws {
        try await call("character_add", #"{"name":"Alice","moves":["run"]}"#)
        let before = await host.readSnapshot()
        func swings(_ scene: DocumentSnapshot, _ clip: String) -> Int { scene.clips.values.first { $0.name == clip }?.tracks.count(where: \.isSwing) ?? 0 }
        try await call("character_hair", #"{"character":"Alice","style":"twin_braids"}"#)
        let haired = await host.readSnapshot()
        XCTAssertGreaterThan(swings(haired, "Alice Run"), 5)
        try await call("character_moves", #"{"skeleton":"Alice Rig","moves":["walk"]}"#)
        let moving = await host.readSnapshot()
        XCTAssertEqual(swings(moving, "Alice Walk"), swings(haired, "Alice Run"))
        XCTAssertEqual(moving.clips.values.first { $0.name == "Alice Run" }, haired.clips.values.first { $0.name == "Alice Run" })
        _ = try await host.undo()
        let one = await host.readSnapshot().semanticHash()
        XCTAssertEqual(one, haired.semanticHash())
        _ = try await host.undo()
        let two = await host.readSnapshot().semanticHash()
        XCTAssertEqual(two, before.semanticHash())
    }

    func testLinesOverAPictureBecomeGuidesOnTheHead() async throws {
        try await call("character_add", #"{"name":"Alice","moves":["idle"]}"#)
        try await call("character_hair", #"{"character":"Alice","style":"layered"}"#)
        // The head is 200 pixels high in the middle of the picture and looks at the viewer. The first point lies on its forehead.
        let layers = #""layers":[{"name":"Traced","width":0.05,"traced":[[[400,240],[400,270],[430,300,0.2]],[[500,300,0,0.1],[510,400,0,0.1]]]}]"#
        let front = try await call("character_hair", #"{"character":"Alice","picture":{"center":[400,300],"size":200},\#(layers)}"#)
        func guides(_ reply: JSONValue) throws -> [[[Double]]] { try XCTUnwrap(reply["layers"]?.arrayValue?.last?["guides"]?.arrayValue).map { try XCTUnwrap($0.arrayValue).map { try XCTUnwrap($0.arrayValue).compactMap(\.doubleValue) } } }
        let laid = try guides(front)
        XCTAssertEqual(laid[0][0][0], 0, accuracy: 0.002)
        XCTAssertEqual(laid[0][0][1], 0.3, accuracy: 0.002)
        XCTAssertGreaterThan(laid[0][0][2], 0.2, "In front of the face, not behind it")
        XCTAssertEqual(laid[1][1], [0.55, -0.5, 0.1])
        // A head that looks to the right of the picture shows its right side, so the same line lies further to that side of it.
        let side = try guides(try await call("character_hair", #"{"character":"Alice","picture":{"center":[400,300],"size":200,"turn":60},\#(layers)}"#))
        XCTAssertLessThan(side[0][0][0], -0.15)
        let before = await host.readSnapshot().semanticHash()
        try await call("character_hair", #"{"character":"Alice",\#(layers)}"#, fails: true)
        try await call("character_hair", #"{"character":"Alice","picture":{"center":[400,300]},\#(layers)}"#, fails: true)
        try await call("character_hair", #"{"character":"Alice","picture":{"center":[400,300],"size":200},"layers":[{"name":"Traced","traced":[[[1]]]}]}"#, fails: true)
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }

    func testRefusalsChangeNothing() async throws {
        try await call("character_add", #"{"name":"Alice","moves":["idle"]}"#)
        try await call("character_hair", #"{"character":"Alice","layers":[{"name":"Fringe","width":0.03}]}"#, fails: true)
        try await call("character_hair", #"{"character":"Alice","style":"twin_braids","finish":"cards"}"#, fails: true)
        try await call("character_hair", #"{"character":"Alice","style":"flowing"}"#)
        let before = await host.readSnapshot().semanticHash()
        for settings in [#"{"character":"Alice","length":2}"#, #"{"character":"Alice","layers":[{"name":"Nobody"}]}"#, #"{"character":"Alice","layers":[{"width":0.1}]}"#,
                         #"{"character":"Alice","layers":[{"name":"Fringe","width":"wide"}]}"#, #"{"character":"Alice","layers":[{"name":"Fringe","sparkle":1}]}"#] {
            try await call("character_hair", settings, fails: true)
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }
}
