import Foundation
import PolyCore
import PolyGeometry

/// The same typed GLB importer validates the normalized glTF payload. The
/// resolver checks each original buffer before joining it, so an out-of-bounds
/// bufferView cannot accidentally read the following buffer.
public enum GLTFExchange {
    static let maxBytes = 512 << 20
    private typealias Record = [String: Any]

    private struct Buffer {
        let offset, length: Int
        let placeholder: Bool
    }

    static let compressionExtensions = ["KHR_meshopt_compression", "EXT_meshopt_compression"]

    static func containsCompressedViews(_ root: [String:Any]) -> Bool {
        guard let views = root["bufferViews"] as? [Record] else { return false }
        return views.contains { view in
            guard let extensions = view["extensions"] as? Record else { return false }
            return compressionExtensions.contains { extensions[$0] != nil }
        }
    }

    private static func decompress(_ info: Record, views: Record, buffers: [Buffer],
                                   binary: Data, size: Int) throws -> Data {
        let failure = ExchangeError.invalidInput("Invalid meshoptimizer buffer, filter or decoded byte count.")
        let modes = ["ATTRIBUTES","TRIANGLES","INDICES"]
        let filters = ["NONE","OCTAHEDRAL","QUATERNION","EXPONENTIAL","COLOR"]
        guard let id = GLBImporter.intValue(info["buffer"]), buffers.indices.contains(id), !buffers[id].placeholder,
              let offset = GLBImporter.intValue(info["byteOffset"] ?? 0), offset >= 0,
              let length = GLBImporter.intValue(info["byteLength"]), length > 0,
              length <= buffers[id].length, offset <= buffers[id].length - length,
              let stride = GLBImporter.intValue(info["byteStride"]), (1...256).contains(stride),
              let count = GLBImporter.intValue(info["count"]), count > 0,
              count <= (maxBytes - binary.count) / stride, count * stride == size,
              GLBImporter.intValue(views["byteStride"] ?? stride) == stride,
              let modeName = info["mode"] as? String, let mode = modes.firstIndex(of: modeName),
              let filterName = (info["filter"] ?? "NONE") as? String, let filter = filters.firstIndex(of: filterName)
        else { throw failure }
        let start = buffers[id].offset + offset
        var data = Data(count: size)
        let accepted = data.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
            binary.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                pg_decode_meshopt(dst.bindMemory(to: UInt8.self).baseAddress, size,
                    src.bindMemory(to: UInt8.self).baseAddress?.advanced(by: start), length,
                    count, stride, UInt32(mode), UInt32(filter))
            }
        }
        guard accepted else { throw failure }
        return data
    }

    public static func read(from file: URL, authorizedRoot: URL? = nil,
                            options: GLBImportOptions = .init()) throws -> ExchangeImportResult {
        let data = try ExchangeFiles.read(file, limit: ExchangeLimits.maxJSONBytes)
        try StrictJSONValidator.validate(data)
        guard let root = try JSONSerialization.jsonObject(with: data) as? Record else {
            throw ExchangeError.invalidInput("Expected a glTF object.")
        }
        let packed = try normalize(root, source: file, resolver: authorizedRoot.map(ExchangeRoot.init))
        return try GLBImporter.importGLB(data: packed, name: file.deletingPathExtension().lastPathComponent, options: options)
    }

    static func normalize(_ original: [String:Any], source: URL? = nil, resolver: ExchangeRoot? = nil,
                          embedded: Data? = nil) throws -> Data {
        var root = original
        let compressed = containsCompressedViews(root)
        func records(_ key: String) throws -> [Record] {
            if root[key] == nil { return [] }
            guard let values = root[key] as? [Record], values.count <= 1_000_000 else {
                throw ExchangeError.invalidInput("Invalid glTF \(key) collection.")
            }
            return values
        }
        func payload(_ uri: String, available: Int) throws -> Data {
            guard let file = source, available > 0 else { throw ExchangeError.invalidInput("glTF storage budget exceeded.") }
            if uri.hasPrefix("data:") {
                let pair = uri.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2, ["data:application/octet-stream;base64", "data:application/gltf-buffer;base64",
                    "data:image/png;base64", "data:image/jpeg;base64"].contains(String(pair[0])),
                    pair[1].utf8.count <= ((available + 2) / 3) * 4,
                    let value = Data(base64Encoded: String(pair[1])), value.count <= available else {
                    throw ExchangeError.invalidInput("Invalid or oversized embedded glTF data URI.")
                }
                return value
            }
            guard let resolver else { throw ExchangeError.invalidInput("Authorize the glTF resource directory before loading sidecars.") }
            return try resolver.read(uri, relativeTo: file, maximumBytes: available)
        }
        var bytes = Data()
        var buffers = [Buffer]()
        for (index, buffer) in try records("buffers").enumerated() {
            while !bytes.count.isMultiple(of: 4) { bytes.append(0) }
            guard let count = GLBImporter.intValue(buffer["byteLength"]), count > 0, count <= maxBytes else {
                throw ExchangeError.invalidInput("Each glTF buffer needs a bounded byteLength.")
            }
            let value: Data
            if let uri = buffer["uri"] as? String {
                guard count <= maxBytes - bytes.count else { throw ExchangeError.invalidInput("glTF buffer budget exceeded.") }
                value = try payload(uri, available: count)
            } else if let embedded, index == 0, count <= embedded.count {
                value = embedded.prefix(count)
            } else if compressed, buffer["uri"] == nil {
                buffers.append(.init(offset: 0, length: count, placeholder: true))
                continue
            } else { throw ExchangeError.invalidInput("Missing glTF buffer URI or BIN chunk.") }
            guard value.count == count else { throw ExchangeError.invalidInput("glTF buffer length does not match its declaration.") }
            buffers.append(.init(offset: bytes.count, length: count, placeholder: false))
            bytes.append(value)
        }
        var views = try records("bufferViews")
        for i in views.indices {
            let view = views[i]
            guard let id = GLBImporter.intValue(view["buffer"]), buffers.indices.contains(id),
                  let offset = GLBImporter.intValue(view["byteOffset"] ?? 0), offset >= 0,
                  let length = GLBImporter.intValue(view["byteLength"]), length > 0,
                  length <= buffers[id].length, offset <= buffers[id].length-length else {
                throw ExchangeError.invalidInput("Invalid external bufferView \(i).")
            }
            var extensions = view["extensions"] as? Record ?? [:]
            let codecs = compressionExtensions.filter { extensions[$0] != nil }
            if let codec = codecs.first {
                guard codecs.count == 1, let info = extensions.removeValue(forKey: codec) as? Record else {
                    throw ExchangeError.invalidInput("Ambiguous meshopt bufferView.")
                }
                while !bytes.count.isMultiple(of: 4) { bytes.append(0) }
                let decoded = try decompress(info, views: view, buffers: buffers, binary: bytes, size: length)
                views[i]["byteOffset"] = bytes.count
                bytes.append(decoded)
                views[i]["extensions"] = extensions.isEmpty ? nil : extensions
            } else {
                guard !buffers[id].placeholder else { throw ExchangeError.invalidInput("Missing fallback buffer.") }
                views[i]["byteOffset"] = buffers[id].offset + offset
            }
            views[i]["buffer"] = 0
        }
        var images = try records("images")
        for i in images.indices where images[i]["uri"] != nil {
            guard let uri = images[i]["uri"] as? String, images[i]["bufferView"] == nil else {
                throw ExchangeError.invalidInput("Choose either an image URI or a bufferView.")
            }
            while !bytes.count.isMultiple(of: 4) { bytes.append(0) }
            let value = try payload(uri, available: maxBytes-bytes.count)
            let info = try ExchangeImageValidator.validateImageHeader(data: value)
            if let declared = images[i]["mimeType"] as? String, declared != info.format.mimeType {
                throw ExchangeError.invalidInput("External image MIME type does not match its contents.")
            }
            images[i]["mimeType"] = info.format.mimeType
            images[i]["uri"] = nil
            images[i]["bufferView"] = views.count
            views.append(["buffer": 0,"byteOffset": bytes.count,"byteLength": value.count])
            bytes.append(value)
        }
        if !images.isEmpty { root["images"] = images }
        if !views.isEmpty { root["bufferViews"] = views }
        if !bytes.isEmpty { root["buffers"] = [["byteLength":bytes.count]] }
        if compressed {
            for name in ["extensionsRequired", "extensionsUsed"] {
                if let list = root[name] as? [String] {
                    let rest = list.filter { !compressionExtensions.contains($0) }
                    root[name] = rest.isEmpty ? nil : rest
                }
            }
        }
        return try pack(root: root, bytes: bytes)
    }

    static func pack(root: [String: Any], bytes: Data) throws -> Data {
        var json = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys,.withoutEscapingSlashes])
        while !json.count.isMultiple(of: 4) { json.append(0x20) }
        guard json.count <= ExchangeLimits.maxJSONBytes, bytes.count <= maxBytes else {
            throw ExchangeError.invalidInput("Combined glTF exceeds the JSON or binary budget.")
        }
        var out = Data()
        let length = (bytes.count+3) & ~3
        func put(_ word: UInt32) { withUnsafeBytes(of: word.littleEndian) { out.append(contentsOf: $0) } }
        put(GLBExporter.glbMagic)
        put(2)
        put(UInt32(20+json.count+(length > 0 ? length+8 : 0)))
        put(UInt32(json.count))
        put(GLBExporter.chunkTypeJSON)
        out.append(json)
        if length > 0 {
            put(UInt32(length))
            put(GLBExporter.chunkTypeBIN)
            out.append(bytes)
            while !out.count.isMultiple(of: 4) { out.append(0) }
        }
        return out
    }

    public static func write(_ snapshot: DocumentSnapshot, to file: URL,
                             options: GLBExportOptions = .init(), overwrite: Bool = false) throws -> ExchangeConversionReport {
        let output = try ExchangeFiles(file)
        let value = try GLBExporter.exportGLB(snapshot: snapshot, options: options)
        let (json, bin) = try GLBImporter.parseGLBContainer(data: value.data)
        guard var root = try JSONSerialization.jsonObject(with: json) as? Record else {
            throw ExchangeError.invalidInput("Expected a glTF scene.")
        }
        var sidecars = [String:Data]()
        if var buffers = root["buffers"] as? [Record], !buffers.isEmpty {
            guard let bin, buffers.count == 1, let length = GLBImporter.intValue(buffers[0]["byteLength"]),
                  length > 0, length <= bin.count, length <= maxBytes else {
                throw ExchangeError.invalidInput("Invalid generated glTF binary.")
            }
            buffers[0]["uri"] = output.prefix + "Scene.bin"
            root["buffers"] = buffers
            sidecars["Scene.bin"] = bin.prefix(length)
        }
        let text = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys,.withoutEscapingSlashes])
        try output.publish(text, resources: sidecars, overwrite: overwrite)
        return value.report
    }
}
