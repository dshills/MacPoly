import Foundation
import PolyCore

/// A search returns an immutable page. The default page is a local index of successful installs.
public struct SketchfabProvider: OnlineAssetProvider {
    public let id = "sketchfab"
    public let name = "Sketchfab"
    public let catalog: [OnlineAsset]
    public let nextCursor: String?
    public static let categories = SketchfabModel.categories
    private let models: [SketchfabModel]
    private static let index = URL.cachesDirectory.appending(path: "MacPoly/Sketchfab/v1")

    public init() { self.init(index: Self.index) }

    init(models: [SketchfabModel], next: String? = nil) {
        self.models = models
        self.catalog = models.map(\.asset)
        self.nextCursor = next
    }

    init(index: URL) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: index, includingPropertiesForKeys: Array(keys))) ?? []
        let decoder = JSONDecoder()
        let local = files.prefix(4096).compactMap { file -> SketchfabModel? in
            guard file.pathExtension == "json", SketchfabModel.validID(file.deletingPathExtension().lastPathComponent),
                  let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size <= 16 << 10, let data = try? Data(contentsOf: file),
                  let entry = try? decoder.decode(SketchfabModel.self, from: data), entry.valid,
                  file.lastPathComponent == "\(entry.id).json" else { return nil }
            return entry
        }
        self.init(models: local.sorted { ($0.title, $0.id) < ($1.title, $1.id) })
    }

    /// Called by OnlineAssetStore only after a complete package is available.
    public func remember(_ asset: OnlineAsset) { remember(asset, in: Self.index) }

    func remember(_ asset: OnlineAsset, in index: URL) {
        guard let n = catalog.firstIndex(of: asset), let json = try? JSONEncoder().encode(models[n]) else { return }
        do {
            try FileManager.default.createDirectory(at: index, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try json.write(to: index.appendingPathComponent("\(asset.id).json"), options: .atomic)
        } catch {
            // Cache eviction or a failed index write doesn't invalidate the model already in the scene.
        }
    }

    public static func search(query: String, category: String? = nil, cursor: String? = nil) async throws -> SketchfabProvider {
        try await page(query: query, category: category, cursor: cursor, user: nil)
    }

    private static func page(query: String, category: String?, cursor: String?, user: String?) async throws -> SketchfabProvider {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.isEmpty || SketchfabModel.text(term, limit: 400) != nil else {
            throw LibraryError("Enter a shorter Sketchfab search.")
        }
        var items = [URLQueryItem(name: "type", value: "models"), .init(name: "count", value: "24"),
                     .init(name: "licenses", value: "by,cc0"), .init(name: "downloadable", value: "true"),
                     .init(name: "age_restricted", value: "false"), .init(name: "max_face_count", value: "2000000"),
                     .init(name: "archives_max_size", value: String(OnlineAssetTransfer.maximum))]
        if !term.isEmpty { items.append(.init(name: "q", value: term)) }
        else { items.append(.init(name: "sort_by", value: "-likeCount")) }
        if let category {
            guard categories.contains(category) else { throw LibraryError("Choose a Sketchfab category.") }
            items.append(.init(name: "categories", value: SketchfabModel.slug(category)))
        }
        if let user { items.append(.init(name: "user", value: user)) }
        if let cursor {
            guard validCursor(cursor) else { throw LibraryError("Start a new Sketchfab search.") }
            items.append(.init(name: "cursor", value: cursor))
        }
        let data = try await SketchfabAPI.get("search", query: items)
        return try parse(data, category: category)
    }

    private static func validCursor(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 &&
        value.rangeOfCharacter(from: CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_-=").inverted) == nil
    }

    static func parse(_ data: Data, category: String? = nil) throws -> SketchfabProvider {
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = payload["results"] as? [[String: Any]], hits.count <= 24 else {
            throw LibraryError("Sketchfab returned invalid search results.")
        }
        let cursor = (payload["cursors"] as? [String: Any])?["next"] as? String
        var seen = Set<String>()
        let models = hits.compactMap { SketchfabModel($0, category: category) }.filter { seen.insert($0.id).inserted }
        return SketchfabProvider(models: models, next: cursor.flatMap { validCursor($0) ? $0 : nil })
    }

    private static func detail(id: String) async throws -> SketchfabModel {
        guard SketchfabModel.validID(id) else { throw LibraryError("Enter the model’s 32-character Sketchfab ID.") }
        let data = try await SketchfabAPI.get("models/" + id)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = SketchfabModel(object, detail: true), entry.id == id else {
            throw LibraryError("Choose an unrestricted, downloadable CC0 or CC BY Sketchfab model within the size limits.")
        }
        return entry
    }

    public static func resolve(id: String) async throws -> SketchfabProvider {
        let info = try await detail(id: id)
        // The detail endpoint omits file sizes. Match the exact ID and author from search.
        let matches = try await page(query: info.title, category: nil, cursor: nil, user: info.username)
        guard let model = matches.models.first(where: { $0.id == id }), model.asset.revision == info.asset.revision else {
            throw LibraryError("Couldn’t verify a supported Sketchfab download size. Search for this model again.")
        }
        return SketchfabProvider(models: [model])
    }

    public func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard catalog.contains(asset), folder.isFileURL else { throw LibraryError("Choose a model from Sketchfab.") }
        try Task.checkCancellation()
        let info = try await Self.detail(id: asset.id)
        guard info.asset.revision == asset.revision else {
            throw LibraryError("The model, author or license changed. Search Sketchfab again before downloading.")
        }
        progress(0.12)
        try Task.checkCancellation()
        let ticket = try await SketchfabAPI.get("models/\(asset.id)/download", token: SketchfabAccount.token())
        let archive = try SketchfabArchive(ticket: ticket, limit: asset.bytes)
        progress(0.2)
        let bytes = try await archive.fetch()
        progress(0.8)
        try Task.checkCancellation()
        let url = try archive.install(bytes, to: folder)
        progress(1)
        return url
    }
}
