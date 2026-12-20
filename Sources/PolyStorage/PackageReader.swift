import Foundation
import PolyCore

// MARK: - PackageReader (DOC-01, DOC-02, ARCH-04)

/// Untrusted `.macpoly` package reader enforcing all security bounds, SHA-256 inventory checks,
/// in-memory migrations, unknown optional field preservation, and explicit image repair mode (`DOC-02`).
public struct PackageReader: Sendable {
    public let fileSystem: any StorageFileSystem
    public let limits: StorageLimits

    public init(
        fileSystem: any StorageFileSystem = LocalFileSystem(),
        limits: StorageLimits = .default
    ) {
        self.fileSystem = fileSystem
        self.limits = limits
    }

    /// Loads a `.macpoly` package into an isolated `DocumentSnapshot` without mutating the source package.
    public func read(
        at packageURL: URL,
        recoveryAvailable: Bool = false
    ) throws -> PackageLoadResult {
        // 1. Validate package root exists, is a directory, and is not a symlink
        guard fileSystem.itemExists(at: packageURL) else {
            throw StorageError.fileNotFound(path: packageURL.path)
        }
        let rootAttrs = try fileSystem.attributes(at: packageURL)
        if rootAttrs.isSymlink {
            throw StorageError.symlinkRejected(path: packageURL.path)
        }
        guard rootAttrs.isDirectory else {
            throw StorageError.structuralCorruption(
                member: packageURL.lastPathComponent,
                detail: "Package path is not a directory.",
                recoveryAvailable: recoveryAvailable
            )
        }

        // 2. Scan package directory tree: reject ANY symlinks and verify case-folded uniqueness of on-disk entries
        try validateDirectoryTreeNoSymlinksOrCollisions(rootURL: packageURL)

        // 3. Read and strictly parse manifest.json (checking size limit before allocation)
        let manifestURL = packageURL.appendingPathComponent("manifest.json", isDirectory: false)
        guard fileSystem.itemExists(at: manifestURL) else {
            throw StorageError.structuralCorruption(
                member: "manifest.json",
                detail: "Missing required manifest.json.",
                recoveryAvailable: recoveryAvailable
            )
        }
        let manifestAttrs = try fileSystem.attributes(at: manifestURL)
        if manifestAttrs.isSymlink {
            throw StorageError.symlinkRejected(path: "manifest.json")
        }
        if manifestAttrs.size > UInt64(limits.maxJSONMemberBytes) {
            throw StorageError.limitExceeded(
                kind: "jsonMemberBytes",
                measured: manifestAttrs.size,
                limit: UInt64(limits.maxJSONMemberBytes),
                member: "manifest.json"
            )
        }

        let manifestIdentity = try fileSystem.fileIdentity(at: manifestURL)
        let manifestRawData = try fileSystem.readData(at: manifestURL)
        let rawManifestDict: [String: CanonicalJSONValue]
        do {
            rawManifestDict = try CanonicalJSONParser.parseObject(
                data: manifestRawData,
                memberName: "manifest.json",
                limits: limits
            )
        } catch let err as StorageError {
            throw wrapStructuralIfNeeded(err, member: "manifest.json", recoveryAvailable: recoveryAvailable)
        }

        // 4. Pre-check format, version, minimumReaderVersion, requiredFeatures before reading heavy members
        guard let format = rawManifestDict["format"]?.stringValue else {
            throw StorageError.structuralCorruption(
                member: "manifest.json",
                detail: "Missing 'format' field.",
                recoveryAvailable: recoveryAvailable
            )
        }
        guard format == PolyStorageModule.packageFormatTag else {
            throw StorageError.unsupportedFormat(found: format, expected: PolyStorageModule.packageFormatTag)
        }

        guard let rawMajor = rawManifestDict["major"]?.intValue,
              let rawMinor = rawManifestDict["minor"]?.intValue,
              rawMinor >= 0 else {
            throw StorageError.structuralCorruption(
                member: "manifest.json",
                detail: "Missing or invalid 'major'/'minor' version.",
                recoveryAvailable: recoveryAvailable
            )
        }

        if rawMajor > PolyStorageModule.currentSchemaMajor {
            throw StorageError.unsupportedMajorVersion(found: rawMajor, maxSupported: PolyStorageModule.currentSchemaMajor)
        }
        guard PackageMigration.isSupportedVersion(major: rawMajor, minor: rawMinor) else {
            throw StorageError.unsupportedMajorVersion(found: rawMajor, maxSupported: PolyStorageModule.currentSchemaMajor)
        }

        let needsMigration = PackageMigration.requiresMigration(major: rawMajor, minor: rawMinor)
        if !needsMigration {
            // Check minimumReaderVersion & requiredFeatures immediately for 1.x packages
            if let minReaderStr = rawManifestDict["minimumReaderVersion"]?.stringValue,
               let reqVer = SemanticVersion(parsing: minReaderStr) {
                let currentVer = SemanticVersion(parsing: PolyStorageModule.currentReaderVersion) ?? SemanticVersion(major: 1, minor: 0, patch: 0)
                if reqVer > currentVer {
                    throw StorageError.unsupportedMinimumReaderVersion(required: minReaderStr, current: PolyStorageModule.currentReaderVersion)
                }
            }
            if let featArr = rawManifestDict["requiredFeatures"]?.arrayValue {
                var unsupported: [String] = []
                for fVal in featArr {
                    if let f = fVal.stringValue, !PolyStorageModule.supportedRequiredFeatures.contains(f) {
                        unsupported.append(f)
                    }
                }
                if !unsupported.isEmpty {
                    throw StorageError.unsupportedRequiredFeatures(unsupported.sorted())
                }
            }
        }

        // 5. Extract and validate raw inventory before loading members
        let rawInventory = try parseRawInventory(from: rawManifestDict, recoveryAvailable: recoveryAvailable)
        let inventoryByPath = Dictionary(uniqueKeysWithValues: rawInventory.map { ($0.path, $0) })

        guard inventoryByPath["scene.json"] != nil else {
            throw StorageError.missingRequiredMember(member: "scene.json")
        }
        guard inventoryByPath["render.json"] != nil else {
            throw StorageError.missingRequiredMember(member: "render.json")
        }

        // 6. Read & verify every inventory member against byte count and SHA-256
        // V9.6 Optimization: parallelize disk reads + SHA-256 verification across inventory entries (preserving deterministic error order!)
        struct PrefetchedMember: @unchecked Sendable {
            let entry: InventoryEntry
            let data: Data?
            let actualSHA: String?
            let damagedReason: String?
            let fatalError: Error?
        }

        let allowParallelIO = !(fileSystem is FaultInjectingFileSystem) && rawInventory.count >= 4
        let prefetched: [PrefetchedMember]
        if allowParallelIO {
            let fs = fileSystem
            let lim = limits
            let rootURL = packageURL
            final class FetchBox: @unchecked Sendable {
                var items: [PrefetchedMember?]
                init(count: Int) { self.items = Array(repeating: nil, count: count) }
            }
            let box = FetchBox(count: rawInventory.count)
            DispatchQueue.concurrentPerform(iterations: rawInventory.count) { idx in
                let entry = rawInventory[idx]
                let memberURL = rootURL.appendingPathComponent(entry.path, isDirectory: false)
                let isImageMember = entry.path.hasPrefix("images/")
                do {
                    if !fs.itemExists(at: memberURL) {
                        if isImageMember {
                            box.items[idx] = PrefetchedMember(entry: entry, data: nil, actualSHA: nil, damagedReason: "Image file '\(entry.path)' is missing from the package.", fatalError: nil)
                            return
                        }
                        throw StorageError.missingRequiredMember(member: entry.path)
                    }
                    let attrs = try fs.attributes(at: memberURL)
                    if attrs.isSymlink { throw StorageError.symlinkRejected(path: entry.path) }
                    if attrs.isDirectory { throw StorageError.invalidPath(path: entry.path, reason: "Expected regular file, found directory.") }
                    if attrs.size != entry.bytes {
                        if isImageMember {
                            box.items[idx] = PrefetchedMember(entry: entry, data: nil, actualSHA: nil, damagedReason: "Image '\(entry.path)' size mismatch (on disk \(attrs.size) bytes, manifest expected \(entry.bytes) bytes).", fatalError: nil)
                            return
                        }
                        throw StorageError.inventoryMismatch(member: entry.path, detail: "On-disk size \(attrs.size) does not match inventory bytes \(entry.bytes).")
                    }
                    if entry.path.hasSuffix(".json") && attrs.size > UInt64(lim.maxJSONMemberBytes) {
                        throw StorageError.limitExceeded(kind: "jsonMemberBytes", measured: attrs.size, limit: UInt64(lim.maxJSONMemberBytes), member: entry.path)
                    }
                    let data = try fs.readData(at: memberURL)
                    if UInt64(data.count) != entry.bytes {
                        if isImageMember {
                            box.items[idx] = PrefetchedMember(entry: entry, data: nil, actualSHA: nil, damagedReason: "Image '\(entry.path)' read \(data.count) bytes, expected \(entry.bytes) bytes.", fatalError: nil)
                            return
                        }
                        throw StorageError.inventoryMismatch(member: entry.path, detail: "Read \(data.count) bytes, expected \(entry.bytes).")
                    }
                    let actualSHA = PackageCodec.sha256Hex(data)
                    if actualSHA != entry.sha256 {
                        if isImageMember {
                            box.items[idx] = PrefetchedMember(entry: entry, data: nil, actualSHA: nil, damagedReason: "Image '\(entry.path)' failed SHA-256 verification (file is corrupt).", fatalError: nil)
                            return
                        }
                        throw StorageError.inventoryMismatch(member: entry.path, detail: "SHA-256 mismatch (expected \(entry.sha256), got \(actualSHA)).")
                    }
                    box.items[idx] = PrefetchedMember(entry: entry, data: data, actualSHA: actualSHA, damagedReason: nil, fatalError: nil)
                } catch {
                    box.items[idx] = PrefetchedMember(entry: entry, data: nil, actualSHA: nil, damagedReason: nil, fatalError: error)
                }
            }
            prefetched = box.items.compactMap { $0 }
        } else {
            prefetched = []
        }

        var verifiedJSONMembers: [String: [String: CanonicalJSONValue]] = [:]
        var verifiedMeshData: [MeshID: (path: String, data: Data)] = [:]
        var verifiedImageData: [String: (data: Data, header: ImageHeaderInfo)] = [:]
        var damagedImageReasons: [String: String] = [:]
        var cumulativeDecodedTextureBytes: UInt64 = 0
        var estimatedWorkingMemoryBytes: UInt64 = 0

        for idx in 0..<rawInventory.count {
            let entry = rawInventory[idx]
            let isImageMember = entry.path.hasPrefix("images/")
            let data: Data
            let actualSHA: String

            if allowParallelIO {
                let item = prefetched[idx]
                if let err = item.fatalError { throw err }
                if let reason = item.damagedReason {
                    damagedImageReasons[entry.path] = reason
                    continue
                }
                guard let d = item.data, let sha = item.actualSHA else { continue }
                data = d
                actualSHA = sha
            } else {
                let memberURL = packageURL.appendingPathComponent(entry.path, isDirectory: false)
                if !fileSystem.itemExists(at: memberURL) {
                    if isImageMember {
                        damagedImageReasons[entry.path] = "Image file '\(entry.path)' is missing from the package."
                        continue
                    }
                    throw StorageError.missingRequiredMember(member: entry.path)
                }
                let attrs = try fileSystem.attributes(at: memberURL)
                if attrs.isSymlink { throw StorageError.symlinkRejected(path: entry.path) }
                if attrs.isDirectory { throw StorageError.invalidPath(path: entry.path, reason: "Expected regular file, found directory.") }
                if attrs.size != entry.bytes {
                    if isImageMember {
                        damagedImageReasons[entry.path] = "Image '\(entry.path)' size mismatch (on disk \(attrs.size) bytes, manifest expected \(entry.bytes) bytes)."
                        continue
                    }
                    throw StorageError.inventoryMismatch(member: entry.path, detail: "On-disk size \(attrs.size) does not match inventory bytes \(entry.bytes).")
                }
                if entry.path.hasSuffix(".json") && attrs.size > UInt64(limits.maxJSONMemberBytes) {
                    throw StorageError.limitExceeded(kind: "jsonMemberBytes", measured: attrs.size, limit: UInt64(limits.maxJSONMemberBytes), member: entry.path)
                }
                let readData = try fileSystem.readData(at: memberURL)
                if UInt64(readData.count) != entry.bytes {
                    if isImageMember {
                        damagedImageReasons[entry.path] = "Image '\(entry.path)' read \(readData.count) bytes, expected \(entry.bytes) bytes."
                        continue
                    }
                    throw StorageError.inventoryMismatch(member: entry.path, detail: "Read \(readData.count) bytes, expected \(entry.bytes).")
                }
                let sha = PackageCodec.sha256Hex(readData)
                if sha != entry.sha256 {
                    if isImageMember {
                        damagedImageReasons[entry.path] = "Image '\(entry.path)' failed SHA-256 verification (file is corrupt)."
                        continue
                    }
                    throw StorageError.inventoryMismatch(member: entry.path, detail: "SHA-256 mismatch (expected \(entry.sha256), got \(sha)).")
                }
                data = readData
                actualSHA = sha
            }

            if isImageMember {
                // Verify filename digest matches content digest
                guard let (fileSHA, fileFormat) = parseImageMemberPath(entry.path) else {
                    damagedImageReasons[entry.path] = "Invalid image member filename '\(entry.path)'."
                    continue
                }
                if fileSHA != actualSHA {
                    damagedImageReasons[entry.path] = "Image '\(entry.path)' content digest does not match filename digest."
                    continue
                }

                // Pre-allocation header inspection (DOC-02, ARCH-04)
                do {
                    let header = try ImageHeaderInspector.inspect(
                        data: data,
                        expectedFormat: fileFormat,
                        memberName: entry.path,
                        limits: limits
                    )
                    let (nextDecoded, overflow) = cumulativeDecodedTextureBytes.addingReportingOverflow(header.decodedRGBA8Bytes)
                    if overflow || nextDecoded > limits.maxDecodedTextureBytes {
                        throw StorageError.limitExceeded(
                            kind: "decodedTextureBytes",
                            measured: overflow ? UInt64.max : nextDecoded,
                            limit: limits.maxDecodedTextureBytes,
                            member: entry.path
                        )
                    }
                    cumulativeDecodedTextureBytes = nextDecoded

                    let (nextWorkMem, memOverflow) = estimatedWorkingMemoryBytes.addingReportingOverflow(header.decodedRGBA8Bytes &+ UInt64(data.count))
                    if memOverflow || nextWorkMem > limits.maxWorkingMemoryBytes {
                        throw StorageError.limitExceeded(
                            kind: "workingMemoryBytes",
                            measured: memOverflow ? UInt64.max : nextWorkMem,
                            limit: limits.maxWorkingMemoryBytes,
                            member: entry.path
                        )
                    }
                    estimatedWorkingMemoryBytes = nextWorkMem
                    verifiedImageData[entry.path] = (data, header)
                } catch let err as StorageError {
                    switch err {
                    case .limitExceeded:
                        // Oversized texture axis or decoded memory budget MUST fail early (DOC-02)
                        throw err
                    case .invalidImageHeader(_, let detail):
                        // Corrupt image bytes open in explicit repair mode (DOC-02)
                        damagedImageReasons[entry.path] = "Corrupt image header in '\(entry.path)': \(detail)"
                    default:
                        throw err
                    }
                }
            } else if entry.path.hasPrefix("meshes/") && entry.path.hasSuffix(".mpmesh") {
                guard let meshID = parseUUIDFromMemberPath(entry.path, prefix: "meshes/", suffix: ".mpmesh").flatMap({ MeshID(uuidString: $0) }) else {
                    throw StorageError.invalidPath(path: entry.path, reason: "Invalid mesh UUID filename.")
                }
                let (nextWorkMem, memOverflow) = estimatedWorkingMemoryBytes.addingReportingOverflow(UInt64(data.count) &* 2)
                if memOverflow || nextWorkMem > limits.maxWorkingMemoryBytes {
                    throw StorageError.limitExceeded(
                        kind: "workingMemoryBytes",
                        measured: memOverflow ? UInt64.max : nextWorkMem,
                        limit: limits.maxWorkingMemoryBytes,
                        member: entry.path
                    )
                }
                estimatedWorkingMemoryBytes = nextWorkMem
                verifiedMeshData[meshID] = (entry.path, data)
            } else if entry.path.hasSuffix(".json") {
                let parsed = try CanonicalJSONParser.parseObject(data: data, memberName: entry.path, limits: limits)
                verifiedJSONMembers[entry.path] = parsed
            }
        }

        // 7. Run pure in-memory migration if needed (never mutates disk!)
        let migrationResult = try PackageMigration.migrateToCurrent(
            manifestDict: rawManifestDict,
            jsonMembers: verifiedJSONMembers
        )

        var unknownOptionalJSON: [String: Data] = [:]
        var allUnknownsLossless = true
        var diagnostics = migrationResult.diagnostics

        // 8. Decode migrated/native 1.0 manifest
        let (manifest, manifestLossless) = try PackageCodec.decodeManifest(
            from: migrationResult.manifest,
            unknownOptionalJSON: &unknownOptionalJSON,
            limits: limits
        )
        allUnknownsLossless = allUnknownsLossless && manifestLossless

        // 9. Decode scene.json & render.json
        guard let sceneDict = migrationResult.jsonMembers["scene.json"] else {
            throw StorageError.missingRequiredMember(member: "scene.json")
        }
        let decodedScene = try PackageCodec.decodeScene(
            from: sceneDict,
            unknownOptionalJSON: &unknownOptionalJSON,
            limits: limits
        )
        allUnknownsLossless = allUnknownsLossless && decodedScene.losslessUnknowns

        guard let renderDict = migrationResult.jsonMembers["render.json"] else {
            throw StorageError.missingRequiredMember(member: "render.json")
        }
        var (renderSettings, renderLossless) = try PackageCodec.decodeRenderSettings(
            from: renderDict,
            unknownOptionalJSON: &unknownOptionalJSON,
            limits: limits
        )
        allUnknownsLossless = allUnknownsLossless && renderLossless

        if renderSettings.activeCameraID == nil {
            renderSettings.activeCameraID = decodedScene.activeCameraID
        }
        if renderSettings.activeClipID == nil {
            renderSettings.activeClipID = decodedScene.activeClipID
        }

        // 10. Decode meshes/*.mpmesh in parallel (structural corruption blocks editable open; deterministic error order)
        var meshes: [MeshID: MeshHandle] = [:]
        meshes.reserveCapacity(verifiedMeshData.count)
        let sortedMeshIDs = verifiedMeshData.keys.sorted()
        if sortedMeshIDs.count >= 2 {
            let meshInputs = sortedMeshIDs.map { ($0, verifiedMeshData[$0]!) }
            final class DecodeBox: @unchecked Sendable {
                var results: [Result<MeshHandle, StorageError>?]
                init(count: Int) { self.results = Array(repeating: nil, count: count) }
            }
            let box = DecodeBox(count: meshInputs.count)
            DispatchQueue.concurrentPerform(iterations: meshInputs.count) { idx in
                let (mid, (path, data)) = meshInputs[idx]
                switch MeshHandle.decodeMPMesh(data: data, allowReadOnlyFallback: false) {
                case .success(let decoded):
                    if decoded.mesh.meshID != mid {
                        box.results[idx] = .failure(.corruptMesh(
                            meshID: mid,
                            member: path,
                            detail: "Binary mesh UUID \(decoded.mesh.meshID.uuidString) does not match filename \(mid.uuidString)."
                        ))
                    } else {
                        box.results[idx] = .success(decoded.mesh)
                    }
                case .failure(let err):
                    box.results[idx] = .failure(.corruptMesh(meshID: mid, member: path, detail: err.localizedDescription))
                }
            }
            for (idx, mid) in sortedMeshIDs.enumerated() {
                if let res = box.results[idx] {
                    meshes[mid] = try res.get()
                }
            }
        } else {
            for mid in sortedMeshIDs {
                let (path, data) = verifiedMeshData[mid]!
                switch MeshHandle.decodeMPMesh(data: data, allowReadOnlyFallback: false) {
                case .success(let decoded):
                    guard decoded.mesh.meshID == mid else {
                        throw StorageError.corruptMesh(
                            meshID: mid,
                            member: path,
                            detail: "Binary mesh UUID \(decoded.mesh.meshID.uuidString) does not match filename \(mid.uuidString)."
                        )
                    }
                    meshes[mid] = decoded.mesh
                case .failure(let err):
                    throw StorageError.corruptMesh(meshID: mid, member: path, detail: err.localizedDescription)
                }
            }
        }

        // Verify all mesh references from objects exist
        for obj in decodedScene.objects.values {
            if case .mesh(let mData) = obj.kind, meshes[mData.meshID] == nil {
                throw StorageError.missingRequiredMember(member: "meshes/\(mData.meshID.uuidString).mpmesh")
            }
        }

        // 11. Build image descriptor lookup and decode materials/*.json
        var descriptorsByID: [ImageID: ImageResourceDescriptor] = [:]
        var descriptorsByDigestKey: [String: ImageResourceDescriptor] = [:]
        for desc in decodedScene.imageDescriptors {
            descriptorsByID[desc.id] = desc
            descriptorsByDigestKey["\(desc.sha256).\(desc.format.fileExtension)"] = desc
        }

        var discoveredImages: [ImageID: ImageResourceDescriptor] = [:]
        var materials: [MaterialID: MaterialResource] = [:]
        for path in migrationResult.jsonMembers.keys.sorted() where path.hasPrefix("materials/") && path.hasSuffix(".json") {
            guard let idStr = parseUUIDFromMemberPath(path, prefix: "materials/", suffix: ".json"),
                  let matID = MaterialID(uuidString: idStr) else {
                throw StorageError.invalidPath(path: path, reason: "Invalid material UUID filename.")
            }
            let (mat, matLossless) = try PackageCodec.decodeMaterial(
                from: migrationResult.jsonMembers[path]!,
                expectedID: matID,
                imageDescriptorsByID: descriptorsByID,
                imageDescriptorsByDigestKey: descriptorsByDigestKey,
                discoveredImages: &discoveredImages,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            allUnknownsLossless = allUnknownsLossless && matLossless
            materials[matID] = mat
        }

        // 12. Decode clips/*.json
        var clips: [ClipID: AnimationClip] = [:]
        for path in migrationResult.jsonMembers.keys.sorted() where path.hasPrefix("clips/") && path.hasSuffix(".json") {
            guard let idStr = parseUUIDFromMemberPath(path, prefix: "clips/", suffix: ".json"),
                  let clipID = ClipID(uuidString: idStr) else {
                throw StorageError.invalidPath(path: path, reason: "Invalid clip UUID filename.")
            }
            let (clip, clipLossless) = try PackageCodec.decodeClip(
                from: migrationResult.jsonMembers[path]!,
                expectedID: clipID,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            allUnknownsLossless = allUnknownsLossless && clipLossless
            clips[clipID] = clip
        }

        // 12b. Decode skeletons/*.json
        var skeletons: [SkeletonID: SkeletonResource] = [:]
        for path in migrationResult.jsonMembers.keys.sorted() where path.hasPrefix("skeletons/") && path.hasSuffix(".json") {
            guard let idStr = parseUUIDFromMemberPath(path, prefix: "skeletons/", suffix: ".json"),
                  let skelID = SkeletonID(uuidString: idStr) else {
                throw StorageError.invalidPath(path: path, reason: "Invalid skeleton UUID filename.")
            }
            let (skel, skelLossless) = try PackageCodec.decodeSkeleton(
                from: migrationResult.jsonMembers[path]!,
                expectedID: skelID,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            allUnknownsLossless = allUnknownsLossless && skelLossless
            skeletons[skelID] = skel
        }

        // 13. Assemble ImageResources and detect missing/corrupt images for explicit repair mode (DOC-02)
        var allDescriptors = descriptorsByID
        for (id, desc) in discoveredImages where allDescriptors[id] == nil {
            allDescriptors[id] = desc
        }
        // Also ensure any image present in inventory (even if not in scene.json resources index) is registered
        for path in verifiedImageData.keys.sorted() {
            if let (sha, fmt) = parseImageMemberPath(path) {
                let key = "\(sha).\(fmt.fileExtension)"
                if descriptorsByDigestKey[key] == nil {
                    let synthID = PackageCodec.deterministicImageID(fromSHA256: sha)
                    if allDescriptors[synthID] == nil {
                        let desc = ImageResourceDescriptor(id: synthID, sha256: sha, format: fmt, displayName: "\(sha.prefix(8)).\(fmt.fileExtension)")
                        allDescriptors[synthID] = desc
                        descriptorsByDigestKey[key] = desc
                    }
                }
            }
        }
        for path in damagedImageReasons.keys.sorted() {
            if let (sha, fmt) = parseImageMemberPath(path) {
                let key = "\(sha).\(fmt.fileExtension)"
                if descriptorsByDigestKey[key] == nil {
                    let synthID = PackageCodec.deterministicImageID(fromSHA256: sha)
                    if allDescriptors[synthID] == nil {
                        let desc = ImageResourceDescriptor(id: synthID, sha256: sha, format: fmt, displayName: "\(sha.prefix(8)).\(fmt.fileExtension)")
                        allDescriptors[synthID] = desc
                        descriptorsByDigestKey[key] = desc
                    }
                }
            }
        }

        var images: [ImageID: ImageResource] = [:]
        var repairIssues: [DiagnosticItem] = []

        for imgID in allDescriptors.keys.sorted() {
            let desc = allDescriptors[imgID]!
            let relPath = desc.relativePath

            if let (bytes, header) = verifiedImageData[relPath] {
                images[imgID] = ImageResource(
                    id: imgID,
                    name: desc.displayName,
                    sha256: desc.sha256,
                    format: header.format,
                    width: header.width,
                    height: header.height,
                    encodedBytes: bytes,
                    isMissingOrCorrupt: false,
                    originalRelativePath: relPath
                )
            } else {
                let reason = damagedImageReasons[relPath] ?? "Referenced image '\(relPath)' is missing from package inventory."
                let isMissing = reason.localizedCaseInsensitiveContains("missing")
                images[imgID] = ImageResource(
                    id: imgID,
                    name: desc.displayName,
                    sha256: desc.sha256,
                    format: desc.format,
                    width: 0,
                    height: 0,
                    encodedBytes: Data(),
                    isMissingOrCorrupt: true,
                    originalRelativePath: relPath
                )
                let issue = DiagnosticItem(
                    code: isMissing ? "STORAGE_IMAGE_MISSING" : "STORAGE_IMAGE_CORRUPT",
                    severity: .error,
                    message: reason,
                    targetEntity: imgID.uuidString,
                    suggestedAction: "Relink or replace image '\(desc.displayName)' before saving or rendering.",
                    rawDetails: "path=\(relPath), expectedSHA256=\(desc.sha256)"
                )
                repairIssues.append(issue)
                diagnostics.append(issue)
            }
        }

        if !allUnknownsLossless {
            diagnostics.append(DiagnosticItem(
                code: "STORAGE_READ_ONLY_UNKNOWN_FIELDS",
                severity: .warning,
                message: "Some unknown optional fields could not be preserved losslessly; opened read-only.",
                suggestedAction: "Retain this source and open with a compatible reader before saving."
            ))
        }

        let snapshot = DocumentSnapshot(
            documentID: manifest.documentID,
            generation: manifest.generation,
            revision: 0,
            name: decodedScene.name,
            displayUnit: decodedScene.displayUnit,
            rootCollectionID: decodedScene.rootCollectionID,
            collections: decodedScene.collections,
            objects: decodedScene.objects,
            objectOrder: decodedScene.objectOrder,
            meshes: meshes,
            meshNames: decodedScene.meshNames,
            materials: materials,
            images: images,
            clips: clips,
            skeletons: skeletons,
            environment: decodedScene.environment,
            renderSettings: renderSettings,
            unknownOptionalJSON: unknownOptionalJSON,
            isReadOnly: !allUnknownsLossless,
            repairIssues: repairIssues
        )

        try PackageFeature.validate(manifest: manifest, snapshot: snapshot, limits: limits)
        return PackageLoadResult(
            snapshot: snapshot,
            manifest: manifest,
            fileIdentity: manifestIdentity,
            wasMigrated: migrationResult.wasMigrated,
            migratedFromVersion: migrationResult.sourceVersion,
            requiresRepair: !repairIssues.isEmpty,
            diagnostics: diagnostics
        )
    }

    // MARK: - Helpers

    private func validateDirectoryTreeNoSymlinksOrCollisions(rootURL: URL) throws {
        var queue: [(url: URL, relPrefix: String, depth: Int)] = [(rootURL, "", 0)]
        var allRelativePaths: [String] = []

        while !queue.isEmpty {
            let current = queue.removeFirst()
            if current.depth > 16 {
                throw StorageError.limitExceeded(
                    kind: "packageDirectoryDepth",
                    measured: UInt64(current.depth),
                    limit: 16,
                    member: current.relPrefix
                )
            }

            let children = try fileSystem.contentsOfDirectory(at: current.url)
            var siblingCaseFolded: [String: String] = [:]

            for childURL in children {
                let name = childURL.lastPathComponent
                let relPath = current.relPrefix.isEmpty ? name : "\(current.relPrefix)/\(name)"
                let attrs = try fileSystem.attributes(at: childURL)
                if attrs.isSymlink {
                    throw StorageError.symlinkRejected(path: relPath)
                }

                let folded = PackagePathValidator.caseFoldedKey(name)
                if let existing = siblingCaseFolded[folded] {
                    throw StorageError.caseFoldedPathCollision(first: existing, second: relPath)
                }
                siblingCaseFolded[folded] = relPath

                if attrs.isDirectory {
                    queue.append((childURL, relPath, current.depth + 1))
                } else {
                    allRelativePaths.append(relPath)
                    if allRelativePaths.count > limits.maxInventoryEntries + 8 {
                        throw StorageError.limitExceeded(
                            kind: "packageFileCount",
                            measured: UInt64(allRelativePaths.count),
                            limit: UInt64(limits.maxInventoryEntries),
                            member: relPath
                        )
                    }
                }
            }
        }
    }

    private func parseRawInventory(
        from manifestDict: [String: CanonicalJSONValue],
        recoveryAvailable: Bool
    ) throws -> [InventoryEntry] {
        guard let invArr = manifestDict["inventory"]?.arrayValue else {
            throw StorageError.structuralCorruption(
                member: "manifest.json",
                detail: "Missing 'inventory' array.",
                recoveryAvailable: recoveryAvailable
            )
        }
        if invArr.count > limits.maxInventoryEntries {
            throw StorageError.limitExceeded(
                kind: "inventoryEntries",
                measured: UInt64(invArr.count),
                limit: UInt64(limits.maxInventoryEntries),
                member: "manifest.json"
            )
        }

        var entries: [InventoryEntry] = []
        entries.reserveCapacity(invArr.count)
        var paths: [String] = []
        paths.reserveCapacity(invArr.count)
        var totalPayloadBytes: UInt64 = 0

        for (idx, item) in invArr.enumerated() {
            guard let obj = item.objectValue,
                  let path = obj["path"]?.stringValue,
                  let bytes = obj["bytes"]?.uint64Value,
                  let sha = obj["sha256"]?.stringValue,
                  PackageCodec.isValidSHA256Hex(sha) else {
                throw StorageError.structuralCorruption(
                    member: "manifest.json",
                    detail: "Malformed inventory entry at index \(idx).",
                    recoveryAvailable: recoveryAvailable
                )
            }
            try PackagePathValidator.validateRelativeMemberPath(path)
            if path == "manifest.json" || path == "preview.png" {
                throw StorageError.schemaValidationFailed(
                    member: "manifest.json",
                    detail: "Inventory must exclude '\(path)'."
                )
            }
            let (nextTotal, overflow) = totalPayloadBytes.addingReportingOverflow(bytes)
            if overflow || nextTotal > limits.maxTotalPayloadBytes {
                throw StorageError.limitExceeded(
                    kind: "totalPayloadBytes",
                    measured: overflow ? UInt64.max : nextTotal,
                    limit: limits.maxTotalPayloadBytes,
                    member: path
                )
            }
            totalPayloadBytes = nextTotal
            paths.append(path)
            entries.append(InventoryEntry(path: path, bytes: bytes, sha256: sha))
        }

        try PackagePathValidator.validateCaseFoldedUniqueness(paths)
        return entries
    }

    private func parseUUIDFromMemberPath(_ path: String, prefix: String, suffix: String) -> String? {
        guard path.hasPrefix(prefix), path.hasSuffix(suffix) else { return nil }
        let start = path.index(path.startIndex, offsetBy: prefix.count)
        let end = path.index(path.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let stem = String(path[start..<end])
        guard !stem.contains("/") else { return nil }
        return stem
    }

    private func parseImageMemberPath(_ path: String) -> (sha256: String, format: ImageFormat)? {
        guard path.hasPrefix("images/") else { return nil }
        let remainder = String(path.dropFirst("images/".count))
        guard !remainder.contains("/") else { return nil }
        let parts = remainder.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let sha = String(parts[0])
        let ext = String(parts[1])
        guard PackageCodec.isValidSHA256Hex(sha) else { return nil }
        switch ext {
        case "png": return (sha, .png)
        case "jpg": return (sha, .jpeg)
        case "hdr": return (sha, .hdr)
        default: return nil
        }
    }

    private func wrapStructuralIfNeeded(_ err: StorageError, member: String, recoveryAvailable: Bool) -> StorageError {
        switch err {
        case .duplicateJSONKey, .invalidUTF8, .limitExceeded, .symlinkRejected, .invalidPath:
            return err
        case .malformedJSON(_, let detail), .schemaValidationFailed(_, let detail):
            return .structuralCorruption(member: member, detail: detail, recoveryAvailable: recoveryAvailable)
        default:
            return err
        }
    }
}
