import Foundation
import PolyCore

/// Public, uncompressed GLB downloads tied to individual CC0 Smithsonian
/// Voyager records. No API key, remote search or arbitrary download URLs.
public struct SmithsonianProvider: OnlineAssetProvider {
    public let id = "smithsonian"
    public let name = "Smithsonian"
    public init() {}

    enum Units: String, Decodable, Sendable {
        case metres = "m", centimetres = "cm", millimetres = "mm", inches = "in"
        var metresPerUnit: Double {
            switch self {
            case .metres: 1
            case .centimetres: 0.01
            case .millimetres: 0.001
            case .inches: 0.0254
            }
        }
    }

    struct Record: Decodable, Sendable {
        let id, name, category, museum, filename, digest: String
        let thumbnail: URL
        let tags: [String]
        let dimensions: [Double]
        let bytes: Int64
        let units: Units

        var model: URL {
            URL(string: "https://3d-api.si.edu/content/document/3d_package:\(id)/resources/\(filename)")!
        }

        var asset: OnlineAsset {
            let source = URL(string: "https://3d-api.si.edu/voyager/3d_package:\(id)")!
            return OnlineAsset(id: id, name: name, category: category, dimensions: dimensions,
                               bytes: bytes, thumbnail: thumbnail, source: source,
                               author: "Smithsonian Institution · \(museum)", license: "CC0 1.0",
                               licenseURL: URL(string: "https://creativecommons.org/publicdomain/zero/1.0/")!,
                               revision: "\(digest)-\(units.rawValue)", tags: tags, pack: museum)
        }

        func verifiedModel(_ data: Data) throws -> Data {
            guard data.count == bytes, ImageResource.computeSHA256Hex(data) == digest else {
                throw LibraryError("This Smithsonian model differs from the catalog’s verified download.")
            }
            return try SmithsonianProvider.inMetres(data, units: units)
        }
    }

    static let records = OnlineAssetTransfer.records(Record.self, SmithsonianCatalog.data,
                                                     length: SmithsonianCatalog.length)
    private static let assets = records.map(\.asset)
    public var catalog: [OnlineAsset] { Self.assets }

    public func download(_ asset: OnlineAsset, to folder: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let index = catalog.firstIndex(of: asset), folder.isFileURL,
              try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty else {
            throw LibraryError("Choose a Smithsonian catalog model and an empty local folder.")
        }
        let record = Self.records[index]
        let data = try await OnlineAssetTransfer.fetch(record.model, hosts: ["3d-api.si.edu"], limit: record.bytes)
        progress(0.85)
        try Task.checkCancellation()
        let result = try record.verifiedModel(data)
        try Task.checkCancellation()
        let file = folder.appending(path: "Model.glb")
        try result.write(to: file, options: .withoutOverwriting)
        progress(1)
        return file
    }

    /// Some historical Smithsonian downloads predate the metre convention.
    /// Add one parent per scene, preserving the original meshes, transforms,
    /// material bindings and binary chunks. Input bytes have already been verified.
    static func inMetres(_ data: Data, units: Units) throws -> Data {
        guard units != .metres else { return data }
        typealias Object = [String: Any]
        let invalid = LibraryError("Couldn’t apply this Smithsonian model’s physical scale.")
        func uint(_ offset: Int) -> Int {
            data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
        }
        guard data.count >= 20, data.count <= OnlineAssetTransfer.maximum,
              uint(0) == 0x46546c67, uint(4) == 2, uint(8) == data.count,
              uint(16) == 0x4e4f534a, uint(12) <= data.count - 20 else { throw invalid }
        let end = 20 + uint(12)
        guard var json = try JSONSerialization.jsonObject(with: data.subdata(in: 20..<end)) as? Object,
              var nodes = json["nodes"] as? [Object], var scenes = json["scenes"] as? [Object],
              !scenes.isEmpty else { throw invalid }
        let scale = [Double](repeating: units.metresPerUnit, count: 3)
        let original = nodes.indices
        for i in scenes.indices {
            guard let roots = scenes[i]["nodes"] as? [Int], !roots.isEmpty,
                  roots.allSatisfy(original.contains) else { throw invalid }
            scenes[i]["nodes"] = [nodes.count]
            nodes.append(["name": "Museum model", "children": roots, "scale": scale])
        }
        json["nodes"] = nodes
        json["scenes"] = scenes
        var text = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
        while !text.count.isMultiple(of: 4) { text.append(0x20) }
        var result = Data()
        let length = data.count - end + 20 + text.count
        for value in [0x46546c67, 2, length, text.count, 0x4e4f534a] {
            withUnsafeBytes(of: UInt32(value).littleEndian) { result.append(contentsOf: $0) }
        }
        result.append(text)
        result.append(data.suffix(data.count - end))
        return result
    }
}
