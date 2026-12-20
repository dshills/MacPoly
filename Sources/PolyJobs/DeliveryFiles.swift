import CryptoKit
import Darwin
import Foundation
import PolyStorage

/// Component checks apply before symlink resolution. A manifest cannot name an
/// arbitrary destination or follow a link out of its own dependency directory.
struct DeliveryFiles {
    let root: URL
    let plan: DeliveryPlan

    func input(_ relative: String) throws -> URL {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard relative.utf8.count <= 4096, !relative.utf8.contains(0),
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw DeliveryError("A delivery input requires a safe relative path: \(relative)")
        }
        var current = root
        for part in parts {
            current.appendPathComponent(String(part))
            guard try current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw DeliveryError("A delivery input is missing or a symbolic link: \(relative)")
            }
        }
        return current
    }

    var final: URL { root.appendingPathComponent(plan.generation, isDirectory: true) }
    var stage: URL { root.appendingPathComponent(".\(plan.generation).partial", isDirectory: true) }

    func locked<T>(_ work: () throws -> T) throws -> T {
        let lock = root.appendingPathComponent(".\(plan.generation).lock")
        let fd = open(lock.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw DeliveryError("Cannot create delivery lock.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw DeliveryError("Another worker owns this generation.")
        }
        return try work()
    }

    static func directory(_ url: URL) throws -> Bool {
        var statbuf = stat()
        if lstat(url.path, &statbuf) != 0 {
            if errno == ENOENT { return false }
            throw DeliveryError("Cannot inspect \(url.path).")
        }
        guard (statbuf.st_mode & S_IFMT) == S_IFDIR else { throw RenderJobError.targetCollision(url) }
        return true
    }

    static func digest(_ url: URL) throws -> String {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw DeliveryError("Cannot read dependency at \(url.path).") }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            throw DeliveryError("Expected regular file at \(url.path).")
        }
        // FileHandle's temporary NSData can survive until the CLI drains its
        // outer autorelease pool. Keep one bounded buffer even across long EXR jobs.
        var hash = SHA256()
        let size = max(1, min(1 << 20, Int(info.st_size)))
        try withUnsafeTemporaryAllocation(byteCount: size, alignment: 64) { buffer in
            while true {
                let n = Darwin.read(fd, buffer.baseAddress, buffer.count)
                if n == 0 { break }
                if n < 0 {
                    if errno == EINTR { continue }
                    throw DeliveryError("Cannot read dependency at \(url.path).")
                }
                hash.update(bufferPointer: UnsafeRawBufferPointer(start: buffer.baseAddress, count: n))
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func identity(_ strings: [String]) throws -> String {
        SHA256.hash(data: try encode(strings)).map { String(format: "%02x", $0) }.joined()
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func write<T: Encodable>(_ value: T, at file: URL) throws {
        try encode(value).write(to: file, options: .atomic)
        try LocalFileSystem().fsync(at: file)
        try LocalFileSystem().fsync(at: file.deletingLastPathComponent())
    }

    static func decode<T: Decodable>(_ type: T.Type, at file: URL, limit: Int = 65536) throws -> T {
        let attributes = try file.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
        guard attributes.isSymbolicLink == false, attributes.isRegularFile == true, (attributes.fileSize ?? .max) <= limit else {
            throw DeliveryError("Invalid receipt, manifest or graph at \(file.path).")
        }
        return try JSONDecoder().decode(type, from: Data(contentsOf: file))
    }

    static func publish(_ temporary: URL, at file: URL, exclusive: Bool = false) throws {
        guard renamex_np(temporary.path, file.path, exclusive ? UInt32(RENAME_EXCL) : 0) == 0 else {
            throw DeliveryError("Cannot publish \(file.path): \(String(cString: strerror(errno)))")
        }
        try LocalFileSystem().fsync(at: file.deletingLastPathComponent())
    }
}
