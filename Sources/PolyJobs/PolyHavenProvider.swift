import CryptoKit
import Foundation
import PolyCore

/// Offline browsing uses the published catalog. The exact transfer plan is
/// resolved only for a requested asset, not by crawling every file endpoint.
public struct PolyHavenProvider: OnlineAssetProvider {
    public let id = "polyhaven"
    public let name = "Poly Haven"
    public init() {}

    private struct Listing: Decodable {
        let id, name, category, author, revision: String
        let kind: Int
        let dimensions: [Double]
        let tags: [String]
        let thumbnail: URL
        let resolutions: [Int]

        var asset: OnlineAsset {
            let type: OnlineAssetKind = kind == 0 ? .environment : (kind == 1 ? .material : .model)
            return OnlineAsset(id: id, name: name, category: category, dimensions: type == .model ? dimensions : [],
                               bytes: 0, thumbnail: thumbnail, source: URL(string: "https://polyhaven.com/a/\(id)")!,
                               author: author, license: "CC0 1.0",
                               licenseURL: URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!,
                               revision: revision, kind: type, resolutions: resolutions,
                               tileSize: type == .material ? dimensions : [], tags: tags)
        }
    }

    private static let assets = OnlineAssetTransfer.records(Listing.self, PolyHavenCatalog.data,
                                                            length: PolyHavenCatalog.length).map(\.asset)
    public var catalog: [OnlineAsset] { Self.assets }

    static let downloadHosts: Set<String> = ["dl.polyhaven.org"]
    struct Item: Sendable {
        let path: String
        let url: URL
        let size: Int64
        let md5: String

        func verify(_ data: Data) throws {
            // MD5 is the provider's transfer checksum, not an authentication mechanism.
            guard data.count == size, Insecure.MD5.hash(data: data).map({ String(format: "%02x", $0) }).joined() == md5 else {
                throw LibraryError("The download of \(path) did not match Poly Haven’s published size and checksum.")
            }
        }
    }

    struct Plan: Sendable {
        let files: [Item]
        let main: String?
        let size: Int64
        let color, normal, packed, roughness, metallic, occlusion: String?

        init(asset: OnlineAsset, resolution: Int, data: Data) throws {
            typealias Object = [String: Any]
            let invalid = LibraryError("No supported \(resolution)K files for \(asset.name) were found on Poly Haven.")
            guard let json = try JSONSerialization.jsonObject(with: data) as? Object else { throw invalid }
            var items = [Item](), paths = Set<String>(), total: Int64 = 0
            func add(_ file: Object, path: String) throws {
                guard items.count < 256, path.utf8.count < 512,
                      path.wholeMatch(of: /[a-zA-Z0-9_-][a-zA-Z0-9_. -]*(?:\/[a-zA-Z0-9_-][a-zA-Z0-9_. -]*)*/) != nil,
                      paths.insert(path.lowercased()).inserted,
                      let string = file["url"] as? String, let url = URL(string: string),
                      OnlineAssetTransfer.accepts(url, hosts: downloadHosts), url.path.hasPrefix("/file/ph-assets/"),
                      let hash = file["md5"] as? String, hash.count == 32, hash.allSatisfy(\.isHexDigit),
                      let size = file["size"] as? Int64, size > 0 else { throw invalid }
                guard size <= OnlineAssetTransfer.maximum - total else {
                    throw LibraryError("This download exceeds 256 MB. Choose a lower resolution.")
                }
                items.append(Item(path: path, url: url, size: size, md5: hash.lowercased()))
                total += size
            }
            func lookup(_ key: String, format: String) -> Object? {
                let sizes = json[key] as? Object
                let formats = sizes?["\(resolution)k"] as? Object
                return formats?[format] as? Object
            }
            func image(_ key: String) throws -> String? {
                for ext in ["jpg", "png"] {
                    guard let descriptor = lookup(key, format: ext) else { continue }
                    let path = key + "." + ext
                    try add(descriptor, path: path)
                    return path
                }
                return nil
            }
            var root: String?
            var base, nor, arm, rough, metal, ao: String?
            switch asset.kind {
            case .model:
                guard let file = lookup("gltf", format: "gltf") else { throw invalid }
                let name = asset.id + ".gltf"
                try add(file, path: name)
                if let includes = file["include"] as? [String: Object] {
                    for key in includes.keys.sorted() {
                        guard let part = includes[key], ["bin", "jpg", "jpeg", "png"].contains((key as NSString).pathExtension.lowercased()) else { throw invalid }
                        try add(part, path: key)
                    }
                } else if file["include"] != nil { throw invalid }
                root = name
            case .environment:
                guard let file = lookup("hdri", format: "hdr") else { throw invalid }
                let name = asset.id + ".hdr"
                try add(file, path: name)
                root = name
            case .material:
                base = try image("Diffuse") ?? image("BaseColor")
                guard base != nil else { throw invalid }
                nor = try image("nor_gl")
                arm = try image("arm")
                if arm == nil {
                    rough = try image("Rough")
                    metal = try image("Metallic") ?? image("Metal")
                    ao = try image("AO")
                }
            default: throw invalid
            }
            main = root
            color = base; normal = nor; packed = arm; roughness = rough; metallic = metal; occlusion = ao
            files = items
            size = total
        }
    }

    private func plan(_ asset: OnlineAsset, resolution: Int?) async throws -> Plan {
        guard catalog.contains(asset), let k = resolution ?? asset.defaultResolution, asset.resolutions.contains(k) else {
            throw LibraryError("Choose an available Poly Haven asset and resolution.")
        }
        func metadata(_ key: String) async throws -> Data {
            let url = URL(string: "https://api.polyhaven.com/\(key)/\(asset.id)")!
            return try await OnlineAssetTransfer.fetch(url, hosts: ["api.polyhaven.com"], limit: 4 << 20)
        }
        struct Revision: Decodable { let files_hash: String }
        let info = try await metadata("info")
        guard try JSONDecoder().decode(Revision.self, from: info).files_hash == asset.revision else {
            throw LibraryError("Poly Haven changed \(asset.name) since this catalog was published. Update the catalog before downloading it.")
        }
        return try await Plan(asset: asset, resolution: k, data: metadata("files"))
    }

    public func downloadSize(_ asset: OnlineAsset, resolution: Int?) async throws -> Int64 {
        try await plan(asset, resolution: resolution).size
    }

    public func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await download(asset, resolution: nil, to: folder, progress: progress)
    }

    public func download(_ asset: OnlineAsset, resolution: Int?, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard folder.isFileURL, try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty else {
            throw LibraryError("Choose an empty download folder.")
        }
        let plan = try await plan(asset, resolution: resolution)
        var received: Int64 = 0
        for file in plan.files {
            let data = try await OnlineAssetTransfer.fetch(file.url, hosts: Self.downloadHosts, limit: file.size)
            try file.verify(data)
            try Task.checkCancellation()
            let target = folder.appending(path: file.path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: target, options: .withoutOverwriting)
            received += file.size
            progress(Double(received) / Double(plan.size))
        }
        if let main = plan.main { return folder.appending(path: main) }
        guard let color = plan.color else { throw LibraryError("This material has no color map.") }
        return try OnlineMaterialMaps(color: color, normal: plan.normal, roughness: plan.roughness, metallic: plan.metallic,
                                      occlusion: plan.occlusion, packed: plan.packed, tileSize: asset.tileSize).write(to: folder)
    }
}
