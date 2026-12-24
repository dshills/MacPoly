import CryptoKit
import Darwin
import Foundation

public enum ExtensionFailure: String, Error, LocalizedError, Sendable {
    case isolation, invalid, denied, network, disabled, safeMode, file, time, memory, cancelled, failed, invalidReply, unsupported, stale, busy, restart, storage, image, export

    public var errorDescription: String? {
        switch self {
        case .isolation: "Could not verify the sandboxed extension helper. Reinstall MacPoly from a trusted build."
        case .invalid: "Invalid extension manifest, limits or control values."
        case .denied: "Grant the requested permissions for this document before running."
        case .network: "Network access is unavailable for extensions in API v1."
        case .disabled: "This extension is disabled. Review its permissions to run it."
        case .safeMode: "Safe mode blocks all extension execution and grants."
        case .file: "Select one local, regular UTF-8 file of at most 1 MiB for this import."
        case .time: "The worker exceeded its time budget."
        case .memory: "The worker exceeded its memory budget."
        case .cancelled: "The operation was cancelled. No edit was applied."
        case .failed: "The worker stopped without producing a result."
        case .invalidReply: "Invalid or oversized response. Return one command batch for the API version in the manifest."
        case .unsupported: "Use an operation advertised by the extension API."
        case .stale: "The authorization, document or selection changed. Run the operation again."
        case .busy: "Another extension operation is running or awaiting a decision."
        case .restart: "Two unsuccessful attempts. Review and grant permissions again."
        case .image: "Select one to eight local PNG or JPEG images, each at most 16 MiB and 8192 pixels per side."
        case .export: "Choose a new folder for the exported files."
        case .storage: "Cannot verify the local extension catalog. Check its location or use safe mode."
        }
    }
}

public enum ExtensionPermission: String, Codable, CaseIterable, Hashable, Sendable {
    case read = "document.read"
    case edit = "document.edit"
    case file = "file.read"
    case network
    // API 2
    case meshRead = "mesh.read"
    case meshEdit = "mesh.edit"
    case materialRead = "material.read"
    case materialEdit = "material.edit"
    case modifierRead = "modifier.read"
    case modifierEdit = "modifier.edit"
    case image = "image.read"
    case export = "document.export"
    /// For scripts. Extensions cannot ask for it.
    case tools = "tools.run"

    static let firstVersion: Set<Self> = [.read, .edit, .file, .network]
}

public enum ExtensionKind: String, Codable, Sendable {
    case panel, operation, importer
}

public struct ExtensionControl: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let minimum: Double
    public let maximum: Double
    public let initial: Double
}

public struct ExtensionManifest: Codable, Equatable, Identifiable, Sendable {
    public static let versions = 1...2
    public let version: Int
    public let id: String
    public let title: String
    public let kind: ExtensionKind
    public let permissions: [ExtensionPermission]
    public let controls: [ExtensionControl]
    public let timeoutMS: Int
    public let script: String

    public static func decode(_ bytes: Data) throws -> ExtensionManifest {
        guard bytes.count <= 128 << 10,
              let fields = try? JSONSerialization.jsonObject(with:bytes) as? [String:Any],
              Set(fields.keys) == ["version","id","title","kind","permissions","controls","timeoutMS","script"],
              let controls = fields["controls"] as? [[String:Any]],
              controls.allSatisfy({ Set($0.keys) == ["id","title","minimum","maximum","initial"] }),
              let value = try? JSONDecoder().decode(Self.self,from:bytes) else { throw ExtensionFailure.invalid }
        try value.validate()
        return value
    }

    func validate() throws {
        func validID(_ s: String) -> Bool {
            (1...80).contains(s.utf8.count) && s.first?.isLetter == true && s.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0) || [45,46,95].contains($0)
            }
        }
        func validTitle(_ s: String) -> Bool {
            (1...120).contains(s.utf8.count) && !s.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0) || $0.properties.generalCategory == .format
            }
        }
        let grants = Set(permissions)
        let scoped: Bool
        if version == 1 {
            scoped = grants.isSubset(of: ExtensionPermission.firstVersion) && grants.contains(.edit)
        } else {
            // Something to do, and object IDs whenever object contents are read.
            scoped = !grants.contains(.tools) && !grants.isDisjoint(with: [.edit, .meshEdit, .materialEdit, .modifierEdit, .export]) &&
                (grants.contains(.read) || grants.isDisjoint(with: [.meshRead, .materialRead, .modifierRead]))
        }
        guard Self.versions.contains(version), scoped, validID(id), validTitle(title),
              (100...10_000).contains(timeoutMS), (1...65_536).contains(script.utf8.count),
              grants.count == permissions.count,
              (kind == .importer) == permissions.contains(.file),
              controls.count <= 12, Set(controls.map(\.id)).count == controls.count,
              controls.allSatisfy({ validID($0.id) && validTitle($0.title) &&
                  $0.minimum >= -1e9 && $0.maximum <= 1e9 && $0.minimum < $0.maximum &&
                  ($0.minimum...$0.maximum).contains($0.initial) }) else { throw ExtensionFailure.invalid }
    }

    func parameters(_ values: [String:Double]) throws -> [String:Double] {
        guard Set(values.keys).isSubset(of:Set(controls.map(\.id))) else { throw ExtensionFailure.invalid }
        var result = [String:Double]()
        for field in controls {
            let value = values[field.id] ?? field.initial
            guard (field.minimum...field.maximum).contains(value) else { throw ExtensionFailure.invalid }
            result[field.id] = value
        }
        return result
    }
}

/// A review holds the exact bytes approved by the user. Installation never
/// rereads the script from disk and opening a document cannot create one.
public struct ExtensionReview: Sendable, Identifiable {
    public let manifest: ExtensionManifest
    public let digest: String
    public var id: String { manifest.id }
    let bytes: Data

    public init(url: URL) throws {
        try self.init(bytes:ExtensionIO.read(url,limit:128 << 10))
    }

    public init(bytes: Data) throws {
        self.manifest = try ExtensionManifest.decode(bytes)
        self.digest = SHA256.hash(data:bytes).hexText
        self.bytes = bytes
    }
}

enum ExtensionIO {
    static func read(_ file: URL,limit: Int) throws -> Data {
        guard file.isFileURL, file.host?.isEmpty != false || file.host == "localhost",
              !file.path.utf8.contains(0) else { throw ExtensionFailure.file }
        let descriptor = Darwin.open(file.path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw ExtensionFailure.file }
        defer { Darwin.close(descriptor) }
        var info = stat()
        guard fstat(descriptor,&info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size >= 0, info.st_size <= limit else { throw ExtensionFailure.file }
        let handle = FileHandle(fileDescriptor:descriptor,closeOnDealloc:false)
        guard let bytes = try? handle.read(upToCount:limit+1), bytes.count == Int(info.st_size) else {
            throw ExtensionFailure.file
        }
        return bytes
    }
}
