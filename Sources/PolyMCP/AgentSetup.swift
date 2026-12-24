import Foundation

/// How each common agent learns about MacPoly. Nothing here runs without the person asking for it.
public enum AgentApp: String, CaseIterable, Sendable, Identifiable {
    case claudeCode, codex, claude, antigravity, cursor, other

    public enum Way: Sendable, Equatable {
        /// The person pastes one command in Terminal.
        case command(String)
        /// The agent's own app asks the person.
        case link(URL)
        /// MacPoly adds itself to the agent's settings file, after a yes.
        case file(URL)
        /// Settings to paste.
        case text(String)
    }

    public var id: String { rawValue }
    public var name: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        case .cursor: "Cursor"
        case .other: "Another agent"
        }
    }

    public func way(helper: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Way {
        let entry = AgentSetup.entry(helper: helper)
        switch self {
        case .claudeCode: return .command("claude mcp add --scope user macpoly -- \(AgentSetup.quoted(helper)) mcp --live")
        case .codex: return .command("codex mcp add macpoly -- \(AgentSetup.quoted(helper)) mcp --live")
        case .claude: return .file(home.appending(path: "Library/Application Support/Claude/claude_desktop_config.json"))
        case .antigravity: return .file(home.appending(path: ".gemini/config/mcp_config.json"))
        case .cursor:
            var link = URLComponents(string: "cursor://anysphere.cursor-deeplink/mcp/install")!
            let config = (try? AgentSetup.data(entry, pretty: false))?.base64EncodedString() ?? ""
            // A plus sign would arrive as a space.
            link.percentEncodedQuery = "name=macpoly&config=" + (config.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
            return .link(link.url!)
        case .other:
            return .text((try? AgentSetup.data(["mcpServers": ["macpoly": entry]], pretty: true)).map { String(decoding: $0, as: UTF8.self) } ?? "")
        }
    }
}

public enum AgentSetup {
    public enum Problem: LocalizedError, Equatable {
        case unreadable(String)
        public var errorDescription: String? {
            switch self { case .unreadable(let file): "\(file) is not in a form MacPoly can read, so it was left as it is." }
        }
    }

    static func entry(helper: String) -> [String: Any] { ["command": helper, "args": ["mcp", "--live"]] }

    static func quoted(_ path: String) -> String {
        path.allSatisfy { $0.isLetter || $0.isNumber || "/._-".contains($0) } ? path : "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func data(_ object: [String: Any], pretty: Bool) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes])
    }

    private static func read(_ file: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [:] }
        let data = try Data(contentsOf: file)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              settings["mcpServers"] == nil || settings["mcpServers"] is [String: Any] else { throw Problem.unreadable(file.lastPathComponent) }
        return settings
    }

    /// Whether the agent's settings already name this copy of MacPoly.
    public static func isConnected(_ file: URL, helper: String) -> Bool {
        let servers = (try? read(file))?["mcpServers"] as? [String: Any]
        return (servers?["macpoly"] as? [String: Any])?["command"] as? String == helper
    }

    /// Adds MacPoly and keeps every other setting. Returns the backup copy, or nil when there was no file yet.
    @discardableResult
    public static func connect(_ file: URL, helper: String) throws -> URL? {
        // A linked settings file stays linked.
        let file = file.resolvingSymlinksInPath(), files = FileManager.default
        var settings = try read(file)
        var servers = settings["mcpServers"] as? [String: Any] ?? [:]
        servers["macpoly"] = entry(helper: helper)
        settings["mcpServers"] = servers
        let new = try data(settings, pretty: true)

        guard files.fileExists(atPath: file.path) else {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard files.createFile(atPath: file.path, contents: new, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            return nil
        }
        var backup = file.appendingPathExtension("before-macpoly"), number = 2
        while files.fileExists(atPath: backup.path) {
            backup = file.appendingPathExtension("before-macpoly-\(number)")
            number += 1
        }
        try files.copyItem(at: file, to: backup)
        // These files can hold keys, so nobody else gains access.
        let access = try files.attributesOfItem(atPath: file.path)[.posixPermissions]
        try new.write(to: file, options: .atomic)
        if let access { try files.setAttributes([.posixPermissions: access], ofItemAtPath: file.path) }
        return backup
    }
}
