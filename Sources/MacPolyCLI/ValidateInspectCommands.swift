import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

// MARK: - Shared Package Loading & Entity Resolution

internal enum PackageLoader {
    static func load(
        packagePath: String,
        command: CLICommandName
    ) throws -> (result: PackageLoadResult, documentHash: String) {
        let url = URL(fileURLWithPath: packagePath)
        let reader = PackageReader()
        do {
            let loaded = try reader.read(at: url)
            let hash = loaded.snapshot.semanticHash()
            return (loaded, hash)
        } catch let storageErr as StorageError {
            let mapped = CLIErrorMapper.mapStorageError(storageErr, userPackagePath: packagePath)
            throw CLIFailure(
                exitCode: mapped.exitCode,
                command: command,
                documentHash: nil,
                errors: [mapped.diagnostic]
            )
        } catch {
            throw CLIFailure(
                exitCode: .ioOrPermission,
                command: command,
                documentHash: nil,
                errors: [
                    CLIDiagnostic(
                        code: "io.read_failed",
                        severity: .error,
                        message: "Failed to read package '\(packagePath)': \(error.localizedDescription)",
                        suggestedAction: "Verify the package path and filesystem permissions."
                    )
                ]
            )
        }
    }
}

internal enum EntityResolver {
    /// Resolves a camera by exact UUID or unique name. Ambiguous names fail with exit 3 listing all matching UUIDs (`AUTO-01`).
    static func resolveCamera(
        query: String,
        in snapshot: DocumentSnapshot,
        command: CLICommandName,
        documentHash: String
    ) throws -> (id: ObjectID, name: String) {
        if let uuid = ObjectID(uuidString: query), let obj = snapshot.objects[uuid] {
            guard case .camera = obj.kind else {
                throw CLIFailure(
                    exitCode: .invalidInput,
                    command: command,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "cli.invalid_camera",
                            severity: .error,
                            message: "Object '\(obj.name)' (\(uuid.uuidString)) is not a camera.",
                            entity: uuid.uuidString,
                            suggestedAction: "Specify the name or UUID of a camera object (run 'macpoly inspect' to list cameras)."
                        )
                    ]
                )
            }
            return (uuid, obj.name)
        }

        let cameras = orderedObjects(in: snapshot).compactMap { oid -> SceneObject? in
            guard let obj = snapshot.objects[oid], case .camera = obj.kind else { return nil }
            return obj
        }
        let matches = cameras.filter { $0.name == query }
        if matches.count == 1 {
            return (matches[0].id, matches[0].name)
        }
        if matches.count > 1 {
            let uuids = matches.map { $0.id.uuidString }.sorted()
            throw CLIFailure(
                exitCode: .invalidInput,
                command: command,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "cli.ambiguous_camera",
                        severity: .error,
                        message: "Ambiguous camera name '\(query)' matches \(matches.count) cameras: \(uuids.joined(separator: ", ")).",
                        entity: uuids.joined(separator: ","),
                        suggestedAction: "Pass one of the matching camera UUIDs explicitly via '--camera <uuid>': \(uuids.joined(separator: ", "))."
                    )
                ]
            )
        }

        let available = cameras.map { "\($0.name) (\($0.id.uuidString))" }
        let hint = available.isEmpty
            ? "This scene contains no camera objects."
            : "Available cameras: \(available.joined(separator: ", "))."
        throw CLIFailure(
            exitCode: .invalidInput,
            command: command,
            documentHash: documentHash,
            errors: [
                CLIDiagnostic(
                    code: "cli.camera_not_found",
                    severity: .error,
                    message: "Camera '\(query)' was not found.",
                    entity: query,
                    suggestedAction: hint
                )
            ]
        )
    }

    /// Resolves a clip by exact UUID or unique name. Ambiguous names fail with exit 3 listing all matching UUIDs.
    static func resolveClip(
        query: String,
        in snapshot: DocumentSnapshot,
        command: CLICommandName,
        documentHash: String
    ) throws -> AnimationClip {
        if let uuid = ClipID(uuidString: query), let clip = snapshot.clips[uuid] {
            return clip
        }

        let clips = snapshot.clips.values.sorted { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
        let matches = clips.filter { $0.name == query }
        if matches.count == 1 {
            return matches[0]
        }
        if matches.count > 1 {
            let uuids = matches.map { $0.id.uuidString }.sorted()
            throw CLIFailure(
                exitCode: .invalidInput,
                command: command,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "cli.ambiguous_clip",
                        severity: .error,
                        message: "Ambiguous clip name '\(query)' matches \(matches.count) clips: \(uuids.joined(separator: ", ")).",
                        entity: uuids.joined(separator: ","),
                        suggestedAction: "Pass one of the matching clip UUIDs explicitly via '--clip <uuid>': \(uuids.joined(separator: ", "))."
                    )
                ]
            )
        }

        let available = clips.map { "\($0.name) (\($0.id.uuidString))" }
        let hint = available.isEmpty
            ? "This scene contains no animation clips."
            : "Available clips: \(available.joined(separator: ", "))."
        throw CLIFailure(
            exitCode: .invalidInput,
            command: command,
            documentHash: documentHash,
            errors: [
                CLIDiagnostic(
                    code: "cli.clip_not_found",
                    severity: .error,
                    message: "Animation clip '\(query)' was not found.",
                    entity: query,
                    suggestedAction: hint
                )
            ]
        )
    }

    /// Resolves any scene object by exact UUID or unique name.
    static func resolveObject(
        query: String,
        in snapshot: DocumentSnapshot,
        command: CLICommandName,
        documentHash: String
    ) throws -> SceneObject {
        if let uuid = ObjectID(uuidString: query), let obj = snapshot.objects[uuid] {
            return obj
        }

        let allObjects = orderedObjects(in: snapshot).compactMap { snapshot.objects[$0] }
        let matches = allObjects.filter { $0.name == query }
        if matches.count == 1 {
            return matches[0]
        }
        if matches.count > 1 {
            let uuids = matches.map { $0.id.uuidString }.sorted()
            throw CLIFailure(
                exitCode: .invalidInput,
                command: command,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "cli.ambiguous_object",
                        severity: .error,
                        message: "Ambiguous object name '\(query)' matches \(matches.count) objects: \(uuids.joined(separator: ", ")).",
                        entity: uuids.joined(separator: ","),
                        suggestedAction: "Pass one of the matching object UUIDs explicitly via '--object <uuid>': \(uuids.joined(separator: ", "))."
                    )
                ]
            )
        }

        throw CLIFailure(
            exitCode: .invalidInput,
            command: command,
            documentHash: documentHash,
            errors: [
                CLIDiagnostic(
                    code: "cli.object_not_found",
                    severity: .error,
                    message: "Object '\(query)' was not found.",
                    entity: query,
                    suggestedAction: "Run 'macpoly inspect' or check object names/UUIDs in the scene."
                )
            ]
        )
    }

    static func orderedObjects(in snapshot: DocumentSnapshot) -> [ObjectID] {
        var result: [ObjectID] = []
        result.reserveCapacity(snapshot.objects.count)
        var seen = Set<ObjectID>()
        for oid in snapshot.objectOrder where snapshot.objects[oid] != nil {
            if seen.insert(oid).inserted {
                result.append(oid)
            }
        }
        for oid in snapshot.objects.keys.sorted() {
            if seen.insert(oid).inserted {
                result.append(oid)
            }
        }
        return result
    }
}

// MARK: - `macpoly validate` (AUTO-01, DOC-01, DOC-02)

internal enum ValidateCommand {
    static func run(_ options: ValidateOptions) -> CLIExitCode {
        let loaded: PackageLoadResult
        let documentHash: String
        do {
            (loaded, documentHash) = try PackageLoader.load(packagePath: options.packagePath, command: .validate)
        } catch let failure as CLIFailure {
            CLIIO.emitEnvelope(failure.envelope, jsonMode: options.json)
            return failure.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .validate,
                status: .error,
                exitCode: .invalidInput,
                errors: [CLIDiagnostic(code: "cli.unexpected_error", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        let snapshot = loaded.snapshot
        let manifest = loaded.manifest
        var warnings: [CLIDiagnostic] = []
        var errors: [CLIDiagnostic] = []
        var hasStructuralOrInputError = false
        var hasModifierFailure = false

        // 1. Collect load diagnostics (migration notices, read-only notices, repair issues)
        for diag in loaded.diagnostics {
            let mapped = CLIDiagnostic(from: diag)
            if diag.severity == .error {
                errors.append(mapped)
                hasStructuralOrInputError = true
            } else if diag.severity == .warning {
                warnings.append(mapped)
            }
        }

        // 2. Resource health check (missing / corrupt images)
        let damagedImages = snapshot.images.values.filter(\.isMissingOrCorrupt).sorted { $0.id < $1.id }
        let resourceHealthy = damagedImages.isEmpty && !loaded.requiresRepair
        if loaded.requiresRepair && errors.isEmpty {
            for img in damagedImages {
                errors.append(CLIDiagnostic(
                    code: "doc.corrupt_image",
                    severity: .error,
                    message: "Image '\(img.name)' is missing or corrupt.",
                    member: img.originalRelativePath,
                    entity: img.id.uuidString,
                    suggestedAction: "Open the project in MacPoly and relink or replace '\(img.name)'."
                ))
            }
            hasStructuralOrInputError = true
        }

        // 3. Validate scene graph: root collection, collection hierarchy, object parents, transforms, references
        if snapshot.collections[snapshot.rootCollectionID] == nil {
            errors.append(CLIDiagnostic(
                code: "scene.missing_root_collection",
                severity: .error,
                message: "Root collection \(snapshot.rootCollectionID.uuidString) is missing.",
                member: "scene.json",
                entity: snapshot.rootCollectionID.uuidString,
                suggestedAction: "Repair scene collection references."
            ))
            hasStructuralOrInputError = true
        }

        for cid in snapshot.collections.keys.sorted() {
            var depth = 0
            var current = snapshot.collections[cid]?.parentID
            var visited = Set<CollectionID>([cid])
            while let pid = current {
                depth += 1
                if depth > StorageLimits.default.maxHierarchyDepth {
                    errors.append(CLIDiagnostic(
                        code: "scene.collection_depth_exceeded",
                        severity: .error,
                        message: "Collection hierarchy depth exceeds limit (\(StorageLimits.default.maxHierarchyDepth)).",
                        member: "scene.json",
                        entity: cid.uuidString,
                        suggestedAction: "Flatten nested collections."
                    ))
                    hasStructuralOrInputError = true
                    break
                }
                if !visited.insert(pid).inserted {
                    errors.append(CLIDiagnostic(
                        code: "scene.collection_cycle",
                        severity: .error,
                        message: "Collection hierarchy cycle detected at \(cid.uuidString).",
                        member: "scene.json",
                        entity: cid.uuidString,
                        suggestedAction: "Remove cyclic parent reference."
                    ))
                    hasStructuralOrInputError = true
                    break
                }
                guard let parent = snapshot.collections[pid] else {
                    errors.append(CLIDiagnostic(
                        code: "scene.missing_parent_collection",
                        severity: .error,
                        message: "Collection \(cid.uuidString) references missing parent collection \(pid.uuidString).",
                        member: "scene.json",
                        entity: cid.uuidString,
                        suggestedAction: "Reassign a valid parent collection."
                    ))
                    hasStructuralOrInputError = true
                    break
                }
                current = parent.parentID
            }
        }

        let orderedObjectIDs = EntityResolver.orderedObjects(in: snapshot)
        for oid in orderedObjectIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            if snapshot.collections[obj.collectionID] == nil {
                errors.append(CLIDiagnostic(
                    code: "scene.missing_collection",
                    severity: .error,
                    message: "Object '\(obj.name)' references missing collection \(obj.collectionID.uuidString).",
                    member: "scene.json",
                    entity: oid.uuidString,
                    suggestedAction: "Move '\(obj.name)' to a valid collection."
                ))
                hasStructuralOrInputError = true
            }

            // Object parent cycle & depth check
            var depth = 0
            var currentParent = obj.parentID
            var visited = Set<ObjectID>([oid])
            while let pid = currentParent {
                depth += 1
                if depth > StorageLimits.default.maxHierarchyDepth {
                    errors.append(CLIDiagnostic(
                        code: "scene.hierarchy_depth_exceeded",
                        severity: .error,
                        message: "Object '\(obj.name)' exceeds maximum hierarchy depth (\(StorageLimits.default.maxHierarchyDepth)).",
                        member: "scene.json",
                        entity: oid.uuidString,
                        suggestedAction: "Reduce nesting depth in the scene graph."
                    ))
                    hasStructuralOrInputError = true
                    break
                }
                if !visited.insert(pid).inserted {
                    errors.append(CLIDiagnostic(
                        code: "scene.hierarchy_cycle",
                        severity: .error,
                        message: "Transform hierarchy cycle detected involving '\(obj.name)'.",
                        member: "scene.json",
                        entity: oid.uuidString,
                        suggestedAction: "Break the parent-child cycle."
                    ))
                    hasStructuralOrInputError = true
                    break
                }
                guard let parentObj = snapshot.objects[pid] else {
                    errors.append(CLIDiagnostic(
                        code: "scene.missing_parent",
                        severity: .error,
                        message: "Object '\(obj.name)' references missing parent \(pid.uuidString).",
                        member: "scene.json",
                        entity: oid.uuidString,
                        suggestedAction: "Clear or fix the parent reference."
                    ))
                    hasStructuralOrInputError = true
                    break
                }
                currentParent = parentObj.parentID
            }

            do {
                try obj.transform.validate()
            } catch {
                errors.append(CLIDiagnostic(
                    code: "scene.invalid_transform",
                    severity: .error,
                    message: "Object '\(obj.name)' has invalid transform: \(error.localizedDescription)",
                    member: "scene.json",
                    entity: oid.uuidString,
                    suggestedAction: "Fix non-finite or zero-scale transform components."
                ))
                hasStructuralOrInputError = true
            }

            if case .mesh(let meshData) = obj.kind {
                if snapshot.meshes[meshData.meshID] == nil {
                    errors.append(CLIDiagnostic(
                        code: "scene.missing_mesh",
                        severity: .error,
                        message: "Object '\(obj.name)' references missing mesh \(meshData.meshID.uuidString).",
                        member: "meshes/\(meshData.meshID.uuidString).mpmesh",
                        entity: oid.uuidString,
                        suggestedAction: "Reassign a valid mesh."
                    ))
                    hasStructuralOrInputError = true
                }
                for slot in meshData.materialSlots {
                    if let matID = slot, snapshot.materials[matID] == nil {
                        errors.append(CLIDiagnostic(
                            code: "scene.missing_material",
                            severity: .error,
                            message: "Object '\(obj.name)' references missing material \(matID.uuidString).",
                            member: "materials/\(matID.uuidString).json",
                            entity: oid.uuidString,
                            suggestedAction: "Reassign or clear the missing material slot."
                        ))
                        hasStructuralOrInputError = true
                    }
                }
            }
        }

        // 4. Validate all material image references
        for matID in snapshot.materials.keys.sorted() {
            let mat = snapshot.materials[matID]!
            for imgID in mat.referencedImageIDs.sorted() {
                if snapshot.images[imgID] == nil {
                    errors.append(CLIDiagnostic(
                        code: "doc.missing_image",
                        severity: .error,
                        message: "Material '\(mat.name)' references missing image \(imgID.uuidString).",
                        member: "materials/\(matID.uuidString).json",
                        entity: imgID.uuidString,
                        suggestedAction: "Relink or remove the missing texture binding."
                    ))
                    hasStructuralOrInputError = true
                }
            }
        }

        // 5. Validate every base mesh topology via PolyGeometry
        for meshID in snapshot.meshes.keys.sorted() {
            let mesh = snapshot.meshes[meshID]!
            let member = "meshes/\(meshID.uuidString).mpmesh"
            if mesh.isReadOnlyPreview {
                errors.append(CLIDiagnostic(
                    code: "geo.read_only_mesh",
                    severity: .error,
                    message: "Mesh \(meshID.uuidString) failed manifold validation and is read-only.",
                    member: member,
                    entity: meshID.uuidString,
                    suggestedAction: "Repair non-manifold topology before final delivery."
                ))
                hasStructuralOrInputError = true
                continue
            }
            let validation = mesh.validate()
            if !validation.isValid {
                hasStructuralOrInputError = true
                if validation.diagnostics.isEmpty {
                    errors.append(CLIDiagnostic(
                        code: "geo.invalid_mesh",
                        severity: .error,
                        message: "Mesh \(meshID.uuidString) failed topology validation: \(validation.status.description).",
                        member: member,
                        entity: meshID.uuidString,
                        suggestedAction: "Inspect and repair mesh topology in MacPoly."
                    ))
                } else {
                    for d in validation.diagnostics {
                        errors.append(CLIDiagnostic(from: d, member: member))
                    }
                }
            }
        }

        // 6. Validate animation clips & tracks
        let sortedClips = snapshot.clips.values.sorted { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
        for clip in sortedClips {
            let member = "clips/\(clip.id.uuidString).json"
            if !(TimeClock.minFPS...TimeClock.maxFPS).contains(clip.fps) {
                errors.append(CLIDiagnostic(
                    code: "anim.invalid_fps",
                    severity: .error,
                    message: "Clip '\(clip.name)' has invalid fps \(clip.fps) (expected 1...120).",
                    member: member,
                    entity: clip.id.uuidString,
                    suggestedAction: "Set clip frame rate between 1 and 120 fps."
                ))
                hasStructuralOrInputError = true
            }
            if clip.endFrame < clip.startFrame {
                errors.append(CLIDiagnostic(
                    code: "anim.invalid_frame_range",
                    severity: .error,
                    message: "Clip '\(clip.name)' endFrame (\(clip.endFrame)) is less than startFrame (\(clip.startFrame)).",
                    member: member,
                    entity: clip.id.uuidString,
                    suggestedAction: "Ensure startFrame <= endFrame."
                ))
                hasStructuralOrInputError = true
            }
            for track in clip.tracks {
                let missing: String?
                switch track.target {
                case .jointTranslation(let skeleton, let joint), .jointRotation(let skeleton, let joint), .jointScale(let skeleton, let joint):
                    let exists = snapshot.skeletons[skeleton]?.joints.contains { $0.id == joint } == true
                    missing = exists ? nil : "joint \(joint.uuidString) on skeleton \(skeleton.uuidString)"
                case .shapeKeyWeight(let object, let shape):
                    let exists = snapshot.objects[object]?.kind.meshData?.shapeKeys.contains { $0.id == shape } == true
                    missing = exists ? nil : "shape key \(shape.uuidString) on object \(object.uuidString)"
                case .objectTranslation(let object), .objectRotation(let object), .objectScale(let object),
                     .lightIntensity(let object), .cameraFocalLength(let object):
                    missing = snapshot.objects[object] == nil ? "object \(object.uuidString)" : nil
                }
                if let missing {
                    errors.append(CLIDiagnostic(
                        code: "anim.missing_target",
                        severity: .error,
                        message: "Track \(track.id.uuidString) in clip '\(clip.name)' targets missing \(missing).",
                        member: member,
                        entity: track.id.uuidString,
                        suggestedAction: "Remove orphaned animation track."
                    ))
                    hasStructuralOrInputError = true
                }
                if case .objectScale = track.target {
                    let scaleErrors = AnimationEvaluator.validateScaleTrack(track)
                    for d in scaleErrors {
                        errors.append(CLIDiagnostic(from: d, member: member))
                        hasStructuralOrInputError = true
                    }
                }
            }
        }

        // 7. Full-quality scene evaluation at rest pose and across every clip (CPU-only, NO Metal required!)
        let evaluator = SceneEvaluator()
        var evaluationPassed = true
        var seenDiagKeys = Set<String>()

        func recordEvaluationPacket(_ packet: RenderPacket, frame: Int?) {
            for inst in packet.instances where inst.hasInvalidModifier {
                evaluationPassed = false
                hasModifierFailure = true
            }
            if packet.hasBlockingErrors {
                evaluationPassed = false
            }
            for diag in packet.diagnostics {
                let dedupeKey = "\(diag.code)|\(diag.severity.rawValue)|\(diag.message)|\(diag.targetEntity ?? "")"
                guard seenDiagKeys.insert(dedupeKey).inserted else { continue }
                let cliDiag = CLIDiagnostic(from: diag, frame: frame)
                if diag.severity == .error {
                    if CLIErrorMapper.isModifierDiagnosticCode(diag.code) {
                        hasModifierFailure = true
                    } else {
                        hasStructuralOrInputError = true
                    }
                    errors.append(cliDiag)
                } else if diag.severity == .warning {
                    warnings.append(cliDiag)
                }
            }
        }

        // Rest pose evaluation
        let restPacket = evaluator.evaluate(snapshot: snapshot, clipID: nil, frame: 0, quality: .full)
        recordEvaluationPacket(restPacket, frame: nil)

        // Evaluate every clip at key boundary frames
        for clip in sortedClips {
            var sampleFrames: [Int] = [clip.startFrame, clip.endFrame]
            let mid = clip.startFrame + (clip.endFrame - clip.startFrame) / 2
            if !sampleFrames.contains(mid) { sampleFrames.append(mid) }
            if let terminal = clip.terminalKeyFrame, !sampleFrames.contains(terminal) {
                sampleFrames.append(terminal)
            }
            for f in sampleFrames.sorted() {
                let pkt = evaluator.evaluate(snapshot: snapshot, clipID: clip.id, frame: f, quality: .full)
                recordEvaluationPacket(pkt, frame: f)
            }
        }

        let isValid = errors.isEmpty && evaluationPassed && resourceHealthy
        let exitCode: CLIExitCode
        if isValid {
            exitCode = .ok
        } else if hasStructuralOrInputError {
            exitCode = .invalidInput
        } else if hasModifierFailure {
            exitCode = .unsupportedOrUnapprovedLoss
        } else {
            exitCode = .invalidInput
        }

        let payload = ValidateResultPayload(
            valid: isValid,
            schemaVersion: "\(manifest.major).\(manifest.minor)",
            checkedMembers: manifest.inventory.count + 1,
            checkedObjects: snapshot.objects.count,
            checkedMeshes: snapshot.meshes.count,
            checkedClips: snapshot.clips.count,
            evaluationPassed: evaluationPassed,
            resourceHealthy: resourceHealthy
        )

        let envelope = CLIEnvelope(
            command: .validate,
            status: isValid ? .ok : .error,
            exitCode: exitCode,
            documentHash: documentHash,
            outputs: [],
            warnings: warnings,
            errors: errors,
            result: .validate(payload)
        )

        CLIIO.emitEnvelope(envelope, jsonMode: options.json) {
            "VALID: \(options.packagePath) (schema \(payload.schemaVersion), members=\(payload.checkedMembers), objects=\(payload.checkedObjects), meshes=\(payload.checkedMeshes), clips=\(payload.checkedClips), hash=\(documentHash))"
        }
        return exitCode
    }
}

// MARK: - `macpoly inspect` (AUTO-01, works WITHOUT Metal)

internal enum InspectCommand {
    static func run(_ options: InspectOptions) -> CLIExitCode {
        let loaded: PackageLoadResult
        let documentHash: String
        do {
            (loaded, documentHash) = try PackageLoader.load(packagePath: options.packagePath, command: .inspect)
        } catch let failure as CLIFailure {
            CLIIO.emitEnvelope(failure.envelope, jsonMode: options.json)
            return failure.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .inspect,
                status: .error,
                exitCode: .invalidInput,
                errors: [CLIDiagnostic(code: "cli.unexpected_error", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        let snapshot = loaded.snapshot
        let manifest = loaded.manifest
        let evaluator = SceneEvaluator()
        let includePose = options.frame != nil || options.clipQuery != nil
        let clipID: ClipID?
        do {
            clipID = try options.clipQuery.map {
                try EntityResolver.resolveClip(query: $0, in: snapshot, command: .inspect, documentHash: documentHash).id
            } ?? snapshot.renderSettings.activeClipID
        } catch let failure as CLIFailure {
            CLIIO.emitEnvelope(failure.envelope, jsonMode: options.json)
            return failure.exitCode
        } catch {
            let env = CLIEnvelope(command: .inspect, status: .error, exitCode: .invalidInput,
                errors: [CLIDiagnostic(code: "cli.resolve_error", severity: .error, message: error.localizedDescription)])
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }
        let frame = options.frame ?? 0
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: clipID, frame: frame, quality: .full)
        if includePose && packet.hasBlockingErrors {
            let env = CLIEnvelope(command: .inspect, status: .error, exitCode: .unsupportedOrUnapprovedLoss,
                documentHash: documentHash, errors: packet.diagnostics.filter { $0.severity == .error }.map {
                    CLIDiagnostic(from: $0, frame: frame)
                })
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .unsupportedOrUnapprovedLoss
        }


        var warnings: [CLIDiagnostic] = []
        var missingImages: [String] = []
        var corruptMembers: [String] = []

        for diag in loaded.diagnostics {
            if diag.code == "STORAGE_IMAGE_MISSING" {
                if let entity = diag.targetEntity, let img = ImageID(uuidString: entity).flatMap({ snapshot.images[$0] }) {
                    missingImages.append(img.originalRelativePath ?? img.name)
                } else {
                    missingImages.append(diag.targetEntity ?? diag.message)
                }
                warnings.append(CLIDiagnostic(
                    code: diag.code,
                    severity: .warning,
                    message: diag.message,
                    entity: diag.targetEntity,
                    suggestedAction: diag.suggestedAction
                ))
            } else if diag.code == "STORAGE_IMAGE_CORRUPT" {
                if let entity = diag.targetEntity, let img = ImageID(uuidString: entity).flatMap({ snapshot.images[$0] }) {
                    corruptMembers.append(img.originalRelativePath ?? img.name)
                } else {
                    corruptMembers.append(diag.targetEntity ?? diag.message)
                }
                warnings.append(CLIDiagnostic(
                    code: diag.code,
                    severity: .warning,
                    message: diag.message,
                    entity: diag.targetEntity,
                    suggestedAction: diag.suggestedAction
                ))
            } else if diag.severity == .warning || diag.severity == .error {
                warnings.append(CLIDiagnostic(
                    code: diag.code,
                    severity: .warning,
                    message: diag.message,
                    entity: diag.targetEntity,
                    suggestedAction: diag.suggestedAction
                ))
            }
        }

        // Also include any broken images not already listed via diagnostics
        for img in snapshot.images.values.sorted(by: { $0.id < $1.id }) where img.isMissingOrCorrupt {
            let label = img.originalRelativePath ?? img.name
            if !missingImages.contains(label) && !corruptMembers.contains(label) {
                missingImages.append(label)
            }
        }

        let resourceHealth = InspectResourceHealthPayload(
            healthy: missingImages.isEmpty && corruptMembers.isEmpty && !loaded.requiresRepair,
            missingImages: missingImages.sorted(),
            corruptMembers: corruptMembers.sorted()
        )

        // Clips in deterministic order
        let clips: [InspectClipPayload] = snapshot.clips.values
            .sorted { lhs, rhs in
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.id < rhs.id
            }
            .map { clip in
                InspectClipPayload(
                    id: clip.id.uuidString,
                    name: clip.name,
                    fps: clip.fps,
                    startFrame: clip.startFrame,
                    endFrame: clip.endFrame,
                    terminalFrame: clip.terminalKeyFrame,
                    terminalKeyFrame: clip.terminalKeyFrame
                )
            }

        // Cameras in authored scene order
        let activeCamID = snapshot.renderSettings.activeCameraID
        let cameras: [InspectCameraPayload] = EntityResolver.orderedObjects(in: snapshot).compactMap { oid in
            guard let obj = snapshot.objects[oid], case .camera(let cam) = obj.kind else { return nil }
            switch cam.projection {
            case .perspective(let fl):
                return InspectCameraPayload(
                    id: oid.uuidString,
                    name: obj.name,
                    projection: "perspective",
                    active: oid == activeCamID,
                    focalLengthMM: packet.evaluatedPose.cameraFocalLengths[oid] ?? fl,
                    orthographicWidth: nil
                )
            case .orthographic(let w):
                return InspectCameraPayload(
                    id: oid.uuidString,
                    name: obj.name,
                    projection: "orthographic",
                    active: oid == activeCamID,
                    focalLengthMM: nil,
                    orthographicWidth: w
                )
            }
        }

        let counts = InspectCountsPayload(
            collections: snapshot.collections.count,
            objects: snapshot.objects.count,
            meshes: snapshot.meshes.count,
            materials: snapshot.materials.count,
            images: snapshot.images.count,
            clips: snapshot.clips.count,
            evaluatedTriangles: packet.stats.visibleTriangleCount
        )

        var payload = InspectResultPayload(
            format: manifest.format,
            major: manifest.major,
            minor: manifest.minor,
            documentUUID: manifest.documentID.uuidString,
            generation: manifest.generation,
            counts: counts,
            bounds: InspectBoundsPayload(bounds: packet.sceneBounds),
            clips: clips,
            cameras: cameras,
            resourceHealth: resourceHealth,
            semanticHash: documentHash
        )

        if includePose {
            var bounds: [ObjectID: BoundingBox3d] = [:]
            for instance in packet.instances { bounds[instance.objectID] = instance.worldBounds }
            let objects: [InspectPosePayload.Object] = EntityResolver.orderedObjects(in: snapshot).compactMap { id in
                guard let object = snapshot.objects[id], let matrix = packet.worldMatrices[id] else { return nil }
                let flat = (0..<4).flatMap { column in (0..<4).map { row in matrix[column][row] } }
                return InspectPosePayload.Object(id: id.uuidString, name: object.name,
                    worldPosition: Array(flat[12...14]), worldMatrixColumnMajor: flat,
                    bounds: InspectBoundsPayload(bounds: bounds[id] ?? .empty))
            }
            payload.pose = InspectPosePayload(frame: frame, tick: packet.evaluatedTick, clipID: clipID?.uuidString, objects: objects)
        }

        let envelope = CLIEnvelope(
            command: .inspect,
            status: .ok,
            exitCode: .ok,
            documentHash: documentHash,
            outputs: [],
            warnings: warnings,
            errors: [],
            result: .inspect(payload)
        )

        CLIIO.emitEnvelope(envelope, jsonMode: options.json) {
            var lines: [String] = []
            if let pose = payload.pose {
                lines.append("Evaluated frame \(pose.frame) at tick \(pose.tick)")
                for obj in pose.objects { lines.append("\(obj.name) world position \(obj.worldPosition)") }
            }
            lines.append("Package: \(options.packagePath)")
            lines.append("Format: \(payload.format) v\(payload.major).\(payload.minor) (generation \(payload.generation))")
            lines.append("Document UUID: \(payload.documentUUID)")
            lines.append("Document Hash: \(payload.semanticHash)")
            lines.append("Counts: collections=\(counts.collections), objects=\(counts.objects), meshes=\(counts.meshes), materials=\(counts.materials), images=\(counts.images), clips=\(counts.clips), triangles=\(counts.evaluatedTriangles)")
            if payload.bounds.valid {
                lines.append("Bounds: min=(\(payload.bounds.min.map { String(format: "%.4f", $0) }.joined(separator: ", "))) max=(\(payload.bounds.max.map { String(format: "%.4f", $0) }.joined(separator: ", ")))")
            } else {
                lines.append("Bounds: empty")
            }
            lines.append("Cameras (\(cameras.count)): " + (cameras.isEmpty ? "none" : cameras.map { "\($0.name) [\($0.id), \($0.projection)\($0.active ? ", active" : "")]" }.joined(separator: "; ")))
            lines.append("Clips (\(clips.count)): " + (clips.isEmpty ? "none" : clips.map { "\($0.name) [\($0.id), \($0.fps)fps, \($0.startFrame)...\($0.endFrame)\($0.terminalFrame.map { ", terminal=\($0)" } ?? "")]" }.joined(separator: "; ")))
            lines.append("Resource Health: \(resourceHealth.healthy ? "healthy" : "degraded (missing=\(resourceHealth.missingImages.count), corrupt=\(resourceHealth.corruptMembers.count))")")
            return lines.joined(separator: "\n")
        }
        return .ok
    }
}
