import XCTest
@testable import PolyMCP

final class AgentSetupTests: XCTestCase {
    private var folder: URL!
    private let helper = "/Applications/MacPoly.app/Contents/Helpers/macpoly"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func settings(_ file: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    }

    func testConnectKeepsEverythingElseAndABackup() throws {
        let file = folder.appending(path: "config.json")
        let old = #"{"theme":"dark","mcpServers":{"files":{"command":"/bin/files","env":{"KEY":"secret"}}}}"#
        try Data(old.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertFalse(AgentSetup.isConnected(file, helper: helper))

        let backup = try XCTUnwrap(AgentSetup.connect(file, helper: helper))
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), old)
        let now = try settings(file)
        XCTAssertEqual(now["theme"] as? String, "dark")
        let servers = try XCTUnwrap(now["mcpServers"] as? [String: [String: Any]])
        XCTAssertEqual((servers["files"]?["env"] as? [String: String])?["KEY"], "secret")
        XCTAssertEqual(servers["macpoly"]?["args"] as? [String], ["mcp", "--live"])
        XCTAssertTrue(AgentSetup.isConnected(file, helper: helper))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)

        // A second time never overwrites the first backup.
        XCTAssertNotEqual(try AgentSetup.connect(file, helper: helper), backup)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), old)
    }

    func testDamagedSettingsAreLeftAlone() throws {
        for text in ["{ not json", #"{"mcpServers": []}"#, "[1]"] {
            let file = folder.appending(path: "bad.json")
            try Data(text.utf8).write(to: file)
            XCTAssertThrowsError(try AgentSetup.connect(file, helper: helper))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["bad.json"])
    }

    func testFirstSettingsFileIsPrivate() throws {
        let file = folder.appending(path: "new/mcp_config.json")
        XCTAssertNil(try AgentSetup.connect(file, helper: helper))
        XCTAssertTrue(AgentSetup.isConnected(file, helper: helper))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
    }

    func testEveryAgentHasAWayThatNamesTheHelper() throws {
        for agent in AgentApp.allCases {
            switch agent.way(helper: "/My Apps/macpoly", home: folder) {
            case .command(let line): XCTAssertTrue(line.hasSuffix("macpoly -- '/My Apps/macpoly' mcp --live"), line)
            case .file(let file): XCTAssertTrue(file.path.hasPrefix(folder.path))
            case .text(let text): XCTAssertTrue(text.contains("/My Apps/macpoly"))
            case .link(let link):
                let config = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "config" }?.value)
                let entry = try JSONSerialization.jsonObject(with: XCTUnwrap(Data(base64Encoded: config))) as? [String: Any]
                XCTAssertEqual(entry?["command"] as? String, "/My Apps/macpoly")
            }
        }
    }
}
