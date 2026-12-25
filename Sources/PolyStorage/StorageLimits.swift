import Foundation
import PolyCore

// MARK: - Storage Limits (DOC-02)

/// Untrusted input and resource bounds enforced before allocation (`DOC-02`, `ARCH-04`).
public struct StorageLimits: Sendable, Hashable {
    public var maxHierarchyDepth: Int
    public var maxObjects: Int
    public var maxInventoryEntries: Int
    public var maxJSONMemberBytes: Int
    public var maxTotalPayloadBytes: UInt64
    public var maxTextureAxis: Int
    public var maxDecodedTextureBytes: UInt64
    public var maxJSONNestingDepth: Int
    public var maxWorkingMemoryBytes: UInt64

    public static let `default` = StorageLimits()

    public init(
        maxHierarchyDepth: Int = 256,
        maxObjects: Int = 100_000,
        maxInventoryEntries: Int = 100_000,
        maxJSONMemberBytes: Int = 64 * 1024 * 1024,
        maxTotalPayloadBytes: UInt64 = 8 * 1024 * 1024 * 1024,
        maxTextureAxis: Int = 8192,
        maxDecodedTextureBytes: UInt64 = 1024 * 1024 * 1024,
        maxJSONNestingDepth: Int = 256,
        maxWorkingMemoryBytes: UInt64 = StorageLimits.defaultDeviceWorkingMemoryBudget()
    ) {
        self.maxHierarchyDepth = maxHierarchyDepth
        self.maxObjects = maxObjects
        self.maxInventoryEntries = maxInventoryEntries
        self.maxJSONMemberBytes = maxJSONMemberBytes
        self.maxTotalPayloadBytes = maxTotalPayloadBytes
        self.maxTextureAxis = maxTextureAxis
        self.maxDecodedTextureBytes = maxDecodedTextureBytes
        self.maxJSONNestingDepth = maxJSONNestingDepth
        self.maxWorkingMemoryBytes = maxWorkingMemoryBytes
    }

    public static func defaultDeviceWorkingMemoryBudget() -> UInt64 {
        let physical = ProcessInfo.processInfo.physicalMemory
        // Reserve half of physical RAM (minimum 512 MiB, maximum 8 GiB) for safe working memory.
        let half = physical / 2
        let minBudget: UInt64 = 512 * 1024 * 1024
        let maxBudget: UInt64 = 8 * 1024 * 1024 * 1024
        return min(max(half, minBudget), maxBudget)
    }
}

// MARK: - Semantic Version

public struct SemanticVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Parses `'major.minor'` or `'major.minor.patch'` strictly per `manifest.schema.json`.
    public init?(parsing string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            if index == 0 && part == "0" && parts.count == 3 {
                // Allow 0.9 / 0.9.0 for provisional migration fixtures
            }
        }
        guard let maj = Int(parts[0]), let min = Int(parts[1]) else { return nil }
        let pat: Int
        if parts.count == 3 {
            guard let parsedPatch = Int(parts[2]) else { return nil }
            pat = parsedPatch
        } else {
            pat = 0
        }
        guard maj >= 0 && min >= 0 && pat >= 0 else { return nil }
        self.major = maj
        self.minor = min
        self.patch = pat
    }

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

// MARK: - StorageError

public enum StorageError: Error, Sendable, Equatable, LocalizedError {
    case fileNotFound(path: String)
    case ioError(operation: String, path: String, underlying: String)
    case permissionDenied(path: String)
    case diskFull(requiredBytes: UInt64, availableBytes: UInt64)
    case symlinkRejected(path: String)
    case invalidPath(path: String, reason: String)
    case caseFoldedPathCollision(first: String, second: String)
    case invalidUTF8(member: String)
    case duplicateJSONKey(member: String, key: String, path: String)
    case malformedJSON(member: String, detail: String)
    case limitExceeded(kind: String, measured: UInt64, limit: UInt64, member: String?)
    case unsupportedFormat(found: String, expected: String)
    case unsupportedMajorVersion(found: Int, maxSupported: Int)
    case unsupportedMinimumReaderVersion(required: String, current: String)
    case unsupportedRequiredFeatures([String])
    case inventoryMismatch(member: String, detail: String)
    case missingRequiredMember(member: String)
    case structuralCorruption(member: String, detail: String, recoveryAvailable: Bool)
    case corruptMesh(meshID: MeshID, member: String, detail: String)
    case invalidImageHeader(member: String, detail: String)
    case externalConflict(expectedGeneration: UInt64, actualGeneration: UInt64?, reason: String)
    case repairRequired(issueCount: Int, detail: String)
    case readOnlyDocument(reason: String)
    case migrationFailed(fromVersion: String, detail: String)
    case absolutePathProhibited(member: String, key: String, value: String)
    case nonFiniteNumber(member: String, path: String)
    case schemaValidationFailed(member: String, detail: String)
    case recoveryFailed(detail: String)

    /// True when writing the same document again must fail the same way, whatever the state of the disk.
    var isCausedByDocumentContent: Bool {
        switch self {
        case .readOnlyDocument, .limitExceeded, .corruptMesh, .invalidImageHeader, .repairRequired,
             .nonFiniteNumber, .schemaValidationFailed, .absolutePathProhibited, .unsupportedRequiredFeatures:
            return true
        default:
            return false
        }
    }

    /// The names that this version does not know, for agents and logs. A newer version gives them no readable names here.
    public var unknownFeatures: [String] {
        if case .unsupportedRequiredFeatures(let names) = self { return names }
        return []
    }

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "File not found: \(path)."
        case .ioError(let op, let path, let underlying):
            return "I/O error during \(op) at \(path): \(underlying)."
        case .permissionDenied(let path):
            return "Permission denied accessing \(path)."
        case .diskFull(let required, let available):
            return "Insufficient disk space: required \(required) bytes, available \(available) bytes."
        case .symlinkRejected(let path):
            return "Symbolic links are prohibited inside MacPoly packages: \(path)."
        case .invalidPath(let path, let reason):
            return "Invalid package member path '\(path)': \(reason)."
        case .caseFoldedPathCollision(let first, let second):
            return "Case-folded path collision between '\(first)' and '\(second)'."
        case .invalidUTF8(let member):
            return "Invalid UTF-8 encoding in member '\(member)'."
        case .duplicateJSONKey(let member, let key, let path):
            return "Duplicate JSON key '\(key)' in '\(member)' at \(path)."
        case .malformedJSON(let member, let detail):
            return "Malformed JSON in '\(member)': \(detail)."
        case .limitExceeded(let kind, let measured, let limit, let member):
            let location = member.map { " in '\($0)'" } ?? ""
            return "Limit exceeded for \(kind)\(location): measured \(measured), limit \(limit)."
        case .unsupportedFormat(let found, let expected):
            return "Unsupported package format '\(found)' (expected '\(expected)')."
        case .unsupportedMajorVersion(let found, let maxSupported):
            return "Unsupported package major version \(found) (maximum supported is \(maxSupported))."
        case .unsupportedMinimumReaderVersion(let required, let current):
            return "Package requires reader version \(required), but this version is \(current)."
        case .unsupportedRequiredFeatures:
            return "This project uses something this version of MacPoly doesn't know yet. Open it with a newer MacPoly."
        case .inventoryMismatch(let member, let detail):
            return "Inventory verification failed for '\(member)': \(detail)."
        case .missingRequiredMember(let member):
            return "Missing required package member '\(member)'."
        case .structuralCorruption(let member, let detail, let recoveryAvailable):
            let suffix = recoveryAvailable ? " A verified recovery copy is available." : ""
            return "Structural corruption in '\(member)': \(detail).\(suffix)"
        case .corruptMesh(let meshID, let member, let detail):
            return "Corrupt mesh \(meshID.uuidString) in '\(member)': \(detail)."
        case .invalidImageHeader(let member, let detail):
            return "Invalid image header in '\(member)': \(detail)."
        case .externalConflict(let expected, let actual, let reason):
            let actualStr = actual.map(String.init) ?? "unknown"
            return "Document conflict: expected generation \(expected), found \(actualStr). \(reason)"
        case .repairRequired(let count, let detail):
            return "Document has \(count) unresolved repair issue(s): \(detail)"
        case .readOnlyDocument(let reason):
            return "Document is read-only: \(reason)"
        case .migrationFailed(let fromVersion, let detail):
            return "Failed to migrate package from version \(fromVersion): \(detail)."
        case .absolutePathProhibited(let member, let key, let value):
            return "Absolute path prohibited in '\(member)' field '\(key)': '\(value)'."
        case .nonFiniteNumber(let member, let path):
            return "Non-finite number (NaN or Infinity) prohibited in '\(member)' at \(path)."
        case .schemaValidationFailed(let member, let detail):
            return "Schema validation failed for '\(member)': \(detail)."
        case .recoveryFailed(let detail):
            return "Recovery operation failed: \(detail)."
        }
    }
}

// MARK: - Package Path Validator (DOC-02)

public enum PackagePathValidator {
    /// Validates a relative POSIX member path inside a `.macpoly` package.
    public static func validateRelativeMemberPath(_ path: String) throws {
        guard !path.isEmpty else {
            throw StorageError.invalidPath(path: path, reason: "Path must not be empty.")
        }
        guard path.utf8.count <= 512 else {
            throw StorageError.limitExceeded(
                kind: "memberPathLength",
                measured: UInt64(path.utf8.count),
                limit: 512,
                member: path
            )
        }
        if path.hasPrefix("/") || path.hasPrefix("~") {
            throw StorageError.invalidPath(path: path, reason: "Absolute or home-relative paths are prohibited.")
        }
        if path.contains("\0") {
            throw StorageError.invalidPath(path: path, reason: "NUL byte in path.")
        }
        if path.contains("\\") {
            throw StorageError.invalidPath(path: path, reason: "Backslash path separator is prohibited.")
        }
        if path.contains("//") {
            throw StorageError.invalidPath(path: path, reason: "Empty path segment '//' is prohibited.")
        }
        if path.hasSuffix("/") {
            throw StorageError.invalidPath(path: path, reason: "Member path must not end with '/'.")
        }
        // Reject Windows drive prefixes like "C:/..."
        if path.count >= 2 {
            let chars = Array(path.prefix(2))
            if chars[1] == ":" && chars[0].isASCII && chars[0].isLetter {
                throw StorageError.invalidPath(path: path, reason: "Drive-prefixed path is prohibited.")
            }
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        for seg in segments {
            if seg.isEmpty || seg == "." || seg == ".." {
                throw StorageError.invalidPath(path: path, reason: "Path traversal or dot segment '\(seg)' is prohibited.")
            }
        }
    }

    /// Returns a canonical case-folded key for uniqueness verification across case-insensitive filesystems.
    public static func caseFoldedKey(_ path: String) -> String {
        path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Verifies that no two paths collide under case-folding.
    public static func validateCaseFoldedUniqueness(_ paths: [String]) throws {
        var seen: [String: String] = [:]
        seen.reserveCapacity(paths.count)
        for path in paths {
            let folded = caseFoldedKey(path)
            if let existing = seen[folded] {
                throw StorageError.caseFoldedPathCollision(first: existing, second: path)
            }
            seen[folded] = path
        }
    }

    /// Checks whether a string looks like an absolute filesystem path (Unix or Windows).
    public static func looksLikeAbsolutePath(_ value: String) -> Bool {
        if value.hasPrefix("/") { return true }
        if value.hasPrefix("~/") || value == "~" { return true }
        if value.hasPrefix("file://") { return true }
        if value.count >= 3 {
            let scalars = Array(value.unicodeScalars.prefix(3))
            let isLetter = (scalars[0].value >= 65 && scalars[0].value <= 90) || (scalars[0].value >= 97 && scalars[0].value <= 122)
            if isLetter && scalars[1] == ":" && (scalars[2] == "\\" || scalars[2] == "/") {
                return true
            }
        }
        return false
    }
}

// MARK: - Pre-Allocation Image Header Inspector (DOC-02, ARCH-04)

public struct ImageHeaderInfo: Sendable, Hashable {
    public let format: ImageFormat
    public let width: Int
    public let height: Int
    /// Exact RGBA8 decoded size in bytes (`width * height * 4`).
    public let decodedRGBA8Bytes: UInt64

    public init(format: ImageFormat, width: Int, height: Int, decodedRGBA8Bytes: UInt64) {
        self.format = format
        self.width = width
        self.height = height
        self.decodedRGBA8Bytes = decodedRGBA8Bytes
    }
}

/// Inspects PNG IHDR, JPEG SOF, and Radiance HDR headers directly from raw bytes WITHOUT allocating a decoded bitmap.
public enum ImageHeaderInspector {
    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let hdrRadianceSignature: [UInt8] = Array("#?RADIANCE".utf8)
    private static let hdrRGBESignature: [UInt8] = Array("#?RGBE".utf8)

    /// Inspects raw encoded PNG, JPEG, or Radiance HDR bytes, enforcing axis and single-image decoded size limits before any bitmap allocation.
    public static func inspect(
        data: Data,
        expectedFormat: ImageFormat? = nil,
        memberName: String,
        limits: StorageLimits = .default
    ) throws -> ImageHeaderInfo {
        guard data.count >= 8 else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Image data too short (\(data.count) bytes).")
        }

        let detectedFormat: ImageFormat
        if isPNG(data) {
            detectedFormat = .png
        } else if isJPEG(data) {
            detectedFormat = .jpeg
        } else if isHDR(data) {
            detectedFormat = .hdr
        } else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Unrecognized image signature (expected PNG, JPEG, or Radiance HDR).")
        }

        if let expectedFormat, expectedFormat != detectedFormat {
            throw StorageError.invalidImageHeader(
                member: memberName,
                detail: "Image signature is \(detectedFormat.rawValue), but extension expected \(expectedFormat.rawValue)."
            )
        }

        let dims: (width: Int, height: Int)
        switch detectedFormat {
        case .png:
            dims = try parsePNGHeader(data: data, memberName: memberName)
        case .jpeg:
            dims = try parseJPEGHeader(data: data, memberName: memberName)
        case .hdr:
            dims = try parseHDRHeader(data: data, memberName: memberName)
        }

        guard dims.width > 0 && dims.height > 0 else {
            throw StorageError.invalidImageHeader(
                member: memberName,
                detail: "Image dimensions must be positive (got \(dims.width)x\(dims.height))."
            )
        }

        let maxAxis = max(dims.width, dims.height)
        if maxAxis > limits.maxTextureAxis {
            throw StorageError.limitExceeded(
                kind: "textureAxis",
                measured: UInt64(maxAxis),
                limit: UInt64(limits.maxTextureAxis),
                member: memberName
            )
        }

        // Overflow-safe decoded memory calculation:
        // RGBA8 = width * height * 4; Radiance HDR float-RGBA (RGBA32F) = width * height * 16.
        let bytesPerPixel: UInt64 = (detectedFormat == .hdr) ? 16 : 4
        let (pixelCount, overflow1) = UInt64(dims.width).multipliedReportingOverflow(by: UInt64(dims.height))
        guard !overflow1 else {
            throw StorageError.limitExceeded(
                kind: "decodedTextureBytes",
                measured: UInt64.max,
                limit: limits.maxDecodedTextureBytes,
                member: memberName
            )
        }
        let (decodedBytes, overflow2) = pixelCount.multipliedReportingOverflow(by: bytesPerPixel)
        guard !overflow2 else {
            throw StorageError.limitExceeded(
                kind: "decodedTextureBytes",
                measured: UInt64.max,
                limit: limits.maxDecodedTextureBytes,
                member: memberName
            )
        }

        if decodedBytes > limits.maxDecodedTextureBytes {
            throw StorageError.limitExceeded(
                kind: "decodedTextureBytes",
                measured: decodedBytes,
                limit: limits.maxDecodedTextureBytes,
                member: memberName
            )
        }

        return ImageHeaderInfo(
            format: detectedFormat,
            width: dims.width,
            height: dims.height,
            decodedRGBA8Bytes: decodedBytes
        )
    }

    public static func isPNG(_ data: Data) -> Bool {
        guard data.count >= 8 else { return false }
        return data.prefix(8).elementsEqual(pngSignature)
    }

    public static func isJPEG(_ data: Data) -> Bool {
        guard data.count >= 3 else { return false }
        return data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xD8 && data[data.startIndex + 2] == 0xFF
    }

    public static func isHDR(_ data: Data) -> Bool {
        if data.count >= hdrRadianceSignature.count && data.prefix(hdrRadianceSignature.count).elementsEqual(hdrRadianceSignature) {
            return true
        }
        if data.count >= hdrRGBESignature.count && data.prefix(hdrRGBESignature.count).elementsEqual(hdrRGBESignature) {
            return true
        }
        return false
    }

    private static func readUInt16BE(_ data: Data, offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return (UInt16(data[base]) << 8) | UInt16(data[base + 1])
    }

    private static func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return (UInt32(data[base]) << 24)
            | (UInt32(data[base + 1]) << 16)
            | (UInt32(data[base + 2]) << 8)
            | UInt32(data[base + 3])
    }

    private static func parsePNGHeader(data: Data, memberName: String) throws -> (width: Int, height: Int) {
        // 8 byte signature + 4 byte length + 4 byte "IHDR" + 13 byte IHDR payload + 4 byte CRC = 33 bytes minimum
        guard data.count >= 33 else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Truncated PNG header (\(data.count) bytes).")
        }
        let chunkLength = readUInt32BE(data, offset: 8)
        guard chunkLength == 13 else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Invalid PNG IHDR chunk length \(chunkLength) (expected 13).")
        }
        let b12 = data[data.startIndex + 12]
        let b13 = data[data.startIndex + 13]
        let b14 = data[data.startIndex + 14]
        let b15 = data[data.startIndex + 15]
        guard b12 == 0x49 && b13 == 0x48 && b14 == 0x44 && b15 == 0x52 else { // "IHDR"
            throw StorageError.invalidImageHeader(member: memberName, detail: "First PNG chunk is not IHDR.")
        }

        let widthU32 = readUInt32BE(data, offset: 16)
        let heightU32 = readUInt32BE(data, offset: 20)
        let bitDepth = data[data.startIndex + 24]
        let colorType = data[data.startIndex + 25]
        let compressionMethod = data[data.startIndex + 26]
        let filterMethod = data[data.startIndex + 27]
        let interlaceMethod = data[data.startIndex + 28]

        // Validate PNG IHDR fields per ISO/IEC 15948
        let validBitDepths: Set<UInt8> = [1, 2, 4, 8, 16]
        let validColorTypes: Set<UInt8> = [0, 2, 3, 4, 6]
        guard validBitDepths.contains(bitDepth),
              validColorTypes.contains(colorType),
              compressionMethod == 0,
              filterMethod == 0,
              interlaceMethod <= 1 else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Invalid PNG IHDR encoding parameters.")
        }

        // Check overflow into Int before converting
        guard widthU32 > 0, heightU32 > 0, widthU32 <= UInt32(Int32.max), heightU32 <= UInt32(Int32.max) else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "PNG dimensions out of range (\(widthU32)x\(heightU32)).")
        }

        return (Int(widthU32), Int(heightU32))
    }

    private static func parseJPEGHeader(data: Data, memberName: String) throws -> (width: Int, height: Int) {
        // Start after SOI (0xFF 0xD8)
        var offset = 2
        let count = data.count

        while offset < count {
            // Find marker prefix 0xFF
            guard data[data.startIndex + offset] == 0xFF else {
                throw StorageError.invalidImageHeader(member: memberName, detail: "Malformed JPEG marker stream at byte \(offset).")
            }
            // Skip fill 0xFF bytes
            while offset < count && data[data.startIndex + offset] == 0xFF {
                offset += 1
            }
            guard offset < count else {
                throw StorageError.invalidImageHeader(member: memberName, detail: "Truncated JPEG marker at end of stream.")
            }

            let marker = data[data.startIndex + offset]
            offset += 1

            // Standalone markers without length
            if marker == 0x00 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8) {
                continue
            }
            if marker == 0xD9 { // EOI before SOF
                throw StorageError.invalidImageHeader(member: memberName, detail: "JPEG ended before Start-Of-Frame marker.")
            }
            if marker == 0xDA { // SOS before SOF
                throw StorageError.invalidImageHeader(member: memberName, detail: "JPEG reached Start-Of-Scan before Start-Of-Frame.")
            }

            guard offset + 2 <= count else {
                throw StorageError.invalidImageHeader(member: memberName, detail: "Truncated JPEG segment length at byte \(offset).")
            }
            let segmentLength = Int(readUInt16BE(data, offset: offset))
            guard segmentLength >= 2 else {
                throw StorageError.invalidImageHeader(member: memberName, detail: "Invalid JPEG segment length \(segmentLength).")
            }
            let (segmentEnd, overflow) = offset.addingReportingOverflow(segmentLength)
            guard !overflow && segmentEnd <= count else {
                throw StorageError.invalidImageHeader(member: memberName, detail: "JPEG segment length \(segmentLength) exceeds file size \(count).")
            }

            // SOF markers: C0..C3, C5..C7, C9..CB, CD..CF (excluding DHT=C4, JPG=C8, DAC=CC)
            let isSOF = (marker >= 0xC0 && marker <= 0xCF) && marker != 0xC4 && marker != 0xC8 && marker != 0xCC
            if isSOF {
                // Segment layout: [2-byte length][1-byte precision][2-byte height][2-byte width][1-byte components]...
                guard segmentLength >= 8 else {
                    throw StorageError.invalidImageHeader(member: memberName, detail: "Truncated JPEG SOF segment.")
                }
                let precision = data[data.startIndex + offset + 2]
                let height = Int(readUInt16BE(data, offset: offset + 3))
                let width = Int(readUInt16BE(data, offset: offset + 5))
                let components = data[data.startIndex + offset + 7]
                guard precision >= 8 && precision <= 16 && components >= 1 && components <= 4 else {
                    throw StorageError.invalidImageHeader(member: memberName, detail: "Invalid JPEG SOF parameters.")
                }
                return (width, height)
            }

            offset = segmentEnd
        }

        throw StorageError.invalidImageHeader(member: memberName, detail: "JPEG Start-Of-Frame (SOF) marker not found.")
    }

    private static func parseHDRHeader(data: Data, memberName: String) throws -> (width: Int, height: Int) {
        let maxHeaderBytes = min(data.count, 65_536)
        let base = data.startIndex
        var offset = 0

        func readHeaderLine() -> String? {
            guard offset < maxHeaderBytes else { return nil }
            let lineStart = offset
            while offset < maxHeaderBytes && data[base + offset] != 0x0A {
                offset += 1
            }
            guard offset < maxHeaderBytes else { return nil }
            var lineEnd = offset
            if lineEnd > lineStart && data[base + lineEnd - 1] == 0x0D {
                lineEnd -= 1
            }
            offset += 1 // consume '\n'
            let slice = data[(base + lineStart)..<(base + lineEnd)]
            return String(decoding: slice, as: UTF8.self)
        }

        guard let magicLine = readHeaderLine(),
              magicLine.hasPrefix("#?RADIANCE") || magicLine.hasPrefix("#?RGBE") else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Missing Radiance HDR '#?RADIANCE' or '#?RGBE' magic header.")
        }

        var foundBlankLine = false
        while let line = readHeaderLine() {
            if line.isEmpty {
                foundBlankLine = true
                break
            }
            if line.hasPrefix("FORMAT=") {
                let fmt = line.dropFirst("FORMAT=".count).trimmingCharacters(in: .whitespaces).lowercased()
                guard fmt == "32-bit_rle_rgbe" || fmt == "32-bit_rle_xyze" else {
                    throw StorageError.invalidImageHeader(member: memberName, detail: "Unsupported Radiance HDR FORMAT '\(fmt)'.")
                }
            }
        }

        guard foundBlankLine else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Unterminated Radiance HDR header (missing blank separator line).")
        }

        guard let resolutionLine = readHeaderLine() else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Missing Radiance HDR resolution string.")
        }

        let tokens = resolutionLine.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard tokens.count == 4 else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Malformed Radiance HDR resolution string '\(resolutionLine)'.")
        }

        let axis1 = tokens[0]
        let axis2 = tokens[2]
        guard let v1 = Int(tokens[1]), let v2 = Int(tokens[3]) else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Non-integer dimensions in Radiance HDR resolution string '\(resolutionLine)'.")
        }

        let width: Int
        let height: Int
        if (axis1 == "-Y" || axis1 == "+Y") && (axis2 == "+X" || axis2 == "-X") {
            height = v1
            width = v2
        } else if (axis1 == "-X" || axis1 == "+X") && (axis2 == "+Y" || axis2 == "-Y") {
            width = v1
            height = v2
        } else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Invalid Radiance HDR resolution axes '\(axis1) ... \(axis2)'.")
        }

        guard width > 0, height > 0, width <= Int(Int32.max), height <= Int(Int32.max) else {
            throw StorageError.invalidImageHeader(member: memberName, detail: "Radiance HDR dimensions out of range (\(width)x\(height)).")
        }

        return (width, height)
    }
}
