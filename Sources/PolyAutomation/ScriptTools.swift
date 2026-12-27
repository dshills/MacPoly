import Foundation
import PolyCore

/// What a script asks the person for.
public enum ScriptRequest: Sendable, Equatable {
    /// Asked once, when the script connects.
    case permissions([ExtensionPermission])
    /// A tool is about to read or write files in this folder.
    case folder(URL)
}

/// What one tool did to the script's copy of the project.
public struct ScriptToolResult: Sendable {
    public let scene: DocumentSnapshot
    public let selection: SelectionState
    /// False for a tool that only looked.
    public let changed: Bool
    /// One JSON object with the tool's own result, notes and pictures.
    public let reply: Data

    public init(scene: DocumentSnapshot, selection: SelectionState, changed: Bool, reply: Data) {
        self.scene = scene
        self.selection = selection
        self.changed = changed
        self.reply = reply
    }
}

/// The tools that agents use, for a script. They live in a module above this one.
public protocol ScriptTools: Sendable {
    /// Checks a call before anything happens. Returns the settings with full
    /// paths, and every folder the tool will read or write in.
    func prepare(_ tool: String, settings: Data) throws -> (settings: Data, folders: [URL])

    /// Blocks until the tool is done, also when it renders or simulates.
    func run(_ tool: String, settings: Data, scene: DocumentSnapshot, selection: SelectionState,
             cancelled: () -> Bool) throws -> ScriptToolResult
}
