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
        "KHR_materials_ior",
        "KHR_materials_transmission"
    ]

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
        // 1. Strict binary container validation BEFORE allocation
        let (jsonChunk, binChunk) = try parseGLBContainer(data: data)

        // 2. Strict UTF-8 & duplicate JSON key validation
        try StrictJSONValidator.validate(jsonChunk)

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

        // 4. Reject unknown required extensions
        if let reqExts = root["extensionsRequired"] as? [Any] {
            var unknownReq: [String] = []
            for item in reqExts {
                guard let extName = item as? String else {
                    throw ExchangeError.invalidInput("Invalid non-string entry in 'extensionsRequired'.")
                }
                if !supportedExtensions.contains(extName) {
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
                if let extName = item as? String, !supportedExtensions.contains(extName) {
                    warnings.append(DiagnosticItem(
                        code: "GLB_UNSUPPORTED_EXTENSION_USED",
                        severity: .warning,
                        message: "glTF declares unsupported optional extension '\(extName)'; its properties will be ignored.",
                        targetEntity: extName
                    ))
                }
            }
        }

        // 5. Check top-level skins (unsupported in 1.0)
        if let skins = root["skins"] as? [Any], !skins.isEmpty {
            let msg = "glTF skins (skeletal rigging) are not supported in MacPoly 1.0."
            if options.allowPartialPreview {
                isPartialPreview = true
                warnings.append(DiagnosticItem(
                    code: "GLB_UNSUPPORTED_SKINS",
                    severity: .warning,
                    message: "\(msg) Skinning omitted in partial preview.",
                    suggestedAction: "Bake deformed meshes before importing."
                ))
            } else {
                throw ExchangeError.unsupportedFeature(msg)
            }
        }

        // 6. Validate buffers & forbid external URIs
        let parsedBuffers = try parseBuffers(root: root, binChunk: binChunk)

        // 7. Validate bufferViews (strict bounds & stride checks)
        let parsedBufferViews = try parseBufferViews(root: root, buffers: parsedBuffers)

        // 8. Validate accessors (reject sparse, validate strides, alignment, and overflow-safe bounds)
        let parsedAccessors = try parseAccessors(root: root, bufferViews: parsedBufferViews)

        let reader = AccessorReader(
            binData: binChunk ?? Data(),
            bufferViews: parsedBufferViews,
            accessors: parsedAccessors
        )

        // 9. Parse & validate embedded images (reject external URIs, check PNG/JPEG headers & <= 8192px & <= 1 GiB)
        let (imageIDsByIndex, imagesByID) = try parseImages(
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
        let (materialIDsByIndex, materialsByID) = try parseMaterials(
            root: root,
            textures: textures,
            imageIDsByIndex: imageIDsByIndex,
            samplers: samplers,
            warnings: &warnings
        )

        // 12. Parse cameras
        let parsedCameras = try parseCameras(root: root)

        // 13. Parse meshes & primitives
        let rawMeshes = root["meshes"] as? [Any] ?? []
        var importedMeshes: [Int: ImportedMeshInfo] = [:]
        var meshesByID: [MeshID: MeshHandle] = [:]
        var meshNamesByID: [MeshID: String] = [:]

        for (meshIdx, item) in rawMeshes.enumerated() {
            guard let meshObj = item as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF mesh[\(meshIdx)] must be an object.")
            }

            // Reject morph target weights on mesh
            if let weights = meshObj["weights"] as? [Any], !weights.isEmpty {
                let msg = "glTF morph targets (mesh.weights on mesh[\(meshIdx)]) are not supported in MacPoly 1.0."
                if options.allowPartialPreview {
                    isPartialPreview = true
                    warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_MORPH_TARGETS", severity: .warning, message: msg))
                } else {
                    throw ExchangeError.unsupportedFeature(msg)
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
                reader: reader,
                materialIDsByIndex: materialIDsByIndex,
                allowPartialPreview: options.allowPartialPreview,
                isPartialPreview: &isPartialPreview,
                warnings: &warnings,
                errors: &errors
            )
            if let built {
                importedMeshes[meshIdx] = built
                meshesByID[built.meshID] = built.handle
                meshNamesByID[built.meshID] = meshName
            }
        }

        // 14. Parse scene graph nodes (validate DAG, hierarchy depth <= 256, decomposable matrices, reject shear)
        let rawNodes = root["nodes"] as? [Any] ?? []
        guard rawNodes.count <= ExchangeLimits.maxObjectCount else {
            throw ExchangeError.invalidInput("glTF node count (\(rawNodes.count)) exceeds maximum (\(ExchangeLimits.maxObjectCount)).")
        }

        let parsedNodes = try parseNodes(
            rawNodes: rawNodes,
            meshCount: rawMeshes.count,
            cameraCount: parsedCameras.count,
            allowPartialPreview: options.allowPartialPreview,
            isPartialPreview: &isPartialPreview,
            warnings: &warnings
        )

        // Determine root node indices from active scene (or roots with no parent if scenes omitted)
        let rootNodeIndices = try resolveSceneRoots(root: root, parsedNodes: parsedNodes)
        try validateNodeHierarchy(parsedNodes: parsedNodes, rootIndices: rootNodeIndices)

        // 15. Construct isolated DocumentSnapshot hierarchy
        let rootCollectionID = CollectionID()
        var objects: [ObjectID: SceneObject] = [:]
        var objectOrder: [ObjectID] = []
        var nodeIndexToObjectID: [Int: ObjectID] = [:]
        var firstCameraObjectID: ObjectID? = nil
        var nodeNameAllocator = UniqueNameAllocator()

        func emitNode(nodeIdx: Int, parentObjID: ObjectID?, siblingOrder: Int) {
            let pNode = parsedNodes[nodeIdx]
            let oid = ObjectID()
            nodeIndexToObjectID[nodeIdx] = oid

            let uniqueName = nodeNameAllocator.allocate(pNode.name, fallback: "Node_\(nodeIdx)")
            let hasMesh = pNode.meshIndex.flatMap { importedMeshes[$0] } != nil
            let hasCam = pNode.cameraIndex != nil

            let primaryKind: ObjectKind
            if let mIdx = pNode.meshIndex, let mInfo = importedMeshes[mIdx] {
                primaryKind = .mesh(MeshObjectData(
                    meshID: mInfo.meshID,
                    materialSlots: mInfo.materialSlots,
                    modifiers: []
                ))
            } else if let cIdx = pNode.cameraIndex {
                primaryKind = .camera(parsedCameras[cIdx])
                if firstCameraObjectID == nil { firstCameraObjectID = oid }
            } else {
                primaryKind = .empty
            }

            let obj = SceneObject(
                id: oid,
                name: uniqueName,
                collectionID: rootCollectionID,
                parentID: parentObjID,
                childOrder: siblingOrder,
                transform: pNode.transform,
                kind: primaryKind
            )
            objects[oid] = obj
            objectOrder.append(oid)

            // If node carries both mesh and camera, attach camera as an identity child
            var nextChildOrder = 0
            if hasMesh && hasCam, let cIdx = pNode.cameraIndex {
                let camOID = ObjectID()
                let camName = nodeNameAllocator.allocate("\(uniqueName)_Camera", fallback: "Camera")
                let camObj = SceneObject(
                    id: camOID,
                    name: camName,
                    collectionID: rootCollectionID,
                    parentID: oid,
                    childOrder: nextChildOrder,
                    transform: .identity,
                    kind: .camera(parsedCameras[cIdx])
                )
                nextChildOrder += 1
                objects[camOID] = camObj
                objectOrder.append(camOID)
                if firstCameraObjectID == nil { firstCameraObjectID = camOID }
            }

            for childIdx in pNode.children {
                emitNode(nodeIdx: childIdx, parentObjID: oid, siblingOrder: nextChildOrder)
                nextChildOrder += 1
            }
        }

        for (i, rootIdx) in rootNodeIndices.enumerated() {
            emitNode(nodeIdx: rootIdx, parentObjID: nil, siblingOrder: i)
        }

        // 16. Parse animations (STEP, LINEAR, CUBICSPLINE vector -> cubicHermite; reject CUBICSPLINE rotation)
        let (clipsByID, firstClipID) = try parseAnimations(
            root: root,
            reader: reader,
            nodeIndexToObjectID: nodeIndexToObjectID,
            options: options,
            isPartialPreview: &isPartialPreview,
            warnings: &warnings
        )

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
            meshes: meshesByID,
            meshNames: meshNamesByID,
            materials: materialsByID,
            images: imagesByID,
            clips: clipsByID,
            environment: EnvironmentSettings(),
            renderSettings: renderSettings,
            isReadOnly: isPartialPreview,
            repairIssues: isPartialPreview ? warnings : []
        )

        var worldBounds = BoundingBox3d.empty
        for oid in objectOrder {
            guard let obj = objects[oid], case .mesh(let md) = obj.kind,
                  let handle = meshesByID[md.meshID] else { continue }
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

        return ExchangeImportResult(
            snapshot: snapshot,
            bounds: worldBounds,
            report: report,
            isPartialPreview: isPartialPreview
        )
    }

    // MARK: - GLB Binary Container Parser

    private static func parseGLBContainer(data: Data) throws -> (json: Data, bin: Data?) {
        guard data.count >= 20 else {
            throw ExchangeError.invalidInput("GLB file too small (\(data.count) bytes; minimum 20 bytes).")
        }
        guard data.count % 4 == 0 else {
            throw ExchangeError.invalidInput("GLB total byte length (\(data.count)) is not 4-byte aligned.")
        }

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

    private static func parseMaterials(
        root: [String: Any],
        textures: [ParsedTexture],
        imageIDsByIndex: [ImageID],
        samplers: [ParsedSampler],
        warnings: inout [DiagnosticItem]
    ) throws -> ([MaterialID], [MaterialID: MaterialResource]) {
        guard let rawMaterials = root["materials"] as? [Any] else { return ([], [:]) }
        var idsByIndex: [MaterialID] = []
        var materialsByID: [MaterialID: MaterialResource] = [:]

        func resolveTextureBinding(_ dict: [String: Any]?, slotName: String, matName: String) throws -> TextureBinding? {
            guard let dict else { return nil }
            guard let texIdx = intValue(dict["index"]), texIdx >= 0, texIdx < textures.count else {
                throw ExchangeError.invalidInput("Material '\(matName)' \(slotName) references out-of-bounds texture index.")
            }
            if let texCoord = intValue(dict["texCoord"]), texCoord != 0 {
                warnings.append(DiagnosticItem(
                    code: "GLB_UNSUPPORTED_TEXCOORD",
                    severity: .warning,
                    message: "Material '\(matName)' \(slotName) uses TEXCOORD_\(texCoord); MacPoly 1.0 supports one UV set (TEXCOORD_0).",
                    targetEntity: matName
                ))
            }
            if let exts = dict["extensions"] as? [String: Any], exts["KHR_texture_transform"] != nil {
                warnings.append(DiagnosticItem(
                    code: "GLB_UNSUPPORTED_TEX_TRANSFORM",
                    severity: .warning,
                    message: "Material '\(matName)' \(slotName) uses KHR_texture_transform which is not applied in 1.0.",
                    targetEntity: matName
                ))
            }
            let tex = textures[texIdx]
            let imgID = imageIDsByIndex[tex.sourceIndex]
            let samp = tex.samplerIndex.map { samplers[$0] } ?? ParsedSampler(wrapS: .repeat, wrapT: .repeat, minFilter: .linear, magFilter: .linear)
            return TextureBinding(
                imageID: imgID,
                wrapS: samp.wrapS,
                wrapT: samp.wrapT,
                minFilter: samp.minFilter,
                magFilter: samp.magFilter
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
                warnings.append(DiagnosticItem(
                    code: "GLB_UNSUPPORTED_ALPHA_BLEND",
                    severity: .warning,
                    message: "Material '\(matName)' uses alphaMode BLEND; mapped to MASK (cutoff 0.5) in MacPoly 1.0.",
                    targetEntity: matName
                ))
                alphaMode = .mask(cutoff: 0.5)
            default:
                throw ExchangeError.invalidInput("Material '\(matName)' has invalid alphaMode '\(alphaModeStr)'.")
            }

            var clearcoatFactor = 0.0
            var clearcoatRoughness = 0.0
            var transmissionFactor = 0.0
            var ior = 1.5

            if let matExts = mObj["extensions"] as? [String: Any] {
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
            }

            let mat = MaterialResource(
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
            idsByIndex.append(mat.id)
            materialsByID[mat.id] = mat
        }

        return (idsByIndex, materialsByID)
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
                let focalLengthMM = (CameraMath.horizontalSensorMM / aspect) / (2.0 * tan(yfov * 0.5))
                out.append(CameraData(
                    projection: .perspective(focalLengthMM: focalLengthMM),
                    nearClip: znear,
                    farClip: zfar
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
                    farClip: zfar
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
    }

    private static func buildMeshFromPrimitives(
        meshIndex: Int,
        meshName: String,
        primitives: [Any],
        reader: AccessorReader,
        materialIDsByIndex: [MaterialID],
        allowPartialPreview: Bool,
        isPartialPreview: inout Bool,
        warnings: inout [DiagnosticItem],
        errors: inout [DiagnosticItem]
    ) throws -> ImportedMeshInfo? {
        var combinedPositions: [SIMD3<Double>] = []
        var faceCornerCounts: [UInt32] = []
        var faceVertexIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var cornerNormals: [SIMD3<Float>] = []
        var faceMaterialSlots: [UInt32] = []
        var slotMaterials: [MaterialID?] = []
        var slotIndexByMatID: [MaterialID?: UInt32] = [:]

        var hasAnyUVs = false
        var hasAnyNormals = false
        var totalTriangles = 0

        for (primIdx, primItem) in primitives.enumerated() {
            guard let prim = primItem as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF mesh[\(meshIndex)].primitives[\(primIdx)] must be an object.")
            }

            // Reject compressed geometry
            if let exts = prim["extensions"] as? [String: Any] {
                if exts["KHR_draco_mesh_compression"] != nil {
                    let msg = "Compressed primitive (KHR_draco_mesh_compression) in mesh '\(meshName)' is not supported."
                    if allowPartialPreview {
                        isPartialPreview = true
                        warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_DRACO", severity: .warning, message: msg))
                        continue
                    } else {
                        throw ExchangeError.unsupportedFeature(msg)
                    }
                }
            }

            // Reject morph targets
            if let targets = prim["targets"] as? [Any], !targets.isEmpty {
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

            // Reject skinning vertex attributes
            if attributes["JOINTS_0"] != nil || attributes["WEIGHTS_0"] != nil {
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

            let uvs: [SIMD2<Double>]?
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

        let meshID = MeshID()
        let buildResult = MeshHandle.buildFromRaw(
            id: meshID,
            positions: combinedPositions,
            faceCornerCounts: faceCornerCounts,
            faceVertexIndices: faceVertexIndices,
            cornerUVs: hasAnyUVs ? cornerUVs : nil,
            cornerNormals: hasAnyNormals ? cornerNormals : nil,
            faceMaterialSlots: faceMaterialSlots,
            allowReadOnlyFallback: allowPartialPreview
        )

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
            return ImportedMeshInfo(
                meshID: meshID,
                handle: built.mesh,
                materialSlots: slotMaterials.isEmpty ? [nil] : slotMaterials
            )

        case .failure(let err):
            if case .geometryFailure(_, let msg, let diags) = err {
                errors.append(contentsOf: diags)
                throw ExchangeError.invalidInput("Mesh '\(meshName)' failed geometry validation: \(msg)")
            }
            throw ExchangeError.invalidInput("Mesh '\(meshName)' failed geometry validation: \(err.localizedDescription)")
        }
    }

    // MARK: - Nodes & Hierarchy

    private struct ParsedNode {
        let name: String
        let transform: Transform
        let children: [Int]
        let meshIndex: Int?
        let cameraIndex: Int?
    }

    private static func parseNodes(
        rawNodes: [Any],
        meshCount: Int,
        cameraCount: Int,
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

            if nObj["skin"] != nil {
                let msg = "Node '\(name)' references a glTF skin, which is not supported in 1.0."
                if allowPartialPreview {
                    isPartialPreview = true
                    warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_SKINS", severity: .warning, message: msg))
                } else {
                    throw ExchangeError.unsupportedFeature(msg)
                }
            }
            if let weights = nObj["weights"] as? [Any], !weights.isEmpty {
                let msg = "Node '\(name)' defines morph target weights, which are not supported in 1.0."
                if allowPartialPreview {
                    isPartialPreview = true
                    warnings.append(DiagnosticItem(code: "GLB_UNSUPPORTED_MORPH_TARGETS", severity: .warning, message: msg))
                } else {
                    throw ExchangeError.unsupportedFeature(msg)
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
                cameraIndex: camIdx
            ))
        }
        return result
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
        options: GLBImportOptions,
        isPartialPreview: inout Bool,
        warnings: inout [DiagnosticItem]
    ) throws -> ([ClipID: AnimationClip], ClipID?) {
        guard let rawAnims = root["animations"] as? [Any], !rawAnims.isEmpty else {
            return ([:], nil)
        }

        let fps = options.defaultFPS
        var clipsByID: [ClipID: AnimationClip] = [:]
        var firstClipID: ClipID? = nil
        var clipNameAllocator = UniqueNameAllocator()

        for (animIdx, animItem) in rawAnims.enumerated() {
            guard let animObj = animItem as? [String: Any] else {
                throw ExchangeError.invalidInput("glTF animation[\(animIdx)] must be an object.")
            }
            let rawName = (animObj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Animation_\(animIdx)"
            let clipName = clipNameAllocator.allocate(rawName, fallback: "Animation")

            guard let rawChannels = animObj["channels"] as? [Any],
                  let rawSamplers = animObj["samplers"] as? [Any] else {
                throw ExchangeError.invalidInput("glTF animation '\(clipName)' missing channels or samplers.")
            }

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
                guard let oid = nodeIndexToObjectID[nodeIdx] else { continue }

                if path == "weights" {
                    let msg = "Morph target weight animation in '\(clipName)' is not supported in 1.0."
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

                // Explicitly reject CUBICSPLINE quaternion rotation tracks!
                if path == "rotation" && interpolation == .cubicHermite {
                    let msg = "CUBICSPLINE quaternion rotation track in animation '\(clipName)' (channel \(chIdx)) is not supported."
                    if options.allowPartialPreview {
                        isPartialPreview = true
                        warnings.append(DiagnosticItem(
                            code: "GLB_UNSUPPORTED_CUBIC_ROTATION",
                            severity: .warning,
                            message: msg,
                            suggestedAction: "Re-export the animation with LINEAR or STEP rotation sampling."
                        ))
                        continue
                    } else {
                        throw ExchangeError.unsupportedFeature(msg)
                    }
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

                let target: TrackTarget
                var keyframes: [Keyframe] = []

                switch path {
                case "translation", "scale":
                    target = (path == "translation") ? .objectTranslation(oid) : .objectScale(oid)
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

                case "rotation":
                    target = .objectRotation(oid)
                    let vecs = try reader.readVec4(accessorIndex: outputAccIdx)
                    guard vecs.count == clampedTimes.count else {
                        throw ExchangeError.invalidInput(
                            "Rotation output count (\(vecs.count)) does not match input count (\(clampedTimes.count))."
                        )
                    }
                    var prevQ: Quatd? = nil
                    for k in 0..<clampedTimes.count {
                        let v = vecs[k]
                        guard var q = Quatd(x: v.x, y: v.y, z: v.z, w: v.w).normalized() else {
                            throw ExchangeError.invalidInput("Zero-length quaternion in rotation animation '\(clipName)' at key \(k).")
                        }
                        if let pq = prevQ {
                            q = q.ensuredSignContinuity(relativeTo: pq)
                        }
                        prevQ = q
                        let tick = snapTimestampToTick(clampedTimes[k], fps: fps)
                        keyframes.append(Keyframe(
                            tick: tick,
                            value: .quat(q),
                            interpolation: interpolation
                        ))
                    }

                default:
                    throw ExchangeError.unsupportedFeature("Unsupported glTF animation target path '\(path)'.")
                }

                // Deduplicate colliding ticks (keep latest sample if Float32 rounding collided)
                var dedupedKeys: [Keyframe] = []
                dedupedKeys.reserveCapacity(keyframes.count)
                for key in keyframes {
                    if let last = dedupedKeys.last, last.tick == key.tick {
                        dedupedKeys[dedupedKeys.count - 1] = key
                    } else {
                        dedupedKeys.append(key)
                    }
                }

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

            if tracks.isEmpty { continue }

            // Compute playback endFrame and optional terminalKeyFrame per ANIM-01:
            // When source end lands on a frame boundary and spans >= 1 frame,
            // retain end sample as terminalKeyFrame and set endFrame = lastFrame - 1.
            let exactFrame = maxSampleSeconds * Double(fps)
            let nearestFrame = Int(exactFrame.rounded(.toNearestOrEven))
            let boundarySeconds = Double(nearestFrame) / Double(fps)
            let landsOnFrameBoundary = abs(maxSampleSeconds - boundarySeconds) <= 1e-5

            let endFrame: Int
            let terminalKeyFrame: Int?
            if landsOnFrameBoundary && nearestFrame >= 1 {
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

    private static func intValue(_ any: Any?) -> Int? {
        guard let num = any as? NSNumber else { return nil }
        // Reject booleans masquerading as NSNumber
        if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
        let d = num.doubleValue
        guard d.isFinite, d.rounded(.towardZero) == d,
              d >= Double(Int.min), d <= Double(Int.max) else { return nil }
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
