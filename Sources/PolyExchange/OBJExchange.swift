import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry

// MARK: - Top-Level Forwarding Helpers

public func previewOBJBounds(
    data: Data,
    axisProfile: OBJAxisProfile = OBJAxisProfile()
) throws -> BoundingBox3d {
    try OBJExchange.previewOBJBounds(data: data, axisProfile: axisProfile)
}

public func importOBJ(
    data: Data,
    name: String = "Imported",
    axisProfile: OBJAxisProfile = OBJAxisProfile(),
    allowPartialPreview: Bool = false
) throws -> ExchangeImportResult {
    try OBJExchange.importOBJ(
        data: data,
        name: name,
        axisProfile: axisProfile,
        allowPartialPreview: allowPartialPreview
    )
}

public func importOBJ(
    from url: URL,
    axisProfile: OBJAxisProfile = OBJAxisProfile(),
    allowPartialPreview: Bool = false
) throws -> ExchangeImportResult {
    try OBJExchange.importOBJ(
        from: url,
        axisProfile: axisProfile,
        allowPartialPreview: allowPartialPreview
    )
}

public func preflightOBJExport(
    snapshot: DocumentSnapshot,
    options: OBJExportOptions = OBJExportOptions()
) -> ExchangeConversionReport {
    OBJExchange.preflightOBJExport(snapshot: snapshot, options: options)
}

public func exportOBJ(
    snapshot: DocumentSnapshot,
    options: OBJExportOptions = OBJExportOptions()
) throws -> (data: Data, report: ExchangeConversionReport) {
    try OBJExchange.exportOBJ(snapshot: snapshot, options: options)
}

public func exportOBJ(
    snapshot: DocumentSnapshot,
    to url: URL,
    options: OBJExportOptions = OBJExportOptions()
) throws -> ExchangeConversionReport {
    try OBJExchange.exportOBJ(snapshot: snapshot, to: url, options: options)
}

// MARK: - OBJExchange (IO-02)

public enum OBJExchange {

    // MARK: - Bounds Preview (IO-02)

    public static func previewOBJBounds(
        data: Data,
        axisProfile: OBJAxisProfile = OBJAxisProfile()
    ) throws -> BoundingBox3d {
        try Task.checkCancellation()
        guard let text = String(data: data, encoding: .utf8) else {
            throw ExchangeError.invalidInput("OBJ data is not valid UTF-8.")
        }

        var bounds = BoundingBox3d.empty
        for (lineNumber, rawLine) in enumerateLines(text) {
            if lineNumber & 255 == 0 { try Task.checkCancellation() }
            let trimmed = stripComment(rawLine).trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let directive = parts.first else { continue }
            if directive == "v" {
                let pos = try parsePosition(parts: parts, lineNumber: lineNumber)
                let nativePos = axisProfile.toNativePosition(pos)
                bounds = bounds.expanded(by: nativePos)
            }
        }
        return bounds
    }

    // MARK: - OBJ Importer (IO-02)

    public static func importOBJ(
        from url: URL,
        axisProfile: OBJAxisProfile = OBJAxisProfile(),
        allowPartialPreview: Bool = false
    ) throws -> ExchangeImportResult {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw ExchangeError.ioFailure("Failed to read OBJ '\(url.lastPathComponent)': \(error.localizedDescription)")
        }
        let baseName = url.deletingPathExtension().lastPathComponent
        return try importOBJ(
            data: data,
            name: baseName.isEmpty ? "Imported" : baseName,
            axisProfile: axisProfile,
            allowPartialPreview: allowPartialPreview
        )
    }

    private struct OBJFaceCorner {
        let vIndex: Int
        let vtIndex: Int?
        let vnIndex: Int?
    }

    private struct OBJFace {
        let corners: [OBJFaceCorner]
        let materialSlot: UInt32
    }

    private struct OBJGroupSection {
        let name: String
        var faces: [OBJFace] = []
        var materialNames: [String] = []
        var materialSlotByName: [String: UInt32] = [:]
    }

    public static func importOBJ(
        data: Data,
        name: String = "Imported",
        axisProfile: OBJAxisProfile = OBJAxisProfile(),
        allowPartialPreview: Bool = false
    ) throws -> ExchangeImportResult {
        try Task.checkCancellation()
        guard let text = String(data: data, encoding: .utf8) else {
            throw ExchangeError.invalidInput("OBJ file is not valid UTF-8.")
        }

        var positions: [SIMD3<Double>] = []
        var texCoords: [SIMD2<Double>] = []
        var normals: [SIMD3<Double>] = []

        var sections: [OBJGroupSection] = []
        var sectionIndexByName: [String: Int] = [:]
        var activeSectionName = name.isEmpty ? "Imported" : name
        var activeMaterialName: String? = nil

        var warnings: [DiagnosticItem] = []
        var errors: [DiagnosticItem] = []
        var informationalNotes: [String] = []
        var ignoredMtlLibs: [String] = []
        var totalTriangles = 0

        func currentSectionIndex() -> Int {
            if let existing = sectionIndexByName[activeSectionName] {
                return existing
            }
            let idx = sections.count
            sections.append(OBJGroupSection(name: activeSectionName))
            sectionIndexByName[activeSectionName] = idx
            return idx
        }

        for (lineNumber, rawLine) in enumerateLines(text) {
            if lineNumber & 255 == 0 { try Task.checkCancellation() }
            let trimmed = stripComment(rawLine).trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }

            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let directive = parts.first else { continue }

            switch directive {
            case "v":
                let pos = try parsePosition(parts: parts, lineNumber: lineNumber)
                positions.append(axisProfile.toNativePosition(pos))

            case "vt":
                guard parts.count >= 2 else {
                    throw ExchangeError.invalidInput("Malformed texture coordinate 'vt' (expected at least 1 component).", line: lineNumber)
                }
                let u = try parseFiniteDouble(parts[1], context: "vt.u", lineNumber: lineNumber)
                let v = (parts.count >= 3)
                    ? try parseFiniteDouble(parts[2], context: "vt.v", lineNumber: lineNumber)
                    : 0.0
                texCoords.append(axisProfile.convertUV(SIMD2<Double>(u, v)))

            case "vn":
                guard parts.count >= 4 else {
                    throw ExchangeError.invalidInput("Malformed vertex normal 'vn' (expected 3 components).", line: lineNumber)
                }
                let nx = try parseFiniteDouble(parts[1], context: "vn.x", lineNumber: lineNumber)
                let ny = try parseFiniteDouble(parts[2], context: "vn.y", lineNumber: lineNumber)
                let nz = try parseFiniteDouble(parts[3], context: "vn.z", lineNumber: lineNumber)
                let rotated = axisProfile.toNativeDirection(SIMD3<Double>(nx, ny, nz))
                normals.append(rotated.normalized() ?? rotated)

            case "o":
                let objName = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
                activeSectionName = objName.isEmpty ? name : objName

            case "g":
                let grpName = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
                activeSectionName = grpName.isEmpty ? name : grpName

            case "usemtl":
                let matName = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
                activeMaterialName = matName.isEmpty ? nil : matName

            case "mtllib":
                // SECURITY (IO-02 / ARCH-04): NEVER read external material library paths!
                let mtlPath = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
                ignoredMtlLibs.append(mtlPath.isEmpty ? "(unnamed)" : mtlPath)
                warnings.append(DiagnosticItem(
                    code: "OBJ_MTLLIB_IGNORED",
                    severity: .warning,
                    message: "Ignored external material library directive 'mtllib \(mtlPath)' on line \(lineNumber); single-file OBJ import never loads external files.",
                    suggestedAction: "Assign native materials after import or use self-contained GLB for materials and textures."
                ))

            case "s", "l", "p", "vp":
                // Smoothing groups and non-surface directives are ignored safely.
                break

            case "f":
                let vertexTokens = parts.dropFirst()
                guard vertexTokens.count >= 3 else {
                    throw ExchangeError.invalidInput("Face has fewer than 3 vertices.", line: lineNumber)
                }

                var corners: [OBJFaceCorner] = []
                corners.reserveCapacity(vertexTokens.count)
                var seenVertexIndices = Set<Int>()

                for token in vertexTokens {
                    let parsed = try parseFaceCorner(
                        token: token,
                        vertexCount: positions.count,
                        texCoordCount: texCoords.count,
                        normalCount: normals.count,
                        lineNumber: lineNumber
                    )
                    guard seenVertexIndices.insert(parsed.vIndex).inserted else {
                        throw ExchangeError.invalidInput(
                            "Face repeats vertex index \(parsed.vIndex + 1) on line \(lineNumber).",
                            line: lineNumber
                        )
                    }
                    corners.append(parsed)
                }

                totalTriangles += (corners.count - 2)
                guard totalTriangles <= ExchangeLimits.maxMeshTriangles else {
                    throw ExchangeError.invalidInput(
                        "OBJ triangle count (\(totalTriangles)) exceeds maximum allowed limit (\(ExchangeLimits.maxMeshTriangles)).",
                        line: lineNumber
                    )
                }

                let secIdx = currentSectionIndex()
                let slotIdx: UInt32
                if let matName = activeMaterialName {
                    if let existingSlot = sections[secIdx].materialSlotByName[matName] {
                        slotIdx = existingSlot
                    } else {
                        let newSlot = UInt32(sections[secIdx].materialNames.count)
                        sections[secIdx].materialNames.append(matName)
                        sections[secIdx].materialSlotByName[matName] = newSlot
                        slotIdx = newSlot
                    }
                } else {
                    slotIdx = 0
                }

                sections[secIdx].faces.append(OBJFace(corners: corners, materialSlot: slotIdx))

            default:
                // Unknown directive: ignore with a warning rather than silently misinterpreting
                warnings.append(DiagnosticItem(
                    code: "OBJ_UNKNOWN_DIRECTIVE",
                    severity: .warning,
                    message: "Ignored unsupported OBJ directive '\(directive)' on line \(lineNumber)."
                ))
            }
        }

        let nonEmptySections = sections.filter { !$0.faces.isEmpty }
        guard !nonEmptySections.isEmpty else {
            throw ExchangeError.invalidInput("OBJ file contains no faces.")
        }

        // Build isolated DocumentSnapshot with one SceneObject per non-empty group/object
        let rootCollectionID = CollectionID()
        var objects: [ObjectID: SceneObject] = [:]
        var objectOrder: [ObjectID] = []
        var meshes: [MeshID: MeshHandle] = [:]
        var meshNames: [MeshID: String] = [:]
        var materials: [MaterialID: MaterialResource] = [:]
        var materialIDByName: [String: MaterialID] = [:]

        var nameAllocator = UniqueNameAllocator()
        var worldBounds = BoundingBox3d.empty
        var isPartialPreview = false

        for (orderIdx, sec) in nonEmptySections.enumerated() {
            try Task.checkCancellation()
            // Remap only vertices referenced by this group without spatially welding distinct vertex records
            var localVertexRemap: [Int: UInt32] = [:]
            var localPositions: [SIMD3<Double>] = []
            var faceCornerCounts: [UInt32] = []
            var faceVertexIndices: [UInt32] = []
            var cornerUVs: [SIMD2<Float>] = []
            var cornerNormals: [SIMD3<Float>] = []
            var faceMaterialSlots: [UInt32] = []

            var groupHasUVs = false
            var groupHasNormals = false

            for (offset, face) in sec.faces.enumerated() {
                if offset & 1023 == 0 { try Task.checkCancellation() }
                faceCornerCounts.append(UInt32(face.corners.count))
                faceMaterialSlots.append(face.materialSlot)
                for corner in face.corners {
                    let localIdx: UInt32
                    if let existing = localVertexRemap[corner.vIndex] {
                        localIdx = existing
                    } else {
                        localIdx = UInt32(localPositions.count)
                        localVertexRemap[corner.vIndex] = localIdx
                        localPositions.append(positions[corner.vIndex])
                    }
                    faceVertexIndices.append(localIdx)

                    if let vtIdx = corner.vtIndex {
                        groupHasUVs = true
                        let uv = texCoords[vtIdx]
                        cornerUVs.append(SIMD2<Float>(Float(uv.x), Float(uv.y)))
                    } else {
                        cornerUVs.append(.zero)
                    }

                    if let vnIdx = corner.vnIndex {
                        groupHasNormals = true
                        let n = normals[vnIdx]
                        cornerNormals.append(SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z)))
                    } else {
                        cornerNormals.append(.zero)
                    }
                }
            }

            let meshID = MeshID()
            let buildResult = MeshHandle.buildFromRaw(
                id: meshID,
                positions: localPositions,
                faceCornerCounts: faceCornerCounts,
                faceVertexIndices: faceVertexIndices,
                cornerUVs: groupHasUVs ? cornerUVs : nil,
                cornerNormals: groupHasNormals ? cornerNormals : nil,
                faceMaterialSlots: faceMaterialSlots,
                allowReadOnlyFallback: allowPartialPreview
            )

            let handle: MeshHandle
            switch buildResult {
            case .success(let built):
                handle = built.mesh
                if built.mesh.isReadOnlyPreview {
                    isPartialPreview = true
                    warnings.append(contentsOf: built.diagnostics.map {
                        DiagnosticItem(
                            code: $0.code,
                            severity: .warning,
                            message: "Group '\(sec.name)' loaded as read-only preview: \($0.message)",
                            targetEntity: sec.name
                        )
                    })
                }
            case .failure(let err):
                if case .geometryFailure(_, let msg, let diags) = err {
                    errors.append(contentsOf: diags)
                    throw ExchangeError.invalidInput("OBJ group '\(sec.name)' failed mesh validation: \(msg)")
                }
                throw ExchangeError.invalidInput("OBJ group '\(sec.name)' failed mesh validation: \(err.localizedDescription)")
            }

            let uniqueName = nameAllocator.allocate(sec.name, fallback: "Mesh")
            var slotMatIDs: [MaterialID?] = []
            if sec.materialNames.isEmpty {
                slotMatIDs = [nil]
            } else {
                for mName in sec.materialNames {
                    if let existingID = materialIDByName[mName] {
                        slotMatIDs.append(existingID)
                    } else {
                        let mat = MaterialResource(name: mName)
                        materials[mat.id] = mat
                        materialIDByName[mName] = mat.id
                        slotMatIDs.append(mat.id)
                    }
                }
            }

            let oid = ObjectID()
            let obj = SceneObject(
                id: oid,
                name: uniqueName,
                collectionID: rootCollectionID,
                parentID: nil,
                childOrder: orderIdx,
                transform: .identity,
                kind: .mesh(MeshObjectData(
                    meshID: meshID,
                    materialSlots: slotMatIDs,
                    modifiers: []
                ))
            )

            meshes[meshID] = handle
            meshNames[meshID] = uniqueName
            objects[oid] = obj
            objectOrder.append(oid)
            worldBounds = worldBounds.union(handle.bounds)
        }

        if axisProfile.sourceUnit != .meters || axisProfile.upAxis != .y {
            informationalNotes.append(
                "Converted OBJ coordinates from \(axisProfile.sourceUnit.rawValue) (\(axisProfile.upAxis.rawValue.uppercased())-up) to meters (Y-up)."
            )
        }
        if axisProfile.flipV {
            informationalNotes.append("Flipped UV V coordinates from bottom-left OBJ space to top-left native space.")
        }
        if !ignoredMtlLibs.isEmpty {
            informationalNotes.append("Omitted external material libraries (\(ignoredMtlLibs.joined(separator: ", "))).")
        }

        let rootCollection = CollectionNode(
            id: rootCollectionID,
            name: "Scene",
            parentID: nil,
            childCollectionIDs: [],
            objectIDs: objectOrder
        )

        let snapshot = DocumentSnapshot(
            documentID: DocumentID(),
            generation: 0,
            revision: 0,
            name: name,
            displayUnit: .meters,
            rootCollectionID: rootCollectionID,
            collections: [rootCollectionID: rootCollection],
            objects: objects,
            objectOrder: objectOrder,
            meshes: meshes,
            meshNames: meshNames,
            materials: materials,
            images: [:],
            clips: [:],
            environment: EnvironmentSettings(),
            renderSettings: RenderSettings(),
            isReadOnly: isPartialPreview,
            repairIssues: isPartialPreview ? warnings : []
        )

        let report = ExchangeConversionReport(
            losses: [],
            informationalNotes: informationalNotes,
            warnings: warnings,
            errors: errors,
            requiredLossCodes: [],
            isBlocked: false
        )

        return ExchangeImportResult(
            snapshot: snapshot,
            bounds: worldBounds,
            report: report,
            isPartialPreview: isPartialPreview
        )
    }

    // MARK: - OBJ Preflight & Exporter (IO-02)

    private struct OBJExportPlan {
        let packet: RenderPacket
        let exportedMeshIDs: [ObjectID]
        let report: ExchangeConversionReport
    }

    public static func preflightOBJExport(
        snapshot: DocumentSnapshot,
        options: OBJExportOptions = OBJExportOptions()
    ) -> ExchangeConversionReport {
        prepareOBJExportPlan(snapshot: snapshot, options: options).report
    }

    public static func exportOBJ(
        snapshot: DocumentSnapshot,
        options: OBJExportOptions = OBJExportOptions()
    ) throws -> (data: Data, report: ExchangeConversionReport) {
        let plan = prepareOBJExportPlan(snapshot: snapshot, options: options)
        let report = plan.report

        if report.isBlocked {
            throw ExchangeError.blocked(report)
        }
        let unapproved = report.requiredLossCodes.subtracting(options.approvedLosses)
        if !unapproved.isEmpty {
            throw ExchangeError.unapprovedLosses(unapproved, report)
        }

        let data = encodeOBJ(snapshot: snapshot, plan: plan, profile: options.axisProfile)
        return (data: data, report: report)
    }

    public static func exportOBJ(
        snapshot: DocumentSnapshot,
        to url: URL,
        options: OBJExportOptions = OBJExportOptions()
    ) throws -> ExchangeConversionReport {
        // Strictly validate & generate BEFORE touching destination file (T09: denied loss leaves previous output unchanged!)
        let (data, report) = try exportOBJ(snapshot: snapshot, options: options)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw ExchangeError.ioFailure("Failed to write OBJ to '\(url.path)': \(error.localizedDescription)")
        }
        return report
    }

    public static func preflightWithMaterials(snapshot: DocumentSnapshot,
                                              options: OBJExportOptions = .init()) -> ExchangeConversionReport {
        let original = snapshot, snapshot = original.withoutVisualNodes().usingOnlyBoundMap()
        let plan = prepareOBJExportPlan(snapshot: snapshot, options: options)
        var report = plan.report
        let ids = snapshot.materialIDs(on: plan.exportedMeshIDs)
        report.informationalNotes += original.visualNodeNotes(ids,
            carried: "The color image made from them transfers. Metal and roughness become their average, bumps and glow stay behind.")
        for id in ids.sorted() {
            guard let material = snapshot.materials[id], material.baseColorTexture?.udimTiles == nil, material.baseColorTexture != nil,
                  !OBJMaterials.usesWrittenMap(material, in: snapshot) else { continue }
            report.warnings.append(.init(code: "OBJ_MAP_OMITTED", severity: .warning,
                message: "OBJ holds one UV map for each mesh. The color image of ‘\(material.name)’ uses another one and is left out.",
                targetEntity: id.uuidString))
        }
        for i in report.losses.indices where report.losses[i].code == .materials &&
            report.losses[i].message.hasPrefix("Single-file OBJ") {
            report.losses[i] = .init(code: .materials,
                message: "MTL retains diffuse color, opacity, Pr, Pm and the primary PNG or JPEG diffuse map. Other nodes, UDIM, alpha cutoffs and placement colors are omitted.",
                affectedEntities: report.losses[i].affectedEntities)
        }
        return report
    }

    public static func exportWithMaterials(snapshot: DocumentSnapshot, to file: URL,
                                           options: OBJExportOptions = .init(),
                                           overwrite: Bool = false) throws -> ExchangeConversionReport {
        let report = preflightWithMaterials(snapshot: snapshot, options: options)
        let snapshot = snapshot.withoutVisualNodes(averaging: true).usingOnlyBoundMap()
        guard !report.isBlocked else { throw ExchangeError.blocked(report) }
        let missing = report.requiredLossCodes.subtracting(options.approvedLosses)
        guard missing.isEmpty else { throw ExchangeError.unapprovedLosses(missing, report) }
        let plan = prepareOBJExportPlan(snapshot: snapshot, options: options)
        let output = try ExchangeFiles(file)
        // Particles bring the materials of the objects they look like.
        let shown = Set(plan.exportedMeshIDs), placed = plan.packet.instanceBatches.map(\.prototype).filter { shown.contains($0.objectID) }.flatMap { $0.materialSlots.compactMap { $0 } }
        let ids = Set(plan.exportedMeshIDs.flatMap { snapshot.objects[$0]?.kind.meshData?.materialSlots.compactMap { $0 } ?? [] } + placed)
        let resources = try OBJMaterials.assets(ids, snapshot: snapshot)
        let data = encodeOBJ(snapshot: snapshot, plan: plan, profile: options.axisProfile,
                             library: output.prefix + "Scene.mtl")
        try output.publish(data, resources: resources, overwrite: overwrite)
        return report
    }

    private static func prepareOBJExportPlan(
        snapshot: DocumentSnapshot,
        options: OBJExportOptions
    ) -> OBJExportPlan {
        var losses: [ExchangeLossItem] = []
        var informationalNotes: [String] = []
        var warnings: [DiagnosticItem] = []
        var errors: [DiagnosticItem] = []

        let evaluator = options.evaluator ?? SceneEvaluator()
        let snapshot = ParticleExport.source(snapshot, clipID: options.clipID ?? snapshot.renderSettings.activeClipID, frame: options.currentPoseFrame ?? 0)
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: options.clipID, frame: options.currentPoseFrame ?? 0, quality: .full).hangingParticlesOnEmitters(in: snapshot)
        warnings += packet.missingTargetWarnings
        if packet.hasBlockingErrors {
            errors.append(contentsOf: packet.diagnostics.filter { $0.severity == .error })
        }
        let instancesByID = Dictionary(uniqueKeysWithValues: packet.instances.map { ($0.objectID, $0) })

        let placementsByID = Dictionary(grouping: packet.instanceBatches, by: { $0.prototype.objectID })
        let allOrderedIDs = orderedObjectIDs(in: snapshot)
        let scopeIDs: Set<ObjectID>
        if let selected = options.selectedObjectIDs {
            scopeIDs = snapshot.exportScope(selected, expands: options.expandObjectSelection)
        } else {
            scopeIDs = Set(allOrderedIDs)
        }

        var exportedMeshIDs: [ObjectID] = []
        var omittedMaterialNames: [String] = []
        var seenMaterialIDs = Set<MaterialID>()
        var omittedLightNames: [String] = []
        var omittedCameraNames: [String] = []
        var flattenedHierarchyEntities: [String] = []
        var objectsWithModifiers: [String] = []
        var meshesWithPins: [String] = []
        var checkedPinKeys = Set<String>()

        for oid in allOrderedIDs where scopeIDs.contains(oid) {
            guard let obj = snapshot.objects[oid] else { continue }
            let renderVis = snapshot.effectiveRenderVisible(objectID: oid)
            let viewportVis = snapshot.viewportVisibleIgnoringIsolation(objectID: oid)

            switch obj.kind {
            case .light:
                if renderVis { omittedLightNames.append(obj.name) }
                continue
            case .camera:
                if renderVis { omittedCameraNames.append(obj.name) }
                continue
            case .empty:
                if renderVis { flattenedHierarchyEntities.append(obj.name) }
                continue
            case .mesh(let meshData):
                guard renderVis else { continue }
                if !viewportVis {
                    if options.includeHiddenRenderEnabled {
                        warnings.append(DiagnosticItem(
                            code: "OBJ_HIDDEN_RENDER_INCLUDED",
                            severity: .warning,
                            message: "Object '\(obj.name)' is hidden in the viewport but render-enabled; it will be included in the OBJ export.",
                            targetEntity: oid.uuidString
                        ))
                    } else {
                        continue
                    }
                }

                let batches = placementsByID[oid] ?? []
                if batches.contains(where: { $0.placements.contains { $0.color != .one } }) {
                    omittedMaterialNames.append("\(obj.name) placement colors")
                }
                if obj.parentID != nil || !batches.isEmpty {
                    flattenedHierarchyEntities.append(obj.name)
                }

                guard let baseMesh = snapshot.meshes[meshData.meshID] else {
                    errors.append(DiagnosticItem(
                        code: "OBJ_MISSING_MESH",
                        severity: .error,
                        message: "Object '\(obj.name)' references missing mesh \(meshData.meshID.uuidString).",
                        targetEntity: oid.uuidString
                    ))
                    continue
                }
                if baseMesh.isReadOnlyPreview {
                    errors.append(DiagnosticItem(
                        code: "OBJ_READ_ONLY_MESH",
                        severity: .error,
                        message: "Object '\(obj.name)' uses an unvalidated read-only preview mesh and cannot be exported.",
                        targetEntity: oid.uuidString
                    ))
                    continue
                }
                guard let inst = instancesByID[oid] ?? batches.first?.prototype else {
                    errors.append(DiagnosticItem(
                        code: "OBJ_EVALUATION_FAILED",
                        severity: .error,
                        message: "Object '\(obj.name)' failed display evaluation or triangulation.",
                        targetEntity: oid.uuidString
                    ))
                    continue
                }
                if inst.hasInvalidModifier {
                    errors.append(DiagnosticItem(
                        code: "OBJ_INVALID_MODIFIER_STACK",
                        severity: .error,
                        message: "Modifier stack failed on '\(obj.name)'. OBJ export is blocked to avoid exporting stale geometry.",
                        targetEntity: (inst.firstFailingModifierID?.uuidString) ?? oid.uuidString
                    ))
                    continue
                }
                guard let evalMesh = packet.meshes[inst.contentKey] else {
                    errors.append(DiagnosticItem(
                        code: "OBJ_MISSING_EVALUATED_MESH",
                        severity: .error,
                        message: "Evaluated mesh unavailable for '\(obj.name)'.",
                        targetEntity: oid.uuidString
                    ))
                    continue
                }

                if meshData.modifiers.contains(where: \.enabled) {
                    objectsWithModifiers.append(obj.name)
                }
                if checkedPinKeys.insert(evalMesh.contentKey).inserted {
                    let pinFlag = UInt32(PG_CORNER_UV_PINNED.rawValue)
                    if evalMesh.meshHandle.corners.contains(where: { ($0.flags & pinFlag) != 0 }) {
                        meshesWithPins.append(obj.name)
                    }
                }

                for slot in meshData.materialSlots {
                    if let matID = slot, seenMaterialIDs.insert(matID).inserted {
                        let matName = snapshot.materials[matID]?.name ?? matID.uuidString
                        omittedMaterialNames.append(matName)
                    }
                }

                exportedMeshIDs.append(oid)
            }
        }

        errors.append(contentsOf: PlacementExport.preflight(
            .obj, snapshot: snapshot, packet: packet, ids: Set(exportedMeshIDs),
            frame: options.currentPoseFrame, notes: &informationalNotes))

        // Report losses per IO-02
        if !omittedMaterialNames.isEmpty {
            losses.append(ExchangeLossItem(
                code: .materials,
                message: "Single-file OBJ export omits material libraries, embedded images and placement colors.",
                affectedEntities: omittedMaterialNames
            ))
        }

        let hasEnvironmentLighting = snapshot.environment.studioPreviewOverride
            || (snapshot.environment.preset != .transparent && snapshot.environment.ambientIntensity > 0.0)
            || abs(snapshot.environment.exposureStops) > 1e-9

        if !omittedLightNames.isEmpty || (options.selectedObjectIDs == nil && hasEnvironmentLighting) {
            var affected = omittedLightNames
            if options.selectedObjectIDs == nil && hasEnvironmentLighting {
                affected.append("Environment (\(snapshot.environment.preset.rawValue))")
            }
            losses.append(ExchangeLossItem(
                code: .lighting,
                message: "Wavefront OBJ export omits scene lights and studio environment settings.",
                affectedEntities: affected
            ))
        }

        // Optics loss: omitted cameras or animated focal-length / light-intensity tracks
        var opticsEntities = omittedCameraNames
        for clip in snapshot.clips.values {
            for track in clip.tracks where !track.keyframes.isEmpty {
                switch track.target {
                case .cameraFocalLength(let oid), .lightIntensity(let oid):
                    if scopeIDs.contains(oid) {
                        opticsEntities.append("\(clip.name):\(snapshot.objects[oid]?.name ?? oid.uuidString)")
                    }
                default:
                    break
                }
            }
        }
        if !opticsEntities.isEmpty {
            losses.append(ExchangeLossItem(
                code: .optics,
                message: "Wavefront OBJ export omits cameras and animated optics curves.",
                affectedEntities: opticsEntities
            ))
        }

        // Animation loss
        var animatedClips = scopeIDs.sorted().compactMap { snapshot.objects[$0] }
            .filter(ConstrainedMotion.timeDriven).map(\.name)
        for clip in snapshot.clips.values.sorted(by: { $0.name < $1.name }) {
            let affectsScope = clip.tracks.contains { !$0.keyframes.isEmpty && scopeIDs.contains($0.target.objectID) }
            if affectsScope {
                animatedClips.append(clip.name)
            }
        }
        if !animatedClips.isEmpty {
            losses.append(ExchangeLossItem(
                code: .animation,
                message: "Wavefront OBJ export omits animation clips and exports static geometry only.",
                affectedEntities: animatedClips
            ))
        }

        // Hierarchy loss (flattening parent-child transforms or omitting empty hierarchy nodes)
        if !flattenedHierarchyEntities.isEmpty {
            losses.append(ExchangeLossItem(
                code: .hierarchy,
                message: "Wavefront OBJ export flattens object hierarchy and shared placements, baking world transforms into vertex positions.",
                affectedEntities: flattenedHierarchyEntities
            ))
        }

        if !objectsWithModifiers.isEmpty {
            informationalNotes.append(
                "Evaluated modifier stacks at full quality for \(objectsWithModifiers.joined(separator: ", "))."
            )
        }
        if !meshesWithPins.isEmpty {
            informationalNotes.append(
                "Removed native UV pin flags during OBJ export for \(meshesWithPins.joined(separator: ", "))."
            )
        }

        MeshMotionExport.appendLoss(snapshot, ids: scopeIDs, format: "OBJ", frame: options.currentPoseFrame ?? 0, to: &losses)
        ParticleExport.appendLoss(snapshot, ids: scopeIDs, format: "OBJ", frame: options.currentPoseFrame ?? 0, to: &losses)
        ExchangeRegistry.appendAuthoringLosses(snapshot, to: &losses)
        let report = ExchangeConversionReport(
            losses: losses,
            informationalNotes: informationalNotes,
            warnings: warnings,
            errors: errors
        )

        return OBJExportPlan(packet: packet, exportedMeshIDs: exportedMeshIDs, report: report)
    }

    private static func encodeOBJ(
        snapshot: DocumentSnapshot,
        plan: OBJExportPlan,
        profile: OBJAxisProfile,
        library: String? = nil
    ) -> Data {
        let instancesByID = Dictionary(uniqueKeysWithValues: plan.packet.instances.map { ($0.objectID, $0) })
        var output = OBJWriter()
        output.line("# Exported by MacPoly PolyExchange \(PolyExchangeModule.version)")
        output.line("# Units: \(profile.sourceUnit.rawValue), Up-Axis: +\(profile.upAxis.rawValue.uppercased())")

        var nameAllocator = UniqueNameAllocator()
        if let library { output.line("mtllib " + library) }
        // Lines of each kind so far. OBJ counts them from 1, each kind for itself.
        var pointCount = 0, uvCount = 0, normalCount = 0

        func write(_ name: String, mesh: EvaluatedRenderMesh, slots: [MaterialID?], worldMatrix: simd_double4x4) {
            let dm = mesh.displayMesh
            let vertices = dm.vertices
            let indices = dm.indices
            guard !vertices.isEmpty && indices.count >= 3 else { return }

            let sanitizedName = sanitizeOBJGroupName(nameAllocator.allocate(name, fallback: "Mesh"))
            output.line("g \(sanitizedName)")

            let upper3 = worldMatrix.upperLeft3x3
            let det = simd_determinant(upper3)
            let reverseWinding = det.isFinite && det < 0.0
            let normalMat = worldMatrix.normalMatrix3x3

            // One line for each point of the mesh, however many faces, seams and hard edges meet there. Points at the same place that
            // are separate in the mesh stay separate. Maps and normals belong to the corners of the faces.
            var points = [UInt64: Int](), uvs = [CornerUV: Int](), normals = [SIMD3<Float>: Int]()
            var corners = [(point: Int, uv: Int, normal: Int)]()
            corners.reserveCapacity(vertices.count)
            for v in vertices {
                let point = points[v.vertexID] ?? {
                    pointCount += 1
                    let world = worldMatrix.transformPoint(SIMD3(Double(v.position.x), Double(v.position.y), Double(v.position.z)))
                    output.vertex("v", profile.fromNativePosition(world))
                    return pointCount
                }()
                points[v.vertexID] = point
                // Corners share a map line only at the same point, so that islands that lie on top of each other stay separate.
                let place = CornerUV(point: point, uv: SIMD2(v.uv.x, v.uv.y))
                let uv = uvs[place] ?? {
                    uvCount += 1
                    output.vertex("vt", profile.convertUV(SIMD2(Double(v.uv.x), Double(v.uv.y))))
                    return uvCount
                }()
                uvs[place] = uv
                let direction = SIMD3(v.normal.x, v.normal.y, v.normal.z)
                let normal = normals[direction] ?? {
                    normalCount += 1
                    let world = (normalMat * SIMD3<Double>(direction)).normalized() ?? SIMD3(0, 1, 0)
                    output.vertex("vn", profile.fromNativeDirection(world).normalized() ?? SIMD3(0, 1, 0))
                    return normalCount
                }()
                normals[direction] = normal
                corners.append((point, uv, normal))
            }

            // The display vertices are the corners of the mesh in order, so a triangle leads back to the whole face it was cut from.
            let faces = mesh.meshHandle.faces
            var faceOf = [Int](repeating: -1, count: vertices.count)
            if mesh.meshHandle.cornerCount == vertices.count {
                withExtendedLifetime(mesh.meshHandle) {
                    for (number, face) in faces.enumerated() {
                        let range = Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)
                        guard range.upperBound <= corners.count, Set(range.map { corners[$0].point }).count == range.count else { continue }
                        for corner in range { faceOf[corner] = number }
                    }
                }
            }
            func write(_ face: [Int]) {
                // A mirrored object turns its faces around.
                let ordered = reverseWinding ? [face[0]] + face.dropFirst().reversed() : face
                output.line("f" + ordered.map { let c = corners[$0]; return " \(c.point)/\(c.uv)/\(c.normal)" }.joined())
            }
            var bindings = [Int: String](), written = [Bool](repeating: false, count: faces.count)
            if library != nil {
                for submesh in dm.submeshes {
                    let index = Int(submesh.materialSlot)
                    let id = slots.indices.contains(index) ? slots[index] : nil
                    bindings[Int(submesh.indexOffset) / 3] = id.map { OBJMaterials.name($0, in: snapshot) } ?? "Default"
                }
            }
            for t in 0..<indices.count / 3 {
                if let binding = bindings[t] { output.line("usemtl " + binding) }
                let triangle = (0..<3).map { Int(indices[t * 3 + $0]) }, number = faceOf[triangle[0]]
                guard number >= 0 else { write(triangle); continue }
                guard !written[number] else { continue }
                written[number] = true
                let face = faces[number]
                write(Array(Int(face.cornerStart)..<Int(face.cornerStart) + Int(face.cornerCount)))
            }
        }

        let batches = Dictionary(grouping: plan.packet.instanceBatches, by: { $0.prototype.objectID })
        for oid in plan.exportedMeshIDs {
            if let inst = instancesByID[oid], let mesh = plan.packet.meshes[inst.contentKey] {
                write(inst.name, mesh: mesh, slots: inst.materialSlots, worldMatrix: inst.worldMatrix)
            }
            for batch in batches[oid] ?? [] {
                let host = batch.prototype
                guard let mesh = plan.packet.meshes[host.contentKey] else { continue }
                for p in batch.placements {
                    write("\(host.name)_\(p.stableID)", mesh: mesh, slots: host.materialSlots,
                          worldMatrix: host.worldMatrix * p.localMatrix.placementMatrix)
                }
            }
        }

        return Data(output.bytes)
    }

    // MARK: - Parsing & Formatting Helpers

    // Keep only the current line alive. A large OBJ used to require a
    // second, eager array of all line ranges before cancellation was possible.
    private static func enumerateLines(_ text: String) -> AnyIterator<(Int, Substring)> {
        var remaining = text[...]
        var line = 0
        return AnyIterator {
            guard !remaining.isEmpty else { return nil }
            line += 1
            let end = remaining.firstIndex { $0 == "\n" || $0 == "\r" || $0 == "\r\n" } ?? remaining.endIndex
            let value = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            return (line, value)
        }
    }

    private static func stripComment(_ line: Substring) -> Substring {
        if let hashIdx = line.firstIndex(of: "#") {
            return line[..<hashIdx]
        }
        return line
    }

    private static func parsePosition(parts: [Substring], lineNumber: Int) throws -> SIMD3<Double> {
        guard parts.count >= 4 else {
            throw ExchangeError.invalidInput("Malformed vertex position 'v' (expected 3 coordinates).", line: lineNumber)
        }
        let x = try parseFiniteDouble(parts[1], context: "v.x", lineNumber: lineNumber)
        let y = try parseFiniteDouble(parts[2], context: "v.y", lineNumber: lineNumber)
        let z = try parseFiniteDouble(parts[3], context: "v.z", lineNumber: lineNumber)
        return SIMD3<Double>(x, y, z)
    }

    private static func parseFiniteDouble(_ token: Substring, context: String, lineNumber: Int) throws -> Double {
        guard let value = Double(token), value.isFinite else {
            throw ExchangeError.invalidInput("Invalid or non-finite numeric value '\(token)' for \(context).", line: lineNumber)
        }
        return value
    }

    private static func parseFaceCorner(
        token: Substring,
        vertexCount: Int,
        texCoordCount: Int,
        normalCount: Int,
        lineNumber: Int
    ) throws -> OBJFaceCorner {
        let fields = token.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count >= 1 && fields.count <= 3 else {
            throw ExchangeError.invalidInput("Invalid face vertex reference '\(token)'.", line: lineNumber)
        }

        guard !fields[0].isEmpty else {
            throw ExchangeError.invalidInput("Missing vertex index in face reference '\(token)'.", line: lineNumber)
        }
        let vIdx = try resolveOBJIndex(fields[0], count: vertexCount, kind: "vertex", lineNumber: lineNumber)

        var vtIdx: Int? = nil
        if fields.count >= 2 && !fields[1].isEmpty {
            vtIdx = try resolveOBJIndex(fields[1], count: texCoordCount, kind: "texture coordinate", lineNumber: lineNumber)
        }

        var vnIdx: Int? = nil
        if fields.count == 3 && !fields[2].isEmpty {
            vnIdx = try resolveOBJIndex(fields[2], count: normalCount, kind: "normal", lineNumber: lineNumber)
        }

        return OBJFaceCorner(vIndex: vIdx, vtIndex: vtIdx, vnIndex: vnIdx)
    }

    private static func resolveOBJIndex(
        _ token: Substring,
        count: Int,
        kind: String,
        lineNumber: Int
    ) throws -> Int {
        guard let raw = Int(token) else {
            throw ExchangeError.invalidInput("Non-integer \(kind) index '\(token)'.", line: lineNumber)
        }
        guard raw != 0 else {
            throw ExchangeError.invalidInput("OBJ \(kind) index 0 is invalid (indices are 1-based or negative relative).", line: lineNumber)
        }
        let resolved = (raw > 0) ? (raw - 1) : (count + raw)
        guard resolved >= 0 && resolved < count else {
            throw ExchangeError.invalidInput(
                "Out-of-bounds \(kind) index \(raw) (available count: \(count)).",
                line: lineNumber
            )
        }
        return resolved
    }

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

    private static func sanitizeOBJGroupName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "\t", with: "_")
            .replacingOccurrences(of: "\n", with: "_")
            .replacingOccurrences(of: "\r", with: "_")
        return cleaned.isEmpty ? "Mesh" : cleaned
    }

    /// Write numeric fields directly to the UTF-8 buffer. Keeping every line
    /// in a String array would retain several extra copies of large exports.
    private struct CornerUV: Hashable {
        var point: Int
        var uv: SIMD2<Float>
    }

    private struct OBJWriter {
        var bytes = [UInt8]()

        mutating func line(_ value: String) {
            bytes.append(contentsOf: value.utf8)
            bytes.append(10)
        }

        mutating func vertex<Vector: SIMD>(_ directive: String, _ vector: Vector) where Vector.Scalar == Double {
            bytes.append(contentsOf: directive.utf8)
            for index in vector.indices {
                bytes.append(32)
                number(vector[index])
            }
            bytes.append(10)
        }

        private mutating func number(_ value: Double) {
            let clean = abs(value) < 1e-12 ? 0.0 : value
            let scaled = abs(clean) * 1_000_000
            let rounded = scaled.rounded(.toNearestOrEven)
            // Foundation formats the decimal representation, which can round
            // differently from the binary product at a half-unit boundary.
            // Keep the original formatter for ambiguous rounds, large numbers
            // and nonfinite input. Only convert bounded values to integers.
            guard scaled < 1e13, abs(scaled - rounded) < 0.5 - 1e-13 * max(scaled, 1) else {
                let text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), clean)
                bytes.append(contentsOf: text.utf8)
                return
            }
            if clean < 0 { bytes.append(45) }
            let digits = Int(rounded)
            let whole = digits / 1_000_000
            if whole < 10 {
                bytes.append(48 + UInt8(whole))
            } else {
                bytes.append(contentsOf: String(whole).utf8)
            }
            bytes.append(46)
            for divisor in [100_000, 10_000, 1_000, 100, 10, 1] {
                bytes.append(48 + UInt8(digits / divisor % 10))
            }
        }
    }
}
