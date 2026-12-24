import Darwin
import Foundation

/// A root file is the commit point. New sidecars live in a fresh sibling
/// directory, so an old root never observes replacement assets. On error remove
/// only files created for the failed generation.
struct ExchangeFiles {
    static func read(_ file: URL, limit: Int = 512 << 20) throws -> Data {
        guard file.isFileURL else { throw ExchangeError.invalidInput("Choose a local exchange file.") }
        let directory = try ExchangeRoot(file.deletingLastPathComponent())
        let token = file.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        guard let token else { throw ExchangeError.invalidInput("Invalid file name.") }
        return try directory.read(token, relativeTo: file, maximumBytes: limit)
    }

    let destination: URL
    let directory: URL
    var prefix: String { directory.lastPathComponent + "/" }

    init(_ url: URL) throws {
        guard url.isFileURL, !url.hasDirectoryPath, !url.lastPathComponent.isEmpty else {
            throw ExchangeError.invalidInput("Choose an output file.")
        }
        destination = url
        directory = url.deletingLastPathComponent().appendingPathComponent("Assets-" + UUID().uuidString, isDirectory: true)
    }

    /// `write` fills a temporary file, which takes its place only when it is complete.
    func publish(overwrite: Bool, _ write: (URL) throws -> Void) throws {
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".export-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try write(temp)
        try Task.checkCancellation()
        guard renamex_np(temp.path, destination.path, overwrite ? 0 : UInt32(RENAME_EXCL)) == 0 else {
            throw ExchangeError.ioFailure("Failed to publish \(destination.lastPathComponent): \(String(cString: strerror(errno))).")
        }
    }

    func publish(_ main: Data, resources: [String: Data] = [:], overwrite: Bool) throws {
        let manager = FileManager.default
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".export-" + UUID().uuidString)
        var created = false, committed = false
        defer {
            if !committed {
                try? manager.removeItem(at: temp)
                if created { try? manager.removeItem(at: directory) }
            }
        }
        if !resources.isEmpty {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false)
            created = true
            var used = Set<String>()
            for key in resources.keys.sorted() {
                let path = key.split(separator: "/", omittingEmptySubsequences: false)
                guard path.count <= 16, key.utf8.count <= 1024,
                      path.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                      !key.contains("\\"), !key.utf8.contains(0), used.insert(key.lowercased()).inserted else {
                    throw ExchangeError.invalidInput("Unsafe or duplicate sidecar name.")
                }
                let target = directory.appendingPathComponent(key)
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try resources[key]!.write(to: target, options: .withoutOverwriting)
            }
        }
        try main.write(to: temp, options: .withoutOverwriting)
        try Task.checkCancellation()
        guard renamex_np(temp.path, destination.path, overwrite ? 0 : UInt32(RENAME_EXCL)) == 0 else {
            throw ExchangeError.ioFailure("Failed to publish \(destination.lastPathComponent): \(String(cString: strerror(errno))).")
        }
        committed = true
    }
}
