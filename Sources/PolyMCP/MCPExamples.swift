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
                               suggestedAction: found.isEmpty ? "Give a project path or use scene_examples to browse the gallery." : "Use the whole name of one.")
        }
        if ExampleGallery.localDetails[found[0]] != nil {
            guard let match = ExampleGallery.entries(folders: []).first(where: { $0.id == found[0] }) else {
                throw MCPToolError(code: "NO_EXAMPLES", message: "This optional project is not installed.",
                                   suggestedAction: "Use scene_examples to find an installed project.")
            }
            return match.packageURL
        }
        guard let folder = Self.exampleFolders().first(where: { FileManager.default.fileExists(atPath: $0.appending(path: found[0] + ".macpoly").path) }) else {
            throw MCPToolError(code: "NO_EXAMPLES", message: "The examples are not beside this copy of MacPoly.", suggestedAction: "Open a project by its path.")
        }
        return folder.appending(path: found[0] + ".macpoly")
    }

    static func exampleFolders(of program: URL? = Bundle.main.executableURL, startedIn folder: String = FileManager.default.currentDirectoryPath) -> [URL] {
        ExampleGallery.folders(of: program, startedIn: folder)
    }

    static let examplesSchema = MCPToolSchema(
        name: "scene_examples",
        description: "Browse installed gallery projects. Open a title with scene_open.",
        inputSchema: MCPSchemaBuilder.object(properties: [
            "collection": MCPSchemaBuilder.string("Limit results to one collection.", enumValues: ExampleGallery.Shelf.allCases.map(\.rawValue)),
            "query": MCPSchemaBuilder.string("Words in a title or description.")
        ])
    )

    func listExamples(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        let collection = args["collection"]?.stringValue
        guard args["collection"] == nil || ExampleGallery.Shelf.allCases.contains(where: { $0.rawValue == collection }),
              args["query"] == nil || args["query"]?.stringValue != nil else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Unknown collection or invalid search.",
                               suggestedAction: "Use featured, learn or studies and a text query.")
        }
        let query = args["query"]?.stringValue ?? ""
        let examples: [JSONValue] = ExampleGallery.entries().filter {
            (collection == nil || $0.shelf.rawValue == collection) && $0.matches(query)
        }.map {
            .object(["title": .string($0.title), "id": .string($0.id),
                     "collection": .string($0.shelf.rawValue), "detail": .string($0.detail)])
        }
        return .json(.object(["examples": .array(examples)]))
    }
}
