import CryptoKit
import Darwin
import Foundation
import os
import PolyStorage
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyMetal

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
        return hash.finalize().hexText
    }

    static func identity(_ strings: [String]) throws -> String {
        SHA256.hash(data: try encode(strings)).hexText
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

// MARK: - Multi-format asset publication

/// Every output comes from the same committed document. Do not publish until
/// all conversions, readback checks and the manifest have succeeded.
public enum AssetDelivery {
    public struct Review: Sendable {
        public let glb, usdz, obj: ExchangeConversionReport

        public init(snapshot: DocumentSnapshot) throws {
            try Task.checkCancellation()
            glb = GLBExporter.preflightGLBExport(snapshot: snapshot)
            try Task.checkCancellation()
            usdz = USDExporter.preflightUSDExport(snapshot: snapshot)
            try Task.checkCancellation()
            obj = OBJExchange.preflightOBJExport(snapshot: snapshot)
        }
    }

    public enum Step: String, Sendable {
        case document = "Saving editable project"
        case glb = "Exporting GLB"
        case usdz = "Exporting USDZ"
        case obj = "Exporting OBJ"
        case beauty = "Rendering preview"
        case verify = "Verifying files"
        case publish = "Publishing package"
    }

    /// Approval is limited to the reviewed loss codes. Each exporter still
    /// performs its own blocking and loss checks before writing anything.
    public static func publish(snapshot: DocumentSnapshot, approved: Review, in parent: URL,
                               showcaseSamples: Int? = nil,
                               progress: (Step) throws -> Void = { _ in }) throws -> URL {
        let showcase = showcaseSamples != nil
        let name = snapshot.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = name.isEmpty ? (showcase ? "MacPolyShowcase" : "MacPolyAsset") : name
        guard parent.isFileURL, stem != ".", stem != "..", !stem.hasPrefix("."),
              stem.utf8.count <= 220, stem.rangeOfCharacter(from: .controlCharacters) == nil,
              !stem.contains("/"), !stem.contains("\\") else {
            throw DeliveryError("Choose a project name suitable for a single file or folder.")
        }
        let final = parent.appendingPathComponent(stem + (showcase ? "_ShowcaseBundle" : "_Delivery"), isDirectory: true)
        if try DeliveryFiles.directory(final) { throw RenderJobError.targetCollision(final) }
        let stage = parent.appendingPathComponent(".macpoly-\(UUID().uuidString)", isDirectory: true)
        let fm = FileManager.default
        try Task.checkCancellation()
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var published = false
        defer { if !published { try? fm.removeItem(at: stage) } }
        func advance(_ step: Step) throws {
            try Task.checkCancellation()
            try progress(step)
            try Task.checkCancellation()
        }
        let evaluator = SceneEvaluator()
        var manifest: [String: Any] = showcase ? ["bundleName": stem] :
            ["schema": "com.macpoly.delivery-manifest/1.0", "assetName": stem]
        var expected: [URL: String] = [:]
        func write(_ bytes: Data, _ file: String, _ key: String) throws {
            try Task.checkCancellation()
            guard !bytes.isEmpty else { throw DeliveryError("Empty export for \(file).") }
            let url = stage.appendingPathComponent(file)
            try bytes.write(to: url, options: .withoutOverwriting)
            let digest = SHA256.hash(data: bytes).hexText
            expected[url] = digest
            manifest[key + "SHA256"] = digest
            manifest[key] = file
        }
        let project = stage.appendingPathComponent(stem + ".macpoly", isDirectory: true)
        if showcase {
            try advance(.document)
            _ = try PackageWriter().write(snapshot: snapshot, to: project)
            manifest["macpoly"] = project.lastPathComponent
        }
        // Pre-warm the shared SceneEvaluator once, then run independent GLB/USDZ/OBJ exports concurrently.
        _ = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, aspectRatio: 16.0 / 9.0)
        try advance(.glb)
        let exportResults = OSAllocatedUnfairLock(initialState: [Result<Data, any Error>?](repeating: nil, count: 3))
        DispatchQueue.concurrentPerform(iterations: 3) { idx in
            let res: Result<Data, any Error>
            switch idx {
            case 0:
                res = Result {
                    try GLBExporter.exportGLB(snapshot: snapshot, options: .init(
                        approvedLosses: approved.glb.requiredLossCodes, evaluator: evaluator)).data
                }
            case 1:
                res = Result {
                    try USDExporter.exportUSDZ(snapshot: snapshot, options: .init(
                        includeAnimation: true, approvedLosses: approved.usdz.requiredLossCodes, evaluator: evaluator)).0
                }
            default:
                res = Result {
                    try OBJExchange.exportOBJ(snapshot: snapshot, options: .init(
                        approvedLosses: approved.obj.requiredLossCodes, evaluator: evaluator)).data
                }
            }
            exportResults.withLock { $0[idx] = res }
        }
        let finishedExports = exportResults.withLock { $0 }
        try write(try finishedExports[0]!.get(), stem + ".glb", "glb")
        try advance(.usdz)
        try write(try finishedExports[1]!.get(), stem + ".usdz", "usdz")
        try advance(.obj)
        try write(try finishedExports[2]!.get(), stem + ".obj", "obj")
        if let spp = showcaseSamples {
            try advance(.beauty)
            let width = 1200, height = 750
            let packet = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full,
                                            aspectRatio: Double(width) / Double(height))
            guard !packet.hasBlockingErrors else { throw DeliveryError("Cannot evaluate the showcase camera.") }
            let output = try MetalPathTracer().renderFrame(packet: packet, width: width, height: height,
                settings: .init(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true),
                isCancelled: { Task.isCancelled })
            try write(output.pngData, stem + "_Beauty.png", "beautyPNG")
            manifest["width"] = width
            manifest["height"] = height
            manifest["spp"] = spp
            manifest["renderTimeMs"] = output.renderTimeMilliseconds
        }
        try advance(.verify)
        for (url, digest) in expected {
            try Task.checkCancellation()
            guard try DeliveryFiles.digest(url) == digest else {
                throw DeliveryError("Readback failed for \(url.lastPathComponent).")
            }
        }
        if showcase {
            let loaded = try PackageReader().read(at: project)
            guard !loaded.requiresRepair, loaded.snapshot.semanticHash() == snapshot.semanticHash() else {
                throw DeliveryError("The staged project did not reopen unchanged.")
            }
        }
        let manifestURL = stage.appendingPathComponent(showcase ? "bundle-manifest.json" : stem + "-delivery.json")
        let json = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: manifestURL, options: .withoutOverwriting)
        guard try Data(contentsOf: manifestURL) == json else { throw DeliveryError("Manifest readback failed.") }
        try advance(.publish)
        guard renamex_np(stage.path, final.path, UInt32(RENAME_EXCL)) == 0 else {
            if errno == EEXIST { throw RenderJobError.targetCollision(final) }
            throw DeliveryError("Cannot publish \(final.lastPathComponent). \(String(cString: strerror(errno)))")
        }
        published = true
        return final
    }
}
