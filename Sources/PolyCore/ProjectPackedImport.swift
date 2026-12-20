import Foundation

extension LibraryPlan {
    /// Pack only a freshly linked source. Existing shot links, image paths
    /// and inventory must not be rewritten by another library's import policy.
    public func packedImportCommand() throws -> DocumentCommand {
        guard conflicts.isEmpty, let linkID,
              !transition.before.libraryLinks.contains(where:{ $0.id == linkID || $0.sourceID == sourceID }),
              let index = transition.after.libraryLinks.firstIndex(where:{ $0.id == linkID && $0.sourceID == sourceID }) else {
            throw LibraryError("Pack on import requires a new library with no unresolved conflicts.")
        }
        var next = transition.after
        let link = next.libraryLinks[index]
        next.libraryLinks[index].path = URL(fileURLWithPath:link.path).lastPathComponent
        next.libraryLinks[index].packed = true
        for record in link.records where record.kind == .image {
            next.images[ImageID(record.localID)]?.originalRelativePath = nil
        }
        try next.validateLibraryClosure()
        return .applyLibrary(LibraryTransition(before:transition.before,after:next,label:"Pack Library"))
    }
}
