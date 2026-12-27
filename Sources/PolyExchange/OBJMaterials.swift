import Foundation
import PolyCore

/// Deliberately small Wavefront material profile. The single-file OBJ API
/// never grants access to a sidecar, even if a file happens to be adjacent.
public enum OBJMaterials {
    public static func read(from file: URL, authorizedRoot: URL,
                            profile: OBJAxisProfile = .init()) throws -> ExchangeImportResult {
        let root = try ExchangeRoot(authorizedRoot)
        let bytes = try ExchangeFiles.read(file)
        let result = try OBJExchange.parseGeometry(data: bytes, name: file.deletingPathExtension().lastPathComponent,
                                                  axisProfile: profile, allowPartialPreview: false, reportOmittedLibraries: false)
        var snapshot = result.snapshot
        var report = result.report
        guard let text = String(data: bytes, encoding: .utf8) else { throw ExchangeError.invalidInput("Expected UTF-8 OBJ.") }
        var loaded = Set<String>(), names = Set<OBJIdentifier>(), ignored = Set<String>()
        var loadedImages = [String: ImageID]()
        var total = 0
        let byName = Dictionary(uniqueKeysWithValues: snapshot.materials.values.map { (OBJIdentifier($0.name), $0.id) })
        func parts(_ line: Substring) -> [String] {
            let trimmed = line.prefix { $0 != "#" }
            return trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        }
        for line in text.split(whereSeparator: \.isNewline) {
            if !line.contains("mtllib") { continue }
            let command = parts(line)
            guard command.first == "mtllib" else { continue }
            let name = command.dropFirst().joined(separator: " ")
            guard loaded.insert(name).inserted else { continue }
            guard loaded.count <= 128 else { throw ExchangeError.invalidInput("Too many material libraries.") }
            let url = try root.resolve(name, relativeTo: file)
            let data = try root.read(name, relativeTo: file, maximumBytes: min(16 << 20,(512 << 20)-total))
            total += data.count
            guard let library = String(data: data, encoding: .utf8) else { throw ExchangeError.invalidInput("Expected UTF-8 MTL.") }
            var selected: MaterialID?
            for entry in library.split(whereSeparator: \.isNewline) {
                let values = parts(entry)
                guard let field = values.first else { continue }
                if field == "newmtl" {
                    let key = OBJIdentifier(values.dropFirst().joined(separator: " "))
                    guard !key.text.isEmpty, names.insert(key).inserted else {
                        throw ExchangeError.invalidInput("Empty or repeated MTL material name.")
                    }
                    selected = byName[key]
                    continue
                }
                guard let id = selected, var material = snapshot.materials[id] else { continue }
                func number(_ i: Int) throws -> Double {
                    guard values.indices.contains(i), let n = Double(values[i]), (0...1).contains(n) else {
                        throw ExchangeError.invalidInput("Invalid MTL value for \(field).")
                    }
                    return n
                }
                switch field {
                case "Kd":
                    material.baseColorFactor.x = try number(1)
                    material.baseColorFactor.y = try number(2)
                    material.baseColorFactor.z = try number(3)
                case "d","Tr":
                    let opacity = try number(1)
                    material.baseColorFactor.w = field == "d" ? opacity : 1-opacity
                    material.alphaMode = material.baseColorFactor.w < 1 ? .blend : .opaque
                case "Pr": material.roughnessFactor = try number(1)
                case "Pm": material.metallicFactor = try number(1)
                case "map_Kd":
                    guard values.count > 1, !values[1].hasPrefix("-") else {
                        throw ExchangeError.unsupportedFeature("Use a plain map_Kd texture path without map modifiers.")
                    }
                    let path = values.dropFirst().joined(separator: " ")
                    let resolvedKey = URL(fileURLWithPath: path, relativeTo: url.deletingLastPathComponent()).standardizedFileURL.path
                    if let cachedID = loadedImages[resolvedKey] {
                        material.baseColorTexture = TextureBinding(imageID: cachedID)
                    } else {
                        let pixels = try root.read(path, relativeTo: url, maximumBytes: (512 << 20)-total)
                        total += pixels.count
                        let info = try ExchangeImageValidator.validateImageHeader(data: pixels)
                        let image = ImageResource(name: (path as NSString).lastPathComponent, format: info.format,
                                                  width: info.width, height: info.height, encodedBytes: pixels)
                        snapshot.images[image.id] = image
                        loadedImages[resolvedKey] = image.id
                        material.baseColorTexture = TextureBinding(imageID: image.id)
                    }
                default: ignored.insert(field)
                }
                snapshot.materials[id] = material
            }
        }
        if !loaded.isEmpty {
            report.informationalNotes.append(loaded.count == 1 ? "Loaded 1 authorized MTL library." :
                "Loaded \(loaded.count) authorized MTL libraries.")
            for missing in Set(byName.keys).subtracting(names).sorted(by: { $0.text.utf8.lexicographicallyPrecedes($1.text.utf8) }) {
                report.warnings.append(.init(code:"OBJ_MATERIAL_MISSING",severity:.warning,
                    message:"No MTL definition for \(missing.text). Used a default material."))
            }
        }
        if !ignored.isEmpty {
            report.warnings.append(.init(code:"OBJ_MTL_PARTIAL",severity:.warning,
                message:"Ignored MTL fields: " + ignored.sorted().joined(separator:", ")))
        }
        var paired = ExchangeImportResult(snapshot: snapshot, bounds: result.bounds, report: report, isPartialPreview: result.isPartialPreview)
        paired.authoredNames = result.authoredNames
        return paired
    }

    static func name(_ id: MaterialID, in snapshot: DocumentSnapshot) -> String {
        let original = snapshot.materials[id]?.name ?? "Material"
        let name = original.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" }
        return String(name.prefix(80)) + "_" + id.uuidString
    }

    /// OBJ carries the render UV map of each mesh.
    static func usesWrittenMap(_ material: MaterialResource, in snapshot: DocumentSnapshot) -> Bool {
        guard let layer = material.baseColorTexture?.uvLayerID else { return true }
        return snapshot.objects.values.allSatisfy { object in
            guard let data = object.kind.meshData, data.materialSlots.contains(material.id) else { return true }
            return snapshot.meshes[data.meshID]?.renderUVLayerID == layer
        }
    }

    static func assets(_ ids: Set<MaterialID>, snapshot: DocumentSnapshot) throws -> [String: Data] {
        var result = [String:Data]()
        var lines = ["# MacPoly material profile", "newmtl Default", "Kd 0.8 0.8 0.8", "d 1"]
        for id in ids.sorted() {
            guard let m = snapshot.materials[id] else { throw ExchangeError.invalidInput("Missing OBJ material.") }
            let v = m.baseColorFactor
            lines += ["", "newmtl " + name(id,in:snapshot), "Kd \(v.x) \(v.y) \(v.z)",
                      "d \(m.alphaMode.isOpaque ? 1 : v.w)", "Pr \(m.roughnessFactor)", "Pm \(m.metallicFactor)"]
            if let binding = m.baseColorTexture, binding.udimTiles == nil, usesWrittenMap(m, in: snapshot) {
                guard let image = snapshot.images[binding.imageID], !image.isMissingOrCorrupt else {
                    throw ExchangeError.invalidInput("Repair the base-color texture for \(m.name).")
                }
                if image.format == .hdr { continue }
                _ = try ExchangeImageValidator.validateImageHeader(data: image.encodedBytes, expectedFormat: image.format)
                let path = "Texture-\(image.id.uuidString).\(image.format.fileExtension)"
                lines.append("map_Kd " + path)
                result[path] = image.encodedBytes
            }
        }
        result["Scene.mtl"] = Data((lines.joined(separator: "\n") + "\n").utf8)
        return result
    }
}
