import Darwin
import Foundation
import PolyCore

public enum ExchangeFormat: String, Sendable, CaseIterable, Codable {
    case glb, gltf, obj, usd, usda, usdc, usdz, stl, ply, abc, fbx, svg, vdb, spz
}

public enum ExchangeDirection: String, Sendable, CaseIterable, Codable { case read, write }

public enum ExchangeCapability: String, Sendable, CaseIterable, Codable {
    case geometry, normals, tangents, uvSets, materials, alpha, cameras, lights
    case animation, skin, morph, visibility, hierarchy, instances, timing, caches
    case layers, variants, compressed, sparse, colors
}

public enum ExchangeSupport: String, Sendable, Codable { case native, partial, unsupported }

/// Every versioned profile covers every capability explicitly. Partial support
/// requires scope notes and a concrete preflight for the selected input.
public struct ExchangeProfile: Sendable, Equatable, Codable {
    public let version: Int
    public let format: ExchangeFormat
    public let direction: ExchangeDirection
    public let units: String
    public let axes: String
    public let available: Bool
    public let capabilities: [String: ExchangeSupport]
    public let notes: [String]
    public var id: String { "macpoly.\(format.rawValue).\(direction.rawValue).v\(version)" }

    public init(format: ExchangeFormat, direction: ExchangeDirection, units: String, axes: String,
                native: Set<ExchangeCapability> = [], partial: Set<ExchangeCapability> = [],
                notes: [String] = [], available: Bool = true) {
        self.version = 1
        self.format = format
        self.direction = direction
        self.units = units
        self.axes = axes
        self.available = available
        self.notes = notes
        var entries = [String: ExchangeSupport]()
        for channel in ExchangeCapability.allCases {
            let value: ExchangeSupport = native.contains(channel) ? .native :
                partial.contains(channel) ? .partial : .unsupported
            entries[channel.rawValue] = available ? value : .unsupported
        }
        capabilities = entries
    }

    public subscript(_ channel: ExchangeCapability) -> ExchangeSupport {
        capabilities[channel.rawValue] ?? .unsupported
    }
}

/// A caller-selected directory, never inferred from a sidecar URI. Resolve
/// relative references component by component. Reading uses the same open
/// descriptor that passed the type and byte-limit checks.
public struct ExchangeRoot: Sendable {
    public let root: URL

    public init(_ root: URL) throws {
        guard root.isFileURL else { throw ExchangeError.invalidInput("Choose a local directory for referenced files.") }
        let attributes = try root.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink == false else {
            throw ExchangeError.invalidInput("The authorized root must be a real directory.")
        }
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }

    public func resolve(_ reference: String, relativeTo source: URL) throws -> URL {
        let (handle, url, _) = try openFile(reference, source: source)
        try handle.close()
        return url
    }

    public func read(_ reference: String, relativeTo source: URL, maximumBytes: Int = 512 << 20) throws -> Data {
        let (handle, _, size) = try openFile(reference, source: source)
        defer { try? handle.close() }
        guard maximumBytes >= 0, size >= 0, size <= min(maximumBytes, 1 << 30) else {
            throw ExchangeError.invalidInput("Referenced file exceeds its byte budget.")
        }
        var payload = Data()
        payload.reserveCapacity(size)
        while payload.count < size {
            let n = min(1 << 20, size-payload.count)
            guard let data = try handle.read(upToCount: n), !data.isEmpty else {
                throw ExchangeError.invalidInput("Referenced file was truncated while reading.")
            }
            payload.append(data)
        }
        if let more = try handle.read(upToCount: 1), !more.isEmpty {
            throw ExchangeError.invalidInput("Referenced file grew while reading.")
        }
        return payload
    }

    /// The bytes stay on disk and come into memory as they are used. The file must not be changed in place meanwhile.
    public func map(_ reference: String, relativeTo source: URL) throws -> Data {
        let (handle, _, size) = try openFile(reference, source: source)
        defer { try? handle.close() }
        guard size > 0 else { return Data() }
        guard let start = mmap(nil, size, PROT_READ, MAP_PRIVATE, handle.fileDescriptor, 0), start != MAP_FAILED else {
            throw ExchangeError.ioFailure("The file cannot be read: \(String(cString: strerror(errno))).")
        }
        return Data(bytesNoCopy: start, count: size, deallocator: .unmap)
    }

    private func openFile(_ reference: String, source: URL) throws -> (FileHandle, URL, Int) {
        let invalid = ExchangeError.invalidInput("Reference must name a regular local file under the authorized root.")
        guard source.isFileURL, (1...4096).contains(reference.utf8.count),
              let decoded = reference.removingPercentEncoding, !decoded.hasPrefix("/"),
              !decoded.contains("\\"), !decoded.contains(":"), !decoded.contains("?"), !decoded.contains("#"),
              !decoded.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw invalid
        }
        let base = source.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let prefix = root.pathComponents
        guard base.starts(with: prefix) else { throw invalid }
        var names = Array(base.dropFirst(prefix.count))
        for segment in decoded.split(separator: "/", omittingEmptySubsequences: false) {
            guard !segment.isEmpty else { throw invalid }
            if segment == "." { continue }
            if segment == ".." {
                guard names.popLast() != nil else { throw invalid }
            } else { names.append(String(segment)) }
        }
        guard !names.isEmpty, names.count <= 128 else { throw invalid }
        var fd = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else {
            let code = errno
            FileFault.record("open", path: root.path, code: code)
            throw invalid
        }
        defer { if fd >= 0 { Darwin.close(fd) } }
        var url = root
        for (i, name) in names.enumerated() {
            let flags = O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK | (i+1 == names.count ? 0 : O_DIRECTORY)
            let next = Darwin.openat(fd, name, flags)
            guard next >= 0 else {
                let code = errno
                FileFault.record("openat", path: url.appendingPathComponent(name).path, code: code)
                throw invalid
            }
            Darwin.close(fd)
            fd = next
            url.appendPathComponent(name)
        }
        var info = stat()
        guard Darwin.fstat(fd, &info) == 0 else {
            let code = errno
            FileFault.record("fstat", path: url.path, code: code)
            throw invalid
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw invalid }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        fd = -1
        return (handle, url, Int(info.st_size))
    }
}
