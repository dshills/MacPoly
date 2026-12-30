import Foundation
import PolyCore

/// The app supplies explicit local URLs. Opening a shot never follows file
/// paths from the package. Every mutation reopens and verifies its source.
public struct LibraryReview: Sendable {
    public let url: URL
    public let assets: DocumentSnapshot
    public let plan: LibraryPlan
    private let destination: DocumentSnapshot
    private let path: String
    private let mode: LibraryImport

    public init(url: URL, mode: LibraryImport, destination: DocumentSnapshot, shotURL: URL? = nil) throws {
        let source = try LibraryArchive.read(url)
        let path = LibraryArchive.reference(to:url,from:shotURL)
        self.mode = mode
        self.url = url
        self.path = path
        self.destination = destination
        self.assets = source
        self.plan = try LibraryService.prepare(mode,source:source,path:path,destination:destination)
    }

    public func command(resolutions: [String:LibraryResolution] = [:]) throws -> DocumentCommand {
        let current = try LibraryArchive.read(url)
        guard current.documentID == plan.sourceID, current.generation == plan.sourceGeneration,
              current.semanticHash() == plan.sourceHash else {
            throw LibraryError("The source changed during review. Review the current generation before applying.")
        }
        if resolutions.isEmpty { return try plan.command() }
        let resolved = try LibraryService.prepare(mode,source:current,path:path,destination:destination,resolutions:resolutions)
        return try resolved.command()
    }
}

public struct LibraryCatalogEntry: Identifiable, Codable, Sendable {
    public let id: DocumentID
    public let url: URL
    public let name: String
    public let generation: UInt64
    public var tags: [String]
    public let preview: Data?
    public let objects, rigs, materials, actions: Int

    public init(url: URL, tags: [String] = []) throws {
        let source = try LibraryArchive.read(url)
        id = source.documentID
        self.url = url.standardizedFileURL
        name = source.name
        generation = source.generation
        self.tags = tags
        objects = source.objects.count
        rigs = source.skeletons.count
        materials = source.materials.count
        actions = source.clips.count
        let file = url.appending(path:"preview.png")
        if let info = try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
           info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? Int.max) <= 4 << 20 {
            preview = try? Data(contentsOf:file)
        } else { preview = nil }
    }
}

/// Explicit, relocatable asset archive with a materialized shot and optional
/// editable upstream packages. PackageWriter stages and verifies each native
/// package. The enclosing directory appears only after an independent read.
public enum LibraryArchive {
    public static func read(_ url: URL) throws -> DocumentSnapshot {
        guard url.isFileURL else { throw LibraryError("Choose a local package.") }
        let result = try PackageReader().read(at:url)
        guard !result.requiresRepair, !result.snapshot.isReadOnly else {
            throw LibraryError("Repair the library or update the reader before importing it.")
        }
        try result.snapshot.validateLibraryClosure()
        return result.snapshot
    }

    public static func reference(to source: URL, from shot: URL?) -> String {
        guard let shot else { return source.standardizedFileURL.path }
        let base = shot.deletingLastPathComponent().standardizedFileURL.pathComponents
        let target = source.standardizedFileURL.pathComponents
        let shared = zip(base,target).prefix { $0 == $1 }.count
        guard shared > 1 else { return source.standardizedFileURL.path }
        return (Array(repeating:"..",count:base.count-shared) + target.dropFirst(shared)).joined(separator:"/")
    }

    /// Call only after an explicit user action. Packed links require a new
    /// source selection or an archive containing the original library.
    public static func locate(_ link: LibraryLink, relativeTo shot: URL?) throws -> URL {
        guard !link.packed else { throw LibraryError("Packed assets are local. Choose the source package to relink.") }
        if link.path.hasPrefix("/") { return URL(fileURLWithPath:link.path).standardizedFileURL }
        guard let shot else { throw LibraryError("Save the shot or choose a source to resolve a relative path.") }
        return URL(fileURLWithPath:link.path,relativeTo:shot.deletingLastPathComponent()).absoluteURL.standardizedFileURL
    }

    @discardableResult
    public static func pack(_ snapshot: DocumentSnapshot, to url: URL) throws -> DocumentSnapshot {
        var packed = try LibraryService.packed(snapshot)
        packed.relocatePackage(to: url)
        try ensureNew(url)
        let result = try writeVerifiedCopy(packed,to:url)
        let reopened = try read(result.url)
        guard reopened.semanticHash() == packed.semanticHash(), reopened.libraryLinks.allSatisfy(\.packed),
              reopened.images.values.allSatisfy({ $0.originalRelativePath == "images/\($0.sha256).\($0.format.fileExtension)" }) else {
            throw LibraryError("The packed shot did not survive independent verification.")
        }
        return reopened
    }

    private static func writeVerifiedCopy(_ shot: DocumentSnapshot,to url: URL) throws -> PackageWriteResult {
        var options = PackageWriteOptions(isSaveCopy:true)
        options.isMigrationCopy = true // Verify staged bytes and publish only if the target is still unused.
        return try PackageWriter().write(snapshot:shot,to:url,options:options)
    }

    private static func ensureNew(_ url: URL) throws {
        guard url.isFileURL, !FileManager.default.fileExists(atPath:url.path) else {
            throw LibraryError("Choose an unused local destination. Existing packages are preserved.")
        }
    }

    private static func sourceURL(_ folder: URL, _ link: LibraryLink) -> URL {
        folder.appending(path:"Libraries/\(link.sourceID.uuidString).macpoly")
    }

    public static func archive(_ snapshot: DocumentSnapshot, sources: [UUID:URL], to folder: URL) throws {
        try ensureNew(folder)
        let fm = FileManager.default
        let stage = folder.deletingLastPathComponent().appending(path:".library-\(UUID().uuidString)")
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        defer { if fm.fileExists(atPath:stage.path) { try? fm.removeItem(at:stage) } }
        try fm.createDirectory(at:stage.appending(path:"Libraries"),withIntermediateDirectories:false)
        var written = Set<DocumentID>()
        for link in snapshot.libraryLinks {
            try Task.checkCancellation()
            guard let url = sources[link.id] else { throw LibraryError("Choose the matching package for \(link.name).") }
            var source = try read(url)
            guard source.documentID == link.sourceID, source.generation > 0, source.generation == link.generation,
                  source.semanticHash() == link.sourceHash else {
                throw LibraryError("The source version for \(link.name) changed. Resync or select the pinned generation.")
            }
            // Several assets of one project share its package.
            guard written.insert(link.sourceID).inserted else { continue }
            // Write the same identity and generation to the empty staging area.
            source.generation -= 1
            _ = try PackageWriter().write(snapshot:source,to:sourceURL(stage,link))
        }
        _ = try pack(snapshot,to:stage.appending(path:"Shot.macpoly"))
        _ = try verify(at:stage)
        try Task.checkCancellation()
        try fm.moveItem(at:stage,to:folder)
    }

    public static func verify(at folder: URL) throws -> DocumentSnapshot {
        guard folder.isFileURL else { throw LibraryError("Choose a local archive.") }
        for url in [folder,folder.appending(path:"Libraries")] {
            let info = try url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw LibraryError("Invalid archive structure.") }
        }
        let shot = try read(folder.appending(path:"Shot.macpoly"))
        for link in shot.libraryLinks {
            let source = try read(sourceURL(folder,link))
            guard link.packed, source.documentID == link.sourceID, source.generation == link.generation,
                  source.semanticHash() == link.sourceHash else {
                throw LibraryError("Archive does not match \(link.name) generation \(link.generation).")
            }
        }
        return shot
    }

    /// Restore editable relative links to this archive's verified source
    /// packages. The packed shot itself remains unchanged.
    @discardableResult
    public static func unpack(at folder: URL, to url: URL) throws -> DocumentSnapshot {
        try ensureNew(url)
        var shot = try verify(at:folder)
        // Newly unpacked references are already relative to the final destination.
        shot.relocatePackage(to: url)
        for link in shot.libraryLinks {
            let review = try LibraryReview(url:sourceURL(folder,link),mode:.resync(link.id),destination:shot,shotURL:url)
            shot = try DocumentReducer.apply(command:review.command(),to:shot,selection:.init()).get().snapshot
        }
        _ = try writeVerifiedCopy(shot,to:url)
        let reopened = try read(url)
        guard reopened.semanticHash() == shot.semanticHash() else {
            throw LibraryError("The unpacked shot failed verification.")
        }
        return reopened
    }
}
