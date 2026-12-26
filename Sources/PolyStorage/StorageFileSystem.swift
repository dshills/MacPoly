import Foundation
import Darwin
import PolyCore

// MARK: - File Metadata & Identity

public struct FileAttributes: Sendable, Hashable {
    public let size: UInt64
    public let isDirectory: Bool
    public let isSymlink: Bool
    public let modificationDate: Date

    public init(size: UInt64, isDirectory: Bool, isSymlink: Bool, modificationDate: Date) {
        self.size = size
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
        self.modificationDate = modificationDate
    }
}

/// Snapshot of POSIX file identity (device + inode + mtime + size) for external-writer detection (`DOC-03`).
public struct FileIdentity: Sendable, Hashable, Codable {
    public let deviceID: UInt64
    public let inode: UInt64
    public let modificationSeconds: Int64
    public let modificationNanoseconds: Int64
    public let size: UInt64

    public init(
        deviceID: UInt64,
        inode: UInt64,
        modificationSeconds: Int64,
        modificationNanoseconds: Int64,
        size: UInt64
    ) {
        self.deviceID = deviceID
        self.inode = inode
        self.modificationSeconds = modificationSeconds
        self.modificationNanoseconds = modificationNanoseconds
        self.size = size
    }
}

// MARK: - StorageFileSystem Protocol

public protocol StorageFileSystem: Sendable {
    func readData(at url: URL) throws -> Data
    func writeData(_ data: Data, to url: URL) throws
    func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws
    func removeItem(at url: URL) throws
    func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws
    func publishNewPackage(at destinationURL: URL, from stagingURL: URL) throws
    func itemExists(at url: URL) -> Bool
    func attributes(at url: URL) throws -> FileAttributes
    func fileIdentity(at url: URL) throws -> FileIdentity
    func fsync(at url: URL) throws
    func fsyncBarrier(at url: URL) throws
    func isSymlink(at url: URL) throws -> Bool
    func contentsOfDirectory(at url: URL) throws -> [URL]
    func availableSpaceBytes(at url: URL) throws -> UInt64
}

// MARK: - LocalFileSystem

/// Custom stores must opt in to a non-overwriting atomic publish before they can migrate copies.
public extension StorageFileSystem {
    func publishNewPackage(at destinationURL: URL, from stagingURL: URL) throws {
        throw StorageError.ioError(operation: "publishNewPackage", path: destinationURL.path,
                                   underlying: "File system does not support exclusive publication.")
    }

    func fsyncBarrier(at url: URL) throws {
        try fsync(at: url)
    }
}

/// Production POSIX + Foundation filesystem implementation with `lstat`, `F_FULLFSYNC`, and atomic replacement.
public final class LocalFileSystem: StorageFileSystem {
    public init() {}

    public func readData(at url: URL) throws -> Data {
        do {
            return try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch let error as NSError {
            throw mapFoundationError(error, operation: "read", url: url)
        }
    }

    public func writeData(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: [])
        } catch let error as NSError {
            throw mapFoundationError(error, operation: "write", url: url)
        }
    }

    public func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws {
        do {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: withIntermediateDirectories,
                attributes: nil
            )
        } catch let error as NSError {
            throw mapFoundationError(error, operation: "createDirectory", url: url)
        }
    }

    public func removeItem(at url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
                return
            }
            throw mapFoundationError(error, operation: "removeItem", url: url)
        }
    }

    public func publishNewPackage(at destinationURL: URL, from stagingURL: URL) throws {
        guard renamex_np(stagingURL.path, destinationURL.path, UInt32(RENAME_EXCL)) == 0 else {
            let code = errno
            if code == ENOSPC { throw StorageError.diskFull(requiredBytes: 0, availableBytes: 0) }
            throw StorageError.ioError(operation: "publishNewPackage", path: destinationURL.path,
                                       underlying: String(cString: strerror(code)))
        }
    }

    public func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            do {
                _ = try fm.replaceItemAt(
                    destinationURL,
                    withItemAt: sourceURL,
                    backupItemName: nil,
                    options: [.usingNewMetadataOnly]
                )
            } catch let error as NSError {
                throw mapFoundationError(error, operation: "replaceItem", url: destinationURL)
            }
        } else {
            // Atomic POSIX rename when destination does not yet exist
            let rc = Darwin.rename(sourceURL.path, destinationURL.path)
            if rc != 0 {
                let errCode = errno
                if errCode == EACCES || errCode == EPERM {
                    throw StorageError.permissionDenied(path: destinationURL.path)
                }
                if errCode == ENOSPC {
                    throw StorageError.diskFull(requiredBytes: 0, availableBytes: 0)
                }
                throw StorageError.ioError(
                    operation: "rename",
                    path: destinationURL.path,
                    underlying: String(cString: strerror(errCode))
                )
            }
        }
    }

    public func itemExists(at url: URL) -> Bool {
        var st = stat()
        return Darwin.lstat(url.path, &st) == 0
    }

    public func attributes(at url: URL) throws -> FileAttributes {
        let st = try performLstat(at: url)
        let mode = st.st_mode & S_IFMT
        let isSym = (mode == S_IFLNK)
        let isDir = (mode == S_IFDIR)
        let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        return FileAttributes(
            size: UInt64(max(0, st.st_size)),
            isDirectory: isDir,
            isSymlink: isSym,
            modificationDate: Date(timeIntervalSince1970: mtime)
        )
    }

    public func fileIdentity(at url: URL) throws -> FileIdentity {
        let st = try performLstat(at: url)
        return FileIdentity(
            deviceID: UInt64(bitPattern: Int64(st.st_dev)),
            inode: UInt64(st.st_ino),
            modificationSeconds: Int64(st.st_mtimespec.tv_sec),
            modificationNanoseconds: Int64(st.st_mtimespec.tv_nsec),
            size: UInt64(max(0, st.st_size))
        )
    }

    public func fsync(at url: URL) throws {
        let fd = Darwin.open(url.path, O_RDONLY)
        if fd < 0 {
            let errCode = errno
            if errCode == ENOENT {
                throw StorageError.fileNotFound(path: url.path)
            }
            if errCode == EACCES || errCode == EPERM {
                throw StorageError.permissionDenied(path: url.path)
            }
            throw StorageError.ioError(
                operation: "fsync(open)",
                path: url.path,
                underlying: String(cString: strerror(errCode))
            )
        }
        defer { Darwin.close(fd) }

        // Prefer macOS F_FULLFSYNC to flush drive write caches, falling back to POSIX fsync when unsupported (e.g. virtual FS).
        if Darwin.fcntl(fd, F_FULLFSYNC) != 0 {
            let fcntlErr = errno
            if fcntlErr == ENOTSUP || fcntlErr == EINVAL || fcntlErr == ENOTTY {
                if Darwin.fsync(fd) != 0 {
                    let syncErr = errno
                    throw StorageError.ioError(
                        operation: "fsync",
                        path: url.path,
                        underlying: String(cString: strerror(syncErr))
                    )
                }
            } else {
                throw StorageError.ioError(
                    operation: "F_FULLFSYNC",
                    path: url.path,
                    underlying: String(cString: strerror(fcntlErr))
                )
            }
        }
    }

    /// Orders staged writes to APFS without forcing a full NVMe cache flush per member;
    /// callers follow with `fsync` (`F_FULLFSYNC`) on the manifest and staging directory before atomic publish.
    public func fsyncBarrier(at url: URL) throws {
        let fd = Darwin.open(url.path, O_RDONLY)
        if fd < 0 {
            let errCode = errno
            if errCode == ENOENT { throw StorageError.fileNotFound(path: url.path) }
            if errCode == EACCES || errCode == EPERM { throw StorageError.permissionDenied(path: url.path) }
            throw StorageError.ioError(operation: "fsyncBarrier(open)", path: url.path, underlying: String(cString: strerror(errCode)))
        }
        defer { Darwin.close(fd) }
        if Darwin.fcntl(fd, F_BARRIERFSYNC) != 0 {
            let fcntlErr = errno
            if fcntlErr == ENOTSUP || fcntlErr == EINVAL || fcntlErr == ENOTTY {
                if Darwin.fsync(fd) != 0 {
                    let syncErr = errno
                    throw StorageError.ioError(operation: "fsync", path: url.path, underlying: String(cString: strerror(syncErr)))
                }
            } else {
                throw StorageError.ioError(operation: "F_BARRIERFSYNC", path: url.path, underlying: String(cString: strerror(fcntlErr)))
            }
        }
    }

    public func isSymlink(at url: URL) throws -> Bool {
        let st = try performLstat(at: url)
        return (st.st_mode & S_IFMT) == S_IFLNK
    }

    public func contentsOfDirectory(at url: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: nil,
                options: []
            ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch let error as NSError {
            throw mapFoundationError(error, operation: "contentsOfDirectory", url: url)
        }
    }

    public func availableSpaceBytes(at url: URL) throws -> UInt64 {
        // Walk up to an existing ancestor directory so capacity queries work for not-yet-created targets.
        var probe = url
        while !itemExists(at: probe) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        if let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
                return UInt64(important)
            }
            if let cap = values.volumeAvailableCapacity, cap > 0 {
                return UInt64(cap)
            }
        }
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: probe.path),
           let freeNumber = attrs[.systemFreeSize] as? NSNumber,
           freeNumber.int64Value >= 0 {
            return freeNumber.uint64Value
        }
        throw StorageError.ioError(operation: "availableSpaceBytes", path: url.path, underlying: "Unable to query volume capacity")
    }

    private func performLstat(at url: URL) throws -> stat {
        var st = stat()
        guard Darwin.lstat(url.path, &st) == 0 else {
            let errCode = errno
            if errCode == ENOENT {
                throw StorageError.fileNotFound(path: url.path)
            }
            if errCode == EACCES || errCode == EPERM {
                throw StorageError.permissionDenied(path: url.path)
            }
            throw StorageError.ioError(
                operation: "lstat",
                path: url.path,
                underlying: String(cString: strerror(errCode))
            )
        }
        return st
    }

    private func mapFoundationError(_ error: NSError, operation: String, url: URL) -> StorageError {
        FileFault.record(operation, path: url.path, error: error)
        if error.domain == NSCocoaErrorDomain {
            switch error.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return .fileNotFound(path: url.path)
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
                return .permissionDenied(path: url.path)
            case NSFileWriteOutOfSpaceError:
                return .diskFull(requiredBytes: 0, availableBytes: 0)
            default:
                break
            }
        }
        if error.domain == NSPOSIXErrorDomain {
            switch Int32(error.code) {
            case ENOENT:
                return .fileNotFound(path: url.path)
            case EACCES, EPERM:
                return .permissionDenied(path: url.path)
            case ENOSPC:
                return .diskFull(requiredBytes: 0, availableBytes: 0)
            default:
                break
            }
        }
        return .ioError(operation: operation, path: url.path, underlying: error.localizedDescription)
    }
}

// MARK: - Fault Injection for T03 & T19

public enum StorageFault: Sendable, Equatable {
    case failBeforeStaging
    case failMidMember(pathSubstring: String)
    case failBeforeReplacement
    case failAfterReplacement
    case diskFull
    case diskFullOnWrite(pathSubstring: String)
    case diskFullOnSync(pathSubstring: String)
    case diskFullOnPublish
    case permissionDenied
    case simulateExternalWriter(bumpGeneration: UInt64)
    case truncateRead(pathSubstring: String, maxBytes: Int)
    case delayWrite(milliseconds: Int)
}

/// Deterministic fault-injecting filesystem wrapper for testing durable writes, external conflicts, and crash recovery (`T03`, `T19`).
public final class FaultInjectingFileSystem: StorageFileSystem, @unchecked Sendable {
    private let base: any StorageFileSystem
    private let lock = NSLock()
    private var activeFaults: [StorageFault] = []
    private var observedTargetPackages: [String: URL] = [:]
    private var triggeredFaults: [StorageFault] = []

    public init(base: any StorageFileSystem = LocalFileSystem(), faults: [StorageFault] = []) {
        self.base = base
        self.activeFaults = faults
    }

    public func setFaults(_ faults: [StorageFault]) {
        lock.lock()
        defer { lock.unlock() }
        activeFaults = faults
    }

    public func addFault(_ fault: StorageFault) {
        lock.lock()
        defer { lock.unlock() }
        activeFaults.append(fault)
    }

    public func clearFaults() {
        lock.lock()
        defer { lock.unlock() }
        activeFaults.removeAll()
    }

    public var recordedTriggeredFaults: [StorageFault] {
        lock.lock()
        defer { lock.unlock() }
        return triggeredFaults
    }

    /// Registers a target package URL so `.simulateExternalWriter` can bump its generation right before replacement.
    public func registerTargetPackage(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        observedTargetPackages[url.deletingLastPathComponent().path] = url
    }

    private func currentFaults() -> [StorageFault] {
        lock.lock()
        defer { lock.unlock() }
        return activeFaults
    }

    private func recordTrigger(_ fault: StorageFault, consumeOneShot: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        triggeredFaults.append(fault)
        if consumeOneShot, let idx = activeFaults.firstIndex(of: fault) {
            activeFaults.remove(at: idx)
        }
    }

    public func readData(at url: URL) throws -> Data {
        // Track non-staging manifest reads so `.simulateExternalWriter` knows which target package is being saved.
        if url.lastPathComponent == "manifest.json" && !url.path.contains(".macpoly-staging-") {
            let pkgURL = url.deletingLastPathComponent()
            lock.lock()
            observedTargetPackages[pkgURL.deletingLastPathComponent().path] = pkgURL
            lock.unlock()
        }

        let data = try base.readData(at: url)
        for fault in currentFaults() {
            if case .truncateRead(let sub, let maxBytes) = fault, url.path.contains(sub) {
                recordTrigger(fault)
                return Data(data.prefix(max(0, maxBytes)))
            }
        }
        return data
    }

    public func writeData(_ data: Data, to url: URL) throws {
        for fault in currentFaults() {
            switch fault {
            case .permissionDenied:
                recordTrigger(fault)
                throw StorageError.permissionDenied(path: url.path)
            case .diskFull:
                recordTrigger(fault)
                throw StorageError.diskFull(requiredBytes: UInt64(data.count), availableBytes: 0)
            case .diskFullOnWrite(let part) where url.path.contains(part):
                recordTrigger(fault)
                throw StorageError.diskFull(requiredBytes: UInt64(data.count), availableBytes: 0)
            case .delayWrite(let ms):
                recordTrigger(fault)
                if ms > 0 {
                    Thread.sleep(forTimeInterval: Double(ms) / 1000.0)
                }
            case .failMidMember(let sub) where url.path.contains(sub):
                recordTrigger(fault)
                // Write a partial corrupted prefix to staging to simulate power loss mid-write.
                let half = max(1, data.count / 2)
                if data.count > 0 {
                    try? base.writeData(Data(data.prefix(half)), to: url)
                }
                throw StorageError.ioError(
                    operation: "writeData(injected-mid-member)",
                    path: url.path,
                    underlying: "Simulated failure mid-member"
                )
            default:
                break
            }
        }

        try base.writeData(data, to: url)

        // When staged manifest.json is written, simulate an external writer bumping the target package's generation
        // so the writer's pre-replacement conflict check detects it!
        if url.lastPathComponent == "manifest.json" && url.path.contains(".macpoly-staging-") {
            for fault in currentFaults() {
                if case .simulateExternalWriter(let bump) = fault {
                    recordTrigger(fault, consumeOneShot: true)
                    let stagingDir = url.deletingLastPathComponent()
                    let parentDir = stagingDir.deletingLastPathComponent()
                    let targetPkg: URL? = {
                        lock.lock()
                        defer { lock.unlock() }
                        return observedTargetPackages[parentDir.path]
                    }()
                    if let targetPkg {
                        try simulateExternalGenerationBump(at: targetPkg, bump: bump)
                    }
                }
            }
        }
    }

    public func createDirectory(at url: URL, withIntermediateDirectories: Bool) throws {
        for fault in currentFaults() {
            switch fault {
            case .permissionDenied:
                recordTrigger(fault)
                throw StorageError.permissionDenied(path: url.path)
            case .diskFull:
                recordTrigger(fault)
                throw StorageError.diskFull(requiredBytes: 4096, availableBytes: 0)
            case .failBeforeStaging where url.lastPathComponent.hasPrefix(".macpoly-staging-"):
                recordTrigger(fault)
                throw StorageError.ioError(
                    operation: "createDirectory(injected-before-staging)",
                    path: url.path,
                    underlying: "Simulated failure before staging"
                )
            default:
                break
            }
        }
        try base.createDirectory(at: url, withIntermediateDirectories: withIntermediateDirectories)
    }

    public func removeItem(at url: URL) throws {
        try base.removeItem(at: url)
    }

    public func replaceItem(at destinationURL: URL, withItemAt sourceURL: URL) throws {
        try publish(at: destinationURL) { try base.replaceItem(at: destinationURL, withItemAt: sourceURL) }
    }

    public func publishNewPackage(at destinationURL: URL, from stagingURL: URL) throws {
        try publish(at: destinationURL) { try base.publishNewPackage(at: destinationURL, from: stagingURL) }
    }

    private func publish(at destinationURL: URL, action: () throws -> Void) throws {
        for fault in currentFaults() {
            switch fault {
            case .permissionDenied:
                recordTrigger(fault)
                throw StorageError.permissionDenied(path: destinationURL.path)
            case .diskFull, .diskFullOnPublish:
                recordTrigger(fault)
                throw StorageError.diskFull(requiredBytes: 4096, availableBytes: 0)
            case .failBeforeReplacement:
                recordTrigger(fault)
                throw StorageError.ioError(
                    operation: "replaceItem(injected-before-replacement)",
                    path: destinationURL.path,
                    underlying: "Simulated failure before atomic replacement"
                )
            case .failAfterReplacement:
                recordTrigger(fault)
                try action()
                throw StorageError.ioError(
                    operation: "replaceItem(injected-after-replacement)",
                    path: destinationURL.path,
                    underlying: "Simulated crash immediately after atomic replacement"
                )
            default:
                break
            }
        }
        try action()
    }

    public func itemExists(at url: URL) -> Bool {
        base.itemExists(at: url)
    }

    public func attributes(at url: URL) throws -> FileAttributes {
        try base.attributes(at: url)
    }

    public func fileIdentity(at url: URL) throws -> FileIdentity {
        try base.fileIdentity(at: url)
    }

    public func fsync(at url: URL) throws {
        for fault in currentFaults() {
            if case .diskFullOnSync(let part) = fault, url.path.contains(part) {
                recordTrigger(fault)
                throw StorageError.diskFull(requiredBytes: 1, availableBytes: 0)
            }
        }
        try base.fsync(at: url)
    }

    public func isSymlink(at url: URL) throws -> Bool {
        try base.isSymlink(at: url)
    }

    public func contentsOfDirectory(at url: URL) throws -> [URL] {
        try base.contentsOfDirectory(at: url)
    }

    public func availableSpaceBytes(at url: URL) throws -> UInt64 {
        for fault in currentFaults() {
            if case .diskFull = fault {
                recordTrigger(fault)
                return 0
            }
        }
        return try base.availableSpaceBytes(at: url)
    }

    private func simulateExternalGenerationBump(at packageURL: URL, bump: UInt64) throws {
        let manifestURL = packageURL.appendingPathComponent("manifest.json", isDirectory: false)
        guard base.itemExists(at: manifestURL) else { return }
        let raw = try base.readData(at: manifestURL)
        guard var root = try CanonicalJSONParser.parseObject(data: raw, memberName: "manifest.json") as [String: CanonicalJSONValue]? else {
            return
        }
        let currentGen: UInt64
        if let val = root["generation"] {
            currentGen = val.uint64Value ?? 0
        } else {
            currentGen = 0
        }
        root["generation"] = .uint64(currentGen &+ max(1, bump))
        let updated = try CanonicalJSONEncoder.encode(.object(root), memberName: "manifest.json")
        // Write to a sibling temp file and rename so inode changes too (just like a real external save)
        let tmp = packageURL.appendingPathComponent(".ext-writer-\(UUID().uuidString)", isDirectory: false)
        try base.writeData(updated, to: tmp)
        try base.replaceItem(at: manifestURL, withItemAt: tmp)
    }
}
