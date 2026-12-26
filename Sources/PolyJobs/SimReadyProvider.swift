import Foundation
import PolyCore

/// Only the reviewed subset of NVIDIA's dataset is offered. The Space also
/// lists third-party packages, whose licenses and layouts can differ.
public struct SimReadyProvider: OnlineAssetProvider {
    public let id = "simready"
    public let name = "SimReady"
    private static let assets = records.map(\.asset)
    public var catalog: [OnlineAsset] { Self.assets }
    public init() {}

    struct Record: Sendable {
        let asset: OnlineAsset
        let main: String
        let digest: String
        let directory: URL
        let listing: URL

        init(_ id: String, _ name: String, _ category: String, _ ext: String, _ width: Double,
             _ height: Double, _ depth: Double, _ bytes: Int64, _ digest: String) {
            let dataset = "datasets/nvidia/simready-assets"
            let path = "\(revision)/\(id)/simready_usd"
            main = "sm_\(id)_01.\(ext)"
            self.digest = digest
            directory = URL(string: "https://huggingface.co/\(dataset)/resolve/\(path)/")!
            listing = URL(string: "https://huggingface.co/api/\(dataset)/tree/\(path)?recursive=true")!
            asset = OnlineAsset(id: id, name: name, category: category, dimensions: [width, height, depth], bytes: bytes,
                                thumbnail: directory.appending(path: ".thumbs/256x256/\(main).png"),
                                source: URL(string: "https://huggingface.co/\(dataset)/tree/\(path)")!,
                                author: "NVIDIA", license: "CC BY 4.0",
                                licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")!,
                                revision: revision)
        }

        /// Authenticate the complete file plan before creating any local paths.
        /// Only the referenced format families are needed, never source art,
        /// executable shaders, redundant texture thumbnails or validation data.
        func files(in data: Data) throws -> [File] {
            struct Entry: Decodable {
                struct LFS: Decodable { let oid: String }
                let type, path: String
                let size: Int64
                let lfs: LFS?
            }
            let prefix = "\(asset.id)/simready_usd/"
            let invalid = LibraryError("The SimReady file list for \(asset.name) differs from the catalog.")
            let entries = try JSONDecoder().decode([Entry].self, from: data)
            var files = [File](), bytes: Int64 = 0
            for entry in entries where entry.type == "file" {
                guard entry.path.hasPrefix(prefix) else { throw invalid }
                let path = String(entry.path.dropFirst(prefix.count))
                guard !path.hasPrefix("source_assets/"), !path.split(separator: "/").contains(".thumbs"),
                      ["usd","usda","usdc","png","jpg","jpeg"].contains((path as NSString).pathExtension) else { continue }
                guard path.wholeMatch(of: /[a-zA-Z0-9_-][a-zA-Z0-9_.-]*(?:\/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*)*/) != nil,
                      let hash = entry.lfs?.oid, hash.count == 64, hash.allSatisfy(\.isHexDigit),
                      entry.size > 0, entry.size <= asset.bytes - bytes else { throw invalid }
                files.append(File(path: path, bytes: entry.size, hash: hash))
                bytes += entry.size
            }
            files.sort { $0.path < $1.path }
            let list = files.map { "\($0.path)\t\($0.bytes)\t\($0.hash)\n" }.joined()
            guard bytes == asset.bytes, files.contains(where: { $0.path == main }),
                  ImageResource.computeSHA256Hex(Data(list.utf8)) == digest else { throw invalid }
            return files
        }
    }

    struct File: Sendable {
        let path: String
        let bytes: Int64
        let hash: String

        func check(_ data: Data) throws {
            guard data.count == bytes, ImageResource.computeSHA256Hex(data) == hash else {
                throw LibraryError("The file \(path) did not match NVIDIA’s published size and checksum.")
            }
        }
    }

    public func download(_ asset: OnlineAsset, to folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let record = Self.records.first(where: { $0.asset == asset }),
              folder.isFileURL, try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty else {
            throw LibraryError("Choose a SimReady catalog asset and an empty download folder.")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let listing = try await Self.fetch(record.listing, limit: 2 << 20, session: session)
        let files = try record.files(in: listing)
        try await withThrowingTaskGroup(of: Int64.self) { group in
            var completed: Int64 = 0
            for (index, file) in files.enumerated() {
                if index >= 3, let size = try await group.next() {
                    completed += size
                    progress(Double(completed) / Double(asset.bytes))
                }
                try Task.checkCancellation()
                group.addTask {
                    let data = try await Self.fetch(record.directory.appending(path: file.path), limit: file.bytes, session: session)
                    try file.check(data)
                    try Task.checkCancellation()
                    let url = folder.appending(path: file.path)
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url, options: .withoutOverwriting)
                    return file.bytes
                }
            }
            for try await size in group {
                completed += size
                progress(Double(completed) / Double(asset.bytes))
            }
        }
        return folder.appending(path: record.main)
    }

    private static func fetch(_ url: URL, limit: Int64, session: URLSession) async throws -> Data {
        try Task.checkCancellation()
        let (temporary, response) = try await session.download(from: url, delegate: Limits(limit))
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw LibraryError("Couldn’t download \(url.lastPathComponent) from Hugging Face. Try again later.")
        }
        guard let size = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw LibraryError("The download of \(url.lastPathComponent) was larger than expected.")
        }
        return try Data(contentsOf: temporary, options: .mappedIfSafe)
    }

    private final class Limits: NSObject, URLSessionDownloadDelegate {
        let maximum: Int64
        init(_ maximum: Int64) { self.maximum = maximum }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, url.scheme == "https", let host = url.host,
                  host == "huggingface.co" || host.hasSuffix(".hf.co") || host.hasSuffix(".huggingface.co") else { return nil }
            return request
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesWritten > maximum || totalBytesExpectedToWrite > maximum { downloadTask.cancel() }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {} // The async call owns the temporary file.
    }
}
