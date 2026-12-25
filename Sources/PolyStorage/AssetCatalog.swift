import Foundation
import PolyCore

/// The picture of an asset. Pictures of saved projects are read when they are shown, so that large libraries stay light.
public struct AssetPicture: Equatable, Sendable {
    public let sha256: String
    private let open: Data?
    private let package: URL?, member: String

    init(_ image: ImageResource) { sha256 = image.sha256; open = image.encodedBytes; package = nil; member = "" }
    init(sha256: String, package: URL, member: String) { self.sha256 = sha256; open = nil; self.package = package; self.member = member }

    /// PNG or JPEG bytes. Nil if the file is gone.
    public func read() -> Data? { open ?? package.flatMap { try? AssetCatalog.bytes(member, in: $0, limit: 8 << 20) } }

    public static func == (a: Self, b: Self) -> Bool { a.sha256 == b.sha256 }
}

/// One asset in some project on disk, or in the open one.
public struct AssetEntry: Identifiable, Equatable, Sendable {
    public struct ID: Hashable, Sendable {
        public let project: DocumentID
        public let target: AssetTarget
    }

    /// Where the project is. Nil while it has never been saved.
    public let url: URL?
    public let projectID: DocumentID
    public let projectName: String
    public let target: AssetTarget
    public let name: String
    public let catalog: String
    public let tags: [String]
    public let author: String
    public let summary: String
    public let picture: AssetPicture?
    /// Everything a search looks at.
    private let words: String

    public var id: ID { ID(project: projectID, target: target) }

    init(url: URL?, projectID: DocumentID, projectName: String, mark: AssetMark, name: String, picture: AssetPicture?) {
        self.url = url
        self.projectID = projectID
        self.projectName = projectName
        target = mark.target
        self.name = name
        catalog = mark.catalog
        tags = mark.tags
        author = mark.author
        summary = mark.summary
        self.picture = picture
        words = ([name, mark.catalog, mark.author, mark.summary, projectName] + mark.tags).joined(separator: "\n")
    }

    /// Every word has to appear somewhere: in the name, catalog, tags, author, description or project.
    public func matches(_ query: String) -> Bool { words.hasWords(of: query) }

    /// Whether the asset is in a catalog or in one of those inside it.
    public func isIn(catalog wanted: String) -> Bool { catalog == wanted || catalog.hasPrefix(wanted + "/") }
}

public enum AssetCatalog {
    /// Finds assets without opening whole projects. A project without assets costs one small file.
    public static func assets(in package: URL) throws -> [AssetEntry] {
        guard package.isFileURL else { throw LibraryError("Choose a local project.") }
        let limits = StorageLimits.default
        let manifest = try object("manifest.json", in: package, limits: limits)
        guard manifest["format"]?.stringValue == PolyStorageModule.packageFormatTag else { throw LibraryError("“\(package.lastPathComponent)” is not a MacPoly project.") }
        guard manifest["requiredFeatures"]?.arrayValue?.contains(where: { $0.stringValue == PackageFeature.assetMarks.rawValue }) == true else { return [] }
        guard let project = manifest["documentUUID"]?.stringValue.flatMap(DocumentID.init(uuidString:)) else { throw LibraryError("“\(package.lastPathComponent)” is damaged.") }
        let scene = try object("scene.json", in: package, limits: limits)
        // A project can hold linked assets without offering any.
        guard let all = scene["assets"] else { return [] }
        // A newer version can offer kinds that this one does not know. The others stay useful.
        let known = all.arrayValue?.filter { $0.objectValue?["kind"]?.stringValue.map { AssetTarget.Kind(rawValue: $0) != nil } ?? true }
        if known?.isEmpty == true, all.arrayValue?.isEmpty == false { return [] }
        let list = known.map(CanonicalJSONValue.array) ?? all
        var files = [ImageID: AssetPicture]()
        let url = package.standardizedFileURL
        for item in scene["resources"]?.objectValue?["imageResources"]?.arrayValue ?? [] {
            guard let record = item.objectValue, let id = record["id"]?.stringValue.flatMap(ImageID.init(uuidString:)),
                  let hash = record["sha256"]?.stringValue, let type = record["extension"]?.stringValue else { continue }
            files[id] = AssetPicture(sha256: hash, package: url, member: "images/\(hash).\(type)")
        }
        return try PackageCodec.decodeAssets(list, member: "scene.json").map { mark, name in
            AssetEntry(url: url, projectID: project, projectName: url.deletingPathExtension().lastPathComponent,
                              mark: mark, name: name, picture: mark.previewID.flatMap { files[$0] })
        }
    }

    /// The assets of an open project, as they are now rather than as they were saved.
    public static func assets(in document: DocumentSnapshot, url: URL?) -> [AssetEntry] {
        document.assets.map { mark in
            AssetEntry(url: url?.standardizedFileURL, projectID: document.documentID,
                       projectName: url?.deletingPathExtension().lastPathComponent ?? document.name, mark: mark,
                       name: document.assetName(mark.target) ?? "", picture: mark.previewID.flatMap { document.images[$0].map(AssetPicture.init) })
        }
    }

    /// Projects in a folder and the folders inside it. Projects are folders too, and are not searched.
    public static func projects(in folder: URL, limit: Int = 4096) -> [URL] {
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                                         options: [.skipsHiddenFiles]) else { return [] }
        var result = [URL](), seen = 0
        for case let url as URL in items {
            seen += 1
            if Task.isCancelled || seen > limit * 16 || result.count == limit { break }
            guard url.pathExtension.lowercased() == "macpoly" else { continue }
            items.skipDescendants()
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true { result.append(url.standardizedFileURL) }
        }
        return result.sorted { $0.path < $1.path }
    }

    /// Every catalog with the ones around it, so that "Furniture/Chairs" also lists "Furniture".
    public static func catalogs(of entries: [AssetEntry]) -> [String] {
        var result = Set<String>()
        for catalog in Set(entries.map(\.catalog)) {
            let parts = catalog.split(separator: "/")
            for count in parts.indices { result.insert(parts[...count].joined(separator: "/")) }
        }
        return result.sorted {
            $0.split(separator: "/").map(String.init).lexicographicallyPrecedes($1.split(separator: "/").map(String.init)) { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    private static func object(_ member: String, in package: URL, limits: StorageLimits) throws -> [String: CanonicalJSONValue] {
        try CanonicalJSONParser.parseObject(data: bytes(member, in: package, limit: Int(clamping: limits.maxJSONMemberBytes)), memberName: member, limits: limits)
    }

    fileprivate static func bytes(_ member: String, in package: URL, limit: Int) throws -> Data {
        try PackagePathValidator.validateRelativeMemberPath(member)
        let url = package.appending(path: member)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize, size <= limit else {
            throw LibraryError("“\(package.lastPathComponent)” could not be read.")
        }
        return try Data(contentsOf: url)
    }
}

/// The folders and projects whose assets the library shows.
public struct AssetLibraries: Codable, Equatable, Sendable {
    public var folders: [URL]
    public var projects: [URL]
    /// Projects that somebody took out of the library. Saving them does not bring them back.
    public var ignored: [URL]

    public init(folders: [URL] = [], projects: [URL] = [], ignored: [URL] = []) {
        self.folders = folders
        self.projects = projects
        self.ignored = ignored
    }

    /// Where the app keeps the artist's list. Tests and off-screen runs have one of their own.
    public static var artistFile: URL {
        let process = ProcessInfo.processInfo
        let folder = process.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1"
            ? FileManager.default.temporaryDirectory.appending(path: "MacPoly-\(process.processIdentifier)") : URL.applicationSupportDirectory.appending(path: "MacPoly")
        return folder.appending(path: "AssetLibraries.json")
    }

    /// The folder with libraries that come with MacPoly. The command line tool inside the app finds it too.
    public static var shippedFolder: URL? { shippedFolder(resources: Bundle.main.resourceURL, program: Bundle.main.executableURL) }

    static func shippedFolder(resources: URL?, program: URL?) -> URL? {
        let helper = program.map { $0.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources") }
        return [resources, helper].compactMap { $0?.appending(path: "Libraries", directoryHint: .isDirectory).standardizedFileURL }
            .first { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    /// Whether a project belongs to the app itself, where nothing may be changed.
    public static func isShipped(_ url: URL?) -> Bool {
        guard let url, let folder = shippedFolder else { return false }
        return url.standardizedFileURL.path.hasPrefix(folder.path(percentEncoded: false).hasSuffix("/") ? folder.path(percentEncoded: false) : folder.path + "/")
    }

    public static func load(from file: URL) -> Self {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4 << 20,
              let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    public func save(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: file, options: .atomic)
    }

    /// `asked` is false for projects that join because they were saved with assets.
    public mutating func add(_ url: URL, asked: Bool = true) {
        let url = url.standardizedFileURL
        if asked { ignored.removeAll { $0 == url } } else if ignored.contains(url) { return }
        if url.pathExtension.lowercased() == "macpoly" {
            if !projects.contains(url) { projects.append(url) }
        } else if !folders.contains(url) { folders.append(url) }
    }

    public mutating func remove(_ url: URL) {
        let url = url.standardizedFileURL
        folders.removeAll { $0 == url }
        if projects.contains(url) {
            projects.removeAll { $0 == url }
            ignored.append(url)
        }
    }

    /// `shipped` is the folder with the libraries of the app. They come last, so that the artist's own work is seen first.
    public func allProjects(shipped: URL? = nil) -> [URL] {
        var seen = Set<URL>()
        return (projects + (folders + [shipped].compactMap { $0 }).flatMap { AssetCatalog.projects(in: $0) }).filter { seen.insert($0).inserted }
    }
}

/// Reads libraries in the background and only reads a project again after it was saved.
public actor AssetIndex {
    private struct Stamp: Equatable { let date: Date?, size: Int? }
    private var known = [URL: (stamp: Stamp, entries: [AssetEntry])]()

    public init() {}

    /// `unreadable` lists projects that could not be read. Projects that are gone are left out.
    public func entries(in projects: [URL]) -> (entries: [AssetEntry], unreadable: [URL]) {
        var result = [AssetEntry](), failed = [URL](), seen = Set<AssetEntry.ID>()
        for url in projects {
            if Task.isCancelled { break }
            let file = url.appending(path: "manifest.json")
            guard let values = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else {
                known[url] = nil
                continue
            }
            let stamp = Stamp(date: values.contentModificationDate, size: values.fileSize)
            if known[url]?.stamp != stamp {
                do { known[url] = (stamp, try AssetCatalog.assets(in: url)) } catch { known[url] = nil; failed.append(url) }
            }
            // A copy of a project offers the same assets. The first one counts.
            result += (known[url]?.entries ?? []).filter { seen.insert($0.id).inserted }
        }
        return (result, failed)
    }
}
