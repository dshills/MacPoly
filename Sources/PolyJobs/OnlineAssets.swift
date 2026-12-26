import Foundation
import PolyCore
import PolyExchange
import PolyStorage

/// IDs are scoped to a provider. Revision identifies immutable source content.
public struct OnlineAsset: Identifiable, Hashable, Sendable {
    public let id, name, category: String
    /// Width, height and depth, in metres. Empty when the provider has no measurement.
    public let dimensions: [Double]
    public let bytes: Int64
    public let thumbnail: URL?
    public let source: URL
    public let author, license: String
    public let licenseURL: URL
    public let revision: String

    public init(id: String, name: String, category: String, dimensions: [Double], bytes: Int64,
                thumbnail: URL?, source: URL, author: String, license: String, licenseURL: URL, revision: String) {
        self.id = id
        self.name = name
        self.category = category
        self.dimensions = dimensions
        self.bytes = bytes
        self.thumbnail = thumbnail
        self.source = source
        self.author = author
        self.license = license
        self.licenseURL = licenseURL
        self.revision = revision
    }

    public var credit: String {
        "\(name) by \(author) (\(license), \(licenseURL.absoluteString)). Source \(source.absoluteString) at \(revision). Converted for MacPoly, may include further edits."
    }
}

/// Providers own their catalog and transfer policy. They return a local scene in any
/// supported exchange format. Only that download's directory is authorized for sidecars.
public protocol OnlineAssetProvider: Sendable {
    var id: String { get }
    var name: String { get }
    var catalog: [OnlineAsset] { get }
    func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL
}

public enum OnlineAssets {
    public static let providers: [any OnlineAssetProvider] = [SimReadyProvider()]

    public static func search(_ provider: any OnlineAssetProvider, query: String,
                              category: String? = nil, maxSize: Double? = nil) -> [OnlineAsset] {
        provider.catalog.filter { asset in
            if let category, asset.category != category { return false }
            if let maxSize {
                guard asset.dimensions.count == 3, asset.dimensions.allSatisfy({ $0 > 0 && $0 <= maxSize }) else { return false }
            }
            return "\(asset.name) \(asset.category) \(asset.id) \(asset.author)".hasWords(of: query)
        }
    }
}

public struct PreparedOnlineAsset: Sendable {
    public let entry: AssetEntry
    public let warnings: [String]
}

/// A complete entry is published by a single rename. Downloaded source files never
/// join the library. Projects append their own copy, so eviction cannot break them.
public actor OnlineAssetStore {
    public static let shared = OnlineAssetStore()
    private let root: URL
    private var preparing = Set<URL>()

    public init(root: URL = URL.cachesDirectory.appending(path: "MacPoly/OnlineAssets/v3")) {
        self.root = root
    }

    private func directory(_ asset: OnlineAsset, from provider: any OnlineAssetProvider) -> URL {
        let key = [provider.id, asset.id, asset.revision].map { "\($0.utf8.count):\($0)" }.joined()
        return root.appendingPathComponent(ImageResource.computeSHA256Hex(Data(key.utf8)), isDirectory: true)
    }

    private func existing(_ directory: URL) throws -> PreparedOnlineAsset {
        let notes = try Data(contentsOf: directory.appendingPathComponent("warnings.json"))
        let warnings = try JSONDecoder().decode([String].self, from: notes)
        let package = directory.appendingPathComponent("Model.macpoly")
        guard let entry = try AssetCatalog.assets(in: package).first else {
            throw LibraryError("This cached model is missing its library entry.")
        }
        return PreparedOnlineAsset(entry: entry, warnings: warnings)
    }

    public func cached(_ asset: OnlineAsset, from provider: any OnlineAssetProvider) -> AssetEntry? {
        cachedResult(asset, from: provider)?.entry
    }

    public func cachedResult(_ asset: OnlineAsset, from provider: any OnlineAssetProvider) -> PreparedOnlineAsset? {
        try? existing(directory(asset, from: provider))
    }

    public func cachedEntries(from provider: any OnlineAssetProvider) -> [String: AssetEntry] {
        var results = [String: AssetEntry]()
        let available = Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
        for asset in provider.catalog where available.contains(directory(asset, from: provider).lastPathComponent) {
            results[asset.id] = cached(asset, from: provider)
        }
        return results
    }

    public func prepare(_ asset: OnlineAsset, from provider: any OnlineAssetProvider,
                        progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> PreparedOnlineAsset {
        try Task.checkCancellation()
        guard provider.catalog.contains(asset) else { throw LibraryError("Choose an asset from this provider’s catalog.") }
        let destination = directory(asset, from: provider)
        guard preparing.insert(destination).inserted else { throw LibraryError("This asset is already downloading.") }
        defer { preparing.remove(destination) }
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            if let result = try? existing(destination) { progress(1); return result }
            // Only remove an incomplete or damaged entry owned by this cache.
            try manager.removeItem(at: destination)
        }
        let work = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let files = work.appendingPathComponent("Source", isDirectory: true)
        let output = work.appendingPathComponent("Prepared", isDirectory: true)
        try manager.createDirectory(at: files, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: work) }
        let url = try await provider.download(asset, to: files) { progress(max(0, min(1, $0)) * 0.8) }
        try Task.checkCancellation()
        guard url.isFileURL, url.resolvingSymlinksInPath().path.hasPrefix(files.resolvingSymlinksInPath().path + "/"),
              let format = ExchangeFormat(rawValue: url.pathExtension.lowercased()) else {
            throw LibraryError("The provider did not return a supported local scene.")
        }
        let imported = try ExchangeRegistry.read(format, from: url, authorizedRoot: files)
        var scene = imported.snapshot.rememberingImport(of: url)
        guard scene.objectOrder.contains(where: { id in
            guard scene.effectiveRenderVisible(objectID: id), let mesh = scene.objects[id]?.kind.meshData?.meshID else { return false }
            return (scene.meshes[mesh]?.faceCount ?? 0) > 0
        }) else { throw LibraryError("This asset contains no visible mesh that MacPoly can use.") }
        for id in scene.objectOrder { scene.objects[id]?.importSource?.credit = asset.credit }
        try Self.addDetailLevels(to: &scene)
        let target = try Self.markModel(in: &scene, name: asset.name)
        let choices = imported.variants.compactMap { variant in
            variant.selected.map { "\(variant.id)=\($0)" }
        }
        let summary = choices.isEmpty ? asset.credit : asset.credit + " USD variants " + choices.joined(separator: ", ")
        scene.assets = [AssetMark(target: target, catalog: "\(provider.name)/\(asset.category)",
                                  tags: [provider.name, asset.id], author: asset.author, summary: summary).tidied()]
        progress(0.9)
        try Task.checkCancellation()
        try manager.createDirectory(at: output, withIntermediateDirectories: false)
        try PackageWriter().publishImport(scene, to: output.appendingPathComponent("Model.macpoly"))
        let warnings = imported.report.warnings.map(\.message)
        try JSONEncoder().encode(warnings).write(to: output.appendingPathComponent("warnings.json"))
        try Task.checkCancellation()
        do {
            try manager.moveItem(at: output, to: destination)
        } catch {
            // Another app or CLI process may have just published the same revision.
            guard let existing = try? existing(destination) else { throw error }
            progress(1)
            return existing
        }
        let result = try existing(destination)
        progress(1)
        return result
    }

    /// Author editable reductions, leaving the render mesh and the original import hash intact.
    /// MacPoly realizes these with its boundary-preserving quadric simplifier on game export.
    static func addDetailLevels(to scene: inout DocumentSnapshot) throws {
        for id in scene.objectOrder {
            try Task.checkCancellation()
            guard let object = scene.objects[id], scene.effectiveRenderVisible(objectID: id),
                  object.gameAsset == nil, let data = object.kind.meshData,
                  data.skinBinding == nil, data.shapeKeys.isEmpty, data.modifiers.isEmpty,
                  let mesh = scene.meshes[data.meshID], mesh.cornerCount - 2 * mesh.faceCount >= 2_000,
                  mesh.activeUVLayerID == mesh.renderUVLayerID, mesh.uvLayers.count <= 1,
                  mesh.colorLayers.isEmpty || (!data.materialSlots.isEmpty && data.materialSlots.allSatisfy({
                      $0.flatMap { scene.materials[$0]?.baseColorTexture } != nil
                  })) else { continue }
            let spec = GameAssetSpec(levels: GameAssetSpec.generatedLevels(ratios: [0.5, 0.25]))
            try spec.validate(owner: id, in: scene)
            scene.objects[id]?.gameAsset = spec
        }
    }


    private static func markModel(in scene: inout DocumentSnapshot, name: String) throws -> AssetTarget {
        let tops = scene.objectOrder.filter { scene.objects[$0]?.parentID == nil }
        if tops.count == 1, let id = tops.first {
            scene.objects[id]?.name = name
            return .object(id)
        }
        let root = scene.rootCollectionID
        guard let old = scene.collections[root] else { throw LibraryError("This model has no root collection.") }
        let group = CollectionNode(name: name, parentID: root, childCollectionIDs: old.childCollectionIDs, objectIDs: old.objectIDs)
        for id in old.objectIDs { scene.objects[id]?.collectionID = group.id }
        for id in old.childCollectionIDs { scene.collections[id]?.parentID = group.id }
        scene.collections[root]?.objectIDs = []
        scene.collections[root]?.childCollectionIDs = [group.id]
        scene.collections[group.id] = group
        return .collection(group.id)
    }
}
