import Foundation
import PolyCore
import zlib

/// Shared I/O for provider-controlled catalogs. No cookies, credentials, arbitrary
/// hosts, executable downloads, or unbounded in-memory response buffering.
enum OnlineAssetTransfer {
    static let maximum: Int64 = 256 << 20
    static let agent = "MacPoly/\(PolyCoreModule.version) (3D asset library)"

    static func accepts(_ url: URL, hosts: Set<String>) -> Bool {
        guard url.scheme == "https", let host = url.host, hosts.contains(host),
              url.user == nil, url.password == nil, url.port == nil else { return false }
        return true
    }

    static func fetch(_ url: URL, hosts: Set<String>, limit: Int64) async throws -> Data {
        try Task.checkCancellation()
        guard accepts(url, hosts: hosts), (1...maximum).contains(limit) else {
            throw LibraryError("The provider returned an unsupported download address or file size.")
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        let (file, response) = try await session.download(for: request, delegate: Limits(hosts, limit))
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw LibraryError("Couldn’t fetch \(url.lastPathComponent) from the provider. Try again later.")
        }
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= limit else {
            throw LibraryError("The download of \(url.lastPathComponent) was empty or too large.")
        }
        try Task.checkCancellation()
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    private final class Limits: NSObject, URLSessionDownloadDelegate {
        let hosts: Set<String>
        let maximum: Int64
        init(_ hosts: Set<String>, _ maximum: Int64) { self.hosts = hosts; self.maximum = maximum }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, OnlineAssetTransfer.accepts(url, hosts: hosts) else { return nil }
            var redirected = request
            redirected.setValue(OnlineAssetTransfer.agent, forHTTPHeaderField: "User-Agent")
            return redirected
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesWritten > maximum || totalBytesExpectedToWrite > maximum { downloadTask.cancel() }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {} // Async download owns the temporary file.
    }

    /// Decode a build-time index shared by the GUI, CLI and headless agents.
    static func records<T: Decodable>(_ type: T.Type, _ encoded: String, length: Int) -> [T] {
        guard (1...(16 << 20)).contains(length),
              let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else { return [] }
        var bytes = Data(count: length), written = uLongf(length)
        let status = data.withUnsafeBytes { source in
            bytes.withUnsafeMutableBytes { output in
                uncompress(output.bindMemory(to: Bytef.self).baseAddress, &written,
                           source.bindMemory(to: Bytef.self).baseAddress, uLong(data.count))
            }
        }
        guard status == Z_OK, written == length else { return [] }
        return (try? JSONDecoder().decode([T].self, from: bytes)) ?? []
    }
}
