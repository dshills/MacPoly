import Foundation
import CryptoKit
import simd
import PolyCore
import PolyEvaluation

// MARK: - Stable Loss Codes (IO-01 / IO-02 / AUTO-01)

public enum ExchangeLossCode: String, Sendable, Hashable, Codable, CaseIterable {
    case lighting
    case optics
    case materials
    case animation
    case hierarchy
}

public struct ExchangeLossItem: Sendable, Hashable, Codable {
    public let code: ExchangeLossCode
    public let message: String
    public let affectedEntities: [String]

    public init(
        code: ExchangeLossCode,
        message: String,
        affectedEntities: [String] = []
    ) {
        self.code = code
        self.message = message
        self.affectedEntities = affectedEntities
    }

    static let sampledForGLTF = "Actions, IK, constraints and pose correctives are sampled at the clip frame rate. glTF omits editable controls, custom properties and drivers outside TRS and morph channels."
    static let sampledForFBX = "IK, constraints, correctives and drivers are sampled. Their editable controls are omitted."
    /// The motion of IK, constraints and drivers written frame by frame, which is how a game engine plays it.
    public var isSampledMotion: Bool { code == .animation && [Self.sampledForGLTF, Self.sampledForFBX].contains(message) }
}

// MARK: - Conversion Report

/// A prefix substitution in the GLB copy. Descendants retain the rest of
/// their path. Components are separate because node names can contain '/'.
public struct GLBMotionPathChange: Sendable, Hashable, Codable {
    public let objectID: ObjectID
    public let originalPath: [String]
    public let exportedPath: [String]
}

public struct ExchangeConversionReport: Sendable, Hashable, Codable {
    public var motionPathChanges: [GLBMotionPathChange]?
    /// Names actually baked into the glTF animation list, in playback order.
    public var exportedClipNames: [String]?
    /// What sharing one material between plain colors saves. Only for GLB, glTF and FBX.
    public var materialJoin: MaterialJoinReport?
    /// What a person still does by hand in the game engine, in one sentence. Only for FBX files with pictures beside them.
    public var engineStep: String?
    /// Files written next to an FBX file, as paths seen from it.
    public var filesBeside: [String]?
    /// How many exported points follow more than four bones. Only for GLB, glTF and FBX, and nil without any.
    public var pointsWithMoreBones: Int?
    public var losses: [ExchangeLossItem]
    public var informationalNotes: [String]
    public var warnings: [DiagnosticItem]
    public var errors: [DiagnosticItem]
    public var requiredLossCodes: Set<ExchangeLossCode>
    public var isBlocked: Bool

    public init(
        losses: [ExchangeLossItem] = [],
        informationalNotes: [String] = [],
        warnings: [DiagnosticItem] = [],
        errors: [DiagnosticItem] = [],
        requiredLossCodes: Set<ExchangeLossCode>? = nil,
        isBlocked: Bool? = nil
    ) {
        self.losses = losses
        self.informationalNotes = informationalNotes
        self.warnings = warnings
        self.errors = errors
        self.requiredLossCodes = requiredLossCodes ?? Set(losses.map(\.code))
        self.isBlocked = isBlocked ?? errors.contains { $0.severity == .error }
    }
}

extension ExchangeConversionReport {
    /// Says what happens to points that follow more than four bones, by the names of their objects.
    mutating func noteBones(_ points: [String: Int], eight: Bool, format: String) {
        let count = points.values.reduce(0, +)
        guard count > 0 else { return }
        pointsWithMoreBones = count
        let names = points.keys.sorted(), shown = names.prefix(8).joined(separator: ", ") + (names.count > 8 ? " and \(names.count - 8) more" : "")
        let subject = count == 1 ? "1 point follows" : "\(count) points follow"
        if eight {
            informationalNotes.append("\(subject) more than four bones (\(shown)), and the \(format) file keeps up to eight. An engine that reads only four bends these points differently.")
        } else {
            warnings.append(.init(code: "SKIN_FOUR_BONES", severity: .warning,
                                  message: "\(subject) more than four bones (\(shown)). The \(format) file keeps the four strongest.",
                                  suggestedAction: "Choose eight bones for each point if your game engine reads them."))
        }
    }
}

// MARK: - Exchange Errors

public enum ExchangeError: Error, Sendable, Equatable, LocalizedError {
    case unapprovedLosses(Set<ExchangeLossCode>, ExchangeConversionReport)
    case blocked(ExchangeConversionReport)
    case invalidInput(String, line: Int? = nil)
    case unsupportedFeature(String)
    case ioFailure(String)

    public var errorDescription: String? {
        switch self {
        case .unapprovedLosses(let codes, _):
            let list = codes.map(\.rawValue).sorted().joined(separator: ", ")
            return "Export requires approval for loss codes: \(list)."
        case .blocked(let report):
            let first = report.errors.first?.message ?? "Blocking conversion error."
            return "Export blocked: \(first)"
        case .invalidInput(let message, let line):
            if let line {
                return "Invalid input at line \(line): \(message)"
            }
            return "Invalid input: \(message)"
        case .unsupportedFeature(let message):
            return "Unsupported feature: \(message)"
        case .ioFailure(let message):
            return "I/O failure: \(message)"
        }
    }

    /// The message for a person, without the kind of error in front.
    public static func plainText(_ error: any Error) -> String {
        switch error as? ExchangeError {
        case .invalidInput(let message, line: nil), .unsupportedFeature(let message), .ioFailure(let message): message
        default: error.localizedDescription
        }
    }
}

// MARK: - GLB Options

public struct GLBExportOptions: Sendable {
    /// Selected object IDs (exported with their subtrees and required ancestor empty nodes). `nil` exports the whole active scene.
    public var selectedObjectIDs: Set<ObjectID>?
    // Collection exports resolve membership themselves, independent of the object parent chain.
    var expandObjectSelection = true
    /// When `nil`, exports rest geometry plus named transform animation clips.
    /// When non-nil, freezes the scene pose at the chosen frame without exporting animation clips.
    public var currentPoseFrame: Int?
    /// Limit animated glTF to one clip, or select the clip for a frozen pose.
    /// When omitted, export all clips or freeze the active clip.
    public var clipID: ClipID?
    /// When `true` (default), viewport-hidden objects that are render-enabled are included with a warning diagnostic.
    /// When `false`, viewport-hidden objects are excluded.
    public var includeHiddenRenderEnabled: Bool
    /// Loss codes explicitly approved by the caller/user prior to writing.
    public var approvedLosses: Set<ExchangeLossCode>
    /// Optional shared `SceneEvaluator` to reuse cached modifier and display mesh evaluations.
    public var evaluator: SceneEvaluator?
    /// Opt in to extra rigid parents for compatible curves on readers that resample at 30 Hz.
    public var useMotionPivots: Bool
    /// Explicitly opt into lossy sequential Draco position and UV0 quantization (8...20 bits).
    public var dracoBits: Int?
    /// Spelling of detail levels and collision. Nil uses glTF extensions.
    public var gameAssets: GameAssetConvention?
    /// Put plain colors into one small picture, so that they share one material.
    public var joinsColors = false
    /// Give objects with light in their points a material that lamps in the engine do not change.
    public var unlit = false
    /// Write up to eight bones for each point. Otherwise the file keeps the four strongest, which every engine reads.
    public var eightBones = false

    public init(
        selectedObjectIDs: Set<ObjectID>? = nil,
        currentPoseFrame: Int? = nil,
        clipID: ClipID? = nil,
        includeHiddenRenderEnabled: Bool = true,
        approvedLosses: Set<ExchangeLossCode> = [],
        evaluator: SceneEvaluator? = nil,
        useMotionPivots: Bool = false,
        dracoBits: Int? = nil,
        gameAssets: GameAssetConvention? = nil
    ) {
        self.selectedObjectIDs = selectedObjectIDs
        self.currentPoseFrame = currentPoseFrame
        self.clipID = clipID
        self.includeHiddenRenderEnabled = includeHiddenRenderEnabled
        self.approvedLosses = approvedLosses
        self.evaluator = evaluator
        self.useMotionPivots = useMotionPivots
        self.dracoBits = dracoBits
        self.gameAssets = gameAssets
    }
}

public struct GLBImportOptions: Sendable, Hashable, Codable {
    /// glTF keeps time in seconds. Without a rate, the importer finds the one that the keys were made for.
    public var defaultFPS: Int?
    /// The rate of the scene that the file joins. It wins when the keys fit several rates.
    public var projectFPS: Int?
    public var allowPartialPreview: Bool
    public var allowSkinsAndMorphs: Bool

    public init(
        defaultFPS: Int? = nil,
        allowPartialPreview: Bool = false,
        allowSkinsAndMorphs: Bool = true,
        projectFPS: Int? = nil
    ) {
        self.projectFPS = projectFPS.map { min(max($0, TimeClock.minFPS), TimeClock.maxFPS) }
        self.defaultFPS = defaultFPS.map { min(max($0, TimeClock.minFPS), TimeClock.maxFPS) }
        self.allowPartialPreview = allowPartialPreview
        self.allowSkinsAndMorphs = allowSkinsAndMorphs
    }
}

// MARK: - OBJ Options

public struct OBJAxisProfile: Sendable, Hashable, Codable {
    public var sourceUnit: LengthUnit
    public var upAxis: Axis3D
    public var flipV: Bool

    public init(
        sourceUnit: LengthUnit = .meters,
        upAxis: Axis3D = .y,
        flipV: Bool = true
    ) {
        self.sourceUnit = sourceUnit
        self.upAxis = upAxis
        self.flipV = flipV
    }

    /// Converts a position from the OBJ source coordinate system & unit into MacPoly native space (meters, +Y up, right-handed).
    public func toNativePosition(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let s = sourceUnit.metersPerUnit
        switch upAxis {
        case .y:
            return p * s
        case .z:
            // Right-handed Z-up -> Y-up: (x, y, z) -> (x, z, -y), det = +1
            return SIMD3<Double>(p.x * s, p.z * s, -p.y * s)
        case .x:
            // Right-handed X-up -> Y-up: (x, y, z) -> (-y, x, z), det = +1
            return SIMD3<Double>(-p.y * s, p.x * s, p.z * s)
        }
    }

    /// Converts a direction/normal from OBJ source orientation into MacPoly native orientation (+Y up, right-handed).
    public func toNativeDirection(_ d: SIMD3<Double>) -> SIMD3<Double> {
        switch upAxis {
        case .y:
            return d
        case .z:
            return SIMD3<Double>(d.x, d.z, -d.y)
        case .x:
            return SIMD3<Double>(-d.y, d.x, d.z)
        }
    }

    /// Converts a position from MacPoly native space (meters, +Y up) into the OBJ profile's coordinate system & unit.
    public func fromNativePosition(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let invS = 1.0 / sourceUnit.metersPerUnit
        switch upAxis {
        case .y:
            return p * invS
        case .z:
            // Inverse of (x, z, -y) is (x, -z, y)
            return SIMD3<Double>(p.x * invS, -p.z * invS, p.y * invS)
        case .x:
            // Inverse of (-y, x, z) is (y, -x, z)
            return SIMD3<Double>(p.y * invS, -p.x * invS, p.z * invS)
        }
    }

    /// Converts a direction/normal from MacPoly native orientation into the OBJ profile's orientation.
    public func fromNativeDirection(_ d: SIMD3<Double>) -> SIMD3<Double> {
        switch upAxis {
        case .y:
            return d
        case .z:
            return SIMD3<Double>(d.x, -d.z, d.y)
        case .x:
            return SIMD3<Double>(d.y, -d.x, d.z)
        }
    }

    public func convertUV(_ uv: SIMD2<Double>) -> SIMD2<Double> {
        flipV ? SIMD2<Double>(uv.x, 1.0 - uv.y) : uv
    }
}

public struct OBJExportOptions: Sendable {
    public var currentPoseFrame: Int?
    public var clipID: ClipID?
    public var selectedObjectIDs: Set<ObjectID>?
    // Collection exports resolve membership themselves, independent of the object parent chain.
    public var expandObjectSelection = true
    public var approvedLosses: Set<ExchangeLossCode>
    public var axisProfile: OBJAxisProfile
    public var includeHiddenRenderEnabled: Bool
    public var evaluator: SceneEvaluator?

    public init(
        currentPoseFrame: Int? = nil, clipID: ClipID? = nil,
        selectedObjectIDs: Set<ObjectID>? = nil,
        approvedLosses: Set<ExchangeLossCode> = [],
        axisProfile: OBJAxisProfile = OBJAxisProfile(),
        includeHiddenRenderEnabled: Bool = true,
        evaluator: SceneEvaluator? = nil
    ) {
        self.currentPoseFrame = currentPoseFrame
        self.clipID = clipID
        self.selectedObjectIDs = selectedObjectIDs
        self.approvedLosses = approvedLosses
        self.axisProfile = axisProfile
        self.includeHiddenRenderEnabled = includeHiddenRenderEnabled
        self.evaluator = evaluator
    }
}

// MARK: - Import Result

public struct ExchangeImportResult: Sendable {
    public let snapshot: DocumentSnapshot
    public let bounds: BoundingBox3d
    public let report: ExchangeConversionReport
    public let isPartialPreview: Bool
    /// glTF and FBX node names before display-name allocation. Only changed names
    /// need an entry. Nil means the original names are unavailable.
    var authoredNames: [ObjectID: String]?
    /// A skinned mesh may have been detached from its authored parent.
    var authoredParents: [ObjectID: ObjectID] = [:]
    /// Parts of a USD scene that come in several versions.
    public let variants: [SceneVariant]

    public init(
        snapshot: DocumentSnapshot,
        bounds: BoundingBox3d,
        report: ExchangeConversionReport,
        isPartialPreview: Bool = false,
        variants: [SceneVariant] = []
    ) {
        self.snapshot = snapshot
        self.bounds = bounds
        self.report = report
        self.isPartialPreview = isPartialPreview
        self.variants = variants
    }
}

// MARK: - Internal Security Limits & Helpers (DOC-02 / ARCH-04)

internal enum ExchangeLimits {
    static let maxJSONBytes: Int = 64 * 1024 * 1024          // 64 MiB
    static let maxHierarchyDepth: Int = 256
    static let maxObjectCount: Int = 100_000
    static let maxTextureAxis: Int = 8_192
    static let maxDecodedTextureBytes: UInt64 = 1_073_741_824 // 1 GiB
    static let maxMeshTriangles: Int = 5_000_000
    static let maxJSONDepth: Int = 256
}

internal enum ExchangeImageValidator {
    struct HeaderInfo: Sendable, Equatable {
        let format: ImageFormat
        let width: Int
        let height: Int

        var decodedRGBABytes: UInt64 {
            UInt64(width) &* UInt64(height) &* 4
        }
    }

    static func validateImageHeader(
        data: Data,
        expectedFormat: ImageFormat? = nil
    ) throws -> HeaderInfo {
        guard !data.isEmpty else {
            throw ExchangeError.invalidInput("Image payload is empty.")
        }

        let info: HeaderInfo
        if data.count >= 8 && isPNGSignature(data) {
            info = try parsePNGHeader(data)
        } else if data.count >= 2 && data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xD8 {
            info = try parseJPEGHeader(data)
        } else {
            throw ExchangeError.invalidInput("Unsupported or corrupt image header (only PNG and JPEG are supported).")
        }

        if let expected = expectedFormat, expected != info.format {
            throw ExchangeError.invalidInput("Image MIME type mismatch: expected \(expected.mimeType), detected \(info.format.mimeType).")
        }

        guard info.width >= 1 && info.width <= ExchangeLimits.maxTextureAxis &&
              info.height >= 1 && info.height <= ExchangeLimits.maxTextureAxis else {
            throw ExchangeError.invalidInput(
                "Image dimensions \(info.width)x\(info.height) exceed allowed bounds (1...\(ExchangeLimits.maxTextureAxis) per axis)."
            )
        }
        return info
    }

    private static func isPNGSignature(_ data: Data) -> Bool {
        let sig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let base = data.startIndex
        for i in 0..<8 {
            if data[base + i] != sig[i] { return false }
        }
        return true
    }

    private static func parsePNGHeader(_ data: Data) throws -> HeaderInfo {
        // 8 signature + 4 length + 4 "IHDR" + 13 IHDR payload + 4 CRC = 33 bytes minimum
        guard data.count >= 24 else {
            throw ExchangeError.invalidInput("Truncated PNG header.")
        }
        let base = data.startIndex
        let chunkLen = readUInt32BE(data, at: base + 8)
        guard chunkLen == 13 else {
            throw ExchangeError.invalidInput("Invalid PNG IHDR chunk length (\(chunkLen)).")
        }
        guard data[base + 12] == 0x49, // 'I'
              data[base + 13] == 0x48, // 'H'
              data[base + 14] == 0x44, // 'D'
              data[base + 15] == 0x52  // 'R'
        else {
            throw ExchangeError.invalidInput("PNG missing leading IHDR chunk.")
        }
        let width = Int(readUInt32BE(data, at: base + 16))
        let height = Int(readUInt32BE(data, at: base + 20))
        return HeaderInfo(format: .png, width: width, height: height)
    }

    private static func parseJPEGHeader(_ data: Data) throws -> HeaderInfo {
        let base = data.startIndex
        let end = data.endIndex
        var idx = base + 2

        while idx < end {
            // Find marker prefix 0xFF
            while idx < end && data[idx] != 0xFF {
                idx += 1
            }
            // Skip fill 0xFF bytes
            while idx < end && data[idx] == 0xFF {
                idx += 1
            }
            guard idx < end else { break }
            let marker = data[idx]
            idx += 1

            // Standalone markers without length
            if marker == 0x00 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD9) {
                if marker == 0xD9 { break } // EOI
                continue
            }
            if marker == 0xDA { // SOS - image scan data starts; SOF must precede SOS
                break
            }

            guard idx + 2 <= end else {
                throw ExchangeError.invalidInput("Truncated JPEG marker segment.")
            }
            let segLen = Int(readUInt16BE(data, at: idx))
            guard segLen >= 2, idx + segLen <= end else {
                throw ExchangeError.invalidInput("Invalid JPEG segment length (\(segLen)).")
            }

            let isSOF: Bool = {
                switch marker {
                case 0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7,
                     0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF:
                    return true
                default:
                    return false
                }
            }()

            if isSOF {
                guard segLen >= 7 else {
                    throw ExchangeError.invalidInput("Truncated JPEG SOF frame header.")
                }
                let height = Int(readUInt16BE(data, at: idx + 3))
                let width = Int(readUInt16BE(data, at: idx + 5))
                return HeaderInfo(format: .jpeg, width: width, height: height)
            }

            idx += segLen
        }

        throw ExchangeError.invalidInput("JPEG image missing SOF dimension header.")
    }

    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
        (UInt32(data[offset + 1]) << 16) |
        (UInt32(data[offset + 2]) << 8) |
        UInt32(data[offset + 3])
    }
}

// MARK: - Strict RFC 8259 JSON Duplicate-Key & UTF-8 Validator

internal enum StrictJSONValidator {
    static func validate(_ data: Data) throws {
        guard data.count <= ExchangeLimits.maxJSONBytes else {
            throw ExchangeError.invalidInput("JSON payload (\(data.count) bytes) exceeds 64 MiB limit.")
        }
        guard let str = String(data: data, encoding: .utf8) else {
            throw ExchangeError.invalidInput("JSON chunk is not valid UTF-8.")
        }
        var parser = Parser(bytes: Array(str.utf8))
        try parser.parseRoot()
    }

    private struct Parser {
        let bytes: [UInt8]
        var pos: Int = 0
        var depth: Int = 0

        mutating func parseRoot() throws {
            skipWhitespace()
            try parseValue()
            skipWhitespace()
            if pos != bytes.count {
                throw ExchangeError.invalidInput("Unexpected trailing content in JSON chunk at byte \(pos).")
            }
        }

        mutating func skipWhitespace() {
            while pos < bytes.count {
                let b = bytes[pos]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                    pos += 1
                } else {
                    break
                }
            }
        }

        mutating func parseValue() throws {
            skipWhitespace()
            guard pos < bytes.count else {
                throw ExchangeError.invalidInput("Unexpected end of JSON input.")
            }
            switch bytes[pos] {
            case 0x7B: // '{'
                try parseObject()
            case 0x5B: // '['
                try parseArray()
            case 0x22: // '"'
                _ = try parseString()
            case 0x74: // 't'
                try expectLiteral([0x74, 0x72, 0x75, 0x65]) // true
            case 0x66: // 'f'
                try expectLiteral([0x66, 0x61, 0x6C, 0x73, 0x65]) // false
            case 0x6E: // 'n'
                try expectLiteral([0x6E, 0x75, 0x6C, 0x6C]) // null
            case 0x2D, 0x30...0x39:
                try parseNumber()
            default:
                throw ExchangeError.invalidInput("Unexpected JSON token at byte \(pos).")
            }
        }

        mutating func parseObject() throws {
            depth += 1
            guard depth <= ExchangeLimits.maxJSONDepth else {
                throw ExchangeError.invalidInput("JSON nesting depth exceeds maximum (\(ExchangeLimits.maxJSONDepth)).")
            }
            defer { depth -= 1 }

            pos += 1 // '{'
            skipWhitespace()
            if pos < bytes.count && bytes[pos] == 0x7D { // '}'
                pos += 1
                return
            }

            var seenKeys = Set<String>()
            while true {
                skipWhitespace()
                guard pos < bytes.count && bytes[pos] == 0x22 else {
                    throw ExchangeError.invalidInput("Expected JSON object key string at byte \(pos).")
                }
                let key = try parseString()
                if !seenKeys.insert(key).inserted {
                    throw ExchangeError.invalidInput("Duplicate JSON key '\(key)' detected.")
                }
                skipWhitespace()
                guard pos < bytes.count && bytes[pos] == 0x3A else { // ':'
                    throw ExchangeError.invalidInput("Expected ':' after JSON key '\(key)' at byte \(pos).")
                }
                pos += 1
                try parseValue()
                skipWhitespace()
                guard pos < bytes.count else {
                    throw ExchangeError.invalidInput("Unterminated JSON object.")
                }
                if bytes[pos] == 0x2C { // ','
                    pos += 1
                    continue
                } else if bytes[pos] == 0x7D { // '}'
                    pos += 1
                    return
                } else {
                    throw ExchangeError.invalidInput("Expected ',' or '}' in JSON object at byte \(pos).")
                }
            }
        }

        mutating func parseArray() throws {
            depth += 1
            guard depth <= ExchangeLimits.maxJSONDepth else {
                throw ExchangeError.invalidInput("JSON nesting depth exceeds maximum (\(ExchangeLimits.maxJSONDepth)).")
            }
            defer { depth -= 1 }

            pos += 1 // '['
            skipWhitespace()
            if pos < bytes.count && bytes[pos] == 0x5D { // ']'
                pos += 1
                return
            }

            while true {
                try parseValue()
                skipWhitespace()
                guard pos < bytes.count else {
                    throw ExchangeError.invalidInput("Unterminated JSON array.")
                }
                if bytes[pos] == 0x2C { // ','
                    pos += 1
                    continue
                } else if bytes[pos] == 0x5D { // ']'
                    pos += 1
                    return
                } else {
                    throw ExchangeError.invalidInput("Expected ',' or ']' in JSON array at byte \(pos).")
                }
            }
        }

        mutating func parseString() throws -> String {
            pos += 1 // opening '"'
            var output: [UInt8] = []
            while pos < bytes.count {
                let b = bytes[pos]
                if b == 0x22 { // closing '"'
                    pos += 1
                    return String(decoding: output, as: UTF8.self)
                }
                if b < 0x20 {
                    throw ExchangeError.invalidInput("Unescaped control character in JSON string at byte \(pos).")
                }
                if b == 0x5C { // '\'
                    pos += 1
                    guard pos < bytes.count else {
                        throw ExchangeError.invalidInput("Unterminated escape sequence in JSON string.")
                    }
                    let esc = bytes[pos]
                    pos += 1
                    switch esc {
                    case 0x22: output.append(0x22) // "
                    case 0x5C: output.append(0x5C) // \
                    case 0x2F: output.append(0x2F) // /
                    case 0x62: output.append(0x08) // b
                    case 0x66: output.append(0x0C) // f
                    case 0x6E: output.append(0x0A) // n
                    case 0x72: output.append(0x0D) // r
                    case 0x74: output.append(0x09) // t
                    case 0x75: // uXXXX
                        let codeUnit = try parseHex4()
                        if (0xD800...0xDBFF).contains(codeUnit) {
                            guard pos + 2 <= bytes.count, bytes[pos] == 0x5C, bytes[pos + 1] == 0x75 else {
                                throw ExchangeError.invalidInput("Unpaired UTF-16 high surrogate in JSON string.")
                            }
                            pos += 2
                            let low = try parseHex4()
                            guard (0xDC00...0xDFFF).contains(low) else {
                                throw ExchangeError.invalidInput("Invalid UTF-16 low surrogate in JSON string.")
                            }
                            let scalarVal = 0x10000 + ((UInt32(codeUnit - 0xD800) << 10) | UInt32(low - 0xDC00))
                            guard let scalar = UnicodeScalar(scalarVal) else {
                                throw ExchangeError.invalidInput("Invalid Unicode scalar in JSON string.")
                            }
                            output.append(contentsOf: String(scalar).utf8)
                        } else if (0xDC00...0xDFFF).contains(codeUnit) {
                            throw ExchangeError.invalidInput("Unexpected UTF-16 low surrogate in JSON string.")
                        } else if let scalar = UnicodeScalar(UInt32(codeUnit)) {
                            output.append(contentsOf: String(scalar).utf8)
                        } else {
                            throw ExchangeError.invalidInput("Invalid Unicode escape in JSON string.")
                        }
                    default:
                        throw ExchangeError.invalidInput("Invalid JSON escape sequence at byte \(pos - 1).")
                    }
                } else {
                    output.append(b)
                    pos += 1
                }
            }
            throw ExchangeError.invalidInput("Unterminated JSON string.")
        }

        mutating func parseHex4() throws -> UInt16 {
            guard pos + 4 <= bytes.count else {
                throw ExchangeError.invalidInput("Truncated \\uXXXX escape in JSON string.")
            }
            var value: UInt16 = 0
            for _ in 0..<4 {
                let b = bytes[pos]
                pos += 1
                let digit: UInt16
                if b >= 0x30 && b <= 0x39 {
                    digit = UInt16(b - 0x30)
                } else if b >= 0x41 && b <= 0x46 {
                    digit = UInt16(b - 0x41 + 10)
                } else if b >= 0x61 && b <= 0x66 {
                    digit = UInt16(b - 0x61 + 10)
                } else {
                    throw ExchangeError.invalidInput("Invalid hex digit in \\uXXXX escape.")
                }
                value = (value << 4) | digit
            }
            return value
        }

        mutating func parseNumber() throws {
            if pos < bytes.count && bytes[pos] == 0x2D { pos += 1 }
            guard pos < bytes.count else {
                throw ExchangeError.invalidInput("Incomplete JSON number.")
            }
            if bytes[pos] == 0x30 {
                pos += 1
            } else if bytes[pos] >= 0x31 && bytes[pos] <= 0x39 {
                pos += 1
                while pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
                    pos += 1
                }
            } else {
                throw ExchangeError.invalidInput("Invalid JSON number at byte \(pos).")
            }

            if pos < bytes.count && bytes[pos] == 0x2E { // '.'
                pos += 1
                guard pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 else {
                    throw ExchangeError.invalidInput("Missing fraction digits in JSON number at byte \(pos).")
                }
                while pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
                    pos += 1
                }
            }

            if pos < bytes.count && (bytes[pos] == 0x65 || bytes[pos] == 0x45) { // 'e'/'E'
                pos += 1
                if pos < bytes.count && (bytes[pos] == 0x2B || bytes[pos] == 0x2D) {
                    pos += 1
                }
                guard pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 else {
                    throw ExchangeError.invalidInput("Missing exponent digits in JSON number at byte \(pos).")
                }
                while pos < bytes.count && bytes[pos] >= 0x30 && bytes[pos] <= 0x39 {
                    pos += 1
                }
            }
        }

        mutating func expectLiteral(_ expected: [UInt8]) throws {
            guard pos + expected.count <= bytes.count else {
                throw ExchangeError.invalidInput("Unexpected end of JSON literal.")
            }
            for i in 0..<expected.count {
                if bytes[pos + i] != expected[i] {
                    throw ExchangeError.invalidInput("Invalid JSON literal at byte \(pos).")
                }
            }
            pos += expected.count
        }
    }
}

// MARK: - Unique Name Helper

internal struct UniqueNameAllocator {
    private var usedNames: Set<String>

    /// Reserved names are never given out.
    init(reserving names: Set<String> = []) { usedNames = names }

    mutating func allocate(_ preferred: String, fallback: String) -> String {
        let trimmed = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? fallback : trimmed
        if usedNames.insert(base).inserted {
            return base
        }
        var suffix = 1
        while true {
            let candidate = String(format: "%@.%03d", base, suffix)
            if usedNames.insert(candidate).inserted {
                return candidate
            }
            suffix += 1
        }
    }
}

extension ExchangeImportResult {
    /// Prepare one independent copy including shared meshes, rigs, actions and
    /// referenced materials. The reducer checks the original destination again
    /// at publication, so an edit made while loading cannot be overwritten.
    public func appendCommand(to destination: DocumentSnapshot) throws -> DocumentCommand {
        try Task.checkCancellation()
        guard !report.isBlocked, !isPartialPreview, !snapshot.isReadOnly else {
            throw ExchangeError.unsupportedFeature("Partial imports can only open in a separate read-only document.")
        }
        let plan = try LibraryService.prepare(.append, source: snapshot, path: snapshot.name,
                                              destination: destination, isFile: true)
        try Task.checkCancellation()
        let command = try plan.command()
        try Task.checkCancellation()
        return .batch(commands: [command], label: "Import " + snapshot.name)
    }
}
