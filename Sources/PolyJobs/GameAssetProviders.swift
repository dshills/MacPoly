import Foundation
import PolyCore

private let publicDomain = URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!

private func writeGameModel(_ data: Data, to folder: URL) throws -> URL {
    try Task.checkCancellation()
    guard folder.isFileURL else { throw LibraryError("Choose a local folder for this model.") }
    let url = folder.appendingPathComponent("Model.glb")
    try data.write(to: url, options: .withoutOverwriting)
    return url
}

/// One self-contained GLB per model, including the original clips on rigged characters.
public struct KenneyProvider: OnlineAssetProvider {
    public let id = "kenney"
    public let name = "Kenney"
    public init() {}

    struct Record: Decodable, Sendable {
        let id, name, category, pack, digest: String
        let dimensions: [Double]
        let bytes: Int64
        let rigged: Bool
        let clips: [String]

        var model: URL { base.appending(path: "\(id).glb") }

        var asset: OnlineAsset {
            let kit = String(id.prefix(while: { $0 != "/" }))
            let slug = id.dropFirst(kit.count + 1)
            var tags = ["game", "low poly"] + clips
            if !clips.isEmpty { tags.append("animated") }
            if rigged { tags.append("rigged") }
            return OnlineAsset(id: id, name: name, category: rigged ? "Characters" : category,
                               dimensions: dimensions, bytes: bytes, thumbnail: base.appending(path: "\(kit)/thumbs/\(slug).webp"),
                               source: URL(string: "https://kenney.nl/assets/")!.appending(path: kit), author: "Kenney",
                               license: "CC0 1.0", licenseURL: publicDomain, revision: revision,
                               kind: rigged ? .character : .model, tags: tags, pack: pack)
        }

        func check(_ data: Data) throws {
            guard data.count == bytes, ImageResource.computeSHA256Hex(data) == digest else {
                throw LibraryError("The Kenney model did not match the catalog. Try the download again.")
            }
        }
    }

    private static let base = URL(string: "https://raw.githubusercontent.com/Hidencod/tge-assets/\(revision)/packs/")!
    private static let models = records.map(\.asset)
    public var catalog: [OnlineAsset] { Self.models }

    public func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let index = catalog.firstIndex(of: asset) else { throw LibraryError("Choose a model from the Kenney catalog.") }
        let record = Self.records[index]
        let data = try await OnlineAssetTransfer.fetch(record.model, hosts: ["raw.githubusercontent.com"], limit: record.bytes)
        try record.check(data)
        let url = try writeGameModel(data, to: folder)
        progress(1)
        return url
    }
}

/// A character is offered in its rest pose. Each motion tile carries the rig with just the named clip.
public struct QuaterniusProvider: OnlineAssetProvider {
    public let id = "quaternius"
    public let name = "Quaternius"
    private let storage: GamePackStorage
    public init() { storage = .shared }
    init(cache: URL) { storage = GamePackStorage(folder: cache) }

    enum Pack: String, CaseIterable, Sendable {
        case first = "ual1", second = "ual2"

        var file: URL {
            let release = self == .first ? "characters-1/UAL1_Standard.glb" : "packs-2/Universal-Animation-Library-2-Standard.zip"
            return URL(string: "https://github.com/WaviestSun/atelier-packs/releases/download/")!.appending(path: release)
        }

        var bytes: Int64 { self == .first ? 7_618_436 : 18_735_003 }
        var digest: String {
            self == .first ? "69591853d817488edaa8fd9bf8fc1d821eaeaf789f8627b3cd23b41c4ed67997"
                           : "4008ea208a604773a2b2177d965f0f5d3195498b5bf838c3f5785d68e95f2a68"
        }

        func accepts(_ data: Data) -> Bool {
            data.count == bytes && ImageResource.computeSHA256Hex(data) == digest
        }

        var entries: [Item] {
            let names = self == .first ? firstClips : secondClips
            return [Item(pack: self, clip: nil)] + names.map { Item(pack: self, clip: $0) }
        }

        func model(in data: Data, character: Bool) throws -> Data {
            if self == .first { return data }
            let member = character ? "Female Mannequin/Unreal-Godot/Mannequin_F.glb" : "Unreal-Godot/UAL2_Standard.glb"
            return try OnlineAssetZIP(data).read("Universal Animation Library 2[Standard]/" + member, limit: 9 << 20)
        }
    }

    struct Item: Sendable {
        let pack: Pack
        let clip: String?

        private var title: String {
            guard let clip else { return pack == .second ? "Female mannequin" : "Male mannequin" }
            if clip == "A_TPose" { return "T-pose reference" }
            return clip.replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
                .replacingOccurrences(of: " Fwd", with: " Forward")
                .replacingOccurrences(of: " Rec", with: " Recovery")
                .replacingOccurrences(of: "Death01", with: "Death 01")
        }

        var asset: OnlineAsset {
            let female = pack == .second && clip == nil
            let slug = clip ?? (female ? "mannequin-female" : "mannequin")
            let source = "universalanimationlibrary" + (pack == .second ? "2" : "")
            let group = "Universal Animation Library " + (pack == .first ? "1" : "2")
            return OnlineAsset(id: "\(pack.rawValue)/\(slug)", name: title, category: clip == nil ? "Characters" : "Humanoid motion",
                               dimensions: female ? [1.762059, 1.806181, 0.309033] : [1.944454, 1.828717, 0.369598],
                               bytes: pack.bytes, thumbnail: nil,
                               source: URL(string: "https://quaternius.com/packs/\(source).html")!, author: "Quaternius",
                               license: "CC0 1.0", licenseURL: publicDomain, revision: pack.digest,
                               kind: clip == nil ? .character : .animation,
                               tags: ["game", "rigged", "humanoid", slug], pack: group, transferKey: pack.digest)
        }
    }

    private static let items = Pack.allCases.flatMap(\.entries)
    private static let models = items.map(\.asset)
    public var catalog: [OnlineAsset] { Self.models }
    struct Pose: Decodable, Sendable {
        let id: String
        let image: Data
    }

    public func previewData(_ asset: OnlineAsset) -> Data? {
        Self.poses.first { $0.id == asset.id }?.image
    }

    public func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let index = catalog.firstIndex(of: asset) else { throw LibraryError("Choose a Quaternius character or animation.") }
        let item = Self.items[index]
        let archive = try await storage.read(item.pack)
        progress(0.7)
        try Task.checkCancellation()
        let model = try item.pack.model(in: archive, character: item.clip == nil)
        let data = try Self.select(item.clip, in: model)
        let url = try writeGameModel(data, to: folder)
        progress(1)
        return url
    }

    /// The pinned GLBs contain one JSON and one binary chunk. Keep all buffer offsets intact.
    static func select(_ clip: String?, in glb: Data) throws -> Data {
        let invalid = LibraryError("Couldn’t find the requested character or motion in this game pack.")
        func read(_ offset: Int) -> Int {
            Int(UInt32(littleEndian: glb.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }))
        }
        guard glb.count >= 28, glb.count <= 16 << 20, read(0) == 0x46546C67, read(4) == 2,
              read(8) == glb.count, read(16) == 0x4E4F534A else { throw invalid }
        let end = 20 + read(12)
        guard end <= glb.count - 8, end.isMultiple(of: 4), read(end) == glb.count - end - 8, read(end+4) == 0x004E4942,
              var root = try JSONSerialization.jsonObject(with: glb.dropFirst(20).prefix(end-20)) as? [String: Any] else { throw invalid }
        if let clip {
            guard let motions = root["animations"] as? [[String: Any]],
                  let match = motions.first(where: { $0["name"] as? String == clip }) else { throw invalid }
            root["animations"] = [match]
        } else {
            root.removeValue(forKey: "animations")
        }
        var json = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
        while !json.count.isMultiple(of: 4) { json.append(0x20) }
        var result = Data()
        for number in [read(0), 2, 20 + json.count + glb.count - end, json.count, read(16)] {
            withUnsafeBytes(of: UInt32(number).littleEndian) { result.append(contentsOf: $0) }
        }
        result.append(json)
        result.append(glb.dropFirst(end))
        return result
    }
}

/// Every clip in one library shares its authenticated transfer across installs and app launches.
private actor GamePackStorage {
    static let shared = GamePackStorage(folder: URL.cachesDirectory.appending(path: "MacPoly/GamePacks"))
    let folder: URL
    private var pending = Set<QuaterniusProvider.Pack>()
    init(folder: URL) { self.folder = folder }

    func read(_ pack: QuaterniusProvider.Pack) async throws -> Data {
        while pending.contains(pack) { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        let file = folder.appendingPathComponent(pack.digest)
        if let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
           info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == Int(pack.bytes),
           let data = try? Data(contentsOf: file), pack.accepts(data) { return data }
        pending.insert(pack)
        defer { pending.remove(pack) }
        let data = try await OnlineAssetTransfer.fetch(pack.file, hosts: ["github.com", "release-assets.githubusercontent.com"], limit: pack.bytes)
        guard pack.accepts(data) else { throw LibraryError("The animation library differs from the verified Quaternius release.") }
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: file, options: .atomic)
        return data
    }
}
