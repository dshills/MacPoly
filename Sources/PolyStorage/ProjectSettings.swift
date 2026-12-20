import Darwin
import Foundation
import PolyCore

/// Project files are explicit, local authoring documents. No settings or
/// authorization tokens are inherited from an opened shot or a parent folder.
public struct ProjectSettings: Codable, Equatable, Sendable {
    public enum Method: String, Codable, CaseIterable, Sendable {
        case pack = "Pack", link = "Link", append = "Append", appendReuse = "Append Reuse"
    }

    public struct Library: Codable, Identifiable, Equatable, Sendable {
        public let id: UUID
        public var name: String
        public var folder: String
        public var enabled: Bool
        public var method: Method
        public var relativeLinks: Bool

        public init(id: UUID = UUID(), name: String, folder: String, enabled: Bool = true,
                    method: Method = .pack, relativeLinks: Bool = true) {
            self.id = id
            self.name = name
            self.folder = folder
            self.enabled = enabled
            self.method = method
            self.relativeLinks = relativeLinks
        }
    }

    public let version: Int
    public let id: UUID
    public var name: String
    public var libraries: [Library]

    public init(name: String, libraries: [Library] = []) {
        self.version = 1
        self.id = UUID()
        self.name = name
        self.libraries = libraries
    }

    public func validate() throws {
        func valid(_ text: String) -> Bool {
            !text.isEmpty && text.utf8.count <= 160 && text == text.trimmingCharacters(in:.whitespacesAndNewlines) &&
                !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        }
        guard version == 1, valid(name), libraries.count <= 64 else {
            throw LibraryError("Use a version 1 project, a name of 1–160 bytes and at most 64 libraries.")
        }
        var ids = Set<UUID>(), names = Set<String>(), paths = Set<String>()
        for item in libraries {
            let components = try Self.components(item.folder)
            guard valid(item.name), ids.insert(item.id).inserted, names.insert(item.name.lowercased()).inserted,
                  paths.insert(components.joined(separator:"/").lowercased()).inserted else {
                throw LibraryError("Each library needs a distinct ID, name and folder.")
            }
        }
    }

    fileprivate static func components(_ value: String) throws -> [String] {
        guard value.utf8.count <= 2048 else { throw LibraryError("Library path exceeds 2048 bytes.") }
        let relative = value.hasPrefix("{project_root}/") ? String(value.dropFirst("{project_root}/".count)) : value
        let parts = relative.components(separatedBy:"/")
        guard (1...32).contains(parts.count) else {
            throw LibraryError("Use a project folder with 1–32 components.")
        }
        for part in parts {
            try checkComponent(part)
            guard !part.lowercased().hasSuffix(".macpoly") else {
                throw LibraryError("Choose the folder containing the packages, not a package.")
            }
        }
        return parts
    }

    fileprivate static func checkComponent(_ name: String) throws {
        guard (1...255).contains(name.utf8.count), name == name.trimmingCharacters(in:.whitespacesAndNewlines),
              !name.hasPrefix("."), !name.hasPrefix("~"),
              name.rangeOfCharacter(from:CharacterSet(charactersIn:"/\\:%{}").union(.controlCharacters)) == nil else {
            throw LibraryError("Use a local path inside the project without hidden folders, traversal or URL escapes.")
        }
    }
}

public struct ProjectLibraryCheck: Identifiable, Sendable {
    public let id: UUID
    public let resolved: URL?
    public let message: String
}

/// A config's folder is its root. Only a user-requested check, browse or
/// review touches asset folders. Config bytes also serve as a stale-edit guard.
public struct ProjectFile: Equatable, Sendable {
    public let url: URL
    public let settings: ProjectSettings
    private let bytes: Data
    public var root: URL { url.deletingLastPathComponent() }
    private static let limit = 256 << 10

    private static func location(_ proposed: URL) throws -> URL {
        guard proposed.isFileURL, (proposed.host ?? "").isEmpty,
              proposed.pathExtension.lowercased() == "macproject", !proposed.hasDirectoryPath else {
            throw LibraryError("Choose a local .macproject file.")
        }
        let root = proposed.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        guard root.pathComponents.count > 1, !root.pathComponents.contains(where:{ $0.lowercased().hasSuffix(".macpoly") }),
              try root.resourceValues(forKeys:[.volumeIsLocalKey]).volumeIsLocal == true else {
            throw LibraryError("Keep project settings on a local volume outside native packages.")
        }
        try ProjectSettings.checkComponent(proposed.lastPathComponent)
        return root.appendingPathComponent(proposed.lastPathComponent,isDirectory:false)
    }

    private static func read(_ file: URL) throws -> Data {
        let descriptor = Darwin.open(file.path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw LibraryError("Cannot open project. Check the location and permissions.") }
        let handle = FileHandle(fileDescriptor:descriptor,closeOnDealloc:true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor,&info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...Int64(limit)).contains(info.st_size),
              let data = try handle.read(upToCount:limit+1), data.count == info.st_size else {
            throw LibraryError("Use a regular project file of at most 256 KiB.")
        }
        return data
    }

    public static func open(_ proposed: URL) throws -> Self {
        let file = try location(proposed)
        let data = try read(file)
        let root = try CanonicalJSONParser.parseObject(data:data,memberName:"project")
        guard Set(root.keys) == ["version","id","name","libraries"],
              let list = root["libraries"]?.arrayValue, list.count <= 64,
              list.allSatisfy({ item in
                  guard let obj = item.objectValue else { return false }
                  return Set(obj.keys) == ["id","name","folder","enabled","method","relativeLinks"]
              }) else { throw LibraryError("Unsupported fields in project settings. Check the file version.") }
        let settings = try JSONDecoder().decode(ProjectSettings.self,from:data)
        try settings.validate()
        return ProjectFile(url:file,settings:settings,bytes:data)
    }

    public static func create(_ settings: ProjectSettings, at proposed: URL) throws -> Self {
        try write(settings,to:location(proposed),expected:nil)
    }

    public func saving(_ draft: ProjectSettings) throws -> Self {
        guard draft.id == settings.id else { throw LibraryError("Cannot replace another project.") }
        return try Self.write(draft,to:url,expected:bytes)
    }

    private static func write(_ settings: ProjectSettings, to file: URL, expected: Data?) throws -> Self {
        guard try location(file) == file else { throw LibraryError("Project location changed. Reopen before saving.") }
        try settings.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let data = try encoder.encode(settings)
        guard data.count <= limit else { throw LibraryError("Project exceeds 256 KiB.") }
        let directory = file.deletingLastPathComponent()
        let folder = Darwin.open(directory.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw LibraryError("Select an existing local project directory.") }
        defer { Darwin.close(folder) }
        guard flock(folder,LOCK_EX | LOCK_NB) == 0 else {
            throw LibraryError("Another process is saving in this folder. Try again.")
        }
        let pending = ".macproject-\(UUID().uuidString)"
        let descriptor = openat(folder,pending,O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,0o600)
        guard descriptor >= 0 else { throw LibraryError("Cannot write in this project folder.") }
        defer { unlinkat(folder,pending,0) }
        let handle = FileHandle(fileDescriptor:descriptor,closeOnDealloc:true)
        try handle.write(contentsOf:data)
        try handle.synchronize()
        try handle.close()
        if let expected {
            guard try read(file) == expected else {
                throw LibraryError("Project settings changed on disk. Reopen before saving your edits.")
            }
        }
        try Task.checkCancellation()
        guard renameatx_np(folder,pending,folder,file.lastPathComponent,expected == nil ? UInt32(RENAME_EXCL) : 0) == 0 else {
            throw LibraryError("Cannot save the project. For a new project, choose an unused filename.")
        }
        return ProjectFile(url:file,settings:settings,bytes:data)
    }

    fileprivate func checkRevision() throws {
        guard try Self.location(url) == url, try Self.read(url) == bytes else {
            throw LibraryError("The project changed. Reopen its settings before browsing or importing.")
        }
    }

    /// Reject redirected or missing components. A config can name descendants
    /// but cannot grant access to a different volume or follow a Finder alias.
    private func folder(_ entry: ProjectSettings.Library) throws -> URL {
        guard entry.enabled else { throw LibraryError("The library is disabled.") }
        var url = root
        let rootDevice = try device(root)
        for part in try ProjectSettings.components(entry.folder) {
            url.appendPathComponent(part,isDirectory:true)
            guard try device(url) == rootDevice else { throw LibraryError("Library must be on the project volume.") }
        }
        return url
    }

    private func device(_ url: URL) throws -> dev_t {
        var info = stat()
        guard lstat(url.path,&info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              access(url.path,R_OK | X_OK) == 0 else {
            throw LibraryError("Missing, inaccessible or redirected folder: \(url.lastPathComponent).")
        }
        return info.st_dev
    }

    public func reference(for folder: URL) throws -> String {
        try checkRevision()
        guard folder.isFileURL, (folder.host ?? "").isEmpty else { throw LibraryError("Choose a local folder.") }
        let components = folder.standardizedFileURL.pathComponents
        let prefix = root.pathComponents
        guard components.starts(with:prefix), components.count > prefix.count else {
            throw LibraryError("Choose an asset folder inside the project root.")
        }
        let value = "{project_root}/" + components.dropFirst(prefix.count).joined(separator:"/")
        _ = try self.folder(.init(name:"Folder",folder:value))
        return value
    }

    public func check(_ draft: ProjectSettings) throws -> [ProjectLibraryCheck] {
        guard draft.id == settings.id else { throw LibraryError("Choose this project's library list.") }
        try draft.validate()
        try checkRevision()
        return draft.libraries.map { library in
            if !library.enabled { return .init(id:library.id,resolved:nil,message:"Disabled") }
            do {
                let url = try folder(library)
                return .init(id:library.id,resolved:url,message:url.path)
            } catch { return .init(id:library.id,resolved:nil,message:error.localizedDescription) }
        }
    }

    fileprivate func library(_ id: UUID) throws -> ProjectSettings.Library {
        guard let library = settings.libraries.first(where:{ $0.id == id }), library.enabled else {
            throw LibraryError("The selected library is missing or disabled.")
        }
        return library
    }

    public func packages(in id: UUID) throws -> [String] {
        try checkRevision()
        let directory = try folder(library(id))
        var failed = false
        guard let files = FileManager.default.enumerator(at:directory,includingPropertiesForKeys:nil,
              options:[.skipsSubdirectoryDescendants,.skipsPackageDescendants,.skipsHiddenFiles],
              errorHandler:{ _,_ in failed = true; return false }) else {
            throw LibraryError("Cannot list this library.")
        }
        var result = [String]()
        for (index,item) in files.enumerated() {
            try Task.checkCancellation()
            guard index < 4096 else { throw LibraryError("Choose a library with at most 4096 visible entries.") }
            guard let url = item as? URL, url.pathExtension.lowercased() == "macpoly" else { continue }
            _ = try package(url.lastPathComponent,in:directory)
            result.append(url.lastPathComponent)
        }
        guard !failed else { throw LibraryError("Cannot read this library directory.") }
        return result.sorted()
    }

    private func package(_ name: String, in directory: URL) throws -> URL {
        try ProjectSettings.checkComponent(name)
        let url = directory.appendingPathComponent(name,isDirectory:true)
        guard url.pathExtension.lowercased() == "macpoly", try device(url) == device(root) else {
            throw LibraryError("Choose a native package inside this library.")
        }
        return url
    }

    fileprivate func resolve(_ name: String, in id: UUID) throws -> URL {
        try checkRevision()
        return try package(name,in:folder(library(id)))
    }
}

public struct ProjectAssetReview: Sendable {
    public let project: ProjectFile
    public let library: ProjectSettings.Library
    public let item: LibraryReview
    public let reference: String?
    private let shotURL: URL?

    public init(project: ProjectFile, libraryID: UUID, package: String, destination: DocumentSnapshot, shotURL: URL?) throws {
        let library = try project.library(libraryID)
        let source = try project.resolve(package,in:libraryID)
        let relative = library.method == .link && library.relativeLinks
        if relative {
            guard let shotURL, shotURL.isFileURL, shotURL.pathExtension.lowercased() == "macpoly" else {
                throw LibraryError("Save this shot first to use relative links, or select a different import method.")
            }
        }
        let shot = relative ? shotURL : nil
        let path = LibraryArchive.reference(to:source,from:shot)
        guard !relative || !path.hasPrefix("/") else {
            throw LibraryError("Move the shot and library under a common folder to create a relative link.")
        }
        self.project = project
        self.library = library
        self.shotURL = shot
        self.reference = library.method == .link ? path : nil
        let mode: LibraryImport = switch library.method {
        case .link, .pack: .link
        case .append: .append
        case .appendReuse: .appendReuse
        }
        self.item = try LibraryReview(url:source,mode:mode,
                                      destination:destination,shotURL:shot)
    }

    public func command(active: ProjectFile?, shotURL current: URL?) throws -> DocumentCommand {
        guard active == project, shotURL == nil || shotURL == current,
              try project.resolve(item.url.lastPathComponent,in:library.id) == item.url else {
            throw LibraryError("Project, library or shot location changed. Review the asset again.")
        }
        let verified = try item.command()
        return library.method == .pack ? try item.plan.packedImportCommand() : verified
    }
}
