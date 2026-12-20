import Foundation
import ImageIO
import simd
import PolyCore

// MARK: - V2.0 Native Pure-Swift USD (.usda) & Apple Quick Look (.usdz) Importer

public struct USDImportResult: Sendable {
    public let snapshot: DocumentSnapshot
    public let importedObjectCount: Int
    public let importedMeshCount: Int
    public let importedMaterialCount: Int
    public let importedImageCount: Int
    public let warnings: [String]
}

public enum USDImporter {

    /// Imports either a `.usdz` uncompressed archive or a `.usda` ASCII USD stage into a `DocumentSnapshot`.
    public static func importUSD(data: Data, name: String = "Imported USD") throws -> USDImportResult {
        if data.count >= 4 && data[0] == 0x50 && data[1] == 0x4B && data[2] == 0x03 && data[3] == 0x04 {
            return try importUSDZ(data: data, name: name)
        }
        guard let text = String(data: data, encoding: .utf8), text.contains("#usda") else {
            throw ExchangeError.invalidInput(
                "Input is neither a valid .usdz ZIP archive nor a #usda 1.0 ASCII stage.",
                line: 1
            )
        }
        return try parseUSDA(text: text, embeddedFiles: [:], name: name)
    }

    public static func importUSDZ(data: Data, name: String = "Imported USDZ") throws -> USDImportResult {
        let files = try extractUncompressedZIP(data: data)
        guard let usdaEntry = files.first(where: { $0.key.lowercased().hasSuffix(".usda") }),
              files.keys.filter({ $0.lowercased().hasSuffix(".usda") }).count == 1,
              let usdaText = String(data: usdaEntry.value, encoding: .utf8) else {
            throw ExchangeError.unsupportedFeature(
                "USDZ archive does not contain an ASCII .usda root layer (binary Crate .usdc layers require conversion to .usda)."
            )
        }
        return try parseUSDA(text: usdaText, embeddedFiles: files, name: name)
    }

    // MARK: - Uncompressed ZIP Reader (USDZ Spec)

    private static func extractUncompressedZIP(data: Data) throws -> [String: Data] {
        var result: [String: Data] = [:]
        var offset = 0
        let total = data.count

        func readU16(_ pos: Int) -> UInt16 {
            UInt16(data[pos]) | (UInt16(data[pos + 1]) << 8)
        }
        func readU32(_ pos: Int) -> UInt32 {
            UInt32(data[pos])
                | (UInt32(data[pos + 1]) << 8)
                | (UInt32(data[pos + 2]) << 16)
                | (UInt32(data[pos + 3]) << 24)
        }

        while offset + 30 <= total {
            let sig = readU32(offset)
            if sig == 0x0201_4B50 || sig == 0x0605_4B50 {
                break // Reached Central Directory or EOCD
            }
            guard sig == 0x0403_4B50 else {
                throw ExchangeError.invalidInput("Invalid ZIP local header signature at offset \(offset).")
            }
            let compMethod = readU16(offset + 8)
            let compSize = Int(readU32(offset + 18))
            let nameLen = Int(readU16(offset + 26))
            let extraLen = Int(readU16(offset + 28))
            let nameStart = offset + 30
            let dataStart = nameStart + nameLen + extraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= total else {
                throw ExchangeError.invalidInput("Truncated ZIP entry at offset \(offset).")
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            let payload = data.subdata(in: dataStart..<dataEnd)
            guard let fileName = String(data: nameData, encoding: .utf8), !fileName.contains("\\"),
                  fileName.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                  result[fileName] == nil, result.count < 4096, compMethod == 0,
                  readU16(offset + 6) & 9 == 0, Int(readU32(offset + 22)) == compSize,
                  USDZArchiveWriter.computeCRC32(payload) == readU32(offset + 14) else {
                throw ExchangeError.invalidInput("Invalid, compressed or damaged USDZ entry.")
            }
            result[fileName] = payload
            offset = dataEnd
        }
        return result
    }

    // MARK: - USDA Scene Parser

    private final class ParsedPrim {
        let type: String
        let name: String
        let path: String
        var properties: [String: String] = [:]
        var children: [ParsedPrim] = []
        weak var parent: ParsedPrim?

        init(type: String, name: String, path: String, parent: ParsedPrim?) {
            self.type = type
            self.name = name
            self.path = path
            self.parent = parent
        }
    }

    static func parseUSDA(
        text: String,
        embeddedFiles: [String: Data],
        name: String
    ) throws -> USDImportResult {
        var warnings: [String] = []
        let lines = text.components(separatedBy: .newlines)

        // 1. Parse hierarchical `def <Type> "<Name>"` blocks
        let root = ParsedPrim(type: "Root", name: "", path: "", parent: nil)
        var stack: [ParsedPrim] = [root]
        var pendingPrim: ParsedPrim? = nil
        var inMetadataParens = 0
        var metersPerUnit: Double = 1.0
        var isZUp = false

        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            i += 1
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            // Header metadata
            if stack.count == 1 && pendingPrim == nil {
                if trimmed.hasPrefix("metersPerUnit") {
                    if let val = extractScalarAfterEquals(trimmed), val > 1e-6 {
                        metersPerUnit = val
                    }
                } else if trimmed.hasPrefix("upAxis") && trimmed.contains("\"Z\"") {
                    isZUp = true
                }
            }

            if trimmed.hasPrefix("def ") {
                guard stack.count < 128 else { throw ExchangeError.invalidInput("USD hierarchy is too deep.") }
                if let (pType, pName) = parseDefHeader(trimmed) {
                    let parent = stack.last!
                    let fullPath = parent.path.isEmpty ? "/\(pName)" : "\(parent.path)/\(pName)"
                    let prim = ParsedPrim(type: pType, name: pName, path: fullPath, parent: parent)
                    parent.children.append(prim)
                    if trimmed.contains("{") {
                        stack.append(prim)
                    } else {
                        pendingPrim = prim
                    }
                    if trimmed.contains("(") && !trimmed.contains(")") {
                        inMetadataParens += 1
                    }
                }
                continue
            }

            if inMetadataParens > 0 {
                if trimmed.contains("(") { inMetadataParens += 1 }
                if trimmed.contains(")") { inMetadataParens -= 1 }
                if trimmed.contains("{") && inMetadataParens <= 0, let p = pendingPrim {
                    stack.append(p)
                    pendingPrim = nil
                }
                continue
            }

            if trimmed == "{" {
                if let p = pendingPrim {
                    stack.append(p)
                    pendingPrim = nil
                }
                continue
            }
            if trimmed == "}" {
                if stack.count > 1 { stack.removeLast() }
                continue
            }

            // Capture key = value properties on current prim (including multi-line arrays)
            if let eqIdx = trimmed.firstIndex(of: "=") {
                let lhs = trimmed[..<eqIdx].trimmingCharacters(in: .whitespaces)
                var rhs = String(trimmed[trimmed.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)
                // Collect multi-line bracket/brace values if unclosed
                if rhs.hasPrefix("[") && !rhs.contains("]") {
                    while i < lines.count {
                        let nextLine = lines[i].trimmingCharacters(in: .whitespaces)
                        i += 1
                        rhs.append(" ")
                        rhs.append(nextLine)
                        if nextLine.contains("]") { break }
                    }
                }
                // Extract clean property key (last token on LHS)
                let lhsTokens = lhs.split(separator: " ")
                if let keyTok = lhsTokens.last {
                    let key = String(keyTok)
                    stack.last?.properties[key] = rhs
                }
            }
        }

        // 2. Build DocumentSnapshot
        var snapshot = DocumentSnapshot.makeEmpty(name: name)
        var materialByPath: [String: MaterialID] = [:]
        var imageByAssetPath: [String: ImageID] = [:]

        // First pass: collect Materials & embedded textures
        func collectMaterials(_ prim: ParsedPrim) {
            if prim.type == "Material" {
                var mat = MaterialResource(name: prim.name)
                var texAssetByShaderPath: [String: String] = [:]
                for child in prim.children where child.type == "Shader" {
                    let infoID = child.properties["info:id"] ?? ""
                    if infoID.contains("UsdUVTexture"), let fileProp = child.properties["inputs:file"] {
                        if let assetPath = extractBetween(fileProp, start: "@", end: "@") {
                            texAssetByShaderPath[child.path] = assetPath
                        }
                    }
                }
                for child in prim.children where child.type == "Shader" {
                    let infoID = child.properties["info:id"] ?? ""
                    if infoID.contains("UsdPreviewSurface") {
                        if let diffConn = child.properties["inputs:diffuseColor.connect"],
                           let targetPath = extractBetween(diffConn, start: "<", end: ">") {
                            let shaderPath = targetPath.components(separatedBy: ".outputs:").first ?? targetPath
                            if let assetPath = texAssetByShaderPath[shaderPath],
                               let texBytes = embeddedFiles[assetPath] ?? embeddedFiles[assetPath.trimmingCharacters(in: CharacterSet(charactersIn: "./"))] {
                                let imgID: ImageID
                                if let existing = imageByAssetPath[assetPath] {
                                    imgID = existing
                                } else {
                                    let (w, h, fmt) = inspectImageBytes(texBytes)
                                    let img = ImageResource(
                                        name: URL(fileURLWithPath: assetPath).lastPathComponent,
                                        format: fmt,
                                        width: w,
                                        height: h,
                                        encodedBytes: texBytes
                                    )
                                    snapshot.images[img.id] = img
                                    imageByAssetPath[assetPath] = img.id
                                    imgID = img.id
                                }
                                mat.baseColorTexture = TextureBinding(imageID: imgID)
                                mat.baseColorFactor = SIMD4<Double>(1, 1, 1, 1)
                            }
                        } else if let diffVal = child.properties["inputs:diffuseColor"],
                                  let rgb = parseTuple3(diffVal) {
                            mat.baseColorFactor = SIMD4<Double>(rgb.x, rgb.y, rgb.z, 1.0)
                        }
                        if let m = child.properties["inputs:metallic"].flatMap(parseFirstDouble) { mat.metallicFactor = m }
                        if let r = child.properties["inputs:roughness"].flatMap(parseFirstDouble) { mat.roughnessFactor = r }
                        if let cc = child.properties["inputs:clearcoat"].flatMap(parseFirstDouble) { mat.clearcoatFactor = cc }
                        if let ccr = child.properties["inputs:clearcoatRoughness"].flatMap(parseFirstDouble) { mat.clearcoatRoughness = ccr }
                        if let ior = child.properties["inputs:ior"].flatMap(parseFirstDouble) { mat.ior = ior }
                        if let em = child.properties["inputs:emissiveColor"].flatMap(parseTuple3) { mat.emissiveFactor = em }
                        if let op = child.properties["inputs:opacity"].flatMap(parseFirstDouble) { mat.baseColorFactor.w = op }
                        if let th = child.properties["inputs:opacityThreshold"].flatMap(parseFirstDouble) {
                            mat.alphaMode = .mask(cutoff: th)
                        } else if child.properties["inputs:opacity.connect"] != nil || mat.baseColorFactor.w < 1 {
                            mat.alphaMode = .blend
                        }
                    }
                }
                snapshot.materials[mat.id] = mat
                materialByPath[prim.path] = mat.id
            }
            for c in prim.children { collectMaterials(c) }
        }
        collectMaterials(root)

        // Second pass: reconstruct scene object hierarchy
        var importedMeshes = 0
        let unitScale = metersPerUnit
        let zUpFix = isZUp ? Quatd(axis: SIMD3<Double>(1, 0, 0), angleRadians: -.pi / 2.0) : Quatd.identity

        func buildTransform(from prim: ParsedPrim, applyRootUpFix: Bool) -> Transform {
            var t = SIMD3<Double>.zero
            var r = Quatd.identity
            var s = SIMD3<Double>(1, 1, 1)
            if let tv = prim.properties["xformOp:translate"], let v = parseTuple3(tv) {
                t = v * unitScale
            }
            if let ov = prim.properties["xformOp:orient"], let q = parseTuple4(ov) {
                // USD quatf is (w, x, y, z); PolyCore Quatd is (x, y, z, w)
                r = Quatd(x: q.y, y: q.z, z: q.w, w: q.x).normalized() ?? .identity
            }
            if let sv = prim.properties["xformOp:scale"], let v = parseTuple3(sv) {
                s = SIMD3<Double>(
                    abs(v.x) < 1e-6 ? 1.0 : v.x,
                    abs(v.y) < 1e-6 ? 1.0 : v.y,
                    abs(v.z) < 1e-6 ? 1.0 : v.z
                )
            }
            if applyRootUpFix && isZUp {
                t = SIMD3(t.x, t.z, -t.y)
                r = (zUpFix * r).normalized() ?? .identity
            }
            return Transform(translation: t, rotation: r, scale: s)
        }

        func importMeshPrim(_ meshPrim: ParsedPrim, intoOwnerTransform transform: Transform, name objName: String, parentID: ObjectID?) {
            guard let ptsStr = meshPrim.properties["points"],
                  let countsStr = meshPrim.properties["faceVertexCounts"],
                  let indicesStr = meshPrim.properties["faceVertexIndices"] else {
                warnings.append("Skipped USD Mesh '\(meshPrim.path)': missing points/faceVertexCounts/faceVertexIndices.")
                return
            }
            let points = parseTuple3Array(ptsStr).map { $0 * unitScale }
            let counts = parseUInt32Array(countsStr)
            let indices = parseUInt32Array(indicesStr)
            guard !points.isEmpty, !counts.isEmpty, !indices.isEmpty else { return }

            let stRaw = meshPrim.properties["primvars:st"].map(parseTuple2Array) ?? []
            var cornerUVs: [SIMD2<Float>] = []
            if stRaw.count == points.count {
                cornerUVs.reserveCapacity(indices.count)
                for idx in indices {
                    let st = Int(idx) < stRaw.count ? stRaw[Int(idx)] : SIMD2<Float>(0, 0)
                    // Flip V back from USD bottom-left to MacPoly top-left
                    cornerUVs.append(SIMD2<Float>(st.x, 1.0 - st.y))
                }
            } else if stRaw.count == indices.count {
                cornerUVs = stRaw.map { SIMD2<Float>($0.x, 1.0 - $0.y) }
            }

            // Resolve material binding (direct or via GeomSubset)
            var matSlots: [MaterialID?] = []
            var faceMatSlots = [UInt32](repeating: 0, count: counts.count)
            if let directBind = meshPrim.properties["material:binding"],
               let target = extractBetween(directBind, start: "<", end: ">"),
               let mid = materialByPath[target] {
                matSlots = [mid]
            } else {
                var slotByMat: [MaterialID: UInt32] = [:]
                for sub in meshPrim.children where sub.type == "GeomSubset" {
                    guard let bind = sub.properties["material:binding"],
                          let target = extractBetween(bind, start: "<", end: ">"),
                          let mid = materialByPath[target],
                          let idxStr = sub.properties["indices"] else { continue }
                    let slot: UInt32
                    if let ex = slotByMat[mid] {
                        slot = ex
                    } else {
                        slot = UInt32(matSlots.count)
                        matSlots.append(mid)
                        slotByMat[mid] = slot
                    }
                    for fi in parseUInt32Array(idxStr) where Int(fi) < faceMatSlots.count {
                        faceMatSlots[Int(fi)] = slot
                    }
                }
            }

            let meshID = MeshID()
            let buildRes = MeshHandle.buildFromRaw(
                id: meshID,
                positions: points,
                faceCornerCounts: counts,
                faceVertexIndices: indices,
                cornerUVs: cornerUVs.isEmpty ? nil : cornerUVs,
                faceMaterialSlots: matSlots.isEmpty ? nil : faceMatSlots,
                allowReadOnlyFallback: true
            )
            guard case .success(let builtTuple) = buildRes else {
                warnings.append("Failed to construct manifold MeshHandle for '\(meshPrim.path)'.")
                return
            }
            let meshHandle = builtTuple.mesh

            snapshot.meshes[meshID] = meshHandle
            snapshot.meshNames[meshID] = objName
            importedMeshes += 1

            let obj = SceneObject(
                name: objName,
                collectionID: snapshot.rootCollectionID,
                parentID: parentID,
                childOrder: snapshot.objectOrder.count,
                transform: transform,
                kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: matSlots))
            )
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(obj.id)
        }

        func importPrimTree(_ prim: ParsedPrim, parentID: ObjectID?, isTopLevel: Bool) {
            if prim.type == "Scope" || prim.type == "Material" || prim.type == "Shader" {
                return
            }
            if prim.type == "Mesh" {
                importMeshPrim(prim, intoOwnerTransform: buildTransform(from: prim, applyRootUpFix: isTopLevel), name: prim.name, parentID: parentID)
                return
            }
            if prim.type == "Xform" {
                // Skip pure container root `/Scene` and import its children directly at top level
                if isTopLevel && prim.name == "Scene" {
                    for child in prim.children {
                        importPrimTree(child, parentID: nil, isTopLevel: true)
                    }
                    return
                }

                let transform = buildTransform(from: prim, applyRootUpFix: isTopLevel)
                // If Xform wraps a single Mesh / Camera / Light child, collapse into one clean SceneObject
                let nonGeomChildren = prim.children.filter { $0.type == "Xform" }
                if let meshChild = prim.children.first(where: { $0.type == "Mesh" }) {
                    let objIDBefore = snapshot.objectOrder.count
                    importMeshPrim(meshChild, intoOwnerTransform: transform, name: prim.name, parentID: parentID)
                    let createdID = (snapshot.objectOrder.count > objIDBefore) ? snapshot.objectOrder.last : parentID
                    for child in nonGeomChildren {
                        importPrimTree(child, parentID: createdID, isTopLevel: false)
                    }
                    return
                }
                if let camChild = prim.children.first(where: { $0.type == "Camera" }) {
                    let fl = camChild.properties["focalLength"].flatMap(parseFirstDouble) ?? 36.0
                    let isOrtho = (camChild.properties["projection"] ?? "").contains("orthographic")
                    let proj: CameraProjection = isOrtho ? .orthographic(width: 6.0) : .perspective(focalLengthMM: max(1.0, fl))
                    let camObj = SceneObject(
                        name: prim.name,
                        collectionID: snapshot.rootCollectionID,
                        parentID: parentID,
                        childOrder: snapshot.objectOrder.count,
                        transform: transform,
                        kind: .camera(CameraData(projection: proj))
                    )
                    snapshot.objects[camObj.id] = camObj
                    snapshot.objectOrder.append(camObj.id)
                    snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(camObj.id)
                    if snapshot.renderSettings.activeCameraID == nil {
                        snapshot.renderSettings.activeCameraID = camObj.id
                    }
                    for child in nonGeomChildren { importPrimTree(child, parentID: camObj.id, isTopLevel: false) }
                    return
                }
                if let lightChild = prim.children.first(where: { $0.type == "DistantLight" || $0.type == "SphereLight" || $0.type == "RectLight" }) {
                    let col = lightChild.properties["inputs:color"].flatMap(parseTuple3) ?? SIMD3<Double>(1, 1, 1)
                    let intensity = lightChild.properties["inputs:intensity"].flatMap(parseFirstDouble) ?? 5.0
                    let kind: LightKind
                    switch lightChild.type {
                    case "DistantLight":
                        kind = .directional
                    case "RectLight":
                        let w = lightChild.properties["inputs:width"].flatMap(parseFirstDouble) ?? 2.0
                        let h = lightChild.properties["inputs:height"].flatMap(parseFirstDouble) ?? 1.5
                        kind = .area(width: max(0.05, w), height: max(0.05, h))
                    default:
                        kind = .point
                    }
                    let lObj = SceneObject(
                        name: prim.name,
                        collectionID: snapshot.rootCollectionID,
                        parentID: parentID,
                        childOrder: snapshot.objectOrder.count,
                        transform: transform,
                        kind: .light(LightData(kind: kind, color: col, intensity: max(0.0, intensity)))
                    )
                    snapshot.objects[lObj.id] = lObj
                    snapshot.objectOrder.append(lObj.id)
                    snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(lObj.id)
                    for child in nonGeomChildren { importPrimTree(child, parentID: lObj.id, isTopLevel: false) }
                    return
                }

                // Otherwise create an Empty Xform node
                let emptyObj = SceneObject(
                    name: prim.name,
                    collectionID: snapshot.rootCollectionID,
                    parentID: parentID,
                    childOrder: snapshot.objectOrder.count,
                    transform: transform,
                    kind: .empty
                )
                snapshot.objects[emptyObj.id] = emptyObj
                snapshot.objectOrder.append(emptyObj.id)
                snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(emptyObj.id)
                for child in prim.children {
                    importPrimTree(child, parentID: emptyObj.id, isTopLevel: false)
                }
            }
        }

        for top in root.children {
            importPrimTree(top, parentID: nil, isTopLevel: true)
        }

        return USDImportResult(
            snapshot: snapshot,
            importedObjectCount: snapshot.objects.count,
            importedMeshCount: importedMeshes,
            importedMaterialCount: snapshot.materials.count,
            importedImageCount: snapshot.images.count,
            warnings: warnings
        )
    }

    // MARK: - Lightweight USDA Token Parsers

    private static func parseDefHeader(_ line: String) -> (String, String)? {
        let rest = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
        guard let firstQuote = rest.firstIndex(of: "\""),
              let secondQuote = rest[rest.index(after: firstQuote)...].firstIndex(of: "\"") else {
            return nil
        }
        let pType = rest[..<firstQuote].trimmingCharacters(in: .whitespaces)
        let pName = String(rest[rest.index(after: firstQuote)..<secondQuote])
        guard !pType.isEmpty, !pName.isEmpty else { return nil }
        return (pType, pName)
    }

    private static func extractBetween(_ text: String, start: Character, end: Character) -> String? {
        guard let s = text.firstIndex(of: start),
              let e = text[text.index(after: s)...].firstIndex(of: end) else { return nil }
        return String(text[text.index(after: s)..<e])
    }

    private static func extractScalarAfterEquals(_ line: String) -> Double? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        return parseFirstDouble(String(line[line.index(after: eq)...]))
    }

    private static func parseFirstDouble(_ s: String) -> Double? {
        let cleaned = s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n,()[]"))
        return Double(cleaned.split(separator: " ").first.map(String.init) ?? cleaned)
    }

    private static func parseNumbers(_ s: String) -> [Double] {
        var nums: [Double] = []
        var token = ""
        for ch in s {
            if ch.isNumber || ch == "." || ch == "-" || ch == "+" || ch == "e" || ch == "E" {
                token.append(ch)
            } else if !token.isEmpty {
                if let v = Double(token) { nums.append(v) }
                token.removeAll(keepingCapacity: true)
            }
        }
        if !token.isEmpty, let v = Double(token) { nums.append(v) }
        return nums
    }

    private static func parseTuple3(_ s: String) -> SIMD3<Double>? {
        let nums = parseNumbers(s)
        guard nums.count >= 3 else { return nil }
        return SIMD3<Double>(nums[0], nums[1], nums[2])
    }

    private static func parseTuple4(_ s: String) -> SIMD4<Double>? {
        let nums = parseNumbers(s)
        guard nums.count >= 4 else { return nil }
        return SIMD4<Double>(nums[0], nums[1], nums[2], nums[3])
    }

    private static func parseTuple3Array(_ s: String) -> [SIMD3<Double>] {
        let nums = parseNumbers(s)
        var out: [SIMD3<Double>] = []
        out.reserveCapacity(nums.count / 3)
        var i = 0
        while i + 2 < nums.count {
            out.append(SIMD3<Double>(nums[i], nums[i + 1], nums[i + 2]))
            i += 3
        }
        return out
    }

    private static func parseTuple2Array(_ s: String) -> [SIMD2<Float>] {
        let nums = parseNumbers(s)
        var out: [SIMD2<Float>] = []
        out.reserveCapacity(nums.count / 2)
        var i = 0
        while i + 1 < nums.count {
            out.append(SIMD2<Float>(Float(nums[i]), Float(nums[i + 1])))
            i += 2
        }
        return out
    }

    private static func parseUInt32Array(_ s: String) -> [UInt32] {
        let nums = parseNumbers(s)
        return nums.compactMap { v in
            v >= 0 && v <= Double(UInt32.max) ? UInt32(v.rounded()) : nil
        }
    }

    private static func inspectImageBytes(_ data: Data) -> (width: Int, height: Int, format: ImageFormat) {
        let fmt: ImageFormat = (data.count >= 2 && data[0] == 0xFF && data[1] == 0xD8) ? .jpeg : .png
        if let src = CGImageSourceCreateWithData(data as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int,
           w > 0, h > 0 {
            return (w, h, fmt)
        }
        return (1, 1, fmt)
    }
}
