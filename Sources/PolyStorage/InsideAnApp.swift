import Foundation
import PolyCore

extension URL {
    /// Keep optional gallery masters intact, just like the bundled examples.
    public var isProtectedExample: Bool {
        if isInsideAnApp { return true }
        guard pathExtension.lowercased() == "macpoly",
              ExampleGallery.localDetails.keys.contains(where: { $0.caseInsensitiveCompare(deletingPathExtension().lastPathComponent) == .orderedSame }) else { return false }
        return deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().path
            == ExampleGallery.localFolder.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Whether this place is inside an application, like the examples that come with MacPoly.
    /// Saving there breaks the application's signature, and the next version replaces the work.
    public var isInsideAnApp: Bool {
        // A file that does not exist yet keeps its links unresolved, so its folder is resolved on its own.
        [standardizedFileURL, deletingLastPathComponent().resolvingSymlinksInPath()].contains { place in
            place.pathComponents.contains { $0.lowercased().hasSuffix(".app") }
        }
    }
}
