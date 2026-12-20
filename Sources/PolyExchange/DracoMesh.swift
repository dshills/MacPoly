import Foundation
import PolyCore
import simd

/// Draco bitstream 2.2, sequential triangles, explicit connectivity and one linear
/// attribute controller. Quantized positions and UV0 use unsigned, fixed-width
/// zigzag symbols. KHR permits the remaining attributes to use dense accessors.
/// See https://google.github.io/draco/spec/ and docs/PARITY_EXCHANGE.md.
enum DracoMesh {
    static let name = "KHR_draco_mesh_compression"
    static let bits = 8...20
    static let maxFaces = ExchangeLimits.maxMeshTriangles
    static let maxPoints = 3 * maxFaces
    private static let header = Array("DRACO".utf8) + [2, 2, 1, 0, 0, 0]
    // One controller, two attributes, POSITION float3 id 0 and TEX_COORD float2
    // id 1, followed by the two sequential quantization encoder identifiers.
    private static let descriptors: [UInt8] = [1, 2, 0, 9, 3, 0, 0, 3, 9, 2, 0, 1, 2, 2]
    private static let invalid = ExchangeError.invalidInput("Malformed or oversized Draco mesh.")
    private static let unsupported = ExchangeError.unsupportedFeature(
        "Draco import supports sequential 2.2 triangles with direct indices, quantized POSITION and TEXCOORD_0. Export an uncompressed copy for other codecs or layouts.")

    private struct Grid {
        let origin: SIMD3<Float>
        let span: Float
        let bits: Int
        var levels: Int { (1 << bits) - 1 }
        var width: Int { bits <= 15 ? 2 : 3 }
        var step: Float { span / Float(levels) }

        init(origin: SIMD3<Float>, span: Float, bits: Int) throws {
            self.origin = origin
            self.span = span
            self.bits = bits
            guard DracoMesh.bits.contains(bits), origin.x.isFinite, origin.y.isFinite, origin.z.isFinite,
                  span > 0, step.isNormal else { throw invalid }
        }

        func symbol(_ value: Float, _ lane: Int) -> Int {
            let scaled = (value - origin[lane]) / span * Float(levels)
            return min(levels, max(0, Int(scaled.rounded()))) << 1
        }

        func restored(_ symbol: Int, _ lane: Int) -> Float {
            Float(symbol >> 1) * step + origin[lane]
        }

        func writeParameters(_ dimension: Int, to bytes: inout Data) {
            for i in 0...dimension {
                var word = (i == dimension ? span : origin[i]).bitPattern.littleEndian
                withUnsafeBytes(of: &word) { bytes.append(contentsOf: $0) }
            }
            bytes.append(UInt8(bits))
        }
    }

    struct Quantizer {
        private let position: Grid
        private let texture: Grid
        var positionStep: Float { position.step }
        var textureStep: Float { texture.step }

        // A single lattice per mesh prevents cracks where materials split a surface.
        init(mesh: DisplayMeshHandle, bits: Int) throws {
            guard DracoMesh.bits.contains(bits), mesh.vertexCount > 0, mesh.vertexCount <= maxPoints,
                  mesh.indexCount > 0, mesh.indexCount <= maxFaces * 3, mesh.indexCount % 3 == 0 else {
                throw ExchangeError.invalidInput("Draco needs 8–20 bits and at most five million triangles per mesh.")
            }
            var pMin = SIMD3<Float>(repeating: .infinity), pMax = -pMin
            var tMin = pMin, tMax = pMax
            for vertex in mesh.vertices {
                let p = SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)
                let t = SIMD3(vertex.uv.x, vertex.uv.y, 0)
                guard p.x.isFinite, p.y.isFinite, p.z.isFinite, t.x.isFinite, t.y.isFinite else { throw invalid }
                pMin = simd_min(pMin, p); pMax = simd_max(pMax, p)
                tMin = simd_min(tMin, t); tMax = simd_max(tMax, t)
            }
            let uvSpan = (tMax - tMin).max()
            position = try Grid(origin: pMin, span: (pMax - pMin).max(), bits: bits)
            texture = try Grid(origin: tMin, span: uvSpan == 0 ? 1 : uvSpan, bits: bits)
        }

        func validateTriangles(_ mesh: DisplayMeshHandle) throws {
            let vertices = mesh.vertices, indices = mesh.indices
            func point(_ index: Int) -> SIMD3<Double> {
                let p = vertices[Int(indices[index])].position
                return SIMD3(Double(p.x), Double(p.y), Double(p.z))
            }
            func snapped(_ p: SIMD3<Double>) -> SIMD3<Double> {
                var value = p
                for i in 0..<3 { value[i] = Double(position.restored(position.symbol(Float(p[i]), i), i)) }
                return value
            }
            for i in stride(from: 0, to: indices.count, by: 3) {
                let a = point(i), b = point(i + 1), c = point(i + 2)
                let pa = snapped(a), pb = snapped(b), pc = snapped(c)
                let orientation = simd_dot(simd_cross(b - a, c - a), simd_cross(pb - pa, pc - pa))
                guard orientation > 0 else {
                    throw ExchangeError.invalidInput("Draco quantization collapses or flips triangle \(i / 3 + 1). Increase precision or turn off Draco.")
                }
            }
        }

        func encode(_ points: [SIMD3<Float>], _ uvs: [SIMD2<Float>], _ indices: [UInt32]) throws
            -> (bytes: Data, minimum: [Float], maximum: [Float]) {
            guard !points.isEmpty, points.count == uvs.count, points.count <= maxPoints,
                  indices.count <= maxFaces * 3, indices.count % 3 == 0 else { throw invalid }
            var stream = Data(header)
            func varint(_ value: Int) {
                var v = value
                while v >= 128 {
                    stream.append(UInt8(v & 127) | 128)
                    v >>= 7
                }
                stream.append(UInt8(v))
            }
            varint(indices.count / 3)
            varint(points.count)
            stream.append(1)
            let size = indexWidth(points.count)
            for index in indices {
                if size == 0 { varint(Int(index)) }
                else { append(Int(index), size: size, to: &stream) }
            }
            stream.append(contentsOf: descriptors)
            var low = SIMD3<Float>(repeating: .infinity), high = -low
            // Prediction NONE (-2), no entropy coding, bytes per zigzag symbol.
            stream.append(contentsOf: [254, 0, UInt8(position.width)])
            for p in points {
                for i in 0..<3 {
                    let q = position.symbol(p[i], i)
                    append(q, size: position.width, to: &stream)
                    let decoded = position.restored(q, i)
                    guard decoded.isFinite else { throw invalid }
                    low[i] = min(low[i], decoded)
                    high[i] = max(high[i], decoded)
                }
            }
            stream.append(contentsOf: [254, 0, UInt8(texture.width)])
            for uv in uvs {
                for i in 0..<2 {
                    let q = texture.symbol(uv[i], i)
                    guard texture.restored(q, i).isFinite else { throw invalid }
                    append(q, size: texture.width, to: &stream)
                }
            }
            position.writeParameters(3, to: &stream)
            texture.writeParameters(2, to: &stream)
            return (stream, [low.x, low.y, low.z], [high.x, high.y, high.z])
        }
    }

    private static func indexWidth(_ points: Int) -> Int {
        if points < 256 { return 1 }
        if points < 65536 { return 2 }
        return points < (1 << 21) ? 0 : 4 // zero denotes unsigned LEB128
    }

    private static func append(_ value: Int, size: Int, to data: inout Data) {
        for i in 0..<size { data.append(UInt8(truncatingIfNeeded: value >> (8 * i))) }
    }

    private struct Cursor {
        let bytes: Data
        var offset: Int
        let end: Int

        mutating func word(_ count: Int) throws -> Int {
            guard offset <= end - count else { throw invalid }
            var result = 0
            for i in 0..<count { result |= Int(bytes[offset + i]) << (8 * i) }
            offset += count
            return result
        }

        mutating func varint() throws -> Int {
            var result = 0
            for i in 0..<5 {
                let byte = try word(1)
                result |= (byte & 127) << (7 * i)
                if byte < 128 {
                    guard result <= UInt32.max, i == 0 || byte != 0 else { throw invalid }
                    return result
                }
            }
            throw invalid
        }

        mutating func match(_ expected: [UInt8]) throws {
            for byte in expected where try word(1) != byte { throw unsupported }
        }

        mutating func symbols(_ count: Int) throws -> (offset: Int, width: Int) {
            try match([254, 0])
            let width = try word(1)
            guard (2...3).contains(width), count <= (end - offset) / width else { throw invalid }
            defer { offset += count * width }
            return (offset, width)
        }

        mutating func grid(_ lanes: Int) throws -> Grid {
            var origin = SIMD3<Float>.zero
            for i in 0..<lanes { origin[i] = Float(bitPattern: UInt32(try word(4))) }
            let span = Float(bitPattern: UInt32(try word(4)))
            return try Grid(origin: origin, span: span, bits: word(1))
        }
    }

    struct Decoded {
        let positions: Data
        let uv: Data
        let indices: Data
    }

    static func decode(bytes: Data, range: Range<Int>, points: Int, indexCount: Int,
                       indexSize: Int, budget: Int) throws -> Decoded {
        guard range.lowerBound >= bytes.startIndex, range.upperBound <= bytes.endIndex,
              points > 0, points <= maxPoints, indexCount > 0, indexCount <= maxFaces * 3,
              indexCount % 3 == 0, [2, 4].contains(indexSize), indexSize == 4 || points <= 65535,
              20 * points + indexSize * indexCount + 9 <= budget else { throw invalid }
        var reader = Cursor(bytes: bytes, offset: range.lowerBound, end: range.upperBound)
        try reader.match(header)
        guard try reader.varint() == indexCount / 3, try reader.varint() == points else { throw invalid }
        try reader.match([1])
        let width = indexWidth(points)
        guard reader.end - reader.offset >= indexCount * max(width, 1) + 10 * points else { throw invalid }
        var indices = Data(capacity: indexSize * indexCount)
        for _ in 0..<indexCount {
            let index = try width == 0 ? reader.varint() : reader.word(width)
            guard index < points else { throw invalid }
            append(index, size: indexSize, to: &indices)
        }

        try reader.match(descriptors)
        let position = try reader.symbols(points * 3)
        let uv = try reader.symbols(points * 2)
        func expand(_ block: (offset: Int, width: Int), lanes: Int, grid: Grid) throws -> Data {
            guard block.width == grid.width else { throw invalid }
            var source = Cursor(bytes: bytes, offset: block.offset, end: range.upperBound)
            var data = Data(capacity: points * lanes * 4)
            for _ in 0..<points {
                for i in 0..<lanes {
                    let value = try source.word(block.width)
                    guard value & 1 == 0, value >> 1 <= grid.levels else { throw invalid }
                    let restored = grid.restored(value, i)
                    guard restored.isFinite else { throw invalid }
                    append(Int(restored.bitPattern), size: 4, to: &data)
                }
            }
            return data
        }
        let p = try reader.grid(3)
        let t = try reader.grid(2)
        guard reader.offset == reader.end else { throw invalid }
        return try Decoded(positions: expand(position, lanes: 3, grid: p),
                           uv: expand(uv, lanes: 2, grid: t), indices: indices)
    }
}

extension DracoMesh {
    private struct Binding: Equatable {
        let position: Int
        let texture: Int
        let indices: Int
    }

    /// Material variants can reference the same compressed view and accessors.
    /// Expand each view once, then reuse the ordinary typed glTF import path.
    static func unpack(_ original: [String: Any], bytes: Data,
                       rangeForView: (Int) throws -> Range<Int>) throws -> Data {
        typealias Record = [String: Any]
        let int = GLBImporter.intValue
        guard var meshes = original["meshes"] as? [Record],
              var views = original["bufferViews"] as? [Record],
              var accessors = original["accessors"] as? [Record],
              let used = original["extensionsUsed"] as? [String], used.contains(name),
              let required = original["extensionsRequired"] as? [String], required.contains(name),
              bytes.count <= GLTFExchange.maxBytes else { throw invalid }
        var binary = bytes
        var seen = [Int: Binding]()

        func attach(_ data: Data, to index: Int) {
            while binary.count % 4 != 0 { binary.append(0) }
            accessors[index]["bufferView"] = views.count
            views.append(["buffer": 0, "byteOffset": binary.count, "byteLength": data.count])
            binary.append(data)
        }

        for m in meshes.indices {
            guard var primitives = meshes[m]["primitives"] as? [Record] else { throw invalid }
            for p in primitives.indices {
                let primitive = primitives[p]
                guard var extensions = primitive["extensions"] as? Record, let entry = extensions.removeValue(forKey: name) else { continue }
                primitives[p]["extensions"] = extensions.isEmpty ? nil : extensions
                guard let info = entry as? Record, let view = int(info["bufferView"]),
                      int(primitive["mode"] ?? 4) == 4,
                      let mapping = info["attributes"] as? Record, mapping.count == 2,
                      int(mapping["POSITION"]) == 0, int(mapping["TEXCOORD_0"]) == 1,
                      let attrs = primitive["attributes"] as? Record,
                      let pos = int(attrs["POSITION"]), let tex = int(attrs["TEXCOORD_0"]),
                      let idx = int(primitive["indices"]) else { throw unsupported }
                let binding = Binding(position: pos, texture: tex, indices: idx)
                if let previous = seen[view] {
                    guard binding == previous else { throw invalid }
                    continue
                }
                seen[view] = binding
                for i in [pos, tex, idx] {
                    guard accessors.indices.contains(i), accessors[i]["sparse"] == nil,
                          accessors[i]["bufferView"] == nil, int(accessors[i]["byteOffset"] ?? 0) == 0,
                          accessors[i]["normalized"] == nil || accessors[i]["normalized"] as? Bool == false else { throw invalid }
                }
                guard let points = int(accessors[pos]["count"]), int(accessors[tex]["count"]) == points,
                      let count = int(accessors[idx]["count"]),
                      int(accessors[pos]["componentType"]) == 5126, int(accessors[tex]["componentType"]) == 5126,
                      let type = int(accessors[idx]["componentType"]), type == 5123 || type == 5125,
                      accessors[pos]["type"] as? String == "VEC3", accessors[tex]["type"] as? String == "VEC2",
                      accessors[idx]["type"] as? String == "SCALAR" else { throw invalid }
                let data = try decode(bytes: bytes, range: rangeForView(view), points: points, indexCount: count,
                                      indexSize: type == 5123 ? 2 : 4, budget: GLTFExchange.maxBytes - binary.count)
                attach(data.positions, to: pos)
                attach(data.uv, to: tex)
                attach(data.indices, to: idx)
            }
            meshes[m]["primitives"] = primitives
        }
        guard !seen.isEmpty else { throw invalid }
        var root = original
        root["meshes"] = meshes
        root["bufferViews"] = views
        root["accessors"] = accessors
        root["buffers"] = [["byteLength": binary.count]]
        let otherRequired = required.filter { $0 != name }
        let otherUsed = used.filter { $0 != name }
        root["extensionsRequired"] = otherRequired.isEmpty ? nil : otherRequired
        root["extensionsUsed"] = otherUsed.isEmpty ? nil : otherUsed
        return try GLTFExchange.pack(root: root, bytes: binary)
    }
}
