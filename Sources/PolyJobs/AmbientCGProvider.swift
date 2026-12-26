import Foundation
import PolyCore

/// ambientCG API v3 publishes physical dimensions in centimetres, a release
/// date and the exact archive size for each resolution, but no content digest.
public struct AmbientCGProvider: OnlineAssetProvider {
    public let id = "ambientcg"
    public let name = "ambientCG"
    public init() {}

    private struct Listing: Decodable {
        let id, name, category, revision: String
        let thumbnail: URL
        let tags: [String]
        let dimensions: [Double]
        let sizes: [Int: Int64]

        var asset: OnlineAsset {
            OnlineAsset(id: id, name: name, category: category, dimensions: [],
                        bytes: sizes[2] ?? sizes[1] ?? sizes[4] ?? 0, thumbnail: thumbnail,
                        source: URL(string: "https://ambientcg.com/a/\(id)")!,
                        author: "ambientCG", license: "CC0 1.0",
                        licenseURL: URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!,
                        revision: revision, kind: .material, resolutions: sizes.keys.sorted(),
                        tileSize: dimensions, tags: tags, resolutionBytes: sizes)
        }
    }

    private static let assets = OnlineAssetTransfer.records(Listing.self, AmbientCGCatalog.data,
                                                            length: AmbientCGCatalog.length).map(\.asset)
    public var catalog: [OnlineAsset] { Self.assets }

    public func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await download(asset, resolution: nil, to: folder, progress: progress)
    }

    public func download(_ asset: OnlineAsset, resolution: Int?, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard catalog.contains(asset), let k = resolution ?? asset.defaultResolution, let size = asset.resolutionBytes[k],
              folder.isFileURL, try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty else {
            throw LibraryError("Choose an available ambientCG material, resolution and empty download folder.")
        }
        let prefix = "\(asset.id)_\(k)K-JPG"
        let url = URL(string: "https://ambientcg.com/get?file=\(prefix).zip")!
        let hosts: Set<String> = ["ambientcg.com", "acg-download.struffelproductions.com"]
        let data = try await OnlineAssetTransfer.fetch(url, hosts: hosts, limit: size)
        guard data.count == size else { throw LibraryError("The ambientCG archive size differs from the published catalog.") }
        progress(0.8)
        let maps = try Self.unpack(data, prefix: prefix, in: folder, tileSize: asset.tileSize)
        progress(1)
        return maps
    }

    /// Extract only known image entries to our own filenames. Leave project
    /// files, DirectX normals and all other archive members untouched.
    static func unpack(_ data: Data, prefix: String, in folder: URL, tileSize: [Double]) throws -> URL {
        let zip = try OnlineAssetZIP(data)
        let members = Set(zip.paths)
        var remaining = Int(OnlineAssetTransfer.maximum)
        func image(_ map: String) throws -> String? {
            let path = "\(prefix)_\(map).jpg"
            guard members.contains(path) else { return nil }
            let bytes = try zip.read(path, limit: min(remaining, 128 << 20))
            remaining -= bytes.count
            let name = "\(map).jpg"
            try bytes.write(to: folder.appending(path: name), options: .withoutOverwriting)
            return name
        }
        guard let color = try image("Color"), let normal = try image("NormalGL") else {
            throw LibraryError("This ambientCG archive has no matching color and OpenGL normal maps.")
        }
        return try OnlineMaterialMaps(color: color, normal: normal, roughness: image("Roughness"),
                                      metallic: image("Metalness"), occlusion: image("AmbientOcclusion"),
                                      tileSize: tileSize).write(to: folder)
    }
}
