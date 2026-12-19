import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

// MARK: - Top-Level Forwarding Helpers

public func preflightGLBExport(
    snapshot: DocumentSnapshot,
    options: GLBExportOptions = GLBExportOptions()
) -> ExchangeConversionReport {
    GLBExporter.preflightGLBExport(snapshot: snapshot, options: options)
}

public func exportGLB(
    snapshot: DocumentSnapshot,
    options: GLBExportOptions = GLBExportOptions()
) throws -> (data: Data, report: ExchangeConversionReport) {
    try GLBExporter.exportGLB(snapshot: snapshot, options: options)
}

public func exportGLB(
    snapshot: DocumentSnapshot,
    to url: URL,
    options: GLBExportOptions = GLBExportOptions()
) throws -> ExchangeConversionReport {
    try GLBExporter.exportGLB(snapshot: snapshot, to: url, options: options)
}

// MARK: - GLBExporter (IO-01)

public enum GLBExporter {
    public static let glbMagic: UInt32 = 0x46546C67        // "glTF"
    public static let glbVersion: UInt32 = 2
    public static let chunkTypeJSON: UInt32 = 0x4E4F534A   // "JSON"
    public static let chunkTypeBIN: UInt32 = 0x004E4942    // "BIN\0"

    private static let translationBakeTolerance: Double = 0.0001 // 0.1 mm
    private static let rotationBakeToleranceDegrees: Double = 0.1
    private static let scaleBakeTolerance: Double = 0.0001
    private static let maxBakeRecursionDepth: Int = 12

    // MARK: - Public Entry Points

    public static func preflightGLBExport(
        snapshot: DocumentSnapshot,
        options: GLBExportOptions = GLBExportOptions()
    ) -> ExchangeConversionReport {
        prepareExportPlan(snapshot: snapshot, options: options).report
    }

    public static func exportGLB(
        snapshot: DocumentSnapshot,
        options: GLBExportOptions = GLBExportOptions()
    ) throws -> (data: Data, report: ExchangeConversionReport) {
        let plan = prepareExportPlan(snapshot: snapshot, options: options)
        let report = plan.report

        if report.isBlocked {
            throw ExchangeError.blocked(report)
        }
        let unapproved = report.requiredLossCodes.subtracting(options.approvedLosses)
        if !unapproved.isEmpty {
            throw ExchangeError.unapprovedLosses(unapproved, report)
        }

        let data = try encodeGLB(plan: plan)
        return (data: data, report: report)
    }

    public static func exportGLB(
        snapshot: DocumentSnapshot,
        to url: URL,
        options: GLBExportOptions = GLBExportOptions()
    ) throws -> ExchangeConversionReport {
        let (data, report) = try exportGLB(snapshot: snapshot, options: options)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw ExchangeError.ioFailure("Failed to write GLB to '\(url.path)': \(error.localizedDescription)")
        }
        return report
    }

    // MARK: - Export Planning & Preflight

    private struct ExportNodePlan {
        let objectID: ObjectID
        let uniqueName: String
        let parentID: ObjectID?
        let childIDs: [ObjectID]
        let localTransform: Transform
        let isAncestorOnlyEmpty: Bool
        let meshContentKey: String?
        let materialSlots: [MaterialID?]
        let cameraData: CameraData?
        let evaluatedFocalLengthMM: Double?
    }

    private enum BakedTrackValues {
        case vec3([SIMD3<Float>])
        case quat([SIMD4<Float>])
    }

    private struct BakedTrackPlan {
        let targetObjectID: ObjectID
        let path: String // "translation" | "rotation" | "scale"
        let interpolation: String // "STEP" | "LINEAR"
        let times: [Float]
        let values: BakedTrackValues
    }

    private struct BakedClipPlan {
        let name: String
        let tracks: [BakedTrackPlan]
    }

    private struct ExportPlan {
        let snapshot: DocumentSnapshot
        let options: GLBExportOptions
        let packet: RenderPacket
        let orderedNodeIDs: [ObjectID]
        let nodes: [ObjectID: ExportNodePlan]
        let rootNodeIDs: [ObjectID]
        let clips: [BakedClipPlan]
        let report: ExchangeConversionReport
    }

    private static func prepareExportPlan(
        snapshot: DocumentSnapshot,
        options: GLBExportOptions
    ) -> ExportPlan {
        var losses: [ExchangeLossItem] = []
        var informationalNotes: [String] = []
        var warnings: [DiagnosticItem] = []
        var errors: [DiagnosticItem] = []

        // 1. Evaluate scene at full quality (GEO-03: never use reduced viewport levels for export)
        let evaluator = options.evaluator ?? SceneEvaluator()
        let evalClipID: ClipID?
        let evalFrame: Int
        if let frame = options.currentPoseFrame {
            evalClipID = options.clipID ?? snapshot.renderSettings.activeClipID
            evalFrame = frame
        } else {
            evalClipID = nil
            evalFrame = 0
        }

        let packet = evaluator.evaluate(
            snapshot: snapshot,
            clipID: evalClipID,
            frame: evalFrame,
            quality: .full
        )

        let instancesByID: [ObjectID: RenderInstance] = Dictionary(
            uniqueKeysWithValues: packet.instances.map { ($0.objectID, $0) }
        )

        // 2. Determine exportable object scope in deterministic scene order
        let allOrderedIDs = orderedObjectIDs(in: snapshot)
        let scopeIDs: Set<ObjectID>
        if let selected = options.selectedObjectIDs {
            var expanded = Set<ObjectID>()
            for oid in selected where snapshot.objects[oid] != nil {
                expanded.insert(oid)
                for desc in snapshot.descendantObjectIDs(of: oid) {
                    expanded.insert(desc)
                }
            }
            scopeIDs = expanded
        } else {
            scopeIDs = Set(allOrderedIDs)
        }

        // Partition into actively exported non-light objects, omitted lights, and hidden warnings
        var activeExportIDs = Set<ObjectID>()
        var omittedLightNames: [String] = []
        var hiddenIncludedNames: [String] = []
        var hiddenSkippedNames: [String] = []

        for oid in allOrderedIDs where scopeIDs.contains(oid) {
            guard let obj = snapshot.objects[oid] else { continue }
            let renderVis = snapshot.effectiveRenderVisible(objectID: oid)
            let viewportVis = snapshot.effectiveViewportVisible(objectID: oid)

            if case .light = obj.kind {
                if renderVis {
                    omittedLightNames.append(obj.name)
                }
                continue
            }

            guard renderVis else { continue }

            if !viewportVis {
                if options.includeHiddenRenderEnabled {
                    hiddenIncludedNames.append(obj.name)
                    warnings.append(DiagnosticItem(
                        code: "GLB_HIDDEN_RENDER_INCLUDED",
                        severity: .warning,
                        message: "Object '\(obj.name)' is hidden in the viewport but render-enabled; it will be included in the GLB export.",
                        targetEntity: oid.uuidString,
                        suggestedAction: "Disable render visibility or uncheck Include Hidden Render-Enabled Objects if it should be excluded."
                    ))
                } else {
                    hiddenSkippedNames.append(obj.name)
                    continue
                }
            }

            activeExportIDs.insert(oid)
        }

        if !hiddenSkippedNames.isEmpty {
            informationalNotes.append(
                "Excluded \(hiddenSkippedNames.count) viewport-hidden object(s): \(hiddenSkippedNames.joined(separator: ", "))."
            )
        }

        // Pull in required transform ancestors as empty nodes
        var includedIDs = activeExportIDs
        var ancestorOnlyIDs = Set<ObjectID>()
        for oid in activeExportIDs {
            var currentParent = snapshot.objects[oid]?.parentID
            var visited = Set<ObjectID>([oid])
            while let pid = currentParent, visited.insert(pid).inserted, let parentObj = snapshot.objects[pid] {
                if !includedIDs.contains(pid) {
                    includedIDs.insert(pid)
                    ancestorOnlyIDs.insert(pid)
                }
                currentParent = parentObj.parentID
            }
        }

        // 3. Check lighting loss (lights or studio/ambient environment)
        let hasEnvironmentLighting = snapshot.environment.studioPreviewOverride
            || (snapshot.environment.preset != .transparent && snapshot.environment.ambientIntensity > 0.0)
            || abs(snapshot.environment.exposureStops) > 1e-9

        if !omittedLightNames.isEmpty || hasEnvironmentLighting {
            var affected = omittedLightNames
            if hasEnvironmentLighting {
                affected.append("Environment (\(snapshot.environment.preset.rawValue))")
            }
            let detail: String
            if !omittedLightNames.isEmpty && hasEnvironmentLighting {
                detail = "glTF 2.0 core export omits \(omittedLightNames.count) scene light(s) and the \(snapshot.environment.preset.rawValue) studio environment."
            } else if !omittedLightNames.isEmpty {
                detail = "glTF 2.0 core export omits \(omittedLightNames.count) scene light(s)."
            } else {
                detail = "glTF 2.0 core export omits the \(snapshot.environment.preset.rawValue) studio environment lighting."
            }
            losses.append(ExchangeLossItem(
                code: .lighting,
                message: detail,
                affectedEntities: affected
            ))
        }

        // 4. Validate exported objects, meshes, modifiers, materials, images, transforms, and UVs
        var nameAllocator = UniqueNameAllocator()
        var orderedExportIDs: [ObjectID] = []
        var nodes: [ObjectID: ExportNodePlan] = [:]
        var rootNodeIDs: [ObjectID] = []

        var objectsWithEvaluatedModifiers: [String] = []
        var meshesWithUVPins: [String] = []
        var checkedMaterialIDs = Set<MaterialID>()
        var unsupportedMaterialEntities: [String] = []
        var checkedMeshPinIDs = Set<String>()

        // Preserve deterministic scene order
        for oid in allOrderedIDs where includedIDs.contains(oid) {
            orderedExportIDs.append(oid)
        }

        // Compute children lists preserving authored sibling order
        var childrenMap: [ObjectID: [ObjectID]] = [:]
        for oid in orderedExportIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            if let pid = obj.parentID, includedIDs.contains(pid) {
                childrenMap[pid, default: []].append(oid)
            } else {
                rootNodeIDs.append(oid)
            }
        }
        // Sort children by childOrder then scene order for strict determinism
        let sceneIndexByID = Dictionary(uniqueKeysWithValues: orderedExportIDs.enumerated().map { ($0.element, $0.offset) })
        for (pid, kids) in childrenMap {
            childrenMap[pid] = kids.sorted { a, b in
                let oa = snapshot.objects[a]?.childOrder ?? 0
                let ob = snapshot.objects[b]?.childOrder ?? 0
                if oa != ob { return oa < ob }
                return (sceneIndexByID[a] ?? 0) < (sceneIndexByID[b] ?? 0)
            }
        }

        for oid in orderedExportIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            let uniqueName = nameAllocator.allocate(obj.name, fallback: "Node")
            let isAncestorEmpty = ancestorOnlyIDs.contains(oid)
            let localTransform: Transform
            if options.currentPoseFrame != nil {
                localTransform = packet.evaluatedPose.objectTransforms[oid] ?? obj.transform
            } else {
                localTransform = obj.transform
            }

            do {
                try localTransform.validate()
            } catch {
                errors.append(DiagnosticItem(
                    code: "GLB_INVALID_TRANSFORM",
                    severity: .error,
                    message: "Object '\(obj.name)' has an invalid local transform: \(error.localizedDescription)",
                    targetEntity: oid.uuidString,
                    suggestedAction: "Fix non-finite or degenerate scale values before exporting."
                ))
            }

            var meshContentKey: String? = nil
            var materialSlots: [MaterialID?] = []
            var cameraData: CameraData? = nil
            var evaluatedFocalLength: Double? = nil

            if !isAncestorEmpty {
                switch obj.kind {
                case .empty:
                    break

                case .light:
                    break

                case .camera(let cam):
                    cameraData = cam
                    if case .perspective(let restFL) = cam.projection {
                        if options.currentPoseFrame != nil {
                            evaluatedFocalLength = packet.evaluatedPose.cameraFocalLengths[oid] ?? restFL
                        } else {
                            evaluatedFocalLength = restFL
                        }
                    }

                case .mesh(let meshData):
                    materialSlots = meshData.materialSlots

                    guard let baseMesh = snapshot.meshes[meshData.meshID] else {
                        errors.append(DiagnosticItem(
                            code: "GLB_MISSING_MESH",
                            severity: .error,
                            message: "Object '\(obj.name)' references missing mesh \(meshData.meshID.uuidString).",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Reassign a valid mesh before exporting."
                        ))
                        break
                    }

                    if baseMesh.isReadOnlyPreview {
                        errors.append(DiagnosticItem(
                            code: "GLB_READ_ONLY_MESH",
                            severity: .error,
                            message: "Object '\(obj.name)' uses an unvalidated read-only preview mesh and cannot be exported.",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Repair the mesh so it passes manifold validation before exporting."
                        ))
                        break
                    }

                    guard let instance = instancesByID[oid] else {
                        errors.append(DiagnosticItem(
                            code: "GLB_EVALUATION_MISSING",
                            severity: .error,
                            message: "Object '\(obj.name)' failed display evaluation or triangulation.",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Inspect geometry and modifier diagnostics for '\(obj.name)'."
                        ))
                        break
                    }

                    if instance.hasInvalidModifier {
                        let failModName = instance.firstFailingModifierID
                            .flatMap { mid in meshData.modifiers.first(where: { $0.id == mid })?.name }
                            ?? "modifier"
                        errors.append(DiagnosticItem(
                            code: "GLB_INVALID_MODIFIER_STACK",
                            severity: .error,
                            message: "Modifier '\(failModName)' on '\(obj.name)' failed evaluation. Export is blocked to avoid exporting stale geometry.",
                            targetEntity: (instance.firstFailingModifierID?.uuidString) ?? oid.uuidString,
                            suggestedAction: "Fix or disable the failing modifier on '\(obj.name)' before exporting."
                        ))
                        break
                    }

                    guard let evalMesh = packet.meshes[instance.contentKey] else {
                        errors.append(DiagnosticItem(
                            code: "GLB_MISSING_EVALUATED_MESH",
                            severity: .error,
                            message: "Evaluated mesh data unavailable for '\(obj.name)'.",
                            targetEntity: oid.uuidString
                        ))
                        break
                    }

                    if instance.hasNegativeScale {
                        warnings.append(DiagnosticItem(
                            code: "GLB_NEGATIVE_SCALE_INSTANCE",
                            severity: .warning,
                            message: "Object '\(obj.name)' has a negative-determinant world transform; winding parity relies on glTF 2.0 consumer handling.",
                            targetEntity: oid.uuidString,
                            suggestedAction: "Apply Scale to '\(obj.name)' if strict positive-determinant nodes are desired."
                        ))
                    }

                    if meshData.modifiers.contains(where: \.enabled) {
                        objectsWithEvaluatedModifiers.append(obj.name)
                    }

                    if checkedMeshPinIDs.insert(evalMesh.contentKey).inserted {
                        let pinFlag = UInt32(PG_CORNER_UV_PINNED.rawValue)
                        let hasPins = evalMesh.meshHandle.corners.contains { ($0.flags & pinFlag) != 0 }
                        if hasPins {
                            meshesWithUVPins.append(obj.name)
                        }
                    }

                    if evalMesh.displayMesh.indexCount > 0 {
                        meshContentKey = instance.contentKey
                    } else {
                        warnings.append(DiagnosticItem(
                            code: "GLB_EMPTY_MESH_OMITTED",
                            severity: .warning,
                            message: "Mesh on '\(obj.name)' has zero triangles; exported as an empty transform node.",
                            targetEntity: oid.uuidString
                        ))
                    }

                    // Validate materials & embedded images referenced by this object
                    for slot in meshData.materialSlots {
                        guard let matID = slot else { continue }
                        guard checkedMaterialIDs.insert(matID).inserted else { continue }
                        guard let mat = snapshot.materials[matID] else {
                            errors.append(DiagnosticItem(
                                code: "GLB_MISSING_MATERIAL",
                                severity: .error,
                                message: "Object '\(obj.name)' references missing material \(matID.uuidString).",
                                targetEntity: oid.uuidString,
                                suggestedAction: "Reassign or clear the missing material slot."
                            ))
                            continue
                        }

                        // Check unsupported material factor states (out of [0, 1] range or non-finite)
                        let baseOutOfRange = !mat.baseColorFactor.isFinite
                            || mat.baseColorFactor.x < 0 || mat.baseColorFactor.x > 1
                            || mat.baseColorFactor.y < 0 || mat.baseColorFactor.y > 1
                            || mat.baseColorFactor.z < 0 || mat.baseColorFactor.z > 1
                            || mat.baseColorFactor.w < 0 || mat.baseColorFactor.w > 1
                        let emissiveOutOfRange = !mat.emissiveFactor.isFinite
                            || mat.emissiveFactor.x < 0 || mat.emissiveFactor.x > 1
                            || mat.emissiveFactor.y < 0 || mat.emissiveFactor.y > 1
                            || mat.emissiveFactor.z < 0 || mat.emissiveFactor.z > 1
                        let pbrOutOfRange = !mat.metallicFactor.isFinite || mat.metallicFactor < 0 || mat.metallicFactor > 1
                            || !mat.roughnessFactor.isFinite || mat.roughnessFactor < 0 || mat.roughnessFactor > 1
                            || !mat.normalScale.isFinite
                            || !mat.occlusionStrength.isFinite || mat.occlusionStrength < 0 || mat.occlusionStrength > 1
                        let alphaOutOfRange: Bool = {
                            if case .mask(let c) = mat.alphaMode {
                                return !c.isFinite || c < 0 || c > 1
                            }
                            return false
                        }()

                        if baseOutOfRange || emissiveOutOfRange || pbrOutOfRange || alphaOutOfRange {
                            unsupportedMaterialEntities.append(mat.name)
                        }

                        for imgID in mat.referencedImageIDs.sorted() {
                            guard let img = snapshot.images[imgID] else {
                                errors.append(DiagnosticItem(
                                    code: "GLB_MISSING_IMAGE",
                                    severity: .error,
                                    message: "Material '\(mat.name)' references missing image \(imgID.uuidString).",
                                    targetEntity: imgID.uuidString,
                                    suggestedAction: "Relink or remove the missing texture before exporting."
                                ))
                                continue
                            }
                            if img.isMissingOrCorrupt || img.encodedBytes.isEmpty {
                                errors.append(DiagnosticItem(
                                    code: "GLB_CORRUPT_IMAGE",
                                    severity: .error,
                                    message: "Material '\(mat.name)' uses missing or corrupt image '\(img.name)'.",
                                    targetEntity: imgID.uuidString,
                                    suggestedAction: "Relink or replace the corrupt image resource before exporting."
                                ))
                                continue
                            }
                            do {
                                _ = try ExchangeImageValidator.validateImageHeader(
                                    data: img.encodedBytes,
                                    expectedFormat: img.format
                                )
                            } catch {
                                errors.append(DiagnosticItem(
                                    code: "GLB_INVALID_IMAGE_BYTES",
                                    severity: .error,
                                    message: "Image '\(img.name)' in material '\(mat.name)' failed validation: \(error.localizedDescription)",
                                    targetEntity: imgID.uuidString,
                                    suggestedAction: "Replace the image with a valid PNG or JPEG (<= 8192 px per side)."
                                ))
                            }
                        }
                    }
                }
            }

            nodes[oid] = ExportNodePlan(
                objectID: oid,
                uniqueName: uniqueName,
                parentID: (obj.parentID != nil && includedIDs.contains(obj.parentID!)) ? obj.parentID : nil,
                childIDs: childrenMap[oid] ?? [],
                localTransform: localTransform,
                isAncestorOnlyEmpty: isAncestorEmpty,
                meshContentKey: meshContentKey,
                materialSlots: materialSlots,
                cameraData: cameraData,
                evaluatedFocalLengthMM: evaluatedFocalLength
            )
        }

        if !unsupportedMaterialEntities.isEmpty {
            losses.append(ExchangeLossItem(
                code: .materials,
                message: "Core glTF 2.0 requires clamping out-of-range material factors (e.g., HDR emissive/base color or scalar parameters outside [0, 1]).",
                affectedEntities: unsupportedMaterialEntities
            ))
        }

        if !objectsWithEvaluatedModifiers.isEmpty {
            informationalNotes.append(
                "Evaluated modifier stacks at full quality for \(objectsWithEvaluatedModifiers.joined(separator: ", ")); base edit cages remain in the native project."
            )
        }

        if !meshesWithUVPins.isEmpty {
            informationalNotes.append(
                "Removed native UV pin flags during export for \(meshesWithUVPins.joined(separator: ", ")); UV pins remain in the native project."
            )
        }

        // 5. Inspect & bake animations (IO-01 / ANIM-01)
        let sortedClips = snapshot.clips.values.sorted { a, b in
            if a.id == snapshot.renderSettings.activeClipID { return true }
            if b.id == snapshot.renderSettings.activeClipID { return false }
            if a.name != b.name { return a.name < b.name }
            return a.id < b.id
        }

        var opticsTrackEntities: [String] = []
        var animatedClipNames: [String] = []
        var bakedClips: [BakedClipPlan] = []
        var clipNameAllocator = UniqueNameAllocator()

        for clip in sortedClips {
            let hasAnyNonEmptyTrack = clip.tracks.contains { !$0.keyframes.isEmpty }
            if hasAnyNonEmptyTrack {
                animatedClipNames.append(clip.name)
            }

            for track in clip.tracks where !track.keyframes.isEmpty {
                switch track.target {
                case .cameraFocalLength(let oid), .lightIntensity(let oid):
                    let entityName = snapshot.objects[oid]?.name ?? oid.uuidString
                    opticsTrackEntities.append("\(clip.name):\(entityName)")
                case .objectTranslation, .objectRotation, .objectScale:
                    break
                }
            }

            if options.currentPoseFrame == nil {
                // Validate clip tracks targeting exported objects
                var bakedTracks: [BakedTrackPlan] = []
                let originTick = clipOriginTick(for: clip, includedIDs: includedIDs)

                for track in clip.tracks where !track.keyframes.isEmpty {
                    guard track.target.isTransformChannel else { continue }
                    let oid = track.target.objectID
                    guard includedIDs.contains(oid) else { continue }

                    if case .objectScale = track.target {
                        let scaleErrors = AnimationEvaluator.validateScaleTrack(track)
                        if !scaleErrors.isEmpty {
                            errors.append(contentsOf: scaleErrors)
                            continue
                        }
                    }

                    if case .objectRotation = track.target {
                        for key in track.keyframes where key.interpolation == .cubicHermite {
                            errors.append(DiagnosticItem(
                                code: "GLB_UNSUPPORTED_QUAT_CUBIC",
                                severity: .error,
                                message: "Clip '\(clip.name)' has unsupported cubic Hermite quaternion rotation on '\(snapshot.objects[oid]?.name ?? oid.uuidString)'.",
                                targetEntity: track.id.uuidString,
                                suggestedAction: "Switch rotation keys to Linear or Step interpolation."
                            ))
                        }
                    }

                    do {
                        let baked = try bakeOrExtractTrack(
                            track: track,
                            clip: clip,
                            originTick: originTick,
                            warnings: &warnings
                        )
                        bakedTracks.append(baked)
                    } catch {
                        errors.append(DiagnosticItem(
                            code: "GLB_ANIM_BAKE_FAILED",
                            severity: .error,
                            message: "Failed to bake animation track in clip '\(clip.name)': \(error.localizedDescription)",
                            targetEntity: track.id.uuidString,
                            suggestedAction: "Simplify extreme cubic tangent slopes or insert intermediate keyframes."
                        ))
                    }
                }

                if !bakedTracks.isEmpty {
                    let uniqueClipName = clipNameAllocator.allocate(clip.name, fallback: "Clip")
                    bakedClips.append(BakedClipPlan(name: uniqueClipName, tracks: bakedTracks))
                }
            }
        }

        if !opticsTrackEntities.isEmpty {
            losses.append(ExchangeLossItem(
                code: .optics,
                message: "glTF 2.0 core export omits animated camera focal length and light intensity curves.",
                affectedEntities: opticsTrackEntities
            ))
        }

        if options.currentPoseFrame != nil && !animatedClipNames.isEmpty {
            losses.append(ExchangeLossItem(
                code: .animation,
                message: "Current Pose export freezes frame \(options.currentPoseFrame!) and omits \(animatedClipNames.count) animation clip(s).",
                affectedEntities: animatedClipNames
            ))
        }

        let report = ExchangeConversionReport(
            losses: losses,
            informationalNotes: informationalNotes,
            warnings: warnings,
            errors: errors
        )

        return ExportPlan(
            snapshot: snapshot,
            options: options,
            packet: packet,
            orderedNodeIDs: orderedExportIDs,
            nodes: nodes,
            rootNodeIDs: rootNodeIDs,
            clips: bakedClips,
            report: report
        )
    }

    // MARK: - Animation Extraction & Bounded Linear Baking (IO-01 / ANIM-01)

    private static func clipOriginTick(for clip: AnimationClip, includedIDs: Set<ObjectID>) -> Int64 {
        var origin = clip.startTick
        for track in clip.tracks where track.target.isTransformChannel && includedIDs.contains(track.target.objectID) {
            if let first = track.keyframes.min(by: { $0.tick < $1.tick }), first.tick < origin {
                origin = first.tick
            }
        }
        return origin
    }

    private static func bakeOrExtractTrack(
        track: AnimationTrack,
        clip: AnimationClip,
        originTick: Int64,
        warnings: inout [DiagnosticItem]
    ) throws -> BakedTrackPlan {
        let keys = track.keyframes.sorted { $0.tick < $1.tick }
        guard !keys.isEmpty else {
            throw ExchangeError.invalidInput("Track has no keyframes.")
        }

        let oid = track.target.objectID
        let path: String
        switch track.target {
        case .objectTranslation: path = "translation"
        case .objectRotation: path = "rotation"
        case .objectScale: path = "scale"
        case .lightIntensity, .cameraFocalLength:
            throw ExchangeError.unsupportedFeature("Non-transform track cannot be exported to glTF.")
        }

        // Validate keyframe values are finite
        for k in keys {
            guard k.value.isFinite else {
                throw ExchangeError.invalidInput("Non-finite keyframe value at tick \(k.tick).")
            }
        }

        // Check if pure STEP or pure LINEAR (ignoring the last key's outgoing interpolation since it has no following segment)
        let segmentKeys = keys.count > 1 ? Array(keys.dropLast()) : keys
        let allStep = segmentKeys.allSatisfy { $0.interpolation == .step }
        let allLinear = segmentKeys.allSatisfy { $0.interpolation == .linear }

        if keys.count == 1 || allStep || allLinear {
            let mode = (keys.count == 1) ? "LINEAR" : (allStep ? "STEP" : "LINEAR")
            var times: [Float] = []
            times.reserveCapacity(keys.count)
            for k in keys {
                let t = Float(max(0.0, TimeClock.ticksToSeconds(k.tick - originTick)))
                if let prev = times.last, t <= prev {
                    throw ExchangeError.invalidInput("Non-increasing keyframe timestamps in track \(track.id.uuidString).")
                }
                times.append(t)
            }

            switch track.target {
            case .objectTranslation, .objectScale:
                var vals: [SIMD3<Float>] = []
                vals.reserveCapacity(keys.count)
                for k in keys {
                    guard case .vec3(let v) = k.value else {
                        throw ExchangeError.invalidInput("Mismatched keyframe value type for \(path) track.")
                    }
                    vals.append(SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)))
                }
                return BakedTrackPlan(
                    targetObjectID: oid,
                    path: path,
                    interpolation: mode,
                    times: times,
                    values: .vec3(vals)
                )

            case .objectRotation:
                var vals: [SIMD4<Float>] = []
                vals.reserveCapacity(keys.count)
                var prevQuat: Quatd? = nil
                for k in keys {
                    guard case .quat(let rawQ) = k.value, var q = rawQ.normalized() else {
                        throw ExchangeError.invalidInput("Invalid quaternion keyframe in rotation track.")
                    }
                    if let prev = prevQuat {
                        q = q.ensuredSignContinuity(relativeTo: prev)
                    }
                    prevQuat = q
                    vals.append(normalizedFloatQuat(q))
                }
                return BakedTrackPlan(
                    targetObjectID: oid,
                    path: path,
                    interpolation: mode,
                    times: times,
                    values: .quat(vals)
                )

            default:
                throw ExchangeError.unsupportedFeature("Unsupported track target.")
            }
        }

        // Mixed or cubicHermite track: bounded linear baking per IO-01!
        return try bakeBoundedLinearTrack(
            track: track,
            sortedKeys: keys,
            clip: clip,
            originTick: originTick,
            path: path,
            warnings: &warnings
        )
    }

    private static func bakeBoundedLinearTrack(
        track: AnimationTrack,
        sortedKeys: [Keyframe],
        clip: AnimationClip,
        originTick: Int64,
        path: String,
        warnings: inout [DiagnosticItem]
    ) throws -> BakedTrackPlan {
        let firstTick = sortedKeys.first!.tick
        let lastTick = sortedKeys.last!.tick
        let firstSec = max(0.0, TimeClock.ticksToSeconds(firstTick - originTick))
        let lastSec = max(firstSec, TimeClock.ticksToSeconds(lastTick - originTick))

        let endFrame = max(clip.endFrame, clip.terminalKeyFrame ?? clip.endFrame)

        // Collect all source frames and keyframe times within [firstTick, lastTick]
        var seedTimes: [Double] = []
        for k in sortedKeys {
            seedTimes.append(max(0.0, TimeClock.ticksToSeconds(k.tick - originTick)))
        }
        if endFrame >= clip.startFrame {
            for f in clip.startFrame...endFrame {
                let ft = TimeClock.frameToTicks(frame: f, fps: clip.fps)
                if ft >= firstTick && ft <= lastTick {
                    seedTimes.append(max(0.0, TimeClock.ticksToSeconds(ft - originTick)))
                }
            }
        }
        seedTimes.sort()

        // Deduplicate near-identical seed timestamps
        var uniqueSeeds: [Double] = []
        for t in seedTimes {
            if let last = uniqueSeeds.last, abs(t - last) < 1e-12 { continue }
            uniqueSeeds.append(t)
        }
        if uniqueSeeds.isEmpty {
            uniqueSeeds = [firstSec, lastSec]
        }

        // Convert keyframe ticks to clip-local seconds for double-precision Hermite evaluation
        let keyTimes = sortedKeys.map { max(0.0, TimeClock.ticksToSeconds($0.tick - originTick)) }

        // Flag any STEP discontinuities inside mixed tracks
        var stepJumpKeyIndices = Set<Int>()
        for i in 0..<(sortedKeys.count - 1) {
            if sortedKeys[i].interpolation == .step && sortedKeys[i].value != sortedKeys[i + 1].value {
                stepJumpKeyIndices.insert(i)
            }
        }
        if !stepJumpKeyIndices.isEmpty {
            warnings.append(DiagnosticItem(
                code: "GLB_STEP_DISCONTINUITY_BAKED",
                severity: .warning,
                message: "Mixed track '\(path)' in clip '\(clip.name)' contains step discontinuities that were approximated during linear baking.",
                targetEntity: track.id.uuidString,
                suggestedAction: "Use uniform STEP or LINEAR interpolation on a track for exact discontinuity representation."
            ))
        }

        switch track.target {
        case .objectTranslation, .objectScale:
            let isTranslation = (path == "translation")
            let tolerance = isTranslation ? translationBakeTolerance : scaleBakeTolerance

            func evalVec3At(_ t: Double, preferLeftAtStep: Bool = false) -> SIMD3<Double> {
                evaluateVec3Track(sortedKeys: sortedKeys, keyTimes: keyTimes, at: t, preferLeftAtStep: preferLeftAtStep)
            }

            func subdivideVec3(
                t0: Double, v0: SIMD3<Double>,
                t1: Double, v1: SIMD3<Double>,
                depth: Int,
                outSamples: inout [(Double, SIMD3<Double>)]
            ) throws {
                let dt = t1 - t0
                if dt <= 1e-12 { return }

                let t25 = t0 + 0.25 * dt
                let t50 = t0 + 0.50 * dt
                let t75 = t0 + 0.75 * dt

                let e25 = evalVec3At(t25)
                let e50 = evalVec3At(t50)
                let e75 = evalVec3At(t75)

                let a25 = v0 + (v1 - v0) * 0.25
                let a50 = v0 + (v1 - v0) * 0.50
                let a75 = v0 + (v1 - v0) * 0.75

                let ok: Bool
                if isTranslation {
                    ok = simd_length(e25 - a25) <= tolerance
                        && simd_length(e50 - a50) <= tolerance
                        && simd_length(e75 - a75) <= tolerance
                } else {
                    func maxAbsComp(_ d: SIMD3<Double>) -> Double {
                        max(abs(d.x), max(abs(d.y), abs(d.z)))
                    }
                    ok = maxAbsComp(e25 - a25) <= tolerance
                        && maxAbsComp(e50 - a50) <= tolerance
                        && maxAbsComp(e75 - a75) <= tolerance
                }

                if ok {
                    outSamples.append((t1, v1))
                    return
                }

                if depth >= maxBakeRecursionDepth {
                    throw ExchangeError.invalidInput(
                        "Bounded linear baking exceeded maximum recursion depth (\(maxBakeRecursionDepth)) on \(path) interval [\(t0), \(t1)]."
                    )
                }

                try subdivideVec3(t0: t0, v0: v0, t1: t50, v1: e50, depth: depth + 1, outSamples: &outSamples)
                try subdivideVec3(t0: t50, v0: e50, t1: t1, v1: v1, depth: depth + 1, outSamples: &outSamples)
            }

            var baked: [(Double, SIMD3<Double>)] = [(uniqueSeeds[0], evalVec3At(uniqueSeeds[0]))]
            for i in 0..<(uniqueSeeds.count - 1) {
                let t0 = uniqueSeeds[i]
                let t1 = uniqueSeeds[i + 1]
                let segIdx = findSegment(keyTimes: keyTimes, at: 0.5 * (t0 + t1))
                let isStepSeg = sortedKeys[segIdx].interpolation == .step

                if isStepSeg {
                    let holdVal = evalVec3At(t0)
                    let endVal = evalVec3At(t1)
                    if simd_length(endVal - holdVal) > 1e-12 {
                        // Insert a pre-jump hold sample strictly before t1 in Float32 space
                        let t1Float = Float(t1)
                        let preJumpFloat = t1Float.nextDown
                        let t0Float = Float(t0)
                        if preJumpFloat > t0Float {
                            baked.append((Double(preJumpFloat), holdVal))
                        }
                    }
                    baked.append((t1, endVal))
                } else {
                    let v0 = evalVec3At(t0)
                    let v1 = evalVec3At(t1)
                    try subdivideVec3(t0: t0, v0: v0, t1: t1, v1: v1, depth: 0, outSamples: &baked)
                }
            }

            // Ensure strictly increasing Float32 timestamps
            var times: [Float] = []
            var vals: [SIMD3<Float>] = []
            times.reserveCapacity(baked.count)
            vals.reserveCapacity(baked.count)
            for (t, v) in baked {
                let tf = Float(t)
                if let prev = times.last, tf <= prev {
                    continue
                }
                times.append(tf)
                vals.append(SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z)))
            }
            return BakedTrackPlan(
                targetObjectID: track.target.objectID,
                path: path,
                interpolation: "LINEAR",
                times: times,
                values: .vec3(vals)
            )

        case .objectRotation:
            func evalQuatAt(_ t: Double) -> Quatd {
                evaluateQuatTrack(sortedKeys: sortedKeys, keyTimes: keyTimes, at: t)
            }

            func subdivideQuat(
                t0: Double, q0: Quatd,
                t1: Double, q1: Quatd,
                depth: Int,
                outSamples: inout [(Double, Quatd)]
            ) throws {
                let dt = t1 - t0
                if dt <= 1e-12 { return }
                let t25 = t0 + 0.25 * dt
                let t50 = t0 + 0.50 * dt
                let t75 = t0 + 0.75 * dt

                let e25 = evalQuatAt(t25)
                let e50 = evalQuatAt(t50)
                let e75 = evalQuatAt(t75)

                let a25 = Quatd.slerp(q0, q1, t: 0.25)
                let a50 = Quatd.slerp(q0, q1, t: 0.50)
                let a75 = Quatd.slerp(q0, q1, t: 0.75)

                if e25.angularDistanceDegrees(to: a25) <= rotationBakeToleranceDegrees
                    && e50.angularDistanceDegrees(to: a50) <= rotationBakeToleranceDegrees
                    && e75.angularDistanceDegrees(to: a75) <= rotationBakeToleranceDegrees {
                    outSamples.append((t1, q1))
                    return
                }

                if depth >= maxBakeRecursionDepth {
                    throw ExchangeError.invalidInput(
                        "Bounded linear baking exceeded maximum recursion depth (\(maxBakeRecursionDepth)) on rotation interval [\(t0), \(t1)]."
                    )
                }

                try subdivideQuat(t0: t0, q0: q0, t1: t50, q1: e50, depth: depth + 1, outSamples: &outSamples)
                try subdivideQuat(t0: t50, q0: e50, t1: t1, q1: q1, depth: depth + 1, outSamples: &outSamples)
            }

            var baked: [(Double, Quatd)] = [(uniqueSeeds[0], evalQuatAt(uniqueSeeds[0]))]
            for i in 0..<(uniqueSeeds.count - 1) {
                let t0 = uniqueSeeds[i]
                let t1 = uniqueSeeds[i + 1]
                let segIdx = findSegment(keyTimes: keyTimes, at: 0.5 * (t0 + t1))
                let isStepSeg = sortedKeys[segIdx].interpolation == .step

                if isStepSeg {
                    let holdVal = evalQuatAt(t0)
                    let endVal = evalQuatAt(t1)
                    if holdVal.angularDistanceDegrees(to: endVal) > 1e-6 {
                        let t1Float = Float(t1)
                        let preJumpFloat = t1Float.nextDown
                        let t0Float = Float(t0)
                        if preJumpFloat > t0Float {
                            baked.append((Double(preJumpFloat), holdVal))
                        }
                    }
                    baked.append((t1, endVal))
                } else {
                    let q0 = evalQuatAt(t0)
                    let q1 = evalQuatAt(t1)
                    try subdivideQuat(t0: t0, q0: q0, t1: t1, q1: q1, depth: 0, outSamples: &baked)
                }
            }

            var times: [Float] = []
            var vals: [SIMD4<Float>] = []
            times.reserveCapacity(baked.count)
            vals.reserveCapacity(baked.count)
            var prevQ: Quatd? = nil
            for (t, rawQ) in baked {
                let tf = Float(t)
                if let prev = times.last, tf <= prev { continue }
                var q = rawQ.normalized() ?? .identity
                if let pq = prevQ {
                    q = q.ensuredSignContinuity(relativeTo: pq)
                }
                prevQ = q
                times.append(tf)
                vals.append(normalizedFloatQuat(q))
            }
            return BakedTrackPlan(
                targetObjectID: track.target.objectID,
                path: path,
                interpolation: "LINEAR",
                times: times,
                values: .quat(vals)
            )

        default:
            throw ExchangeError.unsupportedFeature("Unsupported track target for baking.")
        }
    }

    private static func findSegment(keyTimes: [Double], at t: Double) -> Int {
        var lo = 0
        var hi = keyTimes.count - 2
        while lo <= hi {
            let mid = lo + (hi - lo) / 2
            if keyTimes[mid] <= t {
                if t < keyTimes[mid + 1] {
                    return mid
                }
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return max(0, min(keyTimes.count - 2, lo))
    }

    private static func evaluateVec3Track(
        sortedKeys: [Keyframe],
        keyTimes: [Double],
        at t: Double,
        preferLeftAtStep: Bool
    ) -> SIMD3<Double> {
        if t <= keyTimes.first! {
            if case .vec3(let v) = sortedKeys.first!.value { return v }
            return .zero
        }
        if t >= keyTimes.last! {
            if case .vec3(let v) = sortedKeys.last!.value { return v }
            return .zero
        }
        let idx = findSegment(keyTimes: keyTimes, at: t)
        let k0 = sortedKeys[idx]
        let k1 = sortedKeys[idx + 1]
        guard case .vec3(let v0) = k0.value, case .vec3(let v1) = k1.value else {
            return .zero
        }
        let t0 = keyTimes[idx]
        let t1 = keyTimes[idx + 1]
        let dt = t1 - t0
        if dt <= 1e-15 || t <= t0 { return v0 }
        if t >= t1 { return preferLeftAtStep && k0.interpolation == .step ? v0 : v1 }
        let u = (t - t0) / dt
        switch k0.interpolation {
        case .step:
            return v0
        case .linear:
            return v0 + (v1 - v0) * u
        case .cubicHermite:
            let u2 = u * u
            let u3 = u2 * u
            let h00 = 2.0 * u3 - 3.0 * u2 + 1.0
            let h10 = (u3 - 2.0 * u2 + u) * dt
            let h01 = -2.0 * u3 + 3.0 * u2
            let h11 = (u3 - u2) * dt

            let m0x = (k0.outTangent?.count ?? 0) > 0 ? k0.outTangent![0] : 0.0
            let m0y = (k0.outTangent?.count ?? 0) > 1 ? k0.outTangent![1] : 0.0
            let m0z = (k0.outTangent?.count ?? 0) > 2 ? k0.outTangent![2] : 0.0
            let m1x = (k1.inTangent?.count ?? 0) > 0 ? k1.inTangent![0] : 0.0
            let m1y = (k1.inTangent?.count ?? 0) > 1 ? k1.inTangent![1] : 0.0
            let m1z = (k1.inTangent?.count ?? 0) > 2 ? k1.inTangent![2] : 0.0

            return SIMD3<Double>(
                h00 * v0.x + h10 * m0x + h01 * v1.x + h11 * m1x,
                h00 * v0.y + h10 * m0y + h01 * v1.y + h11 * m1y,
                h00 * v0.z + h10 * m0z + h01 * v1.z + h11 * m1z
            )
        }
    }

    private static func evaluateQuatTrack(
        sortedKeys: [Keyframe],
        keyTimes: [Double],
        at t: Double
    ) -> Quatd {
        if t <= keyTimes.first! {
            if case .quat(let q) = sortedKeys.first!.value { return q.normalized() ?? .identity }
            return .identity
        }
        if t >= keyTimes.last! {
            if case .quat(let q) = sortedKeys.last!.value { return q.normalized() ?? .identity }
            return .identity
        }
        let idx = findSegment(keyTimes: keyTimes, at: t)
        let k0 = sortedKeys[idx]
        let k1 = sortedKeys[idx + 1]
        guard case .quat(let rawQ0) = k0.value, case .quat(let rawQ1) = k1.value else {
            return .identity
        }
        let q0 = rawQ0.normalized() ?? .identity
        let q1 = rawQ1.normalized() ?? .identity
        let t0 = keyTimes[idx]
        let t1 = keyTimes[idx + 1]
        let dt = t1 - t0
        if dt <= 1e-15 || t <= t0 { return q0 }
        if t >= t1 { return q1 }
        let u = (t - t0) / dt
        switch k0.interpolation {
        case .step:
            return q0
        case .linear, .cubicHermite:
            return Quatd.slerp(q0, q1.ensuredSignContinuity(relativeTo: q0), t: u)
        }
    }

    // MARK: - GLB Binary Encoding (Khronos glTF 2.0)

    private struct BufferBuilder {
        var binData = Data()
        var bufferViews: [[String: Any]] = []
        var accessors: [[String: Any]] = []

        mutating func padTo4() {
            let rem = binData.count % 4
            if rem != 0 {
                binData.append(contentsOf: [UInt8](repeating: 0, count: 4 - rem))
            }
        }

        mutating func appendBufferView(bytes: Data, target: Int? = nil) -> Int {
            padTo4()
            let offset = binData.count
            binData.append(bytes)
            var bv: [String: Any] = [
                "buffer": 0,
                "byteOffset": offset,
                "byteLength": bytes.count
            ]
            if let target {
                bv["target"] = target
            }
            let idx = bufferViews.count
            bufferViews.append(bv)
            return idx
        }

        mutating func appendFloatScalarAccessor(_ values: [Float], includeMinMax: Bool) -> Int {
            var bytes = Data(capacity: values.count * 4)
            var minVal: Float = .greatestFiniteMagnitude
            var maxVal: Float = -.greatestFiniteMagnitude
            for v in values {
                let clean: Float = (v == 0.0) ? 0.0 : v
                if clean < minVal { minVal = clean }
                if clean > maxVal { maxVal = clean }
                var bits = clean.bitPattern.littleEndian
                withUnsafeBytes(of: &bits) { bytes.append(contentsOf: $0) }
            }
            let bvIdx = appendBufferView(bytes: bytes, target: nil)
            var acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126, // FLOAT
                "count": values.count,
                "type": "SCALAR"
            ]
            if includeMinMax && !values.isEmpty {
                acc["min"] = [Double(minVal)]
                acc["max"] = [Double(maxVal)]
            }
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendVec2Accessor(_ values: [SIMD2<Float>], target: Int?) -> Int {
            var bytes = Data(capacity: values.count * 8)
            for v in values {
                appendFloatLE(v.x, to: &bytes)
                appendFloatLE(v.y, to: &bytes)
            }
            let bvIdx = appendBufferView(bytes: bytes, target: target)
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126,
                "count": values.count,
                "type": "VEC2"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendVec3Accessor(_ values: [SIMD3<Float>], target: Int?, includeMinMax: Bool) -> Int {
            var bytes = Data(capacity: values.count * 12)
            var minV = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var maxV = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
            for v in values {
                let cx: Float = (v.x == 0.0) ? 0.0 : v.x
                let cy: Float = (v.y == 0.0) ? 0.0 : v.y
                let cz: Float = (v.z == 0.0) ? 0.0 : v.z
                let clean = SIMD3<Float>(cx, cy, cz)
                minV = simd_min(minV, clean)
                maxV = simd_max(maxV, clean)
                appendFloatLE(cx, to: &bytes)
                appendFloatLE(cy, to: &bytes)
                appendFloatLE(cz, to: &bytes)
            }
            let bvIdx = appendBufferView(bytes: bytes, target: target)
            var acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126,
                "count": values.count,
                "type": "VEC3"
            ]
            if includeMinMax && !values.isEmpty {
                acc["min"] = [Double(minV.x), Double(minV.y), Double(minV.z)]
                acc["max"] = [Double(maxV.x), Double(maxV.y), Double(maxV.z)]
            }
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendVec4Accessor(_ values: [SIMD4<Float>], target: Int?) -> Int {
            var bytes = Data(capacity: values.count * 16)
            for v in values {
                appendFloatLE(v.x, to: &bytes)
                appendFloatLE(v.y, to: &bytes)
                appendFloatLE(v.z, to: &bytes)
                appendFloatLE(v.w, to: &bytes)
            }
            let bvIdx = appendBufferView(bytes: bytes, target: target)
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": 5126,
                "count": values.count,
                "type": "VEC4"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        mutating func appendIndexAccessor(_ indices: [UInt32], vertexCount: Int) -> Int {
            // Use UNSIGNED_SHORT when vertexCount <= 65534 (avoiding 65535 restart sentinel per glTF 2.0 spec)
            let useUInt16 = vertexCount <= 65534
            var bytes = Data(capacity: indices.count * (useUInt16 ? 2 : 4))
            if useUInt16 {
                for idx in indices {
                    var le = UInt16(idx).littleEndian
                    withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
                }
            } else {
                for idx in indices {
                    var le = idx.littleEndian
                    withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
                }
            }
            let bvIdx = appendBufferView(bytes: bytes, target: 34963) // ELEMENT_ARRAY_BUFFER
            let acc: [String: Any] = [
                "bufferView": bvIdx,
                "byteOffset": 0,
                "componentType": useUInt16 ? 5123 : 5125, // UNSIGNED_SHORT / UNSIGNED_INT
                "count": indices.count,
                "type": "SCALAR"
            ]
            let idx = accessors.count
            accessors.append(acc)
            return idx
        }

        private func appendFloatLE(_ value: Float, to data: inout Data) {
            let clean: Float = (value == 0.0) ? 0.0 : value
            var bits = clean.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }
    }

    private struct SamplerKey: Hashable {
        let magFilter: Int
        let minFilter: Int
        let wrapS: Int
        let wrapT: Int
    }

    private struct TextureKey: Hashable {
        let imageIndex: Int
        let samplerIndex: Int
    }

    private struct MeshShareKey: Hashable {
        let contentKey: String
        let materialIndices: [Int?]
    }

    private static func encodeGLB(plan: ExportPlan) throws -> Data {
        var builder = BufferBuilder()

        var imagesJSON: [[String: Any]] = []
        var imageIndexBySHA: [String: Int] = [:]

        var samplersJSON: [[String: Any]] = []
        var samplerIndexByKey: [SamplerKey: Int] = [:]

        var texturesJSON: [[String: Any]] = []
        var textureIndexByKey: [TextureKey: Int] = [:]

        var materialsJSON: [[String: Any]] = []
        var materialIndexByID: [MaterialID: Int] = [:]
        var materialNameAllocator = UniqueNameAllocator()
        var extensionsUsed = Set<String>()

        func ensureTexture(_ binding: TextureBinding?) -> Int? {
            guard let binding, let img = plan.snapshot.images[binding.imageID] else { return nil }
            let imageIdx: Int
            if let existing = imageIndexBySHA[img.sha256] {
                imageIdx = existing
            } else {
                let bvIdx = builder.appendBufferView(bytes: img.encodedBytes, target: nil)
                let imgObj: [String: Any] = [
                    "bufferView": bvIdx,
                    "mimeType": img.format.mimeType,
                    "name": img.name
                ]
                imageIdx = imagesJSON.count
                imagesJSON.append(imgObj)
                imageIndexBySHA[img.sha256] = imageIdx
            }

            let sKey = SamplerKey(
                magFilter: gltfFilter(binding.magFilter),
                minFilter: gltfFilter(binding.minFilter),
                wrapS: gltfWrap(binding.wrapS),
                wrapT: gltfWrap(binding.wrapT)
            )
            let samplerIdx: Int
            if let existing = samplerIndexByKey[sKey] {
                samplerIdx = existing
            } else {
                let samplerObj: [String: Any] = [
                    "magFilter": sKey.magFilter,
                    "minFilter": sKey.minFilter,
                    "wrapS": sKey.wrapS,
                    "wrapT": sKey.wrapT
                ]
                samplerIdx = samplersJSON.count
                samplersJSON.append(samplerObj)
                samplerIndexByKey[sKey] = samplerIdx
            }

            let tKey = TextureKey(imageIndex: imageIdx, samplerIndex: samplerIdx)
            if let existing = textureIndexByKey[tKey] {
                return existing
            }
            let texObj: [String: Any] = [
                "sampler": samplerIdx,
                "source": imageIdx
            ]
            let texIdx = texturesJSON.count
            texturesJSON.append(texObj)
            textureIndexByKey[tKey] = texIdx
            return texIdx
        }

        func ensureMaterial(_ matID: MaterialID?) -> Int? {
            guard let matID, let mat = plan.snapshot.materials[matID] else { return nil }
            if let existing = materialIndexByID[matID] {
                return existing
            }

            let matName = materialNameAllocator.allocate(mat.name, fallback: "Material")
            var pbr: [String: Any] = [
                "baseColorFactor": [
                    clamp01(mat.baseColorFactor.x),
                    clamp01(mat.baseColorFactor.y),
                    clamp01(mat.baseColorFactor.z),
                    clamp01(mat.baseColorFactor.w)
                ],
                "metallicFactor": clamp01(mat.metallicFactor),
                "roughnessFactor": clamp01(mat.roughnessFactor)
            ]
            if let bcTex = ensureTexture(mat.baseColorTexture) {
                pbr["baseColorTexture"] = ["index": bcTex]
            }
            if let mrTex = ensureTexture(mat.metallicRoughnessTexture) {
                pbr["metallicRoughnessTexture"] = ["index": mrTex]
            }

            var matObj: [String: Any] = [
                "name": matName,
                "pbrMetallicRoughness": pbr
            ]

            if let nTex = ensureTexture(mat.normalTexture) {
                var normalInfo: [String: Any] = ["index": nTex]
                if mat.normalScale.isFinite && abs(mat.normalScale - 1.0) > 1e-9 {
                    normalInfo["scale"] = mat.normalScale
                }
                matObj["normalTexture"] = normalInfo
            }

            if let occTex = ensureTexture(mat.occlusionTexture) {
                var occInfo: [String: Any] = ["index": occTex]
                let clampedStrength = clamp01(mat.occlusionStrength)
                if abs(clampedStrength - 1.0) > 1e-9 {
                    occInfo["strength"] = clampedStrength
                }
                matObj["occlusionTexture"] = occInfo
            }

            let em = SIMD3<Double>(
                clamp01(mat.emissiveFactor.x),
                clamp01(mat.emissiveFactor.y),
                clamp01(mat.emissiveFactor.z)
            )
            if let emTex = ensureTexture(mat.emissiveTexture) {
                matObj["emissiveTexture"] = ["index": emTex]
                matObj["emissiveFactor"] = [em.x, em.y, em.z]
            } else if em.x > 0 || em.y > 0 || em.z > 0 {
                matObj["emissiveFactor"] = [em.x, em.y, em.z]
            }

            if mat.doubleSided {
                matObj["doubleSided"] = true
            }

            switch mat.alphaMode {
            case .opaque:
                matObj["alphaMode"] = "OPAQUE"
            case .mask(let cutoff):
                matObj["alphaMode"] = "MASK"
                matObj["alphaCutoff"] = clamp01(cutoff)
            }

            // glTF 2.0 Extended PBR: emit extensions ONLY when non-default so v1.0 core scenes emit zero extensions.
            var matExtensions: [String: Any] = [:]
            if mat.clearcoatFactor.isFinite && mat.clearcoatFactor > 0.0 {
                var clearcoatExt: [String: Any] = [
                    "clearcoatFactor": clamp01(mat.clearcoatFactor)
                ]
                let ccRough = clamp01(mat.clearcoatRoughness)
                if ccRough > 0.0 {
                    clearcoatExt["clearcoatRoughnessFactor"] = ccRough
                }
                matExtensions["KHR_materials_clearcoat"] = clearcoatExt
                extensionsUsed.insert("KHR_materials_clearcoat")
            }
            if mat.transmissionFactor.isFinite && mat.transmissionFactor > 0.0 {
                matExtensions["KHR_materials_transmission"] = [
                    "transmissionFactor": clamp01(mat.transmissionFactor)
                ]
                extensionsUsed.insert("KHR_materials_transmission")
            }
            if mat.ior.isFinite && abs(mat.ior - 1.5) > 1e-6 {
                let safeIOR = mat.ior <= 0.0 ? 0.0 : max(1.0, mat.ior)
                matExtensions["KHR_materials_ior"] = [
                    "ior": safeIOR
                ]
                extensionsUsed.insert("KHR_materials_ior")
            }
            if !matExtensions.isEmpty {
                matObj["extensions"] = matExtensions
            }

            let matIdx = materialsJSON.count
            materialsJSON.append(matObj)
            materialIndexByID[matID] = matIdx
            return matIdx
        }

        // Meshes (with compatible mesh sharing across linked instances)
        var meshesJSON: [[String: Any]] = []
        var meshIndexByShareKey: [MeshShareKey: Int] = [:]
        var meshNameAllocator = UniqueNameAllocator()

        // Cameras
        var camerasJSON: [[String: Any]] = []
        var cameraNameAllocator = UniqueNameAllocator()

        // Nodes
        let nodeIndexByObjectID: [ObjectID: Int] = Dictionary(
            uniqueKeysWithValues: plan.orderedNodeIDs.enumerated().map { ($0.element, $0.offset) }
        )
        var nodesJSON: [[String: Any]] = []
        nodesJSON.reserveCapacity(plan.orderedNodeIDs.count)

        let renderAspect = plan.snapshot.renderSettings.aspectRatio

        for oid in plan.orderedNodeIDs {
            guard let nodePlan = plan.nodes[oid] else { continue }
            var nodeObj: [String: Any] = [
                "name": nodePlan.uniqueName
            ]

            if !nodePlan.childIDs.isEmpty {
                nodeObj["children"] = nodePlan.childIDs.compactMap { nodeIndexByObjectID[$0] }
            }

            // Local TRS (always TRS so animated nodes are valid per glTF 2.0 spec)
            let t = nodePlan.localTransform.translation
            let q = nodePlan.localTransform.rotation.normalized() ?? .identity
            let s = nodePlan.localTransform.scale

            if abs(t.x) > 1e-12 || abs(t.y) > 1e-12 || abs(t.z) > 1e-12 {
                nodeObj["translation"] = [cleanZero(t.x), cleanZero(t.y), cleanZero(t.z)]
            }
            if abs(q.x) > 1e-12 || abs(q.y) > 1e-12 || abs(q.z) > 1e-12 || abs(q.w - 1.0) > 1e-12 {
                let fq = normalizedFloatQuat(q)
                nodeObj["rotation"] = [Double(fq.x), Double(fq.y), Double(fq.z), Double(fq.w)]
            }
            if abs(s.x - 1.0) > 1e-12 || abs(s.y - 1.0) > 1e-12 || abs(s.z - 1.0) > 1e-12 {
                nodeObj["scale"] = [cleanZero(s.x), cleanZero(s.y), cleanZero(s.z)]
            }

            // Mesh attachment
            if let contentKey = nodePlan.meshContentKey,
               let evalMesh = plan.packet.meshes[contentKey] {
                let resolvedSlotMaterials: [Int?] = nodePlan.materialSlots.map { ensureMaterial($0) }
                let shareKey = MeshShareKey(contentKey: contentKey, materialIndices: resolvedSlotMaterials)

                let gltfMeshIdx: Int
                if let existing = meshIndexByShareKey[shareKey] {
                    gltfMeshIdx = existing
                } else {
                    let primitives = buildPrimitives(
                        displayMesh: evalMesh.displayMesh,
                        resolvedMaterials: resolvedSlotMaterials,
                        builder: &builder
                    )
                    if primitives.isEmpty {
                        gltfMeshIdx = -1
                    } else {
                        let baseMeshName: String = {
                            if let obj = plan.snapshot.objects[oid],
                               case .mesh(let md) = obj.kind,
                               let mName = plan.snapshot.meshNames[md.meshID] {
                                return mName
                            }
                            return nodePlan.uniqueName
                        }()
                        let meshName = meshNameAllocator.allocate(baseMeshName, fallback: "Mesh")
                        let meshObj: [String: Any] = [
                            "name": meshName,
                            "primitives": primitives
                        ]
                        gltfMeshIdx = meshesJSON.count
                        meshesJSON.append(meshObj)
                        meshIndexByShareKey[shareKey] = gltfMeshIdx
                    }
                }

                if gltfMeshIdx >= 0 {
                    nodeObj["mesh"] = gltfMeshIdx
                }
            }

            // Camera attachment
            if let camData = nodePlan.cameraData {
                let camName = cameraNameAllocator.allocate(nodePlan.uniqueName, fallback: "Camera")
                let znear = max(camData.nearClip, 1e-5)
                let zfar = max(camData.farClip, znear + 1e-3)
                var camObj: [String: Any] = ["name": camName]

                switch camData.projection {
                case .perspective(let restFL):
                    let fl = nodePlan.evaluatedFocalLengthMM ?? restFL
                    let yfov = CameraMath.verticalFOVRadians(focalLengthMM: fl, aspectRatio: renderAspect)
                    camObj["type"] = "perspective"
                    camObj["perspective"] = [
                        "aspectRatio": renderAspect,
                        "yfov": yfov,
                        "znear": znear,
                        "zfar": zfar
                    ]
                case .orthographic(let width):
                    let xmag = max(width * 0.5, 1e-5)
                    let ymag = max(xmag / max(renderAspect, 1e-6), 1e-5)
                    camObj["type"] = "orthographic"
                    camObj["orthographic"] = [
                        "xmag": xmag,
                        "ymag": ymag,
                        "znear": znear,
                        "zfar": zfar
                    ]
                }

                let camIdx = camerasJSON.count
                camerasJSON.append(camObj)
                nodeObj["camera"] = camIdx
            }

            nodesJSON.append(nodeObj)
        }

        // Animations
        var animationsJSON: [[String: Any]] = []
        for clipPlan in plan.clips {
            var channelsJSON: [[String: Any]] = []
            var samplersAnimJSON: [[String: Any]] = []

            for track in clipPlan.tracks {
                guard let nodeIdx = nodeIndexByObjectID[track.targetObjectID] else { continue }
                guard !track.times.isEmpty else { continue }

                let inputAccIdx = builder.appendFloatScalarAccessor(track.times, includeMinMax: true)
                let outputAccIdx: Int
                switch track.values {
                case .vec3(let vecs):
                    outputAccIdx = builder.appendVec3Accessor(vecs, target: nil, includeMinMax: false)
                case .quat(let quats):
                    outputAccIdx = builder.appendVec4Accessor(quats, target: nil)
                }

                let samplerIdx = samplersAnimJSON.count
                samplersAnimJSON.append([
                    "input": inputAccIdx,
                    "interpolation": track.interpolation,
                    "output": outputAccIdx
                ])

                channelsJSON.append([
                    "sampler": samplerIdx,
                    "target": [
                        "node": nodeIdx,
                        "path": track.path
                    ]
                ])
            }

            if !channelsJSON.isEmpty {
                animationsJSON.append([
                    "name": clipPlan.name,
                    "channels": channelsJSON,
                    "samplers": samplersAnimJSON
                ])
            }
        }

        // Pad binary buffer to 4-byte boundary
        builder.padTo4()

        // Assemble glTF 2.0 root JSON
        let rootNodes = plan.rootNodeIDs.compactMap { nodeIndexByObjectID[$0] }
        var gltfRoot: [String: Any] = [
            "asset": [
                "version": "2.0",
                "generator": "MacPoly PolyExchange \(PolyExchangeModule.version)"
            ],
            "scene": 0,
            "scenes": [
                [
                    "name": plan.snapshot.name.isEmpty ? "Scene" : plan.snapshot.name,
                    "nodes": rootNodes
                ]
            ]
        ]

        if !extensionsUsed.isEmpty { gltfRoot["extensionsUsed"] = extensionsUsed.sorted() }
        if !nodesJSON.isEmpty { gltfRoot["nodes"] = nodesJSON }
        if !meshesJSON.isEmpty { gltfRoot["meshes"] = meshesJSON }
        if !camerasJSON.isEmpty { gltfRoot["cameras"] = camerasJSON }
        if !materialsJSON.isEmpty { gltfRoot["materials"] = materialsJSON }
        if !texturesJSON.isEmpty { gltfRoot["textures"] = texturesJSON }
        if !imagesJSON.isEmpty { gltfRoot["images"] = imagesJSON }
        if !samplersJSON.isEmpty { gltfRoot["samplers"] = samplersJSON }
        if !animationsJSON.isEmpty { gltfRoot["animations"] = animationsJSON }
        if !builder.accessors.isEmpty { gltfRoot["accessors"] = builder.accessors }
        if !builder.bufferViews.isEmpty { gltfRoot["bufferViews"] = builder.bufferViews }
        if !builder.binData.isEmpty {
            gltfRoot["buffers"] = [
                ["byteLength": builder.binData.count]
            ]
        }

        // Serialize JSON deterministically
        let rawJSON: Data
        do {
            rawJSON = try JSONSerialization.data(withJSONObject: gltfRoot, options: [.sortedKeys])
        } catch {
            throw ExchangeError.ioFailure("Failed to serialize glTF JSON: \(error.localizedDescription)")
        }

        var paddedJSON = rawJSON
        let jsonPad = (4 - (paddedJSON.count % 4)) % 4
        if jsonPad > 0 {
            paddedJSON.append(contentsOf: [UInt8](repeating: 0x20, count: jsonPad)) // space padding per glTF 2.0
        }

        let hasBin = !builder.binData.isEmpty
        let totalLength = 12 + 8 + paddedJSON.count + (hasBin ? (8 + builder.binData.count) : 0)

        var glb = Data(capacity: totalLength)
        appendUInt32LE(glbMagic, to: &glb)
        appendUInt32LE(glbVersion, to: &glb)
        appendUInt32LE(UInt32(totalLength), to: &glb)

        // JSON chunk
        appendUInt32LE(UInt32(paddedJSON.count), to: &glb)
        appendUInt32LE(chunkTypeJSON, to: &glb)
        glb.append(paddedJSON)

        // BIN chunk
        if hasBin {
            appendUInt32LE(UInt32(builder.binData.count), to: &glb)
            appendUInt32LE(chunkTypeBIN, to: &glb)
            glb.append(builder.binData)
        }

        return glb
    }

    private static func buildPrimitives(
        displayMesh: DisplayMeshHandle,
        resolvedMaterials: [Int?],
        builder: inout BufferBuilder
    ) -> [[String: Any]] {
        let vertices = displayMesh.vertices
        let indices = displayMesh.indices
        let submeshes = displayMesh.submeshes

        guard !vertices.isEmpty && !indices.isEmpty else { return [] }

        var submeshSpecs: [(materialSlot: Int, offset: Int, count: Int)] = []
        if submeshes.isEmpty {
            submeshSpecs.append((materialSlot: 0, offset: 0, count: indices.count))
        } else {
            for sm in submeshes where sm.indexCount > 0 {
                let offset = Int(sm.indexOffset)
                let count = Int(sm.indexCount)
                guard offset >= 0 && offset + count <= indices.count else { continue }
                submeshSpecs.append((materialSlot: Int(sm.materialSlot), offset: offset, count: count))
            }
        }

        var primitivesJSON: [[String: Any]] = []

        for spec in submeshSpecs {
            let triCount = spec.count / 3
            guard triCount > 0 else { continue }

            // Compact vertices referenced by this primitive so every vertex is used and POSITION min/max is tight
            var remap: [UInt32: UInt32] = [:]
            remap.reserveCapacity(spec.count)

            var primPositions: [SIMD3<Float>] = []
            var primNormals: [SIMD3<Float>] = []
            var primTangents: [SIMD4<Float>] = []
            var primUVs: [SIMD2<Float>] = []
            var primIndices: [UInt32] = []
            primIndices.reserveCapacity(triCount * 3)

            for i in 0..<(triCount * 3) {
                let srcIdx = indices[spec.offset + i]
                let dstIdx: UInt32
                if let existing = remap[srcIdx] {
                    dstIdx = existing
                } else {
                    let v = vertices[Int(srcIdx)]
                    let pos = SIMD3<Float>(
                        v.position.x.isFinite ? v.position.x : 0,
                        v.position.y.isFinite ? v.position.y : 0,
                        v.position.z.isFinite ? v.position.z : 0
                    )
                    let norm = normalizeFloat3(
                        SIMD3<Float>(v.normal.x, v.normal.y, v.normal.z),
                        fallback: SIMD3<Float>(0, 1, 0)
                    )
                    let tan = sanitizeTangent(
                        SIMD4<Float>(v.tangent.x, v.tangent.y, v.tangent.z, v.tangent.w),
                        normal: norm
                    )
                    let uv = SIMD2<Float>(
                        v.uv.x.isFinite ? v.uv.x : 0,
                        v.uv.y.isFinite ? v.uv.y : 0
                    )
                    dstIdx = UInt32(primPositions.count)
                    remap[srcIdx] = dstIdx
                    primPositions.append(pos)
                    primNormals.append(norm)
                    primTangents.append(tan)
                    primUVs.append(uv)
                }
                primIndices.append(dstIdx)
            }

            let posAcc = builder.appendVec3Accessor(primPositions, target: 34962, includeMinMax: true)
            let normAcc = builder.appendVec3Accessor(primNormals, target: 34962, includeMinMax: false)
            let tanAcc = builder.appendVec4Accessor(primTangents, target: 34962)
            let uvAcc = builder.appendVec2Accessor(primUVs, target: 34962)
            let idxAcc = builder.appendIndexAccessor(primIndices, vertexCount: primPositions.count)

            var prim: [String: Any] = [
                "mode": 4, // TRIANGLES
                "attributes": [
                    "POSITION": posAcc,
                    "NORMAL": normAcc,
                    "TANGENT": tanAcc,
                    "TEXCOORD_0": uvAcc
                ],
                "indices": idxAcc
            ]

            if spec.materialSlot >= 0 && spec.materialSlot < resolvedMaterials.count,
               let matIdx = resolvedMaterials[spec.materialSlot] {
                prim["material"] = matIdx
            }

            primitivesJSON.append(prim)
        }

        return primitivesJSON
    }

    // MARK: - Math & Format Helpers

    private static func orderedObjectIDs(in snapshot: DocumentSnapshot) -> [ObjectID] {
        var result: [ObjectID] = []
        result.reserveCapacity(snapshot.objects.count)
        var seen = Set<ObjectID>()
        for oid in snapshot.objectOrder where snapshot.objects[oid] != nil {
            if seen.insert(oid).inserted { result.append(oid) }
        }
        if result.count < snapshot.objects.count {
            for oid in snapshot.objects.keys.sorted() {
                if seen.insert(oid).inserted { result.append(oid) }
            }
        }
        return result
    }

    private static func gltfFilter(_ f: SamplerFilter) -> Int {
        switch f {
        case .nearest: return 9728
        case .linear: return 9729
        }
    }

    private static func gltfWrap(_ w: SamplerWrap) -> Int {
        switch w {
        case .repeat: return 10497
        case .clampToEdge: return 33071
        case .mirroredRepeat: return 33648
        }
    }

    private static func clamp01(_ v: Double) -> Double {
        guard v.isFinite else { return 0.0 }
        return min(max(v, 0.0), 1.0)
    }

    private static func cleanZero(_ v: Double) -> Double {
        abs(v) < 1e-15 ? 0.0 : v
    }

    private static func normalizedFloatQuat(_ q: Quatd) -> SIMD4<Float> {
        let u = q.normalized() ?? .identity
        var v = SIMD4<Float>(Float(u.x), Float(u.y), Float(u.z), Float(u.w))
        let len = simd_length(v)
        if len.isFinite && len > 1e-6 {
            v /= len
        } else {
            v = SIMD4<Float>(0, 0, 0, 1)
        }
        return SIMD4<Float>(
            v.x == 0 ? 0 : v.x,
            v.y == 0 ? 0 : v.y,
            v.z == 0 ? 0 : v.z,
            v.w == 0 ? 0 : v.w
        )
    }

    private static func normalizeFloat3(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        guard v.x.isFinite && v.y.isFinite && v.z.isFinite else { return fallback }
        let len = simd_length(v)
        guard len.isFinite && len > 1e-6 else { return fallback }
        return v / len
    }

    private static func sanitizeTangent(_ t: SIMD4<Float>, normal: SIMD3<Float>) -> SIMD4<Float> {
        let sign: Float = (t.w.isFinite && t.w < 0.0) ? -1.0 : 1.0
        var xyz = SIMD3<Float>(t.x, t.y, t.z)
        if !xyz.x.isFinite || !xyz.y.isFinite || !xyz.z.isFinite {
            xyz = .zero
        }
        // Gram-Schmidt orthogonalize tangent against unit normal so glTF validator guarantees dot(N, T) == 0 and |T| == 1
        xyz = xyz - normal * simd_dot(normal, xyz)
        let len = simd_length(xyz)
        if len.isFinite && len > 1e-5 {
            xyz /= len
        } else {
            // Synthesize deterministic orthogonal tangent basis vector
            let ref = abs(normal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            let ortho = simd_cross(ref, normal)
            let oLen = simd_length(ortho)
            xyz = (oLen > 1e-6) ? (ortho / oLen) : SIMD3<Float>(1, 0, 0)
        }
        return SIMD4<Float>(xyz.x, xyz.y, xyz.z, sign)
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
