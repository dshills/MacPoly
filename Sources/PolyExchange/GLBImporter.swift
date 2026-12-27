import Foundation
import simd
import PolyCore
import PolyEvaluation

// MARK: - Top-Level Forwarding Helpers

public func importGLB(
    data: Data,
    name: String = "Imported",
    options: GLBImportOptions = GLBImportOptions()
) throws -> ExchangeImportResult {
    try GLBImporter.importGLB(data: data, name: name, options: options)
}

public func importGLB(
    from url: URL,
    options: GLBImportOptions = GLBImportOptions()
) throws -> ExchangeImportResult {
    try GLBImporter.importGLB(from: url, options: options)
}

// MARK: - GLBImporter (IO-01 / DOC-02 / ARCH-04)

public enum GLBImporter {
    private static let supportedExtensions: Set<String> = [
        "KHR_materials_clearcoat",
        "KHR_materials_emissive_strength",
        "KHR_materials_ior",
        "KHR_materials_transmission",
        "KHR_materials_volume",
        // Positions, normals and UVs in fewer bits. The reader takes every number type.
        "KHR_mesh_quantization",
        textureTransform,
        PunctualLight.extensionName
    ]

    /// Extensions that a file may insist on although only part of them arrives.
    private static let partlySupported: Set<String> = ["KHR_materials_unlit"]
    private static let textureTransform = "KHR_texture_transform"

    // MARK: - Public Entry Points

    public static func importGLB(
        from url: URL,
        options: GLBImportOptions = GLBImportOptions()
    ) throws -> ExchangeImportResult {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch {
            throw ExchangeError.ioFailure("Failed to read GLB '\(url.lastPathComponent)': \(error.localizedDescription)")
        }
        let baseName = url.deletingPathExtension().lastPathComponent
        return try importGLB(data: data, name: baseName.isEmpty ? "Imported" : baseName, options: options)
    }

    public static func importGLB(
        data: Data,
        name: String = "Imported",
        options: GLBImportOptions = GLBImportOptions()
    ) throws -> ExchangeImportResult {
        try Task.checkCancellation()
        // 1. Strict binary container validation BEFORE allocation
        let (jsonChunk, binChunk) = try parseGLBContainer(data: data)

        // 2. Strict UTF-8 & duplicate JSON key validation
        try StrictJSONValidator.validate(jsonChunk)
        try Task.checkCancellation()

        let rawRoot: Any
        do {
            rawRoot = try JSONSerialization.jsonObject(with: jsonChunk, options: [])
        } catch {
            throw ExchangeError.invalidInput("Malformed glTF JSON: \(error.localizedDescription)")
        }
        guard let root = rawRoot as? [String: Any] else {
            throw ExchangeError.invalidInput("glTF root JSON value must be an object.")
        }

        // 3. Validate asset version
        guard let asset = root["asset"] as? [String: Any],
              let version = asset["version"] as? String else {
            throw ExchangeError.invalidInput("glTF missing required 'asset.version' field.")
        }
        guard version == "2.0" || version.hasPrefix("2.") else {
            throw ExchangeError.unsupportedFeature("Unsupported glTF version '\(version)'; only glTF 2.0 is supported.")
        }
        if let minVersion = asset["minVersion"] as? String,
           !(minVersion == "2.0" || minVersion.hasPrefix("2.")) {
            throw ExchangeError.unsupportedFeature("Unsupported glTF minVersion '\(minVersion)'.")
        }

        var warnings: [DiagnosticItem] = []
        var errors: [DiagnosticItem] = []
        var informationalNotes: [String] = []
        var isPartialPreview = false

        if GLTFExchange.containsCompressedViews(root) {
            let unpacked = try GLTFExchange.normalize(root, embedded: binChunk)
            return try importGLB(data: unpacked, name: name, options: options)
        }

        if let required = root["extensionsRequired"] as? [String], required.contains(DracoMesh.name) {
            let buffers = try parseBuffers(root: root, binChunk: binChunk)
            let views = try parseBufferViews(root: root, buffers: buffers)
            let unpacked = try DracoMesh.unpack(root, bytes: binChunk ?? Data()) { id in
                guard views.indices.contains(id), views[id].byteStride == nil, views[id].target == nil else {
                    throw ExchangeError.invalidInput("Invalid Draco buffer view.")
                }
                let view = views[id]
                return view.byteOffset..<(view.byteOffset + view.byteLength)
            }
            return try importGLB(data: unpacked, name: name, options: options)
        }

        // 4. Reject unknown required extensions
        if let reqExts = root["extensionsRequired"] as? [Any] {
            var unknownReq: [String] = []
            for item in reqExts {
                guard let extName = item as? String else {
                    throw ExchangeError.invalidInput("Invalid non-string entry in 'extensionsRequired'.")
                }
                if !supportedExtensions.contains(extName), !partlySupported.contains(extName) {
                    unknownReq.append(extName)
                }
            }
            if !unknownReq.isEmpty {
                throw ExchangeError.unsupportedFeature(
                    "Unsupported required glTF extension(s): \(unknownReq.joined(separator: ", "))."
                )
            }
        }

        if let usedExts = root["extensionsUsed"] as? [Any] {
            for item in usedExts {
                // We read optional baked light bindings without accepting the extension as required.
                if let extName = item as? String, !supportedExtensions.contains(extName),
                   extName != GLBExporter.bakedLightExtension {
                    warnings.append(DiagnosticItem(
                        code: "GLB_UNSUPPORTED_EXTENSION_USED",
                        severity: .warning,
                        message: "glTF declares unsupported optional extension '\(extName)'; its properties will be ignored.",
                        targetEntity: extName
                    ))
                }
            }
        }

        // 5. Check top-level skins (reject only when allowSkinsAndMorphs == false)
        let rawSkins = root["skins"] as? [Any] ?? []
        if !rawSkins.isEmpty && !options.allowSkinsAndMorphs {
            let msg = "glTF skins (skeletal rigging) are not supported when allowSkinsAndMorphs is false."
            if options.allowPartialPreview {
                isPartialPreview = true
                warnings.append(DiagnosticItem(
                    code: "GLB_UNSUPPORTED_SKINS",
                    severity: .warning,
                    message: "\(msg) Skinning omitted in partial preview.",
                    suggestedAction: "Enable allowSkinsAndMorphs or bake deformed meshes before importing."
                ))
            } else {
                throw ExchangeError.unsupportedFeature(msg)
            }
        }

        // 6. Validate buffers & forbid external URIs
        let parsedBuffers = try parseBuffers(root: root, binChunk: binChunk)

        // 7. Validate bufferViews (strict bounds & stride checks)
        let parsedBufferViews = try parseBufferViews(root: root, buffers: parsedBuffers)

        // 8. Validate sparse overlays, strides, alignment and overflow-safe bounds.
        if let entries = root["accessors"] as? [[String: Any]], entries.contains(where: { $0["sparse"] != nil }) {
            let expanded = try expandSparse(root, views: parsedBufferViews, bytes: binChunk ?? Data())
            return try importGLB(data: expanded, name: name, options: options)
        }
        let parsedAccessors = try parseAccessors(root: root, bufferViews: parsedBufferViews)

        let reader = AccessorReader(
            binData: binChunk ?? Data(),
            bufferViews: parsedBufferViews,
            accessors: parsedAccessors
        )

        // 9. Parse & validate embedded images (reject external URIs, check PNG/JPEG headers & <= 8192px & <= 1 GiB)
        var (imageIDsByIndex, imagesByID) = try parseImages(
            root: root,
            bufferViews: parsedBufferViews,
            binData: binChunk ?? Data()
        )

        // 10. Parse samplers & textures
        let samplers = try parseSamplers(root: root)
        let textures = try parseTextures(
            root: root,
            imageCount: imageIDsByIndex.count,
            samplerCount: samplers.count
        )

        // 11. Parse materials
        var (materialIDsByIndex, materialsByID, uvMoves) = try parseMaterials(
            root: root,
            textures: textures,
            imageIDsByIndex: imageIDsByIndex,
            samplers: samplers,
            warnings: &warnings
        )

        // 12. Parse cameras
        let parsedCameras = try parseCameras(root: root)
        let parsedLights = try PunctualLight.parse(root: root)

        // 13. Parse meshes & primitives
        let rawMeshes = root["meshes"] as? [Any] ?? []
        var importedMeshes: [Int: ImportedMeshInfo] = [:]
        var meshesByID: [MeshID: MeshHandle] = [:]
        var meshNamesByID: [MeshID: String] = [:]
        var reliefVotes: [MaterialID: Double] = [:]

        for (meshIdx, item) in rawMeshes.enumerated() {
            try Task.checkCancellation()
            guard let meshObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF mesh[\(meshIdx)] must be an object.")
            }

            // Parse or reject morph target weights on mesh
            var meshDefaultWeights: [Double] = []
            if let weights = meshObj["weights"] as? [Any], !weights.isEmpty {
                if !options.allowSkinsAndMorphs {
                    let msg = "glTF morph targets (mesh.weights on mesh[\(meshIdx)]) are not supported when allowSkinsAndMorphs is false."
                    if options.allowPartialPreview {
                        isPartialPreview = true
                        warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_MORPH_TARGETS", severity: .warning, message: msg))
                    } else {
                        throw ExchangeError.unsupportedFeature(msg)
                    }
                } else {
                    for (wi, wItem) in weights.enumerated() {
                        guard let wVal = doubleValue(wItem) else {
                            throw ExchangeError.invalidInput("glTF mesh[\(meshIdx)].weights[\(wi)] is not a finite number.")
                        }
                        meshDefaultWeights.append(wVal)
                    }
                }
            }

            var targetNames: [String] = []
            if options.allowSkinsAndMorphs,
               let extras = meshObj["extras"] as? [String: Any],
               let rawNames = extras["targetNames"] as? [Any] {
                for nameItem in rawNames {
                    targetNames.append((nameItem as? String) ?? "")
                }
            }

            let meshName = (meshObj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Mesh_\(meshIdx)"
            guard let primitives = meshObj["primitives"] as? [Any], !primitives.isEmpty else {
                throw ExchangeError.invalidInput("glTF mesh[\(meshIdx)] has no primitives.")
            }

            let built = try buildMeshFromPrimitives(
                meshIndex: meshIdx,
                meshName: meshName,
                primitives: primitives,
                meshDefaultWeights: meshDefaultWeights,
                targetNames: targetNames,
                reader: reader,
                materialIDsByIndex: materialIDsByIndex,
                materialsByID: materialsByID,
                uvMoves: uvMoves,
                allowSkinsAndMorphs: options.allowSkinsAndMorphs,
                allowPartialPreview: options.allowPartialPreview,
                isPartialPreview: &isPartialPreview,
                reliefVotes: &reliefVotes,
                warnings: &warnings,
                errors: &errors
            )
            if let built {
                importedMeshes[meshIdx] = built
                meshesByID[built.meshID] = built.handle
                meshNamesByID[built.meshID] = meshName
            }
        }

        // glTF points green up the picture. Files whose tangents run the other way, as ours once did, stay as they are.
        var relief = ReliefTurner()
        for id in materialIDsByIndex where reliefVotes[id, default: 0] <= 0 {
            guard let binding = materialsByID[id]?.normalTexture else { continue }
            materialsByID[id]?.normalTexture = relief.turned(binding, in: &imagesByID)
        }
        relief.finish(materialsByID.values, in: &imagesByID)
        for name in relief.unreadable { warnings.append(DiagnosticItem(code: "GLB_RELIEF_UNREADABLE", severity: .warning, message: ReliefTurner.unreadable(name))) }

        // 14. Parse scene graph nodes (validate DAG, hierarchy depth <= 256, decomposable matrices, reject shear)
        let rawNodes = root["nodes"] as? [Any] ?? []
        guard rawNodes.count <= ExchangeLimits.maxObjectCount else {
            throw ExchangeError.invalidInput("glTF node count (\(rawNodes.count)) exceeds maximum (\(ExchangeLimits.maxObjectCount)).")
        }

        let parsedNodes = try parseNodes(
            rawNodes: rawNodes,
            meshCount: rawMeshes.count,
            cameraCount: parsedCameras.count,
            lightCount: parsedLights.count,
            skinCount: rawSkins.count,
            allowSkinsAndMorphs: options.allowSkinsAndMorphs,
            allowPartialPreview: options.allowPartialPreview,
            isPartialPreview: &isPartialPreview,
            warnings: &warnings
        )

        // Determine root node indices from active scene (or roots with no parent if scenes omitted)
        let rootNodeIndices = try resolveSceneRoots(root: root, parsedNodes: parsedNodes)
        try validateNodeHierarchy(parsedNodes: parsedNodes, rootIndices: rootNodeIndices)

        // 14b. Turn skins into skeletons. A file with only motion has bones too.
        let skins = options.allowSkinsAndMorphs && !rawSkins.isEmpty ? try parseSkins(rawSkins: rawSkins, nodeCount: parsedNodes.count, reader: reader) : []
        let moving = try movingNodes(root: root, parsedNodes: parsedNodes, reader: reader)
        let rigs = try GLBSkeletons(
            nodes: parsedNodes.enumerated().map { .init(name: $1.name, transform: $1.transform, children: $1.children, moves: moving.contains($0)) },
            skins: skins,
            meshes: parsedNodes.indices.compactMap { i in
                guard let mesh = parsedNodes[i].meshIndex, importedMeshes[mesh] != nil, let skin = parsedNodes[i].skinIndex, skins.indices.contains(skin) else { return nil }
                return (i, skin)
            },
            onlyMotion: options.allowSkinsAndMorphs && rawSkins.isEmpty && !parsedNodes.contains { $0.meshIndex != nil || $0.cameraIndex != nil || $0.lightIndex != nil })
        func note(_ code: String, _ text: String) { warnings.append(DiagnosticItem(code: code, severity: .warning, message: text)) }
        for text in rigs.notes { note("GLB_SKELETON", text) }

        // Files for game engines, ours too, hold collision and lower detail levels beside the mesh that shows.
        let standIns = findStandIns(rawNodes, parsedNodes)
        if !standIns.isEmpty {
            note("GLB_STAND_INS_SKIPPED", "Lower detail levels and collision meshes were left out: \(FBXImporter.list(standIns.sorted().map { parsedNodes[$0].name })).")
        }

        // Determine which joint nodes have no non-joint payload (mesh/camera/light) so pure joint nodes live only in SkeletonResource
        var hasNonJointPayloadMemo: [Int: Bool] = [:]
        func nodeHasNonJointPayload(_ idx: Int) -> Bool {
            if let cached = hasNonJointPayloadMemo[idx] { return cached }
            let n = parsedNodes[idx]
            if n.meshIndex != nil || n.cameraIndex != nil || n.lightIndex != nil {
                hasNonJointPayloadMemo[idx] = true
                return true
            }
            for c in n.children {
                if nodeHasNonJointPayload(c) {
                    hasNonJointPayloadMemo[idx] = true
                    return true
                }
            }
            hasNonJointPayloadMemo[idx] = false
            return false
        }

        // 15. Construct isolated DocumentSnapshot hierarchy
        let rootCollectionID = CollectionID()
        var objects: [ObjectID: SceneObject] = [:]
        var objectOrder: [ObjectID] = []
        var nodeIndexToObjectID: [Int: ObjectID] = [:]
        // A skinned mesh can stand apart from its node, so its shape keys need their own way to it.
        var meshObjectIDs: [Int: ObjectID] = [:]
        var detached: [String] = []
        var limitedShapes = Set<String>()
        var objectShapeKeyIDs: [ObjectID: [ShapeKeyID]] = [:]
        var firstCameraObjectID: ObjectID? = nil
        var nodeNameAllocator = UniqueNameAllocator()
        var authoredNames = [ObjectID: String](), authoredParents = [ObjectID: ObjectID]()

        var rejectedInfluences = 0
        func emitNode(nodeIdx: Int, parentObjID: ObjectID?, siblingOrder: Int) {
            if standIns.contains(nodeIdx) { return }
            if rigs.taken.contains(nodeIdx) && !nodeHasNonJointPayload(nodeIdx) {
                return
            }

            let pNode = parsedNodes[nodeIdx]
            let oid = ObjectID()
            let uniqueName = nodeNameAllocator.allocate(pNode.name, fallback: "Node_\(nodeIdx)")
            if !uniqueName.utf8.elementsEqual(pNode.name.utf8) { authoredNames[oid] = pNode.name }
            let hasMesh = pNode.meshIndex.flatMap { importedMeshes[$0] } != nil
            let hasCam = pNode.cameraIndex != nil
            let use = hasMesh ? rigs.uses[nodeIdx] : nil
            if hasMesh { meshObjectIDs[nodeIdx] = oid }
            // The skeleton says where a skinned mesh is. What hangs below the node still follows the node.
            let isApart = use?.place != nil
            if isApart, let parentObjID { authoredParents[oid] = parentObjID }
            let hasMore = hasCam || pNode.lightIndex != nil || pNode.children.contains { !rigs.taken.contains($0) || nodeHasNonJointPayload($0) }
            let holder: ObjectID? = isApart ? (hasMore ? ObjectID() : nil) : oid
            if let holder { nodeIndexToObjectID[nodeIdx] = holder }
            if use?.moved == true { detached.append(uniqueName) }

            let primaryKind: ObjectKind
            if let mIdx = pNode.meshIndex, let mInfo = importedMeshes[mIdx] {
                var skinBinding: MeshSkinBinding? = nil
                if let use {
                    var bound: [UInt64: VertexSkinInfluence] = [:]
                    if let rawWeights = mInfo.vertexSkinInfluences {
                        bound.reserveCapacity(rawWeights.count)
                        for (vid, inf) in rawWeights {
                            if inf.usesMore {
                                let known = inf.shares.filter { Int($0.bone) < use.places.count }
                                rejectedInfluences += inf.shares.count - known.count
                                bound[vid] = VertexSkinInfluence(shares: known.map { (bone: use.places[Int($0.bone)], share: $0.share) },
                                                                 limit: VertexSkinInfluence.most) ?? VertexSkinInfluence()
                                continue
                            }
                            var j = inf.jointIndices
                            var w = inf.weights
                            for c in 0..<4 {
                                let known = Int(j[c]) < use.places.count
                                if !known && w[c] > 0 { rejectedInfluences += 1 }
                                if !known || w[c] <= 0.0 || !w[c].isFinite {
                                    j[c] = 0
                                    w[c] = 0.0
                                } else {
                                    j[c] = use.places[Int(j[c])]
                                }
                            }
                            bound[vid] = VertexSkinInfluence(jointIndices: j, weights: w)
                        }
                    }
                    skinBinding = MeshSkinBinding(skeletonID: use.skeleton, vertexWeights: bound, useDualQuaternion: false)
                }

                var nodeShapeKeys: [ShapeKey] = []
                if options.allowSkinsAndMorphs && !mInfo.shapeKeys.isEmpty {
                    nodeShapeKeys.reserveCapacity(mInfo.shapeKeys.count)
                    for (skIdx, baseSK) in mInfo.shapeKeys.enumerated() {
                        let effectiveWeight: Double
                        if let nodeW = pNode.weights, skIdx < nodeW.count {
                            effectiveWeight = nodeW[skIdx]
                        } else {
                            effectiveWeight = baseSK.weight
                        }
                        if !ShapeKey.limits.contains(effectiveWeight) { limitedShapes.insert(uniqueName) }
                        var key = ShapeKey(name: baseSK.name, vertexDeltas: baseSK.vertexDeltas)
                        key.widen(toInclude: effectiveWeight)
                        key.weight = key.limited(effectiveWeight)
                        nodeShapeKeys.append(key)
                    }
                    objectShapeKeyIDs[oid] = nodeShapeKeys.map(\.id)
                }

                primaryKind = .mesh(MeshObjectData(
                    meshID: mInfo.meshID,
                    materialSlots: mInfo.materialSlots,
                    modifiers: [],
                    skinBinding: skinBinding,
                    shapeKeys: nodeShapeKeys
                ))
            } else if let cIdx = pNode.cameraIndex {
                primaryKind = .camera(parsedCameras[cIdx])
                if firstCameraObjectID == nil { firstCameraObjectID = oid }
            } else if let index = pNode.lightIndex {
                primaryKind = .light(parsedLights[index])
            } else {
                primaryKind = .empty
            }

            let obj = SceneObject(
                id: oid,
                name: uniqueName,
                collectionID: rootCollectionID,
                parentID: isApart ? nil : parentObjID,
                childOrder: siblingOrder,
                transform: use?.place ?? pNode.transform,
                kind: primaryKind
            )
            objects[oid] = obj
            objectOrder.append(oid)
            guard let holder else { return }
            if isApart {
                authoredNames[holder] = "\(pNode.name)_Node"
                objects[holder] = SceneObject(
                    id: holder, name: nodeNameAllocator.allocate("\(uniqueName)_Node", fallback: "Node"), collectionID: rootCollectionID,
                    parentID: parentObjID, childOrder: siblingOrder, transform: pNode.transform, kind: .empty)
                objectOrder.append(holder)
            }

            // If node carries both mesh and camera, attach camera as an identity child
            var nextChildOrder = 0
            if hasMesh && hasCam, let cIdx = pNode.cameraIndex {
                let camOID = ObjectID()
                let camName = nodeNameAllocator.allocate("\(uniqueName)_Camera", fallback: "Camera")
                authoredNames[camOID] = "\(pNode.name)_Camera"
                let camObj = SceneObject(
                    id: camOID,
                    name: camName,
                    collectionID: rootCollectionID,
                    parentID: holder,
                    childOrder: nextChildOrder,
                    transform: .identity,
                    kind: .camera(parsedCameras[cIdx])
                )
                nextChildOrder += 1
                objects[camOID] = camObj
                objectOrder.append(camOID)
                if firstCameraObjectID == nil { firstCameraObjectID = camOID }
            }
            if hasMesh || hasCam, let index = pNode.lightIndex {
                let id = ObjectID()
                authoredNames[id] = "\(pNode.name)_Light"
                objects[id] = SceneObject(
                    id: id, name: nodeNameAllocator.allocate("\(uniqueName)_Light", fallback: "Light"),
                    collectionID: rootCollectionID, parentID: holder, childOrder: nextChildOrder,
                    kind: .light(parsedLights[index]))
                nextChildOrder += 1
                objectOrder.append(id)
            }

            for childIdx in pNode.children {
                if rigs.taken.contains(childIdx) && !nodeHasNonJointPayload(childIdx) {
                    continue
                }
                emitNode(nodeIdx: childIdx, parentObjID: holder, siblingOrder: nextChildOrder)
                nextChildOrder += 1
            }
        }

        var rootSiblingOrder = 0
        for rootIdx in rootNodeIndices {
            try Task.checkCancellation()
            if rigs.taken.contains(rootIdx) && !nodeHasNonJointPayload(rootIdx) {
                continue
            }
            emitNode(nodeIdx: rootIdx, parentObjID: nil, siblingOrder: rootSiblingOrder)
            rootSiblingOrder += 1
        }

        guard rejectedInfluences == 0 else {
            throw ExchangeError.invalidInput("Skin has \(rejectedInfluences) positive weights referring to invalid joints.")
        }

        if !detached.isEmpty {
            note("GLB_SKELETON", "\(FBXImporter.list(detached)) now stands on its own in the scene, because its skeleton already carries the movement.")
        }

        if !limitedShapes.isEmpty { note("GLB_SHAPE_KEY_LIMITED", "Shape keys work from -1000 to 1000 percent. \(FBXImporter.list(limitedShapes)) went further and was limited.") }

        // 16. Parse animations (STEP, LINEAR, CUBICSPLINE vector -> cubicHermite; reject CUBICSPLINE rotation)
        let (clipsByID, firstClipID) = try parseAnimations(
            root: root,
            reader: reader,
            nodeIndexToObjectID: nodeIndexToObjectID,
            meshObjectIDs: meshObjectIDs,
            bones: rigs.bones,
            objectShapeKeyIDs: objectShapeKeyIDs,
            options: options,
            isPartialPreview: &isPartialPreview,
            warnings: &warnings
        )

        if !standIns.isEmpty {
            let shown = Set(objects.values.compactMap { $0.kind.meshData?.meshID })
            for index in Set(standIns.compactMap { parsedNodes[$0].meshIndex }).union(collisionMeshes(of: standIns, rawNodes, root)) {
                guard let id = importedMeshes[index]?.meshID, !shown.contains(id) else { continue }
                (meshesByID[id], meshNamesByID[id]) = (nil, nil)
            }
        }

        // 17. Assemble fresh isolated DocumentSnapshot & compute world bounds
        let rootCollection = CollectionNode(
            id: rootCollectionID,
            name: "Scene",
            parentID: nil,
            childCollectionIDs: [],
            objectIDs: objectOrder
        )

        var renderSettings = RenderSettings()
        renderSettings.activeCameraID = firstCameraObjectID
        renderSettings.activeClipID = firstClipID

        var snapshot = DocumentSnapshot(
            documentID: DocumentID(),
            generation: 0,
            revision: 0,
            name: name,
            displayUnit: .meters,
            rootCollectionID: rootCollectionID,
            collections: [rootCollectionID: rootCollection],
            objects: objects,
            objectOrder: objectOrder,
            meshes: meshesByID,
            meshNames: meshNamesByID,
            materials: materialsByID,
            images: imagesByID,
            clips: clipsByID,
            skeletons: Dictionary(uniqueKeysWithValues: rigs.skeletons.map { ($0.id, $0) }),
            environment: EnvironmentSettings(),
            renderSettings: renderSettings,
            isReadOnly: isPartialPreview,
            repairIssues: isPartialPreview ? warnings : []
        )
        snapshot.widenShapeKeysToMotion()

        var worldBounds = BoundingBox3d.empty
        for oid in objectOrder {
            guard let obj = objects[oid], case .mesh(let md) = obj.kind,
                  let handle = meshesByID[md.meshID] else { continue }
            if let binding = md.skinBinding, let skeleton = snapshot.skeletons[binding.skeletonID] {
                guard snapshot.worldMatrix(objectID: oid).inverse.isFinite, binding.weightReport(mesh: handle, skeleton: skeleton).isValid else {
                    throw ExchangeError.invalidInput("Invalid skin, missing influences or singular bind space on '\(obj.name)'.")
                }
            }
            let localBox = handle.bounds
            if localBox.isValid {
                let wm = snapshot.worldMatrix(objectID: oid)
                worldBounds = worldBounds.union(localBox.transformed(by: wm))
            }
        }

        if isPartialPreview {
            informationalNotes.append("Imported as a read-only partial preview because unsupported glTF features were skipped.")
        }

        let report = ExchangeConversionReport(
            losses: [],
            informationalNotes: informationalNotes,
            warnings: warnings,
            errors: errors,
            requiredLossCodes: [],
            isBlocked: false
        )

        snapshot.addMaterialUnderPointColors()
        var result = ExchangeImportResult(
            snapshot: snapshot,
            bounds: worldBounds,
            report: report,
            isPartialPreview: isPartialPreview
        )
        result.authoredNames = authoredNames
        result.authoredParents = authoredParents
        return result
    }

    // MARK: - GLB Binary Container Parser

    static func parseGLBContainer(data: Data) throws -> (json: Data, bin: Data?) {
        guard data.count >= 20 else {
            throw ExchangeError.invalidInput("GLB file too small (\(data.count) bytes; minimum 20 bytes).")
        }
        guard data.count % 4 == 0 else {
            throw ExchangeError.invalidInput("GLB total byte length (\(data.count)) is not 4-byte aligned.")
        }
        // Normalize Data slices (startIndex != 0) once so all 0-based header/chunk offsets are safe.
        let data = data.startIndex == 0 ? data : Data(data)

        let magic = readUInt32LE(data, at: 0)
        guard magic == GLBExporter.glbMagic else {
            throw ExchangeError.invalidInput(String(format: "Invalid GLB magic 0x%08X (expected 0x%08X).", magic, GLBExporter.glbMagic))
        }

        let version = readUInt32LE(data, at: 4)
        guard version == GLBExporter.glbVersion else {
            throw ExchangeError.unsupportedFeature("Unsupported GLB version \(version); only version 2 is supported.")
        }

        let declaredLength = readUInt32LE(data, at: 8)
        guard Int(declaredLength) == data.count else {
            throw ExchangeError.invalidInput("GLB header length (\(declaredLength)) does not match actual byte count (\(data.count)).")
        }

        // First chunk must be JSON
        let jsonChunkLen = Int(readUInt32LE(data, at: 12))
        let jsonChunkType = readUInt32LE(data, at: 16)
        guard jsonChunkType == GLBExporter.chunkTypeJSON else {
            throw ExchangeError.invalidInput("First GLB chunk is not JSON.")
        }
        guard jsonChunkLen > 0, jsonChunkLen % 4 == 0 else {
            throw ExchangeError.invalidInput("GLB JSON chunk length (\(jsonChunkLen)) must be positive and 4-byte aligned.")
        }
        guard jsonChunkLen <= data.count - 20 else {
            throw ExchangeError.invalidInput("GLB JSON chunk length (\(jsonChunkLen)) exceeds file bounds.")
        }
        guard jsonChunkLen <= ExchangeLimits.maxJSONBytes else {
            throw ExchangeError.invalidInput("GLB JSON chunk (\(jsonChunkLen) bytes) exceeds 64 MiB limit.")
        }

        let jsonStart = data.startIndex + 20
        let jsonData = data.subdata(in: jsonStart..<(jsonStart + jsonChunkLen))

        var offset = 20 + jsonChunkLen
        var binData: Data? = nil

        while offset < data.count {
            guard data.count - offset >= 8 else {
                throw ExchangeError.invalidInput("Truncated GLB chunk header at offset \(offset).")
            }
            let chunkLen = Int(readUInt32LE(data, at: offset))
            let chunkType = readUInt32LE(data, at: offset + 4)
            guard chunkLen % 4 == 0 else {
                throw ExchangeError.invalidInput("GLB chunk length (\(chunkLen)) at offset \(offset) is not 4-byte aligned.")
            }
            let payloadOffset = offset + 8
            guard chunkLen <= data.count - payloadOffset else {
                throw ExchangeError.invalidInput("GLB chunk at offset \(offset) overflows file bounds.")
            }

            if chunkType == GLBExporter.chunkTypeBIN {
                guard binData == nil else {
                    throw ExchangeError.invalidInput("Multiple BIN chunks found in GLB.")
                }
                let start = data.startIndex + payloadOffset
                binData = data.subdata(in: start..<(start + chunkLen))
            } else if chunkType == GLBExporter.chunkTypeJSON {
                throw ExchangeError.invalidInput("Duplicate JSON chunk found in GLB.")
            }
            // Unknown chunk types are skipped after validating bounds per glTF 2.0 spec 4.4.3.
            offset = payloadOffset + chunkLen
        }

        return (jsonData, binData)
    }

    // MARK: - Buffers, BufferViews & Accessors

    private struct ParsedBuffer {
        let byteLength: Int
    }

    private struct ParsedBufferView {
        let bufferIndex: Int
        let byteOffset: Int
        let byteLength: Int
        let byteStride: Int?
        let target: Int?
    }

    private enum AccessorComponentType: Int {
        case byte = 5120
        case unsignedByte = 5121
        case short = 5122
        case unsignedShort = 5123
        case unsignedInt = 5125
        case float = 5126

        var byteSize: Int {
            switch self {
            case .byte, .unsignedByte: return 1
            case .short, .unsignedShort: return 2
            case .unsignedInt, .float: return 4
            }
        }
    }

    private enum AccessorElementType: String {
        case scalar = "SCALAR"
        case vec2 = "VEC2"
        case vec3 = "VEC3"
        case vec4 = "VEC4"
        case mat2 = "MAT2"
        case mat3 = "MAT3"
        case mat4 = "MAT4"

        var componentCount: Int {
            switch self {
            case .scalar: return 1
            case .vec2: return 2
            case .vec3: return 3
            case .vec4: return 4
            case .mat2: return 4
            case .mat3: return 9
            case .mat4: return 16
            }
        }
    }

    private struct ParsedAccessor {
        let bufferViewIndex: Int
        let byteOffset: Int
        let componentType: AccessorComponentType
        let elementType: AccessorElementType
        let count: Int
        let normalized: Bool
    }

    private static func parseBuffers(root: [String: Any], binChunk: Data?) throws -> [ParsedBuffer] {
        guard let rawBuffers = root["buffers"] as? [Any] else { return [] }
        var result: [ParsedBuffer] = []
        result.reserveCapacity(rawBuffers.count)

        for (i, item) in rawBuffers.enumerated() {
            guard let bufObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF buffer[\(i)] must be an object.")
            }
            if let uri = bufObj["uri"] as? String, !uri.isEmpty {
                throw ExchangeError.unsupportedFeature("External or URI-referenced buffer (buffers[\(i)].uri = '\(uri)') is not permitted; GLB must be self-contained.")
            }
            guard let byteLength = intValue(bufObj["byteLength"]), byteLength > 0 else {
                throw ExchangeError.invalidInput("glTF buffer[\(i)] has missing or invalid byteLength.")
            }
            guard i == 0 else {
                throw ExchangeError.unsupportedFeature("GLB buffer[\(i)] without embedded BIN chunk is unsupported.")
            }
            guard let bin = binChunk else {
                throw ExchangeError.invalidInput("glTF defines buffer[0] but GLB has no BIN chunk.")
            }
            guard byteLength <= bin.count else {
                throw ExchangeError.invalidInput("glTF buffer[0].byteLength (\(byteLength)) exceeds BIN chunk size (\(bin.count)).")
            }
            result.append(ParsedBuffer(byteLength: byteLength))
        }
        return result
    }

    private static func parseBufferViews(root: [String: Any], buffers: [ParsedBuffer]) throws -> [ParsedBufferView] {
        guard let rawViews = root["bufferViews"] as? [Any] else { return [] }
        var result: [ParsedBufferView] = []
        result.reserveCapacity(rawViews.count)

        for (i, item) in rawViews.enumerated() {
            guard let bvObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF bufferView[\(i)] must be an object.")
            }
            if let exts = bvObj["extensions"] as? [String: Any],
               exts["EXT_meshopt_compression"] != nil {
                throw ExchangeError.unsupportedFeature("Compressed bufferView using EXT_meshopt_compression is not supported.")
            }
            guard let bufIdx = intValue(bvObj["buffer"]), bufIdx >= 0, bufIdx < buffers.count else {
                throw ExchangeError.invalidInput("glTF bufferView[\(i)] references out-of-bounds buffer.")
            }
            let byteOffset = intValue(bvObj["byteOffset"]) ?? 0
            guard byteOffset >= 0 else {
                throw ExchangeError.invalidInput("glTF bufferView[\(i)] has negative byteOffset.")
            }
            guard let byteLength = intValue(bvObj["byteLength"]), byteLength > 0 else {
                throw ExchangeError.invalidInput("glTF bufferView[\(i)] has missing or non-positive byteLength.")
            }
            let (endOffset, overflow) = byteOffset.addingReportingOverflow(byteLength)
            guard !overflow, endOffset <= buffers[bufIdx].byteLength else {
                throw ExchangeError.invalidInput("glTF bufferView[\(i)] (offset \(byteOffset) + length \(byteLength)) exceeds buffer[\(bufIdx)] size (\(buffers[bufIdx].byteLength)).")
            }

            var stride: Int? = nil
            if let rawStride = bvObj["byteStride"] {
                guard let s = intValue(rawStride), s >= 4, s <= 252, s % 4 == 0 else {
                    throw ExchangeError.invalidInput("glTF bufferView[\(i)] has invalid byteStride (must be a multiple of 4 in 4...252).")
                }
                stride = s
            }

            let target = intValue(bvObj["target"])
            result.append(ParsedBufferView(
                bufferIndex: bufIdx,
                byteOffset: byteOffset,
                byteLength: byteLength,
                byteStride: stride,
                target: target
            ))
        }
        return result
    }

    /// Normalize sparse overlays once before any typed reads. Validate the
    /// source base and both sparse streams before allocating the dense view.
    private static func expandSparse(_ original: [String: Any], views: [ParsedBufferView],
                                     bytes: Data) throws -> Data {
        typealias Record = [String: Any]
        guard var entries = original["accessors"] as? [Record],
              var rawViews = original["bufferViews"] as? [Record] else {
            throw ExchangeError.invalidInput("Invalid sparse accessor arrays.")
        }
        var binary = bytes
        var root = original
        for index in entries.indices where entries[index]["sparse"] != nil {
            let item = entries[index]
            let error = ExchangeError.invalidInput("Malformed or oversized sparse accessor \(index).")
            guard let component = intValue(item["componentType"]).flatMap(AccessorComponentType.init(rawValue:)),
                  let type = (item["type"] as? String).flatMap(AccessorElementType.init(rawValue:)),
                  let count = intValue(item["count"]), count > 0,
                  let sparse = item["sparse"] as? Record, let updates = intValue(sparse["count"]),
                  (1...count).contains(updates), let ids = sparse["indices"] as? Record,
                  let raw = intValue(ids["componentType"]), [5121,5123,5125].contains(raw),
                  let values = sparse["values"] as? Record else { throw error }
            let element = packedElementByteSize(elementType: type, componentType: component)
            let indexSize = raw == 5121 ? 1 : (raw == 5123 ? 2 : 4)
            guard count <= (GLTFExchange.maxBytes - binary.count) / element else { throw error }
            func stream(_ dictionary: Record, items: Int, size: Int, alignment: Int,
                        base: Bool = false) throws -> (start: Int, stride: Int) {
                guard let index = intValue(dictionary["bufferView"]), views.indices.contains(index),
                      let offset = intValue(dictionary["byteOffset"] ?? 0), offset >= 0 else { throw error }
                let view = views[index]
                let stride = view.byteStride ?? size
                guard base || (view.byteStride == nil && view.target == nil), stride >= size,
                      offset <= view.byteLength, size <= view.byteLength - offset,
                      items - 1 <= (view.byteLength - offset - size) / stride,
                      offset % alignment == 0, (view.byteOffset + offset) % alignment == 0 else { throw error }
                return (view.byteOffset + offset, stride)
            }
            let indices = try stream(ids, items: updates, size: indexSize, alignment: indexSize)
            let replacements = try stream(values, items: updates, size: element, alignment: component.byteSize)
            let base = try item["bufferView"] == nil ? nil :
                stream(item, items: count, size: element, alignment: component.byteSize, base: true)
            guard base != nil || item["byteOffset"] == nil else { throw error }
            var dense = Data(count: count * element)
            try dense.withUnsafeMutableBytes { (target: UnsafeMutableRawBufferPointer) in
                try bytes.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
                    if let base {
                        for i in 0..<count {
                            target.baseAddress!.advanced(by:i*element).copyMemory(
                                from: source.baseAddress!.advanced(by:base.start + i*base.stride), byteCount: element)
                        }
                    }
                    var previous = -1
                    for row in 0..<updates {
                        let position = indices.start + row * indexSize
                        var address = 0
                        for byte in 0..<indexSize { address |= Int(source[position+byte]) << (8*byte) }
                        guard address > previous && address < count else { throw error }
                        previous = address
                        target.baseAddress!.advanced(by:address*element).copyMemory(
                            from: source.baseAddress!.advanced(by:replacements.start + row*element), byteCount: element)
                    }
                }
            }
            while !binary.count.isMultiple(of: 4) { binary.append(0) }
            entries[index]["sparse"] = nil
            entries[index]["bufferView"] = rawViews.count
            entries[index]["byteOffset"] = 0
            rawViews.append(["buffer":0, "byteOffset":binary.count, "byteLength":dense.count])
            binary.append(dense)
        }
        root["buffers"] = [["byteLength":binary.count]]
        root["bufferViews"] = rawViews
        root["accessors"] = entries
        return try GLTFExchange.pack(root: root, bytes: binary)
    }

    private static func parseAccessors(root: [String: Any], bufferViews: [ParsedBufferView]) throws -> [ParsedAccessor] {
        guard let rawAccessors = root["accessors"] as? [Any] else { return [] }
        var result: [ParsedAccessor] = []
        result.reserveCapacity(rawAccessors.count)

        for (i, item) in rawAccessors.enumerated() {
            guard let accObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] must be an object.")
            }
            if accObj["sparse"] != nil {
                throw ExchangeError.unsupportedFeature("Sparse glTF accessor (accessors[\(i)].sparse) is not supported.")
            }
            guard let bvIdx = intValue(accObj["bufferView"]), bvIdx >= 0, bvIdx < bufferViews.count else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] has missing or out-of-bounds bufferView.")
            }
            let byteOffset = intValue(accObj["byteOffset"]) ?? 0
            guard byteOffset >= 0 else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] has negative byteOffset.")
            }
            guard let compRaw = intValue(accObj["componentType"]),
                  let compType = AccessorComponentType(rawValue: compRaw) else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] has invalid componentType.")
            }
            guard let typeStr = accObj["type"] as? String,
                  let elemType = AccessorElementType(rawValue: typeStr) else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] has invalid type.")
            }
            guard let count = intValue(accObj["count"]), count > 0 else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] has missing or non-positive count.")
            }
            let normalized = (accObj["normalized"] as? Bool) ?? false
            if normalized && (compType == .float || compType == .unsignedInt) {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] cannot set normalized=true for componentType \(compRaw).")
            }

            let bv = bufferViews[bvIdx]
            let compSize = compType.byteSize
            let packedElemSize = packedElementByteSize(elementType: elemType, componentType: compType)

            // Alignment checks per glTF 2.0 spec 3.6.2.4
            guard byteOffset % compSize == 0 else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)].byteOffset (\(byteOffset)) is not aligned to component byte size (\(compSize)).")
            }
            let (absOffset, offOverflow) = bv.byteOffset.addingReportingOverflow(byteOffset)
            guard !offOverflow, absOffset % compSize == 0 else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] effective byte offset is not aligned to component byte size (\(compSize)).")
            }

            let stride: Int
            if let bvStride = bv.byteStride {
                guard bvStride >= packedElemSize else {
                    throw ExchangeError.invalidInput("glTF accessor[\(i)] element size (\(packedElemSize) bytes) exceeds bufferView[\(bvIdx)].byteStride (\(bvStride) bytes).")
                }
                stride = bvStride
            } else {
                stride = packedElemSize
            }

            // Overflow-safe span check: byteOffset + (count - 1) * stride + packedElemSize <= bv.byteLength
            let (stepBytes, mulOverflow) = (count - 1).multipliedReportingOverflow(by: stride)
            guard !mulOverflow else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] byte span overflow.")
            }
            let (spanWithoutOff, add1Overflow) = stepBytes.addingReportingOverflow(packedElemSize)
            guard !add1Overflow else {
                throw ExchangeError.invalidInput("glTF accessor[\(i)] byte span overflow.")
            }
            let (totalNeeded, add2Overflow) = byteOffset.addingReportingOverflow(spanWithoutOff)
            guard !add2Overflow, totalNeeded <= bv.byteLength else {
                throw ExchangeError.invalidInput(
                    "glTF accessor[\(i)] requires \(totalNeeded) bytes in bufferView[\(bvIdx)] (byteLength \(bv.byteLength))."
                )
            }

            result.append(ParsedAccessor(
                bufferViewIndex: bvIdx,
                byteOffset: byteOffset,
                componentType: compType,
                elementType: elemType,
                count: count,
                normalized: normalized
            ))
        }
        return result
    }

    private static func packedElementByteSize(elementType: AccessorElementType, componentType: AccessorComponentType) -> Int {
        let c = componentType.byteSize
        switch elementType {
        case .mat2:
            let colStride = ((2 * c + 3) / 4) * 4
            return colStride * 2
        case .mat3:
            let colStride = ((3 * c + 3) / 4) * 4
            return colStride * 3
        case .mat4:
            return 16 * c
        default:
            return elementType.componentCount * c
        }
    }

    private struct AccessorReader {
        let binData: Data
        let bufferViews: [ParsedBufferView]
        let accessors: [ParsedAccessor]

        func accessor(at index: Int) throws -> ParsedAccessor {
            guard index >= 0 && index < accessors.count else {
                throw ExchangeError.invalidInput("Accessor index \(index) out of bounds (count \(accessors.count)).")
            }
            return accessors[index]
        }

        func readIndices(accessorIndex: Int) throws -> [UInt32] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .scalar else {
                throw ExchangeError.invalidInput("Index accessor[\(accessorIndex)] must have type SCALAR.")
            }
            guard !acc.normalized else {
                throw ExchangeError.invalidInput("Index accessor[\(accessorIndex)] cannot be normalized.")
            }
            guard acc.componentType == .unsignedByte || acc.componentType == .unsignedShort || acc.componentType == .unsignedInt else {
                throw ExchangeError.invalidInput("Index accessor[\(accessorIndex)] must be UNSIGNED_BYTE, UNSIGNED_SHORT, or UNSIGNED_INT.")
            }

            let bv = bufferViews[acc.bufferViewIndex]
            let stride = bv.byteStride ?? acc.componentType.byteSize
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [UInt32] = []
            out.reserveCapacity(acc.count)

            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let p = base + i * stride
                switch acc.componentType {
                case .unsignedByte:
                    out.append(UInt32(binData[p]))
                case .unsignedShort:
                    out.append(UInt32(readUInt16LE(binData, at: p)))
                case .unsignedInt:
                    out.append(readUInt32LE(binData, at: p))
                default:
                    throw ExchangeError.invalidInput("Invalid index componentType.")
                }
            }
            return out
        }

        func readScalars(accessorIndex: Int) throws -> [Double] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .scalar else {
                throw ExchangeError.invalidInput("Expected SCALAR accessor at index \(accessorIndex).")
            }
            let bv = bufferViews[acc.bufferViewIndex]
            let stride = bv.byteStride ?? acc.componentType.byteSize
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [Double] = []
            out.reserveCapacity(acc.count)
            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let v = readComponent(at: base + i * stride, type: acc.componentType, normalized: acc.normalized)
                guard v.isFinite else {
                    throw ExchangeError.invalidInput("Non-finite scalar value in accessor[\(accessorIndex)] at element \(i).")
                }
                out.append(v)
            }
            return out
        }

        func readVec2(accessorIndex: Int) throws -> [SIMD2<Double>] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .vec2 else {
                throw ExchangeError.invalidInput("Expected VEC2 accessor at index \(accessorIndex).")
            }
            let bv = bufferViews[acc.bufferViewIndex]
            let compSize = acc.componentType.byteSize
            let stride = bv.byteStride ?? (2 * compSize)
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [SIMD2<Double>] = []
            out.reserveCapacity(acc.count)
            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let p = base + i * stride
                let x = readComponent(at: p, type: acc.componentType, normalized: acc.normalized)
                let y = readComponent(at: p + compSize, type: acc.componentType, normalized: acc.normalized)
                guard x.isFinite && y.isFinite else {
                    throw ExchangeError.invalidInput("Non-finite VEC2 value in accessor[\(accessorIndex)] at element \(i).")
                }
                out.append(SIMD2<Double>(x, y))
            }
            return out
        }

        func readVec3(accessorIndex: Int) throws -> [SIMD3<Double>] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .vec3 else {
                throw ExchangeError.invalidInput("Expected VEC3 accessor at index \(accessorIndex).")
            }
            let bv = bufferViews[acc.bufferViewIndex]
            let compSize = acc.componentType.byteSize
            let stride = bv.byteStride ?? (3 * compSize)
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [SIMD3<Double>] = []
            out.reserveCapacity(acc.count)
            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let p = base + i * stride
                let x = readComponent(at: p, type: acc.componentType, normalized: acc.normalized)
                let y = readComponent(at: p + compSize, type: acc.componentType, normalized: acc.normalized)
                let z = readComponent(at: p + 2 * compSize, type: acc.componentType, normalized: acc.normalized)
                guard x.isFinite && y.isFinite && z.isFinite else {
                    throw ExchangeError.invalidInput("Non-finite VEC3 value in accessor[\(accessorIndex)] at element \(i).")
                }
                out.append(SIMD3<Double>(x, y, z))
            }
            return out
        }

        func readVec4(accessorIndex: Int) throws -> [SIMD4<Double>] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .vec4 else {
                throw ExchangeError.invalidInput("Expected VEC4 accessor at index \(accessorIndex).")
            }
            let bv = bufferViews[acc.bufferViewIndex]
            let compSize = acc.componentType.byteSize
            let stride = bv.byteStride ?? (4 * compSize)
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [SIMD4<Double>] = []
            out.reserveCapacity(acc.count)
            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let p = base + i * stride
                let x = readComponent(at: p, type: acc.componentType, normalized: acc.normalized)
                let y = readComponent(at: p + compSize, type: acc.componentType, normalized: acc.normalized)
                let z = readComponent(at: p + 2 * compSize, type: acc.componentType, normalized: acc.normalized)
                let w = readComponent(at: p + 3 * compSize, type: acc.componentType, normalized: acc.normalized)
                guard x.isFinite && y.isFinite && z.isFinite && w.isFinite else {
                    throw ExchangeError.invalidInput("Non-finite VEC4 value in accessor[\(accessorIndex)] at element \(i).")
                }
                out.append(SIMD4<Double>(x, y, z, w))
            }
            return out
        }

        func readJointsVec4(accessorIndex: Int) throws -> [SIMD4<UInt16>] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .vec4 else {
                throw ExchangeError.invalidInput("JOINTS_0 accessor[\(accessorIndex)] must have type VEC4.")
            }
            guard !acc.normalized else {
                throw ExchangeError.invalidInput("JOINTS_0 accessor[\(accessorIndex)] cannot be normalized.")
            }
            guard acc.componentType == .unsignedByte || acc.componentType == .unsignedShort else {
                throw ExchangeError.invalidInput("JOINTS_0 accessor[\(accessorIndex)] must use UNSIGNED_BYTE or UNSIGNED_SHORT.")
            }
            let bv = bufferViews[acc.bufferViewIndex]
            let compSize = acc.componentType.byteSize
            let stride = bv.byteStride ?? (4 * compSize)
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [SIMD4<UInt16>] = []
            out.reserveCapacity(acc.count)
            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let p = base + i * stride
                switch acc.componentType {
                case .unsignedByte:
                    out.append(SIMD4<UInt16>(
                        UInt16(binData[p]),
                        UInt16(binData[p + 1]),
                        UInt16(binData[p + 2]),
                        UInt16(binData[p + 3])
                    ))
                case .unsignedShort:
                    out.append(SIMD4<UInt16>(
                        readUInt16LE(binData, at: p),
                        readUInt16LE(binData, at: p + 2),
                        readUInt16LE(binData, at: p + 4),
                        readUInt16LE(binData, at: p + 6)
                    ))
                default:
                    throw ExchangeError.invalidInput("Invalid JOINTS_0 componentType.")
                }
            }
            return out
        }

        func readWeightsVec4(accessorIndex: Int) throws -> [SIMD4<Float>] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .vec4 else {
                throw ExchangeError.invalidInput("WEIGHTS_0 accessor[\(accessorIndex)] must have type VEC4.")
            }
            let validType = (acc.componentType == .float && !acc.normalized)
                || ((acc.componentType == .unsignedByte || acc.componentType == .unsignedShort) && acc.normalized)
            guard validType else {
                throw ExchangeError.invalidInput("WEIGHTS_0 accessor[\(accessorIndex)] must be FLOAT or normalized UNSIGNED_BYTE/UNSIGNED_SHORT.")
            }
            let bv = bufferViews[acc.bufferViewIndex]
            let compSize = acc.componentType.byteSize
            let stride = bv.byteStride ?? (4 * compSize)
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [SIMD4<Float>] = []
            out.reserveCapacity(acc.count)
            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let p = base + i * stride
                let x = readComponent(at: p, type: acc.componentType, normalized: acc.normalized)
                let y = readComponent(at: p + compSize, type: acc.componentType, normalized: acc.normalized)
                let z = readComponent(at: p + 2 * compSize, type: acc.componentType, normalized: acc.normalized)
                let w = readComponent(at: p + 3 * compSize, type: acc.componentType, normalized: acc.normalized)
                guard x.isFinite && y.isFinite && z.isFinite && w.isFinite else {
                    throw ExchangeError.invalidInput("Non-finite WEIGHTS_0 value in accessor[\(accessorIndex)] at element \(i).")
                }
                out.append(SIMD4<Float>(Float(x), Float(y), Float(z), Float(w)))
            }
            return out
        }

        func readMat4(accessorIndex: Int) throws -> [simd_double4x4] {
            let acc = try accessor(at: accessorIndex)
            guard acc.elementType == .mat4 else {
                throw ExchangeError.invalidInput("Expected MAT4 accessor at index \(accessorIndex).")
            }
            guard acc.componentType == .float && !acc.normalized else {
                throw ExchangeError.invalidInput("MAT4 accessor[\(accessorIndex)] must be unnormalized FLOAT.")
            }
            let bv = bufferViews[acc.bufferViewIndex]
            let stride = bv.byteStride ?? 64
            let base = binData.startIndex + bv.byteOffset + acc.byteOffset
            var out: [simd_double4x4] = []
            out.reserveCapacity(acc.count)
            for i in 0..<acc.count {
                if i & 4095 == 0 { try Task.checkCancellation() }
                let p = base + i * stride
                var m = [Double](repeating: 0.0, count: 16)
                for k in 0..<16 {
                    let v = Double(Float(bitPattern: readUInt32LE(binData, at: p + k * 4)))
                    guard v.isFinite else {
                        throw ExchangeError.invalidInput("Non-finite MAT4 value in accessor[\(accessorIndex)] at element \(i).")
                    }
                    m[k] = v
                }
                out.append(simd_double4x4(columns: (
                    SIMD4<Double>(m[0], m[1], m[2], m[3]),
                    SIMD4<Double>(m[4], m[5], m[6], m[7]),
                    SIMD4<Double>(m[8], m[9], m[10], m[11]),
                    SIMD4<Double>(m[12], m[13], m[14], m[15])
                )))
            }
            return out
        }

        private func readComponent(at pos: Int, type: AccessorComponentType, normalized: Bool) -> Double {
            switch type {
            case .byte:
                let v = Int8(bitPattern: binData[pos])
                return normalized ? max(Double(v) / 127.0, -1.0) : Double(v)
            case .unsignedByte:
                let v = binData[pos]
                return normalized ? Double(v) / 255.0 : Double(v)
            case .short:
                let v = Int16(bitPattern: readUInt16LE(binData, at: pos))
                return normalized ? max(Double(v) / 32767.0, -1.0) : Double(v)
            case .unsignedShort:
                let v = readUInt16LE(binData, at: pos)
                return normalized ? Double(v) / 65535.0 : Double(v)
            case .unsignedInt:
                let v = readUInt32LE(binData, at: pos)
                return normalized ? Double(v) / 4294967295.0 : Double(v)
            case .float:
                let bits = readUInt32LE(binData, at: pos)
                return Double(Float(bitPattern: bits))
            }
        }
    }

    // MARK: - Images, Samplers, Textures, Materials

    private static func parseImages(
        root: [String: Any],
        bufferViews: [ParsedBufferView],
        binData: Data
    ) throws -> ([ImageID], [ImageID: ImageResource]) {
        guard let rawImages = root["images"] as? [Any] else { return ([], [:]) }
        var idsByIndex: [ImageID] = []
        var imagesByID: [ImageID: ImageResource] = [:]
        var idBySHA: [String: ImageID] = [:]
        var totalDecodedBytes: UInt64 = 0

        for (i, item) in rawImages.enumerated() {
            try Task.checkCancellation()
            guard let imgObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF image[\(i)] must be an object.")
            }
            if let uri = imgObj["uri"] as? String, !uri.isEmpty {
                throw ExchangeError.unsupportedFeature("External or URI-referenced image (images[\(i)].uri = '\(uri)') is not permitted; GLB images must be embedded in bufferViews.")
            }
            guard let bvIdx = intValue(imgObj["bufferView"]), bvIdx >= 0, bvIdx < bufferViews.count else {
                throw ExchangeError.invalidInput("glTF image[\(i)] has missing or out-of-bounds bufferView.")
            }
            let expectedFormat: ImageFormat?
            if let mime = imgObj["mimeType"] as? String {
                switch mime.lowercased() {
                case "image/png": expectedFormat = .png
                case "image/jpeg", "image/jpg": expectedFormat = .jpeg
                default:
                    throw ExchangeError.unsupportedFeature("glTF image[\(i)] uses unsupported mimeType '\(mime)'; only image/png and image/jpeg are supported.")
                }
            } else {
                expectedFormat = nil
            }

            let bv = bufferViews[bvIdx]
            let start = binData.startIndex + bv.byteOffset
            let bytes = binData.subdata(in: start..<(start + bv.byteLength))
            let header = try ExchangeImageValidator.validateImageHeader(data: bytes, expectedFormat: expectedFormat)

            let sha = ImageResource.computeSHA256Hex(bytes)
            if let existingID = idBySHA[sha] {
                idsByIndex.append(existingID)
                continue
            }

            let (newTotal, overflow) = totalDecodedBytes.addingReportingOverflow(header.decodedRGBABytes)
            guard !overflow && newTotal <= ExchangeLimits.maxDecodedTextureBytes else {
                throw ExchangeError.invalidInput("Decoded texture memory exceeds 1 GiB document limit.")
            }
            totalDecodedBytes = newTotal

            let imgName = (imgObj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Image_\(i)"
            let resource = ImageResource(
                id: ImageID(),
                name: imgName,
                sha256: sha,
                format: header.format,
                width: header.width,
                height: header.height,
                encodedBytes: bytes
            )
            idsByIndex.append(resource.id)
            imagesByID[resource.id] = resource
            idBySHA[sha] = resource.id
        }
        return (idsByIndex, imagesByID)
    }

    private struct ParsedSampler {
        let wrapS: SamplerWrap
        let wrapT: SamplerWrap
        let minFilter: SamplerFilter
        let magFilter: SamplerFilter
    }

    private struct ParsedTexture {
        let sourceIndex: Int
        let samplerIndex: Int?
    }

    private static func parseSamplers(root: [String: Any]) throws -> [ParsedSampler] {
        guard let rawSamplers = root["samplers"] as? [Any] else { return [] }
        var out: [ParsedSampler] = []
        for (i, item) in rawSamplers.enumerated() {
            guard let sObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF sampler[\(i)] must be an object.")
            }
            let wrapS = decodeWrap(intValue(sObj["wrapS"]) ?? 10497)
            let wrapT = decodeWrap(intValue(sObj["wrapT"]) ?? 10497)
            let minF = decodeFilter(intValue(sObj["minFilter"]) ?? 9729)
            let magF = decodeFilter(intValue(sObj["magFilter"]) ?? 9729)
            out.append(ParsedSampler(wrapS: wrapS, wrapT: wrapT, minFilter: minF, magFilter: magF))
        }
        return out
    }

    private static func parseTextures(
        root: [String: Any],
        imageCount: Int,
        samplerCount: Int
    ) throws -> [ParsedTexture] {
        guard let rawTextures = root["textures"] as? [Any] else { return [] }
        var out: [ParsedTexture] = []
        for (i, item) in rawTextures.enumerated() {
            guard let tObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF texture[\(i)] must be an object.")
            }
            guard let srcIdx = intValue(tObj["source"]), srcIdx >= 0, srcIdx < imageCount else {
                throw ExchangeError.invalidInput("glTF texture[\(i)] has missing or out-of-bounds image source.")
            }
            var samplerIdx: Int? = nil
            if let s = intValue(tObj["sampler"]) {
                guard s >= 0 && s < samplerCount else {
                    throw ExchangeError.invalidInput("glTF texture[\(i)] references out-of-bounds sampler \(s).")
                }
                samplerIdx = s
            }
            out.append(ParsedTexture(sourceIndex: srcIdx, samplerIndex: samplerIdx))
        }
        return out
    }

    /// KHR_texture_transform: scale first, then turn, then move.
    private struct UVMove: Equatable {
        var offset = SIMD2<Double>.zero, scale = SIMD2<Double>.one, turn = 0.0

        func callAsFunction(_ uv: SIMD2<Double>) -> SIMD2<Double> {
            let p = uv * scale
            return SIMD2(cos(turn) * p.x - sin(turn) * p.y, sin(turn) * p.x + cos(turn) * p.y) + offset
        }
    }

    private static func parseMaterials(
        root: [String: Any],
        textures: [ParsedTexture],
        imageIDsByIndex: [ImageID],
        samplers: [ParsedSampler],
        warnings: inout [DiagnosticItem]
    ) throws -> ([MaterialID], [MaterialID: MaterialResource], [MaterialID: [UInt32: UVMove]]) {
        guard let rawMaterials = root["materials"] as? [Any] else { return ([], [:], [:]) }
        var moves: [MaterialID: [UInt32: UVMove]] = [:]
        // Every picture of the current material, by UV set.
        var found: [(set: UInt32, move: UVMove)] = []
        var idsByIndex: [MaterialID] = []
        var materialsByID: [MaterialID: MaterialResource] = [:]

        func resolveTextureBinding(_ dict: [String: Any]?, slotName: String, matName: String) throws -> TextureBinding? {
            guard let dict else { return nil }
            guard let texIdx = intValue(dict["index"]), texIdx >= 0, texIdx < textures.count else {
                throw ExchangeError.invalidInput("Material '\(matName)' \(slotName) references out-of-bounds texture index.")
            }
            let transform = (dict["extensions"] as? [String: Any])?["KHR_texture_transform"] as? [String: Any]
            let raw = transform?["texCoord"] ?? dict["texCoord"]
            var layerID: UInt32?
            if let raw {
                guard let set = intValue(raw), (0..<8).contains(set) else {
                    throw ExchangeError.unsupportedFeature("Material '\(matName)' uses an unsupported texture coordinate set.")
                }
                layerID = UInt32(set)
            }
            var move = UVMove()
            if let transform {
                if let v = doubleArray(transform["offset"], count: 2) { move.offset = [v[0], v[1]] }
                if let v = doubleArray(transform["scale"], count: 2) { move.scale = [v[0], v[1]] }
                move.turn = doubleValue(transform["rotation"]) ?? 0
            }
            found.append((layerID ?? 0, move))
            let tex = textures[texIdx]
            let imgID = imageIDsByIndex[tex.sourceIndex]
            let samp = tex.samplerIndex.map { samplers[$0] } ?? ParsedSampler(wrapS: .repeat, wrapT: .repeat, minFilter: .linear, magFilter: .linear)
            return TextureBinding(
                imageID: imgID,
                wrapS: samp.wrapS,
                wrapT: samp.wrapT,
                minFilter: samp.minFilter,
                magFilter: samp.magFilter,
                uvLayerID: layerID
            )
        }

        for (i, item) in rawMaterials.enumerated() {
            guard let mObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF material[\(i)] must be an object.")
            }
            let matName = (mObj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Material_\(i)"

            // glTF 2.0 defaults: baseColorFactor=[1,1,1,1], metallicFactor=1.0, roughnessFactor=1.0
            var baseColor = SIMD4<Double>(1, 1, 1, 1)
            var metallic = 1.0
            var roughness = 1.0
            var baseColorTex: TextureBinding? = nil
            var mrTex: TextureBinding? = nil

            if let pbr = mObj["pbrMetallicRoughness"] as? [String: Any] {
                if let bcf = doubleArray(pbr["baseColorFactor"], count: 4) {
                    baseColor = SIMD4<Double>(bcf[0], bcf[1], bcf[2], bcf[3])
                }
                if let mf = doubleValue(pbr["metallicFactor"]) { metallic = mf }
                if let rf = doubleValue(pbr["roughnessFactor"]) { roughness = rf }
                baseColorTex = try resolveTextureBinding(pbr["baseColorTexture"] as? [String: Any], slotName: "baseColorTexture", matName: matName)
                mrTex = try resolveTextureBinding(pbr["metallicRoughnessTexture"] as? [String: Any], slotName: "metallicRoughnessTexture", matName: matName)
            }

            var normalScale = 1.0
            let normalTexDict = mObj["normalTexture"] as? [String: Any]
            let normalTex = try resolveTextureBinding(normalTexDict, slotName: "normalTexture", matName: matName)
            if let ns = doubleValue(normalTexDict?["scale"]) { normalScale = ns }

            var occStrength = 1.0
            let occTexDict = mObj["occlusionTexture"] as? [String: Any]
            let occTex = try resolveTextureBinding(occTexDict, slotName: "occlusionTexture", matName: matName)
            if let os = doubleValue(occTexDict?["strength"]) { occStrength = os }

            var emissiveFactor = SIMD3<Double>.zero
            if let ef = doubleArray(mObj["emissiveFactor"], count: 3) {
                emissiveFactor = SIMD3<Double>(ef[0], ef[1], ef[2])
            }
            let emissiveTex = try resolveTextureBinding(mObj["emissiveTexture"] as? [String: Any], slotName: "emissiveTexture", matName: matName)

            let doubleSided = (mObj["doubleSided"] as? Bool) ?? false

            let alphaModeStr = (mObj["alphaMode"] as? String) ?? "OPAQUE"
            let alphaMode: AlphaMode
            switch alphaModeStr {
            case "OPAQUE":
                alphaMode = .opaque
            case "MASK":
                let cutoff = doubleValue(mObj["alphaCutoff"]) ?? 0.5
                alphaMode = .mask(cutoff: cutoff)
            case "BLEND":
                alphaMode = .blend
            default:
                throw ExchangeError.invalidInput("Material '\(matName)' has invalid alphaMode '\(alphaModeStr)'.")
            }

            var clearcoatFactor = 0.0
            var clearcoatRoughness = 0.0
            var transmissionFactor = 0.0
            var ior = 1.5, tintDepth = 0.0

            if let matExts = mObj["extensions"] as? [String: Any] {
                if let glowExt = matExts["KHR_materials_emissive_strength"] as? [String: Any],
                   let strength = doubleValue(glowExt["emissiveStrength"]), strength.isFinite, strength >= 0, strength <= 1e6 {
                    emissiveFactor *= strength
                }
                if let clearcoatExt = matExts["KHR_materials_clearcoat"] as? [String: Any] {
                    if let f = doubleValue(clearcoatExt["clearcoatFactor"]) {
                        clearcoatFactor = min(max(f, 0.0), 1.0)
                    }
                    if let r = doubleValue(clearcoatExt["clearcoatRoughnessFactor"]) {
                        clearcoatRoughness = min(max(r, 0.0), 1.0)
                    }
                }
                if let transmissionExt = matExts["KHR_materials_transmission"] as? [String: Any] {
                    if let f = doubleValue(transmissionExt["transmissionFactor"]) {
                        transmissionFactor = min(max(f, 0.0), 1.0)
                    }
                }
                if let iorExt = matExts["KHR_materials_ior"] as? [String: Any] {
                    if let v = doubleValue(iorExt["ior"]), v >= 0.0 {
                        ior = v
                    }
                }
                // The color of the inside takes the place of a white surface. MacPoly has one color for both.
                if transmissionFactor > 0, let volume = matExts["KHR_materials_volume"] as? [String: Any],
                   let thick = doubleValue(volume["thicknessFactor"]), thick > 0,
                   let reach = doubleValue(volume["attenuationDistance"]), reach.isFinite, reach > 0,
                   let tint = doubleArray(volume["attenuationColor"], count: 3), tint.allSatisfy({ (0...1).contains($0) }), tint.min()! < 1 {
                    tintDepth = min(reach, 1e6)
                    baseColor = SIMD4(baseColor.x * tint[0], baseColor.y * tint[1], baseColor.z * tint[2], baseColor.w)
                }
            }

            let lightDict = (mObj["extensions"] as? [String: Any])?[GLBExporter.bakedLightExtension] as? [String: Any]
            let lightTex = try resolveTextureBinding(lightDict, slotName: "baked light", matName: matName)

            var mat = MaterialResource(
                id: MaterialID(),
                name: matName,
                baseColorFactor: baseColor,
                metallicFactor: metallic,
                roughnessFactor: roughness,
                normalScale: normalScale,
                occlusionStrength: occStrength,
                emissiveFactor: emissiveFactor,
                doubleSided: doubleSided,
                alphaMode: alphaMode,
                baseColorTexture: baseColorTex,
                metallicRoughnessTexture: mrTex,
                normalTexture: normalTex,
                occlusionTexture: occTex,
                emissiveTexture: emissiveTex,
                clearcoatFactor: clearcoatFactor,
                clearcoatRoughness: clearcoatRoughness,
                transmissionFactor: transmissionFactor,
                ior: ior
            )
            mat.tintDepth = tintDepth
            if let lightTex {
                let strength = doubleValue(lightDict?["intensity"]) ?? 1
                if strength.isFinite, strength > 0 {
                    mat.bakedLight = BakedLight(texture: lightTex, strength: min(max(strength, BakedLight.strengths.lowerBound), BakedLight.strengths.upperBound))
                }
            }
            idsByIndex.append(mat.id)
            materialsByID[mat.id] = mat
            // Here pictures have no place of their own, so the move goes into the UVs. That works once for each UV set.
            var own: [UInt32: UVMove] = [:], differs = false
            for (set, move) in found { if let known = own[set] { differs = differs || known != move } else { own[set] = move } }
            found.removeAll()
            moves[mat.id] = own.filter { $0.value != UVMove() }
            if differs {
                warnings.append(DiagnosticItem(code: "GLB_TEX_TRANSFORM_SHARED", severity: .warning,
                                               message: "The pictures of ‘\(matName)’ are moved or scaled differently. All of them now follow the first one.", targetEntity: matName))
            }
        }

        return (idsByIndex, materialsByID, moves)
    }

    // MARK: - Cameras

    private static func parseCameras(root: [String: Any]) throws -> [CameraData] {
        guard let rawCameras = root["cameras"] as? [Any] else { return [] }
        var out: [CameraData] = []
        for (i, item) in rawCameras.enumerated() {
            guard let cObj = item as? [String: Any],
                  let typeStr = cObj["type"] as? String else {
                throw ExchangeError.invalidInput("glTF camera[\(i)] missing required 'type'.")
            }
            switch typeStr {
            case "perspective":
                guard let persp = cObj["perspective"] as? [String: Any],
                      let yfov = doubleValue(persp["yfov"]), yfov > 0 && yfov < .pi,
                      let znear = doubleValue(persp["znear"]), znear > 0 else {
                    throw ExchangeError.invalidInput("glTF perspective camera[\(i)] has invalid yfov or znear.")
                }
                let aspect = doubleValue(persp["aspectRatio"]).flatMap { $0 > 0 ? $0 : nil } ?? (16.0 / 9.0)
                let zfar = doubleValue(persp["zfar"]).flatMap { $0 > znear ? $0 : nil } ?? 1000.0
                // Invert yfov = 2 * atan((36 / aspect) / (2 * f)) -> f = (36 / aspect) / (2 * tan(yfov / 2))
                let optics = GLBCameraLens.optics(cObj)
                let focalLengthMM = (optics.horizontalSpanMM(aspectRatio: aspect) / aspect) / (2.0 * tan(yfov * 0.5))
                out.append(CameraData(
                    projection: .perspective(focalLengthMM: focalLengthMM),
                    nearClip: znear,
                    farClip: zfar,
                    optics: optics
                ))

            case "orthographic":
                guard let ortho = cObj["orthographic"] as? [String: Any],
                      let xmag = doubleValue(ortho["xmag"]), xmag > 0,
                      let ymag = doubleValue(ortho["ymag"]), ymag > 0,
                      let znear = doubleValue(ortho["znear"]),
                      let zfar = doubleValue(ortho["zfar"]), zfar > znear else {
                    throw ExchangeError.invalidInput("glTF orthographic camera[\(i)] has invalid parameters.")
                }
                _ = ymag
                out.append(CameraData(
                    projection: .orthographic(width: xmag * 2.0),
                    nearClip: znear,
                    farClip: zfar,
                    optics: GLBCameraLens.optics(cObj)
                ))

            default:
                throw ExchangeError.invalidInput("glTF camera[\(i)] has unknown type '\(typeStr)'.")
            }
        }
        return out
    }

    // MARK: - Meshes & Primitives

    private struct ImportedMeshInfo {
        let meshID: MeshID
        let handle: MeshHandle
        let materialSlots: [MaterialID?]
        let vertexSkinInfluences: [UInt64: VertexSkinInfluence]?
        let shapeKeys: [ShapeKey]
    }

    /// Above zero when most triangles have written tangents whose second direction runs down the picture.
    private static func downwardShare(_ positions: [SIMD3<Double>], _ uv: [SIMD2<Double>], _ tangents: [SIMD4<Double>], _ normals: [SIMD3<Double>], _ indices: [UInt32]) -> Double {
        var share = 0.0
        for i in stride(from: 0, to: indices.count - 2, by: 3) {
            let a = Int(indices[i]), b = Int(indices[i + 1]), c = Int(indices[i + 2])
            let u = uv[b] - uv[a], v = uv[c] - uv[a], area = u.x * v.y - u.y * v.x
            guard area != 0, area.isFinite else { continue }
            let down = ((positions[c] - positions[a]) * u.x - (positions[b] - positions[a]) * v.x) * (area < 0 ? -1 : 1)
            let t = tangents[a], second = simd_cross(normals[a], SIMD3(t.x, t.y, t.z)) * t.w, way = simd_dot(second, down)
            if way.isFinite, way != 0 { share += way > 0 ? 1 : -1 }
        }
        return share
    }

    private static func buildMeshFromPrimitives(
        meshIndex: Int,
        meshName: String,
        primitives: [Any],
        meshDefaultWeights: [Double],
        targetNames: [String],
        reader: AccessorReader,
        materialIDsByIndex: [MaterialID],
        materialsByID: [MaterialID: MaterialResource],
        uvMoves: [MaterialID: [UInt32: UVMove]],
        allowSkinsAndMorphs: Bool,
        allowPartialPreview: Bool,
        isPartialPreview: inout Bool,
        reliefVotes: inout [MaterialID: Double],
        warnings: inout [DiagnosticItem],
        errors: inout [DiagnosticItem]
    ) throws -> ImportedMeshInfo? {
        var combinedPositions: [SIMD3<Double>] = []
        var faceCornerCounts: [UInt32] = []
        var faceVertexIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var extraUVs: [[SIMD2<Float>]] = []
        var colorMaps: [[SIMD4<Float>]] = []
        var cornerNormals: [SIMD3<Float>] = []
        var faceMaterialSlots: [UInt32] = []
        var slotMaterials: [MaterialID?] = []
        var slotIndexByMatID: [MaterialID?: UInt32] = [:]

        var hasAnyUVs = false
        var hasAnyNormals = false
        var hasAnySkinWeights = false
        var looseVertices = 0, trimmedVertices = 0
        var combinedJointIndices: [SIMD4<UInt16>] = []
        var combinedSkinWeights: [SIMD4<Float>] = []
        /// Points with more than four bones, by their place in the lists above.
        var crowded: [Int: VertexSkinInfluence] = [:]
        var morphTargetCount = 0
        var combinedMorphDeltas: [[SIMD3<Double>]] = []
        var totalTriangles = 0

        for (primIdx, primItem) in primitives.enumerated() {
            guard let prim = primItem as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF mesh[\(meshIndex)].primitives[\(primIdx)] must be an object.")
            }

            // An optional Draco stream without a supported required profile is not decoded.
            if let exts = prim["extensions"] as? [String: Any] {
                if exts["KHR_draco_mesh_compression"] != nil {
                    let msg = "Optional Draco compression without a required sequential profile in mesh '\(meshName)' is not supported."
                    if allowPartialPreview {
                        isPartialPreview = true
                        warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_DRACO", severity: .warning, message: msg))
                        continue
                    } else {
                        throw ExchangeError.unsupportedFeature(msg)
                    }
                }
            }

            // Handle or reject morph targets
            let rawTargets = prim["targets"] as? [Any]
            if let targets = rawTargets, !targets.isEmpty, !allowSkinsAndMorphs {
                let msg = "Morph targets on mesh '\(meshName)' primitive \(primIdx) are not supported."
                if allowPartialPreview {
                    isPartialPreview = true
                    warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_MORPH_TARGETS", severity: .warning, message: msg))
                } else {
                    throw ExchangeError.unsupportedFeature(msg)
                }
            }

            // Validate TRIANGLES mode (4)
            let mode = intValue(prim["mode"]) ?? 4
            guard mode == 4 else {
                let msg = "Unsupported primitive mode \(mode) in mesh '\(meshName)' primitive \(primIdx); only TRIANGLES (4) is supported."
                if allowPartialPreview {
                    isPartialPreview = true
                    warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_PRIMITIVE_MODE", severity: .warning, message: msg))
                    continue
                } else {
                    throw ExchangeError.unsupportedFeature(msg)
                }
            }

            guard let attributes = prim["attributes"] as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF mesh[\(meshIndex)].primitives[\(primIdx)] missing attributes.")
            }

            // Handle or reject skinning vertex attributes
            if (attributes["JOINTS_0"] != nil || attributes["WEIGHTS_0"] != nil) && !allowSkinsAndMorphs {
                let msg = "Skinned mesh attributes (JOINTS_0/WEIGHTS_0) on mesh '\(meshName)' are not supported."
                if allowPartialPreview {
                    isPartialPreview = true
                    warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_SKINS", severity: .warning, message: msg))
                } else {
                    throw ExchangeError.unsupportedFeature(msg)
                }
            }

            guard let posAccIdx = intValue(attributes["POSITION"]) else {
                throw ExchangeError.invalidInput("glTF mesh[\(meshIndex)].primitives[\(primIdx)] missing POSITION attribute.")
            }

            let positions = try reader.readVec3(accessorIndex: posAccIdx)
            let vertCount = positions.count

            let normals: [SIMD3<Double>]?
            if let normAccIdx = intValue(attributes["NORMAL"]) {
                let n = try reader.readVec3(accessorIndex: normAccIdx)
                guard n.count == vertCount else {
                    throw ExchangeError.invalidInput("NORMAL attribute count (\(n.count)) does not match POSITION count (\(vertCount)).")
                }
                normals = n
                hasAnyNormals = true
            } else {
                normals = nil
            }

            func accessorSets(_ prefix: String) throws -> [Int] {
                let count = attributes.keys.filter { $0.hasPrefix(prefix) }.count
                guard count <= 8 else { throw ExchangeError.unsupportedFeature("At most eight \(prefix) sets per mesh.") }
                return try (0..<count).map { i in
                    guard let index = intValue(attributes[prefix + String(i)]) else {
                        throw ExchangeError.invalidInput("Expected contiguous \(prefix) sets starting at 0.")
                    }
                    return index
                }
            }
            let uvSets = try accessorSets("TEXCOORD_")
            let colorSets = try accessorSets("COLOR_")
            var uvs: [SIMD2<Double>]?
            if let uvAccIdx = intValue(attributes["TEXCOORD_0"]) {
                let u = try reader.readVec2(accessorIndex: uvAccIdx)
                guard u.count == vertCount else {
                    throw ExchangeError.invalidInput("TEXCOORD_0 attribute count (\(u.count)) does not match POSITION count (\(vertCount)).")
                }
                uvs = u
                hasAnyUVs = true
            } else {
                uvs = nil
            }

            var primJoints: [SIMD4<UInt16>]? = nil
            var primWeights: [SIMD4<Float>]? = nil
            if allowSkinsAndMorphs && (attributes["JOINTS_0"] != nil || attributes["WEIGHTS_0"] != nil) {
                guard let jointsAccIdx = intValue(attributes["JOINTS_0"]),
                      let weightsAccIdx = intValue(attributes["WEIGHTS_0"]) else {
                    throw ExchangeError.invalidInput("Skinned primitive \(primIdx) in mesh '\(meshName)' must provide both JOINTS_0 and WEIGHTS_0.")
                }
                var j = try reader.readJointsVec4(accessorIndex: jointsAccIdx)
                var w = try reader.readWeightsVec4(accessorIndex: weightsAccIdx)
                guard j.count == vertCount && w.count == vertCount else {
                    throw ExchangeError.invalidInput("JOINTS_0/WEIGHTS_0 count does not match POSITION count (\(vertCount)) in mesh '\(meshName)'.")
                }
                let jointSets = try accessorSets("JOINTS_"), weightSets = try accessorSets("WEIGHTS_")
                guard jointSets.count == weightSets.count else {
                    throw ExchangeError.invalidInput("Skinned primitive \(primIdx) in mesh '\(meshName)' must provide as many JOINTS as WEIGHTS.")
                }
                let more = try zip(jointSets, weightSets).dropFirst().map { (try reader.readJointsVec4(accessorIndex: $0), try reader.readWeightsVec4(accessorIndex: $1)) }
                guard more.allSatisfy({ $0.0.count == vertCount && $0.1.count == vertCount }) else {
                    throw ExchangeError.invalidInput("The extra bone weights of mesh '\(meshName)' do not match its points.")
                }
                for i in 0..<vertCount {
                    var total = simd_reduce_add(w[i]), least = simd_reduce_min(w[i])
                    for set in more { total += simd_reduce_add(set.1[i]); least = min(least, simd_reduce_min(set.1[i])) }
                    guard least >= 0, total.isFinite else { throw ExchangeError.invalidInput("Invalid weight in '\(meshName)' at vertex \(i).") }
                    if total <= 1e-6 {
                        looseVertices += 1
                        (j[i], w[i]) = (.zero, [1, 0, 0, 0])
                    } else if !more.isEmpty {
                        var strengths = [UInt16: Float]()
                        for (joints, weights) in [(j[i], w[i])] + more.map({ ($0.0[i], $0.1[i]) }) { for c in 0..<4 where weights[c] > 0 { strengths[joints[c], default: 0] += weights[c] } }
                        let strongest = strengths.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
                        if strongest.count > VertexSkinInfluence.most { trimmedVertices += 1 }
                        if strongest.count > 4 {
                            crowded[combinedPositions.count + i] = VertexSkinInfluence(shares: strongest.map { (bone: $0.key, share: $0.value) }, limit: VertexSkinInfluence.most)
                        }
                        (j[i], w[i]) = (.zero, .zero)
                        for (c, item) in strongest.prefix(4).enumerated() { (j[i][c], w[i][c]) = (item.key, item.value) }
                    }
                }
                primJoints = j
                primWeights = w
                hasAnySkinWeights = true
            }

            var primTargetDeltas: [[SIMD3<Double>]] = []
            if allowSkinsAndMorphs, let targets = rawTargets, !targets.isEmpty {
                if morphTargetCount == 0 {
                    morphTargetCount = targets.count
                    combinedMorphDeltas = Array(
                        repeating: Array(repeating: .zero, count: combinedPositions.count),
                        count: morphTargetCount
                    )
                } else if targets.count > morphTargetCount {
                    let extra = targets.count - morphTargetCount
                    for _ in 0..<extra {
                        combinedMorphDeltas.append(Array(repeating: .zero, count: combinedPositions.count))
                    }
                    morphTargetCount = targets.count
                }
                primTargetDeltas.reserveCapacity(targets.count)
                for (tIdx, targetItem) in targets.enumerated() {
                    guard let targetDict = targetItem as? [String: Any] else {
                        throw ExchangeError.invalidInput("glTF mesh[\(meshIndex)].primitives[\(primIdx)].targets[\(tIdx)] must be an object.")
                    }
                    if let posDeltaAccIdx = intValue(targetDict["POSITION"]) {
                        let deltas = try reader.readVec3(accessorIndex: posDeltaAccIdx)
                        guard deltas.count == vertCount else {
                            throw ExchangeError.invalidInput(
                                "Morph target[\(tIdx)] POSITION count (\(deltas.count)) does not match base POSITION count (\(vertCount))."
                            )
                        }
                        primTargetDeltas.append(deltas)
                    } else {
                        primTargetDeltas.append(Array(repeating: .zero, count: vertCount))
                    }
                }
            }

            let indices: [UInt32]
            if let idxAccIdx = intValue(prim["indices"]) {
                indices = try reader.readIndices(accessorIndex: idxAccIdx)
            } else {
                guard vertCount % 3 == 0 else {
                    throw ExchangeError.invalidInput("Non-indexed TRIANGLES primitive in mesh '\(meshName)' has vertex count \(vertCount) not divisible by 3.")
                }
                indices = (0..<vertCount).map { UInt32($0) }
            }

            guard !indices.isEmpty && indices.count % 3 == 0 else {
                throw ExchangeError.invalidInput("TRIANGLES primitive in mesh '\(meshName)' has invalid index count \(indices.count).")
            }

            let primTriCount = indices.count / 3
            totalTriangles += primTriCount
            guard totalTriangles <= ExchangeLimits.maxMeshTriangles else {
                throw ExchangeError.invalidInput("Mesh '\(meshName)' triangle count (\(totalTriangles)) exceeds 5,000,000 limit.")
            }

            // Validate every index is within [0, vertCount)
            for idx in indices {
                guard Int(idx) < vertCount else {
                    throw ExchangeError.invalidInput("Index \(idx) out of bounds for POSITION count \(vertCount) in mesh '\(meshName)'.")
                }
            }

            // Resolve material slot
            let matID: MaterialID?
            if let matIdx = intValue(prim["material"]) {
                guard matIdx >= 0 && matIdx < materialIDsByIndex.count else {
                    throw ExchangeError.invalidInput("Primitive material index \(matIdx) out of bounds in mesh '\(meshName)'.")
                }
                matID = materialIDsByIndex[matIdx]
            } else {
                matID = nil
            }

            if let matID, let material = materialsByID[matID] {
                for binding in material.allTextureBindings where Int(binding.uvLayerID ?? 0) >= uvSets.count {
                    throw ExchangeError.invalidInput("Primitive \(primIdx) does not supply TEXCOORD_\(binding.uvLayerID ?? 0) for its material.")
                }
            }
            if let matID, let binding = materialsByID[matID]?.normalTexture, let tangents = intValue(attributes["TANGENT"]), let normals = intValue(attributes["NORMAL"]) {
                let set = Int(binding.uvLayerID ?? 0)
                let uv = try reader.readVec2(accessorIndex: uvSets[set]), t = try reader.readVec4(accessorIndex: tangents), n = try reader.readVec3(accessorIndex: normals)
                if uv.count == vertCount, t.count == vertCount, n.count == vertCount {
                    reliefVotes[matID, default: 0] += downwardShare(positions, uv, t, n, indices)
                }
            }
            let placed = matID.flatMap { uvMoves[$0] } ?? [:]
            if let move = placed[0] { uvs = uvs?.map(move.callAsFunction) }
            // Resolve each indexed stream directly into face-corner order. A
            // primitive without an optional stream contributes neutral values.
            let prior = faceVertexIndices.count
            let extraCount = max(extraUVs.count, uvSets.count - 1)
            let colorCount = max(colorMaps.count, colorSets.count)
            guard (prior + indices.count) * (9 * extraCount + 16 * colorCount) <= 256 << 20 else {
                throw ExchangeError.invalidInput("Mesh UV and color layers exceed 256 MiB.")
            }
            while extraUVs.count < extraCount { extraUVs.append(Array(repeating: .zero, count: prior)) }
            while colorMaps.count < colorCount { colorMaps.append(Array(repeating: .one, count: prior)) }
            for i in extraUVs.indices {
                guard i+1 < uvSets.count else {
                    extraUVs[i].append(contentsOf: repeatElement(.zero, count: indices.count))
                    continue
                }
                let acc = uvSets[i+1]
                guard try reader.accessor(at: acc).count == vertCount else {
                    throw ExchangeError.invalidInput("Additional UV set does not match POSITION count.")
                }
                var data = try reader.readVec2(accessorIndex: acc)
                if let move = placed[UInt32(i + 1)] { data = data.map(move.callAsFunction) }
                for idx in indices { extraUVs[i].append(SIMD2<Float>(data[Int(idx)])) }
            }
            for i in colorMaps.indices {
                guard i < colorSets.count else {
                    colorMaps[i].append(contentsOf: repeatElement(.one, count: indices.count))
                    continue
                }
                let acc = try reader.accessor(at: colorSets[i])
                guard acc.count == vertCount else { throw ExchangeError.invalidInput("COLOR_\(i) does not match POSITION count.") }
                if acc.elementType == .vec3 {
                    let data = try reader.readVec3(accessorIndex: colorSets[i])
                    for idx in indices { colorMaps[i].append(SIMD4(SIMD3<Float>(data[Int(idx)]), 1)) }
                } else {
                    let data = try reader.readVec4(accessorIndex: colorSets[i])
                    for idx in indices { colorMaps[i].append(SIMD4<Float>(data[Int(idx)])) }
                }
            }

            let slotIdx: UInt32
            if let existing = slotIndexByMatID[matID] {
                slotIdx = existing
            } else {
                slotIdx = UInt32(slotMaterials.count)
                slotMaterials.append(matID)
                slotIndexByMatID[matID] = slotIdx
            }

            // Append vertices WITHOUT spatial welding, preserving exact indexed topology!
            let baseVertexOffset = UInt32(combinedPositions.count)
            combinedPositions.append(contentsOf: positions)

            if hasAnySkinWeights {
                if combinedJointIndices.count < Int(baseVertexOffset) {
                    let missing = Int(baseVertexOffset) - combinedJointIndices.count
                    combinedJointIndices.append(contentsOf: repeatElement(SIMD4<UInt16>(0, 0, 0, 0), count: missing))
                    combinedSkinWeights.append(contentsOf: repeatElement(SIMD4<Float>(1, 0, 0, 0), count: missing))
                }
                if let pj = primJoints, let pw = primWeights {
                    combinedJointIndices.append(contentsOf: pj)
                    combinedSkinWeights.append(contentsOf: pw)
                } else {
                    combinedJointIndices.append(contentsOf: repeatElement(SIMD4<UInt16>(0, 0, 0, 0), count: vertCount))
                    combinedSkinWeights.append(contentsOf: repeatElement(SIMD4<Float>(1, 0, 0, 0), count: vertCount))
                }
            }

            if morphTargetCount > 0 {
                for tIdx in 0..<morphTargetCount {
                    if tIdx < primTargetDeltas.count {
                        combinedMorphDeltas[tIdx].append(contentsOf: primTargetDeltas[tIdx])
                    } else {
                        combinedMorphDeltas[tIdx].append(contentsOf: repeatElement(.zero, count: vertCount))
                    }
                }
            }

            for tri in 0..<primTriCount {
                let i0 = indices[tri * 3]
                let i1 = indices[tri * 3 + 1]
                let i2 = indices[tri * 3 + 2]
                faceCornerCounts.append(3)
                faceVertexIndices.append(baseVertexOffset + i0)
                faceVertexIndices.append(baseVertexOffset + i1)
                faceVertexIndices.append(baseVertexOffset + i2)
                faceMaterialSlots.append(slotIdx)

                for localIdx in [Int(i0), Int(i1), Int(i2)] {
                    if let uvs {
                        let uv = uvs[localIdx]
                        cornerUVs.append(SIMD2<Float>(Float(uv.x), Float(uv.y)))
                    } else {
                        cornerUVs.append(.zero)
                    }
                    if let normals {
                        let n = normals[localIdx]
                        cornerNormals.append(SIMD3<Float>(Float(n.x), Float(n.y), Float(n.z)))
                    } else {
                        cornerNormals.append(.zero)
                    }
                }
            }
        }

        if faceCornerCounts.isEmpty {
            return nil
        }
        if looseVertices > 0 {
            warnings.append(DiagnosticItem(code: "GLB_LOOSE_VERTICES", severity: .warning,
                                           message: "\(looseVertices) vertices of ‘\(meshName)’ had no bone. They now follow the first bone."))
        }
        if trimmedVertices > 0 {
            warnings.append(DiagnosticItem(code: "GLB_EXTRA_INFLUENCES", severity: .warning,
                                           message: "\(trimmedVertices) vertices of ‘\(meshName)’ followed more than eight bones. The eight strongest were kept."))
        }

        let meshID = MeshID()
        func build(partial: Bool) -> Result<(mesh: MeshHandle, status: MeshStatus, diagnostics: [DiagnosticItem]), PolyCoreError> {
            MeshHandle.buildFromRaw(
                id: meshID,
                positions: combinedPositions,
                faceCornerCounts: faceCornerCounts,
                faceVertexIndices: faceVertexIndices,
                cornerUVs: hasAnyUVs ? cornerUVs : nil,
                cornerNormals: hasAnyNormals ? cornerNormals : nil,
                faceMaterialSlots: faceMaterialSlots,
                allowReadOnlyFallback: partial
            )
        }
        var buildResult = build(partial: false)
        if case .failure = buildResult {
            // Files store a seam as separate points. Where it ends, two fans of faces can share one point, which the kernel cannot edit.
            try Task.checkCancellation()
            let repair = FaceRepair(corners: faceVertexIndices, pointCount: combinedPositions.count)
            var faces = faceMaterialSlots.indices.map { [$0 * 3, $0 * 3 + 1, $0 * 3 + 2] }, owners = Array(faceMaterialSlots.indices)
            let removed = repair.repairFaces(&faces, &owners, placed: combinedPositions)
            if removed > 0 {
                warnings.append(DiagnosticItem(code: "GLB_EMPTY_FACES", severity: .info,
                                               message: "‘\(meshName)’ has \(removed) faces without any area. They were left out."))
            }
            guard !faces.isEmpty else { return nil }
            var pointOf = [Int](), sources = [Int]()
            _ = repair.separate(faces, &pointOf, &sources)
            let order = faces.flatMap { $0 }
            faceCornerCounts = faces.map { UInt32($0.count) }
            faceVertexIndices = order.map { UInt32(pointOf[$0]) }
            faceMaterialSlots = owners.map { faceMaterialSlots[$0] }
            cornerUVs = order.map { cornerUVs[$0] }
            cornerNormals = order.map { cornerNormals[$0] }
            extraUVs = extraUVs.map { layer in order.map { layer[$0] } }
            colorMaps = colorMaps.map { layer in order.map { layer[$0] } }
            if hasAnySkinWeights, combinedJointIndices.count == combinedPositions.count, combinedSkinWeights.count == combinedPositions.count {
                combinedJointIndices = sources.map { combinedJointIndices[$0] }
                combinedSkinWeights = sources.map { combinedSkinWeights[$0] }
                if !crowded.isEmpty {
                    crowded = Dictionary(uniqueKeysWithValues: sources.enumerated().compactMap { place, source in crowded[source].map { (place, $0) } })
                }
            }
            combinedMorphDeltas = combinedMorphDeltas.map { deltas in sources.map { $0 < deltas.count ? deltas[$0] : .zero } }
            combinedPositions = sources.map { combinedPositions[$0] }
            buildResult = build(partial: allowPartialPreview)
        }

        switch buildResult {
        case .success(let built):
            if built.mesh.isReadOnlyPreview {
                isPartialPreview = true
                warnings.append(contentsOf: built.diagnostics.map {
                    DiagnosticItem(
                        code: $0.code,
                        severity: .warning,
                        message: "Mesh '\(meshName)' loaded as read-only triangle preview: \($0.message)",
                        targetEntity: meshName,
                        suggestedAction: "Inspect non-manifold or degenerate faces before editing."
                    )
                })
            }

            let verts = built.mesh.vertices
            let vertCount = min(verts.count, combinedPositions.count)

            var vertexSkinInfluences: [UInt64: VertexSkinInfluence]? = nil
            if hasAnySkinWeights && combinedJointIndices.count >= vertCount && combinedSkinWeights.count >= vertCount {
                var map: [UInt64: VertexSkinInfluence] = [:]
                map.reserveCapacity(vertCount)
                for i in 0..<vertCount {
                    map[verts[i].id] = crowded[i] ?? VertexSkinInfluence(
                        jointIndices: combinedJointIndices[i],
                        weights: combinedSkinWeights[i]
                    )
                }
                vertexSkinInfluences = map
            }

            var shapeKeys: [ShapeKey] = []
            if morphTargetCount > 0 {
                shapeKeys.reserveCapacity(morphTargetCount)
                for tIdx in 0..<morphTargetCount {
                    let skName: String
                    if tIdx < targetNames.count, !targetNames[tIdx].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        skName = targetNames[tIdx]
                    } else {
                        skName = "ShapeKey_\(tIdx)"
                    }
                    let defaultWeight = (tIdx < meshDefaultWeights.count) ? meshDefaultWeights[tIdx] : 0.0
                    var deltasMap: [UInt64: SIMD3<Double>] = [:]
                    let deltas = combinedMorphDeltas[tIdx]
                    if deltas.count >= vertCount {
                        for i in 0..<vertCount {
                            let d = deltas[i]
                            if d.x != 0.0 || d.y != 0.0 || d.z != 0.0 {
                                deltasMap[verts[i].id] = d
                            }
                        }
                    }
                    var key = ShapeKey(name: skName, vertexDeltas: deltasMap)
                    key.widen(toInclude: defaultWeight)
                    key.weight = key.limited(defaultWeight)
                    shapeKeys.append(key)
                }
            }

            var layered = built.mesh
            for (i, uv) in extraUVs.enumerated() {
                layered = try layered.addingUVLayer(name: "TEXCOORD_\(i+1)", coordinates: uv)
            }
            for (i, rgba) in colorMaps.enumerated() {
                layered = try layered.addingColorLayer(name: "COLOR_\(i)", colors: rgba)
            }
            return ImportedMeshInfo(
                meshID: meshID,
                handle: layered,
                materialSlots: slotMaterials.isEmpty ? [nil] : slotMaterials,
                vertexSkinInfluences: vertexSkinInfluences,
                shapeKeys: shapeKeys
            )

        case .failure(let err):
            if case .geometryFailure(_, let msg, let diags) = err {
                errors.append(contentsOf: diags)
                throw ExchangeError.invalidInput("Mesh '\(meshName)' failed geometry validation: \(msg)")
            }
            throw ExchangeError.invalidInput("Mesh '\(meshName)' failed geometry validation: \(err.localizedDescription)")
        }
    }

    // MARK: - Nodes, Skins & Hierarchy

    private struct ParsedNode {
        let name: String
        let transform: Transform
        let children: [Int]
        let meshIndex: Int?
        let cameraIndex: Int?
        let lightIndex: Int?
        let skinIndex: Int?
        let weights: [Double]?
    }

    private static func parseNodes(
        rawNodes: [Any],
        meshCount: Int,
        cameraCount: Int,
        lightCount: Int,
        skinCount: Int,
        allowSkinsAndMorphs: Bool,
        allowPartialPreview: Bool,
        isPartialPreview: inout Bool,
        warnings: inout [DiagnosticItem]
    ) throws -> [ParsedNode] {
        var result: [ParsedNode] = []
        result.reserveCapacity(rawNodes.count)

        for (i, item) in rawNodes.enumerated() {
            guard let nObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF node[\(i)] must be an object.")
            }
            let name = (nObj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Node_\(i)"

            var skinIdx: Int? = nil
            if let rawSkin = nObj["skin"] {
                if !allowSkinsAndMorphs {
                    let msg = "Node '\(name)' references a glTF skin, which is not supported when allowSkinsAndMorphs is false."
                    if allowPartialPreview {
                        isPartialPreview = true
                        warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_SKINS", severity: .warning, message: msg))
                    } else {
                        throw ExchangeError.unsupportedFeature(msg)
                    }
                } else {
                    guard let s = intValue(rawSkin), s >= 0 && s < skinCount else {
                        throw ExchangeError.invalidInput("glTF node '\(name)' references out-of-bounds skin.")
                    }
                    skinIdx = s
                }
            }

            var nodeWeights: [Double]? = nil
            if let weights = nObj["weights"] as? [Any], !weights.isEmpty {
                if !allowSkinsAndMorphs {
                    let msg = "Node '\(name)' defines morph target weights, which are not supported when allowSkinsAndMorphs is false."
                    if allowPartialPreview {
                        isPartialPreview = true
                        warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_MORPH_TARGETS", severity: .warning, message: msg))
                    } else {
                        throw ExchangeError.unsupportedFeature(msg)
                    }
                } else {
                    var parsedW: [Double] = []
                    parsedW.reserveCapacity(weights.count)
                    for (wi, wItem) in weights.enumerated() {
                        guard let d = doubleValue(wItem) else {
                            throw ExchangeError.invalidInput("glTF node '\(name)' has invalid morph weight at index \(wi).")
                        }
                        parsedW.append(d)
                    }
                    nodeWeights = parsedW
                }
            }

            let hasMatrix = nObj["matrix"] != nil
            let hasTRS = nObj["translation"] != nil || nObj["rotation"] != nil || nObj["scale"] != nil
            if hasMatrix && hasTRS {
                throw ExchangeError.invalidInput("glTF node '\(name)' specifies both 'matrix' and TRS properties.")
            }

            let transform: Transform
            if hasMatrix {
                guard let m = doubleArray(nObj["matrix"], count: 16) else {
                    throw ExchangeError.invalidInput("glTF node '\(name)' has malformed 4x4 'matrix'.")
                }
                // glTF matrices are stored in column-major order — exact match with simd_double4x4!
                let mat = simd_double4x4(columns: (
                    SIMD4<Double>(m[0], m[1], m[2], m[3]),
                    SIMD4<Double>(m[4], m[5], m[6], m[7]),
                    SIMD4<Double>(m[8], m[9], m[10], m[11]),
                    SIMD4<Double>(m[12], m[13], m[14], m[15])
                ))
                do {
                    transform = try Transform.decompose(matrix: mat)
                } catch {
                    throw ExchangeError.invalidInput("glTF node '\(name)' matrix cannot be decomposed: \(error.localizedDescription)")
                }
            } else {
                var translation = SIMD3<Double>.zero
                if let rawT = nObj["translation"] {
                    guard let t = doubleArray(rawT, count: 3) else {
                        throw ExchangeError.invalidInput("glTF node '\(name)' has malformed 'translation'.")
                    }
                    translation = SIMD3<Double>(t[0], t[1], t[2])
                }

                var rotation = Quatd.identity
                if let rawR = nObj["rotation"] {
                    guard let r = doubleArray(rawR, count: 4) else {
                        throw ExchangeError.invalidInput("glTF node '\(name)' has malformed 'rotation'.")
                    }
                    guard let q = Quatd(x: r[0], y: r[1], z: r[2], w: r[3]).normalized() else {
                        throw ExchangeError.invalidInput("glTF node '\(name)' has zero-length or non-finite rotation quaternion.")
                    }
                    rotation = q
                }

                var scale = SIMD3<Double>(1, 1, 1)
                if let rawS = nObj["scale"] {
                    guard let s = doubleArray(rawS, count: 3) else {
                        throw ExchangeError.invalidInput("glTF node '\(name)' has malformed 'scale'.")
                    }
                    scale = SIMD3<Double>(s[0], s[1], s[2])
                }

                let candidate = Transform(translation: translation, rotation: rotation, scale: scale)
                do {
                    try candidate.validate()
                } catch {
                    throw ExchangeError.invalidInput("glTF node '\(name)' has invalid TRS transform: \(error.localizedDescription)")
                }
                transform = candidate
            }

            var children: [Int] = []
            if let rawChildren = nObj["children"] as? [Any] {
                for c in rawChildren {
                    guard let idx = intValue(c), idx >= 0, idx < rawNodes.count else {
                        throw ExchangeError.invalidInput("glTF node '\(name)' has out-of-bounds child index.")
                    }
                    children.append(idx)
                }
            }

            var meshIdx: Int? = nil
            if let m = intValue(nObj["mesh"]) {
                guard m >= 0 && m < meshCount else {
                    throw ExchangeError.invalidInput("glTF node '\(name)' references out-of-bounds mesh \(m).")
                }
                meshIdx = m
            }

            var camIdx: Int? = nil
            if let c = intValue(nObj["camera"]) {
                guard c >= 0 && c < cameraCount else {
                    throw ExchangeError.invalidInput("glTF node '\(name)' references out-of-bounds camera \(c).")
                }
                camIdx = c
            }

            result.append(ParsedNode(
                name: name,
                transform: transform,
                children: children,
                meshIndex: meshIdx,
                cameraIndex: camIdx,
                lightIndex: try PunctualLight.index(node: nObj, name: name, count: lightCount),
                skinIndex: skinIdx,
                weights: nodeWeights
            ))
        }
        return result
    }

    private static func parseSkins(rawSkins: [Any], nodeCount: Int, reader: AccessorReader) throws -> [GLBSkeletons.Skin] {
        try rawSkins.enumerated().map { skinIdx, item in
            guard let skinObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF skin[\(skinIdx)] must be an object.")
            }
            let name = skinObj["name"] as? String ?? ""
            guard let rawJoints = skinObj["joints"] as? [Any], !rawJoints.isEmpty else {
                throw ExchangeError.invalidInput("glTF skin[\(skinIdx)] missing non-empty 'joints' array.")
            }
            let joints = try rawJoints.map { item in
                guard let nodeIdx = intValue(item), nodeIdx >= 0 && nodeIdx < nodeCount else {
                    throw ExchangeError.invalidInput("glTF skin[\(skinIdx)] references out-of-bounds joint node index.")
                }
                return nodeIdx
            }
            guard joints.count <= 65536, Set(joints).count == joints.count else {
                throw ExchangeError.invalidInput("Skin '\(name)' has duplicate joints or exceeds 65536 joints.")
            }
            guard let accessor = intValue(skinObj["inverseBindMatrices"]) else {
                return .init(name: name, joints: joints, binds: Array(repeating: matrix_identity_double4x4, count: joints.count))
            }
            let binds = try reader.readMat4(accessorIndex: accessor)
            guard binds.count == joints.count else {
                throw ExchangeError.invalidInput("glTF skin[\(skinIdx)].inverseBindMatrices count (\(binds.count)) does not match joints count (\(joints.count)).")
            }
            return .init(name: name, joints: joints, binds: binds)
        }
    }

    /// Nodes that an animation takes away from their rest. Many programs write tracks for everything, moving or not.
    private static func movingNodes(root: [String: Any], parsedNodes: [ParsedNode], reader: AccessorReader) throws -> Set<Int> {
        var result = Set<Int>()
        for case let animation as [String: Any] in root["animations"] as? [Any] ?? [] {
            let samplers = animation["samplers"] as? [Any] ?? []
            for case let channel as [String: Any] in animation["channels"] as? [Any] ?? [] {
                try Task.checkCancellation()
                guard let target = channel["target"] as? [String: Any], let path = target["path"] as? String, let node = intValue(target["node"]),
                      parsedNodes.indices.contains(node), !result.contains(node), let index = intValue(channel["sampler"]), samplers.indices.contains(index),
                      let sampler = samplers[index] as? [String: Any], let output = intValue(sampler["output"]) else { continue }
                let rest = parsedNodes[node].transform, step = sampler["interpolation"] as? String == "CUBICSPLINE" ? 3 : 1
                func leaves<T>(_ values: [T], _ gap: (T) -> Double) -> Bool { stride(from: step / 2, to: values.count, by: step).contains { gap(values[$0]) > 1e-5 } }
                let moves = switch path {
                case "translation": leaves(try reader.readVec3(accessorIndex: output)) { simd_distance($0, rest.translation) / max(1, simd_length(rest.translation)) }
                case "scale": leaves(try reader.readVec3(accessorIndex: output)) { simd_distance($0, rest.scale) / max(1e-6, simd_length(rest.scale)) }
                case "rotation": leaves(try reader.readVec4(accessorIndex: output)) { min(simd_distance($0, rest.rotation.xyzw), simd_distance($0, -rest.rotation.xyzw)) }
                default: false
                }
                if moves { result.insert(node) }
            }
        }
        return result
    }

    /// Nodes that stand in for another mesh in physics or at a distance. Nothing counts when no other mesh would remain.
    private static func findStandIns(_ rawNodes: [Any], _ nodes: [ParsedNode]) -> Set<Int> {
        let names = Set(nodes.map(\.name))
        let found = Set(nodes.indices.filter { index in
            let node = nodes[index]
            guard node.cameraIndex == nil, node.lightIndex == nil, GameAssetNaming.standsIn(node.name, among: names) else { return false }
            // The physics records of glTF need no mesh on the node.
            let extensions = (rawNodes[index] as? [String: Any])?["extensions"] as? [String: Any]
            return node.meshIndex != nil || extensions?[OMIPhysics.bodyExtension] != nil
        })
        return nodes.indices.contains { nodes[$0].meshIndex != nil && !found.contains($0) } ? found : []
    }

    /// The meshes that only the physics shapes of these nodes name. In plain glTF the node itself has no mesh.
    private static func collisionMeshes(of nodes: Set<Int>, _ rawNodes: [Any], _ root: [String: Any]) -> Set<Int> {
        let physics = (root["extensions"] as? [String: Any])?[OMIPhysics.shapeExtension] as? [String: Any]
        guard let shapes = physics?["shapes"] as? [Any] else { return [] }
        return Set(nodes.flatMap { node -> [Int] in
            let extensions = (rawNodes[node] as? [String: Any])?["extensions"] as? [String: Any]
            guard let body = extensions?[OMIPhysics.bodyExtension] as? [String: Any],
                  let index = intValue((body["collider"] as? [String: Any])?["shape"]), shapes.indices.contains(index),
                  let shape = shapes[index] as? [String: Any] else { return [] }
            return ["convex", "trimesh"].compactMap { intValue((shape[$0] as? [String: Any])?["mesh"]) }
        })
    }

    private static func resolveSceneRoots(root: [String: Any], parsedNodes: [ParsedNode]) throws -> [Int] {
        if let rawScenes = root["scenes"] as? [Any], !rawScenes.isEmpty {
            let sceneIdx = intValue(root["scene"]) ?? 0
            guard sceneIdx >= 0 && sceneIdx < rawScenes.count,
                  let sceneObj = rawScenes[sceneIdx] as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF default scene index \(sceneIdx) is out of bounds.")
            }
            guard let rawRootNodes = sceneObj["nodes"] as? [Any] else { return [] }
            var roots: [Int] = []
            for item in rawRootNodes {
                guard let idx = intValue(item), idx >= 0, idx < parsedNodes.count else {
                    throw ExchangeError.invalidInput("glTF scene[\(sceneIdx)] references out-of-bounds root node.")
                }
                roots.append(idx)
            }
            return roots
        }

        // Fallback if no scenes array: nodes that are not referenced as children
        var childSet = Set<Int>()
        for n in parsedNodes {
            for c in n.children { childSet.insert(c) }
        }
        return (0..<parsedNodes.count).filter { !childSet.contains($0) }
    }

    private static func validateNodeHierarchy(parsedNodes: [ParsedNode], rootIndices: [Int]) throws {
        // Ensure each node has at most one parent and graph is acyclic with depth <= 256
        var parentOf: [Int: Int] = [:]
        for (idx, node) in parsedNodes.enumerated() {
            for child in node.children {
                if child == idx {
                    throw ExchangeError.invalidInput("glTF node[\(idx)] references itself as a child.")
                }
                if parentOf[child] != nil {
                    throw ExchangeError.invalidInput("glTF node[\(child)] has multiple parents (not a tree).")
                }
                parentOf[child] = idx
            }
        }

        var visited = Set<Int>()
        func dfs(_ nodeIdx: Int, depth: Int, activePath: inout Set<Int>) throws {
            guard depth <= ExchangeLimits.maxHierarchyDepth else {
                throw ExchangeError.invalidInput("glTF node hierarchy depth exceeds limit (\(ExchangeLimits.maxHierarchyDepth)).")
            }
            guard activePath.insert(nodeIdx).inserted else {
                throw ExchangeError.invalidInput("Cycle detected in glTF node hierarchy at node[\(nodeIdx)].")
            }
            guard visited.insert(nodeIdx).inserted else {
                throw ExchangeError.invalidInput("Node[\(nodeIdx)] visited more than once in scene graph.")
            }
            for c in parsedNodes[nodeIdx].children {
                try dfs(c, depth: depth + 1, activePath: &activePath)
            }
            activePath.remove(nodeIdx)
        }

        var active = Set<Int>()
        for r in rootIndices {
            try dfs(r, depth: 1, activePath: &active)
        }
    }

    // MARK: - Animations Import (IO-01 / ANIM-01)

    private static func parseAnimations(
        root: [String: Any],
        reader: AccessorReader,
        nodeIndexToObjectID: [Int: ObjectID],
        meshObjectIDs: [Int: ObjectID],
        bones: [Int: [GLBSkeletons.Bone]],
        objectShapeKeyIDs: [ObjectID: [ShapeKeyID]],
        options: GLBImportOptions,
        isPartialPreview: inout Bool,
        warnings: inout [DiagnosticItem]
    ) throws -> ([ClipID: AnimationClip], ClipID?) {
        guard let rawAnims = root["animations"] as? [Any], !rawAnims.isEmpty else {
            return ([:], nil)
        }

        var clipsByID: [ClipID: AnimationClip] = [:]
        var firstClipID: ClipID? = nil
        var clipNameAllocator = UniqueNameAllocator()
        let sizes = Dictionary(bones.values.joined().map { ($0.joint, $0.size) }, uniquingKeysWith: { a, _ in a })
        var crossing = Set<String>(), limited = Set<String>()
        // One rate for the whole file if possible, so that all moves sit on one timeline.
        let clipTimes = try options.defaultFPS == nil ? rawAnims.map { try GLBFrameRate.times($0, reader.readScalars) } : []
        let common = options.defaultFPS ?? GLBFrameRate.find(clipTimes.flatMap { $0 }, project: options.projectFPS)

        func deduplicateKeyframes(_ keyframes: [Keyframe]) -> [Keyframe] {
            var dedupedKeys: [Keyframe] = []
            dedupedKeys.reserveCapacity(keyframes.count)
            for key in keyframes {
                if let last = dedupedKeys.last, last.tick == key.tick {
                    dedupedKeys[dedupedKeys.count - 1] = key
                } else {
                    dedupedKeys.append(key)
                }
            }
            return dedupedKeys
        }

        for (animIdx, animItem) in rawAnims.enumerated() {
            try Task.checkCancellation()
            guard let animObj = animItem as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF animation[\(animIdx)] must be an object.")
            }
            let rawName = (animObj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Animation_\(animIdx)"
            let clipName = clipNameAllocator.allocate(rawName, fallback: "Animation")

            guard let rawChannels = animObj["channels"] as? [Any],
                  let rawSamplers = animObj["samplers"] as? [Any] else {
                throw ExchangeError.invalidInput("glTF animation '\(clipName)' missing channels or samplers.")
            }

            let fps = options.defaultFPS ?? GLBFrameRate.noted(animObj) ?? common
                ?? GLBFrameRate.find(clipTimes[animIdx], project: options.projectFPS) ?? options.projectFPS ?? 24
            var tracks: [AnimationTrack] = []
            var maxSampleSeconds: Double = 0.0

            for (chIdx, chItem) in rawChannels.enumerated() {
                guard let chObj = chItem as? [String: Any],
                      let samplerIdx = intValue(chObj["sampler"]),
                      samplerIdx >= 0 && samplerIdx < rawSamplers.count,
                      let samplerObj = rawSamplers[samplerIdx] as? [String: Any],
                      let targetObj = chObj["target"] as? [String: Any],
                      let path = targetObj["path"] as? String else {
                    throw ExchangeError.invalidInput("glTF animation '\(clipName)' channel[\(chIdx)] is malformed.")
                }

                // Per glTF spec: when target.node is omitted, the channel should be ignored
                guard let nodeIdx = intValue(targetObj["node"]) else { continue }
                let targetOID = path == "weights" ? meshObjectIDs[nodeIdx] : nodeIndexToObjectID[nodeIdx]
                let targetJoints = options.allowSkinsAndMorphs ? (bones[nodeIdx] ?? []) : []
                guard targetOID != nil || !targetJoints.isEmpty else { continue }

                if path == "weights" && !options.allowSkinsAndMorphs {
                    let msg = "Morph target weight animation in '\(clipName)' is not supported when allowSkinsAndMorphs is false."
                    if options.allowPartialPreview {
                        isPartialPreview = true
                        warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_MORPH_ANIMATION", severity: .warning, message: msg))
                        continue
                    } else {
                        throw ExchangeError.unsupportedFeature(msg)
                    }
                }

                let interpStr = (samplerObj["interpolation"] as? String) ?? "LINEAR"
                let interpolation: InterpolationMode
                switch interpStr {
                case "STEP": interpolation = .step
                case "LINEAR": interpolation = .linear
                case "CUBICSPLINE": interpolation = .cubicHermite
                default:
                    throw ExchangeError.invalidInput("glTF animation '\(clipName)' sampler[\(samplerIdx)] has unknown interpolation '\(interpStr)'.")
                }

                guard let inputAccIdx = intValue(samplerObj["input"]),
                      let outputAccIdx = intValue(samplerObj["output"]) else {
                    throw ExchangeError.invalidInput("glTF animation '\(clipName)' sampler[\(samplerIdx)] missing input or output accessor.")
                }

                let times = try reader.readScalars(accessorIndex: inputAccIdx)
                guard !times.isEmpty else {
                    throw ExchangeError.invalidInput("glTF animation '\(clipName)' sampler[\(samplerIdx)] has empty input timestamps.")
                }
                for (ti, t) in times.enumerated() {
                    if t < -1e-6 {
                        throw ExchangeError.invalidInput("glTF animation '\(clipName)' has negative timestamp \(t) at index \(ti).")
                    }
                    if ti > 0 && t < times[ti - 1] {
                        throw ExchangeError.invalidInput("glTF animation '\(clipName)' has non-monotonic timestamps at index \(ti).")
                    }
                }

                let clampedTimes = times.map { max(0.0, $0) }
                if let lastT = clampedTimes.last, lastT > maxSampleSeconds {
                    maxSampleSeconds = lastT
                }

                switch path {
                case "weights":
                    guard let oid = targetOID,
                          let shapeKeyIDs = objectShapeKeyIDs[oid],
                          !shapeKeyIDs.isEmpty else {
                        continue
                    }
                    let targetCount = shapeKeyIDs.count
                    let scalars = try reader.readScalars(accessorIndex: outputAccIdx)
                    // Only the middle number of a curved key is a value. The others are slopes.
                    if scalars.indices.contains(where: { (interpolation != .cubicHermite || ($0 / targetCount) % 3 == 1) && !ShapeKey.limits.contains(scalars[$0]) }) { limited.insert(clipName) }
                    if interpolation == .cubicHermite {
                        let expectedCount = clampedTimes.count * 3 * targetCount
                        guard scalars.count == expectedCount else {
                            throw ExchangeError.invalidInput(
                                "CUBICSPLINE weights output count (\(scalars.count)) must equal 3 * targetCount * inputCount (\(expectedCount))."
                            )
                        }
                        for m in 0..<targetCount {
                            var keys: [Keyframe] = []
                            keys.reserveCapacity(clampedTimes.count)
                            for k in 0..<clampedTimes.count {
                                let base = k * 3 * targetCount
                                let inTan = scalars[base + m]
                                let val = scalars[base + targetCount + m]
                                let outTan = scalars[base + 2 * targetCount + m]
                                let tick = snapTimestampToTick(clampedTimes[k], fps: fps)
                                keys.append(Keyframe(
                                    tick: tick,
                                    value: .scalar(val),
                                    interpolation: .cubicHermite,
                                    inTangent: [inTan],
                                    outTangent: [outTan]
                                ))
                            }
                            tracks.append(AnimationTrack(
                                target: .shapeKeyWeight(oid, shapeKeyIDs[m]),
                                keyframes: deduplicateKeyframes(keys)
                            ))
                        }
                    } else {
                        let expectedCount = clampedTimes.count * targetCount
                        guard scalars.count == expectedCount else {
                            throw ExchangeError.invalidInput(
                                "Morph weights output count (\(scalars.count)) must equal targetCount * inputCount (\(expectedCount))."
                            )
                        }
                        for m in 0..<targetCount {
                            var keys: [Keyframe] = []
                            keys.reserveCapacity(clampedTimes.count)
                            for k in 0..<clampedTimes.count {
                                let val = scalars[k * targetCount + m]
                                let tick = snapTimestampToTick(clampedTimes[k], fps: fps)
                                keys.append(Keyframe(
                                    tick: tick,
                                    value: .scalar(val),
                                    interpolation: interpolation
                                ))
                            }
                            tracks.append(AnimationTrack(
                                target: .shapeKeyWeight(oid, shapeKeyIDs[m]),
                                keyframes: deduplicateKeyframes(keys)
                            ))
                        }
                    }

                case "translation", "scale":
                    var keyframes: [Keyframe] = []
                    let vecs = try reader.readVec3(accessorIndex: outputAccIdx)

                    if interpolation == .cubicHermite {
                        guard vecs.count == clampedTimes.count * 3 else {
                            throw ExchangeError.invalidInput(
                                "CUBICSPLINE \(path) output count (\(vecs.count)) must equal 3 * input count (\(clampedTimes.count * 3))."
                            )
                        }
                        for k in 0..<clampedTimes.count {
                            let inTan = vecs[k * 3]
                            let val = vecs[k * 3 + 1]
                            let outTan = vecs[k * 3 + 2]
                            let tick = snapTimestampToTick(clampedTimes[k], fps: fps)
                            keyframes.append(Keyframe(
                                tick: tick,
                                value: .vec3(val),
                                interpolation: .cubicHermite,
                                inTangent: [inTan.x, inTan.y, inTan.z],
                                outTangent: [outTan.x, outTan.y, outTan.z]
                            ))
                        }
                    } else {
                        guard vecs.count == clampedTimes.count else {
                            throw ExchangeError.invalidInput(
                                "\(path) output count (\(vecs.count)) does not match input count (\(clampedTimes.count))."
                            )
                        }
                        for k in 0..<clampedTimes.count {
                            let tick = snapTimestampToTick(clampedTimes[k], fps: fps)
                            keyframes.append(Keyframe(
                                tick: tick,
                                value: .vec3(vecs[k]),
                                interpolation: interpolation
                            ))
                        }
                    }

                    let dedupedKeys = deduplicateKeyframes(keyframes)

                    for bone in targetJoints {
                        let space = bone.space, isPlace = path == "translation"
                        // Slopes turn and grow with the values, but have no place of their own.
                        func slope(_ v: [Double]?) -> [Double]? {
                            guard let v, v.count == 3 else { return v }
                            let r = isPlace ? space.direction([v[0], v[1], v[2]]) : space.scale([v[0], v[1], v[2]])
                            return [r.x, r.y, r.z]
                        }
                        let keys = dedupedKeys.map { key in
                            guard case .vec3(let v) = key.value else { return key }
                            var key = key
                            // A bone cannot shrink to nothing, only almost.
                            key.value = .vec3(isPlace ? space.place(v) : FBXImporter.usable(space.scale(v)))
                            key.inTangent = slope(key.inTangent)
                            key.outTangent = slope(key.outTangent)
                            return key
                        }
                        let track = AnimationTrack(target: isPlace ? .jointTranslation(bone.skeleton, bone.joint) : .jointScale(bone.skeleton, bone.joint), keyframes: keys)
                        if !isPlace {
                            let rest = sizes[bone.joint] ?? .one
                            // Most programs write a size for every bone, whether it changes or not.
                            guard keys.contains(where: { key in
                                guard case .vec3(let v) = key.value else { return false }
                                return simd_distance(v, rest) > 1e-5 * simd_length(rest) || ((key.inTangent ?? []) + (key.outTangent ?? [])).contains { abs($0) > 1e-6 }
                            }) else { continue }
                            guard AnimationEvaluator.validateScaleTrack(track).isEmpty else { crossing.insert(bone.name); continue }
                        }
                        tracks.append(track)
                    }

                    if let oid = targetOID {
                        let target: TrackTarget = (path == "translation") ? .objectTranslation(oid) : .objectScale(oid)
                        let track = AnimationTrack(target: target, keyframes: dedupedKeys)
                        if case .objectScale = target {
                            let scaleIssues = AnimationEvaluator.validateScaleTrack(track)
                            if !scaleIssues.isEmpty {
                                if options.allowPartialPreview {
                                    isPartialPreview = true
                                    warnings.append(contentsOf: scaleIssues)
                                    continue
                                } else {
                                    throw ExchangeError.invalidInput(scaleIssues.first?.message ?? "Scale animation crosses zero.")
                                }
                            }
                        }
                        tracks.append(track)
                    }

                case "rotation":
                    var keyframes: [Keyframe] = []
                    let vecs = try reader.readVec4(accessorIndex: outputAccIdx)
                    guard vecs.count == clampedTimes.count * (interpolation == .cubicHermite ? 3 : 1) else {
                        throw ExchangeError.invalidInput(
                            "Rotation output count (\(vecs.count)) does not match input count (\(clampedTimes.count))."
                        )
                    }
                    // Turns have no curves here, so a curved one becomes a key for every frame.
                    let turns = interpolation == .cubicHermite ? try GLBCubicTurns.sampled(clampedTimes, vecs, fps: fps, clip: clipName) : Array(zip(clampedTimes, vecs))
                    var prevQ: Quatd? = nil
                    keyframes.reserveCapacity(turns.count)
                    for (k, (time, v)) in turns.enumerated() {
                        guard var q = Quatd(x: v.x, y: v.y, z: v.z, w: v.w).normalized() else {
                            throw ExchangeError.invalidInput("Zero-length quaternion in rotation animation '\(clipName)' at key \(k).")
                        }
                        if let pq = prevQ {
                            q = q.ensuredSignContinuity(relativeTo: pq)
                        }
                        prevQ = q
                        keyframes.append(Keyframe(
                            tick: snapTimestampToTick(time, fps: fps),
                            value: .quat(q),
                            interpolation: interpolation == .step ? .step : .linear
                        ))
                    }

                    let dedupedKeys = deduplicateKeyframes(keyframes)
                    for bone in targetJoints {
                        tracks.append(AnimationTrack(
                            target: .jointRotation(bone.skeleton, bone.joint),
                            keyframes: dedupedKeys.map { key in
                                guard case .quat(let q) = key.value else { return key }
                                var key = key
                                key.value = .quat(bone.space.rotation(q))
                                return key
                            }
                        ))
                    }
                    if let oid = targetOID {
                        tracks.append(AnimationTrack(
                            target: .objectRotation(oid),
                            keyframes: dedupedKeys
                        ))
                    }

                default:
                    throw ExchangeError.unsupportedFeature("Unsupported glTF animation target path '\(path)'.")
                }
            }

            if tracks.isEmpty { continue }

            // Compute playback endFrame and optional terminalKeyFrame per ANIM-01:
            // When source end lands on a frame boundary and spans >= 1 frame,
            // retain end sample as terminalKeyFrame and set endFrame = lastFrame - 1.
            let exactFrame = maxSampleSeconds * Double(fps)
            let nearestFrame = Int(exactFrame.rounded(.toNearestOrEven))
            let boundarySeconds = Double(nearestFrame) / Double(fps)
            let landsOnFrameBoundary = abs(maxSampleSeconds - boundarySeconds) <= 1e-4

            let endFrame: Int
            let terminalKeyFrame: Int?
            if landsOnFrameBoundary && nearestFrame >= 1,
               GLBFrameRate.includesLastFrame(animObj, fps: fps, last: nearestFrame) {
                endFrame = nearestFrame
                terminalKeyFrame = nil
            } else if landsOnFrameBoundary && nearestFrame >= 1 {
                endFrame = nearestFrame - 1
                terminalKeyFrame = nearestFrame
            } else {
                endFrame = max(0, Int(ceil(exactFrame - 1e-6)))
                terminalKeyFrame = nil
            }

            let clip = AnimationClip(
                id: ClipID(),
                name: clipName,
                fps: fps,
                startFrame: 0,
                endFrame: endFrame,
                terminalKeyFrame: terminalKeyFrame,
                tracks: tracks
            )
            clipsByID[clip.id] = clip
            if firstClipID == nil { firstClipID = clip.id }
        }

        if !crossing.isEmpty {
            warnings.append(DiagnosticItem(code: "GLB_JOINT_SCALE_OMITTED", severity: .warning,
                                           message: "Bones cannot turn inside out. The changing size of \(FBXImporter.list(crossing)) was left out."))
        }
        if !limited.isEmpty {
            warnings.append(DiagnosticItem(code: "GLB_SHAPE_KEY_LIMITED", severity: .warning,
                                           message: "Shape keys work from -1000 to 1000 percent. Values beyond that in \(FBXImporter.list(limited)) were limited."))
        }
        return (clipsByID, firstClipID)
    }

    /// Snaps timestamps that land within Float32 precision of an exact frame boundary onto the exact rational frame tick.
    private static func snapTimestampToTick(_ seconds: Double, fps: Int) -> Int64 {
        let exactFrame = seconds * Double(fps)
        let nearestFrame = Int(exactFrame.rounded(.toNearestOrEven))
        let boundarySec = Double(nearestFrame) / Double(fps)
        if abs(seconds - boundarySec) <= 1e-6 {
            return TimeClock.frameToTicks(frame: nearestFrame, fps: fps)
        }
        return TimeClock.secondsToTicks(seconds)
    }

    // MARK: - Low-Level Parsing Helpers

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    static func intValue(_ any: Any?) -> Int? {
        guard let num = any as? NSNumber else { return nil }
        // Reject booleans masquerading as NSNumber
        if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
        let d = num.doubleValue
        guard d.isFinite, d.rounded(.towardZero) == d,
              d >= Double(Int.min), d < Double(Int.max) else { return nil }
        return Int(d)
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        guard let num = any as? NSNumber else { return nil }
        if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
        let d = num.doubleValue
        return d.isFinite ? d : nil
    }

    private static func doubleArray(_ any: Any?, count: Int) -> [Double]? {
        guard let arr = any as? [Any], arr.count == count else { return nil }
        var out: [Double] = []
        out.reserveCapacity(count)
        for item in arr {
            guard let d = doubleValue(item) else { return nil }
            out.append(d)
        }
        return out
    }

    private static func decodeWrap(_ gltfWrap: Int) -> SamplerWrap {
        switch gltfWrap {
        case 33071: return .clampToEdge
        case 33648: return .mirroredRepeat
        default: return .repeat
        }
    }

    private static func decodeFilter(_ gltfFilter: Int) -> SamplerFilter {
        switch gltfFilter {
        case 9728, 9984, 9986: return .nearest
        default: return .linear
        }
    }
}
