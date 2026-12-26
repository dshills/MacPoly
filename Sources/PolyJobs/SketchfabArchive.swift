import Foundation
import PolyCore

/// A single short-lived download ticket. Never persisted, handed to the UI or included in diagnostics.
struct SketchfabArchive {
    private static let hosts: Set<String> = ["sketchfab-prod-media.s3.amazonaws.com",
                                             "sketchfab-prod-media.s3.us-east-1.amazonaws.com",
                                             "media.sketchfab.com"]
    private static let invalid = LibraryError("Sketchfab returned an unsupported model or unsafe texture path.")
    private let url: URL
    private let size: Int64
    private let binary: Bool

    init(ticket: Data, limit: Int64) throws {
        let payload = try? JSONSerialization.jsonObject(with: ticket) as? [String: Any]
        for key in ["glb", "gltf"] {
            guard let item = payload?[key] as? [String: Any], let bytes = item["size"] as? Int64,
                  (1...OnlineAssetTransfer.maximum).contains(bytes), bytes <= limit,
                  let value = item["url"] as? String, value.utf8.count <= 8192, let link = URL(string: value),
                  OnlineAssetTransfer.accepts(link, hosts: Self.hosts), link.fragment == nil,
                  link.standardized.path.hasPrefix("/archives/"), link.query?.isEmpty == false,
                  link.pathExtension.lowercased() == (key == "glb" ? "glb" : "zip") else { continue }
            self.url = link
            self.size = bytes
            self.binary = key == "glb"
            return
        }
        throw LibraryError("A supported Sketchfab file within the displayed download size is unavailable. Search again.")
    }

    func fetch() async throws -> Data {
        do {
            // Signed links use a fresh unauthenticated session, never the user's API token.
            return try await OnlineAssetTransfer.fetch(url, hosts: Self.hosts, limit: size)
        } catch {
            try Task.checkCancellation()
            throw LibraryError("Sketchfab’s download failed or expired. Try downloading the model again.")
        }
    }

    func install(_ data: Data, to folder: URL) throws -> URL {
        guard data.count == size, folder.isFileURL else { throw Self.invalid }
        let output = folder.appendingPathComponent(binary ? "Model.glb" : "Model.gltf")
        if binary {
            try Self.validateGLB(data)
            try data.write(to: output, options: .withoutOverwriting)
        } else {
            let zip = try OnlineAssetZIP(data)
            let models = zip.paths.filter { $0.lowercased().hasSuffix(".gltf") }
            guard models.count == 1, zip.paths.count <= 512 else { throw Self.invalid }
            let scene = try zip.read(models[0], limit: 16 << 20)
            let parent = models[0].dropLast(models[0].split(separator: "/").last?.count ?? 0)
            let json = try Self.localize(scene, parent: String(parent), folder: folder) { path, limit in
                try zip.read(path, limit: limit)
            }
            try json.write(to: output, options: .withoutOverwriting)
        }
        return output
    }

    private static func validateGLB(_ data: Data) throws {
        func uint(_ offset: Int) -> Int {
            Int(UInt32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }))
        }
        guard data.count >= 28, uint(0) == 0x46546C67, uint(4) == 2, uint(8) == data.count,
              uint(16) == 0x4E4F534A, uint(12) <= 16 << 20, uint(12).isMultiple(of: 4) else { throw invalid }
        let end = 20 + uint(12)
        guard end <= data.count - 8, uint(end + 4) == 0x004E4942, uint(end) == data.count - end - 8,
              let root = try JSONSerialization.jsonObject(with: data.dropFirst(20).prefix(uint(12))) as? [String: Any],
              let buffers = root["buffers"] as? [[String: Any]], buffers.count == 1,
              buffers[0]["uri"] == nil, (root["images"] as? [[String: Any]] ?? []).allSatisfy({ $0["uri"] == nil })
        else { throw invalid }
        // GLBImporter runs full typed validation before the library publishes a package.
    }

    /// Extract *only* referenced buffers and images, under generated names in the staging area.
    static func localize(_ scene: Data, parent: String, folder: URL,
                         read: (String, Int) throws -> Data) throws -> Data {
        guard var root = try JSONSerialization.jsonObject(with: scene) as? [String: Any],
              root["buffers"] != nil else { throw invalid }
        var names = [String: String]()
        var remaining = 256 << 20
        for key in ["buffers", "images"] where root[key] != nil {
            guard var resources = root[key] as? [[String: Any]], resources.count <= 256 else { throw invalid }
            for index in resources.indices {
                try Task.checkCancellation()
                if key == "images", resources[index]["uri"] == nil, resources[index]["bufferView"] != nil { continue }
                guard let uri = resources[index]["uri"] as? String, uri.utf8.count <= 1024,
                      let path = uri.removingPercentEncoding, path.rangeOfCharacter(from: .controlCharacters) == nil,
                      path.rangeOfCharacter(from: CharacterSet(charactersIn: "\\:#?%")) == nil,
                      path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
                else { throw invalid }
                let ext = (path as NSString).pathExtension.lowercased()
                guard key == "buffers" ? ext == "bin" : ["png", "jpg", "jpeg", "webp"].contains(ext) else { throw invalid }
                if names[path] == nil {
                    let file = "Resource-\(names.count).\(ext)"
                    let data = try read(parent + path, min(remaining, key == "buffers" ? 256 << 20 : 64 << 20))
                    remaining -= data.count
                    guard remaining >= 0 else { throw invalid }
                    try data.write(to: folder.appendingPathComponent(file), options: .withoutOverwriting)
                    names[path] = file
                }
                resources[index]["uri"] = names[path]
            }
            root[key] = resources
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }
}
