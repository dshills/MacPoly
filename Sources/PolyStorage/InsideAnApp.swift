import Foundation

extension URL {
    /// Whether this place is inside an application, like the examples that come with MacPoly.
    /// Saving there breaks the application's signature, and the next version replaces the work.
    public var isInsideAnApp: Bool {
        // A file that does not exist yet keeps its links unresolved, so its folder is resolved on its own.
        [standardizedFileURL, deletingLastPathComponent().resolvingSymlinksInPath()].contains { place in
            place.pathComponents.contains { $0.lowercased().hasSuffix(".app") }
        }
    }
}
