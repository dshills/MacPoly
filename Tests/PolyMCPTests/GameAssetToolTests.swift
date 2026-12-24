import PolyCore
import PolyExchange
@testable import PolyMCP
import XCTest

/// The way an agent makes a small pack of props for a game engine.
final class GameAssetToolTests: XCTestCase {
    private let host = InMemoryMCPDocumentHost(initialSnapshot: .makeEmpty())
    private lazy var tools = MCPToolRegistry(host: host, renderEngine: MCPRenderEngine())
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("game-assets-\(UUID().uuidString)")

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    private func call(_ tool: String, _ settings: String, fails: Bool = false, line: UInt = #line) async throws -> [String: JSONValue] {
        let given = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(settings.utf8)).objectValue)
        let result = await tools.callTool(name: tool, arguments: given)
        guard case .text(let text)? = result.content.first else { return [:] }
        XCTAssertEqual(result.isError, fails, text, line: line)
        return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue ?? [:]
    }

    private func pack() async throws {
        try await call("object_add_primitive", #"{"kind":"sphere","name":"Mossy Rock","translation":[3,1,0]}"#)
        try await call("object_add_primitive", #"{"kind":"cylinder","name":"Barrel","translation":[-3,1,0]}"#)
    }

    func testAPackGetsLevelsAndCollisionInOneStepAndBecomesOneFileEach() async throws {
        try await pack()
        let before = await host.readHistorySummary().undoCount
        let set = try await call("game_asset_set", """
        {"objects":["Mossy Rock","Barrel"],"levels":[{"triangles":0.5},{"triangles":0.2,"below":0.1}],"hideBelow":0.02,"collision":[{"shape":"convex"}]}
        """)
        let after = await host.readHistorySummary().undoCount
        XCTAssertEqual(after, before + 1)
        for asset in try XCTUnwrap(set["assets"]?.arrayValue).compactMap(\.objectValue) {
            let full = try XCTUnwrap(asset["triangles"]?.intValue), levels = (asset["levels"]?.arrayValue ?? []).compactMap(\.objectValue)
            let counts = levels.compactMap { $0["triangles"]?.intValue }
            XCTAssertEqual(counts.count, 2)
            XCTAssertLessThan(counts[0], full)
            XCTAssertLessThan(counts[1], counts[0])
            XCTAssertEqual(levels.map { $0["below"]?.doubleValue }, [0.5, 0.1])
        }

        let check = try await call("game_asset_check", #"{"engine":"unreal"}"#)
        XCTAssertEqual(check["format"]?.stringValue, "fbx")
        XCTAssertEqual(check["ready"]?.boolValue, true)
        XCTAssertTrue((check["warnings"]?.arrayValue ?? []).contains { $0.stringValue?.contains("atOrigin") == true })
        let codes = (check["losses"]?.arrayValue ?? []).compactMap { $0.objectValue?["code"]?.stringValue }
        let allow = String(decoding: try JSONEncoder().encode(codes), as: UTF8.self)

        let settings = #"{"objects":["Mossy Rock","Barrel"],"engine":"unreal","outputDirectory":"\#(folder.path)","atOrigin":true,"allowLoss":\#(allow)}"#
        let files = try XCTUnwrap(try await call("game_asset_export", settings)["files"]?.arrayValue).compactMap { $0.objectValue?["path"]?.stringValue }
        XCTAssertEqual(files.map { ($0 as NSString).lastPathComponent }, ["Mossy_Rock.fbx", "Barrel.fbx"])
        let back = try ExchangeRegistry.read(.fbx, from: URL(fileURLWithPath: files[0]))
        XCTAssertEqual(back.bounds.center.x, 0, accuracy: 0.05, "the pivot is at the origin of the file")
        // The rock in the project stays where it was.
        let rock = await host.readSnapshot().objects.values.first { $0.name == "Mossy Rock" }
        XCTAssertEqual(rock?.transform.translation, [3, 1, 0])

        let again = try await call("game_asset_export", settings, fails: true)
        XCTAssertEqual(again["code"]?.stringValue, "FILE_EXISTS")
    }

    func testCollisionTakesSizesAndOnlyWhatIsPassedChanges() async throws {
        try await pack()
        try await call("game_asset_set", #"{"objects":["Barrel"],"levels":[{"triangles":0.5}],"collision":[{"shape":"box","size":[1,2,3],"center":[0,1,0]},{"shape":"capsule"},{"shape":"sphere","radius":0.5}]}"#)
        try await call("game_asset_set", #"{"objects":["Barrel"],"levels":[]}"#)
        let spec = await host.readSnapshot().objects.values.first { $0.name == "Barrel" }?.gameAsset
        XCTAssertEqual(spec?.levels, [])
        XCTAssertEqual(spec?.collisions.map(\.geometry.displayName), ["Box", "Capsule", "Sphere"])
        XCTAssertEqual(spec?.collisions.first?.geometry, .box(size: [1, 2, 3]))
        XCTAssertEqual(spec?.collisions.first?.transform.translation, [0, 1, 0])
        try await call("game_asset_set", #"{"objects":["Barrel"],"collision":[]}"#)
        let none = await host.readSnapshot().objects.values.first { $0.name == "Barrel" }?.gameAsset
        XCTAssertNil(none)
    }

    func testRefusalsSayWhatToDoAndChangeNothing() async throws {
        try await pack()
        let before = await host.readSnapshot().semanticHash()
        for (tool, settings, words) in [
            ("game_asset_set", #"{"objects":["Barrel"]}"#, "levels, collision or hideBelow"),
            ("game_asset_set", #"{"objects":["Barrel"],"levels":[{}]}"#, "Level 1"),
            ("game_asset_set", #"{"objects":["Barrel"],"levels":[{"triangles":0.5,"below":0.2},{"triangles":0.2,"below":0.4}]}"#, "LOD2"),
            ("game_asset_set", #"{"objects":["Barrel"],"collision":[{"shape":"sphere","height":2}]}"#, "no 'height'"),
            ("game_asset_check", "{}", "game_asset_set"),
            ("game_asset_export", #"{"objects":["Barrel"],"engine":"unreal"}"#, "outputDirectory or outputPath"),
            ("game_asset_export", #"{"objects":["Barrel"],"engine":"unreal","outputPath":"/tmp/barrel.glb"}"#, ".fbx")
        ] {
            let reply = try await call(tool, settings, fails: true)
            let said = [reply["message"], reply["suggestedAction"]].compactMap { $0?.stringValue }.joined(separator: " ")
            XCTAssertTrue(said.contains(words), said)
        }
        let after = await host.readSnapshot().semanticHash()
        XCTAssertEqual(after, before)
    }

    func testAnAgentFindsTheTools() {
        for words in ["LOD", "detail levels for Unity", "collision shape", "export FBX for Unreal", "game asset"] {
            XCTAssertTrue(MCPToolGuide.search(words).prefix(4).contains { $0.name.hasPrefix("game_asset_") }, "\(words): \(MCPToolGuide.search(words).prefix(4).map(\.name))")
        }
    }
}
