import Foundation
import PolyCore

/// The projects that come with MacPoly, by the names a person knows from the Library.
extension MCPToolRegistry {
    /// The project a person or an agent means: a file, or else an example by its name.
    func projectOrExample(_ text: String) throws -> URL {
        let file = resolvePathURL(text)
        // Somebody who writes a whole path means that file and no other, also when it is missing.
        guard !text.contains("/"), !FileManager.default.fileExists(atPath: file.path) else { return file }
        let name = text.lowercased().hasSuffix(".macpoly") ? String(text.dropLast(8)) : text
        let found = ExampleDescriptions.names(for: name)
        func titles(_ names: [String]) -> String { names.map { ExampleDescriptions.entry(for: $0).title }.sorted().joined(separator: ", ") }
        guard found.count == 1 else {
            throw MCPToolError(code: found.isEmpty ? "NO_SUCH_PROJECT" : "SEVERAL_EXAMPLES",
                               message: found.isEmpty ? "There is no file and no example called '\(text)'." : "'\(text)' fits several examples: \(titles(found)).",
                               suggestedAction: found.isEmpty ? "Give the path of a project, or one of these examples: \(titles(Array(ExampleDescriptions.all.keys)))." : "Use the whole name of one.")
        }
        guard let folder = Self.exampleFolders().first(where: { FileManager.default.fileExists(atPath: $0.appending(path: found[0] + ".macpoly").path) }) else {
            throw MCPToolError(code: "NO_EXAMPLES", message: "The examples are not beside this copy of MacPoly.", suggestedAction: "Open a project by its path.")
        }
        return folder.appending(path: found[0] + ".macpoly")
    }

    /// Where the examples can be: in the application this code runs in or belongs to, or in the folder it was started from.
    static func exampleFolders(of program: URL? = Bundle.main.executableURL, startedIn folder: String = FileManager.default.currentDirectoryPath) -> [URL] {
        var places: [URL] = []
        var place = program?.resolvingSymlinksInPath()
        while let now = place, now.pathComponents.count > 1 {
            if now.pathExtension == "app" { places.append(now.appending(path: "Contents/Resources/Examples")) }
            place = now.deletingLastPathComponent()
        }
        return places + [URL(fileURLWithPath: folder).appending(path: "Examples")]
    }
}
