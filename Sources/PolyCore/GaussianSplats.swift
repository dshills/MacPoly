import Foundation
import PolyGeometry
import simd
import zlib

/// SPZ coordinates are right/up/back (+Y up), already in native object space.
/// Keep the source immutable. The derived viewport mesh is a bounded proxy.
public struct SPZSource: Codable, Hashable, Sendable {
    public static let maxBytes = 32 << 20
    public static let maxPoints = 1_000_000
    public let packed: Data
    public let info: SPZInfo
    private enum Keys: String, CodingKey { case packed }

    public init(packed: Data) throws {
        info = try GaussianCloud(packed: packed).info
        self.packed = packed
    }

    public init(from decoder: any Decoder) throws {
        try self.init(packed: decoder.container(keyedBy: Keys.self).decode(Data.self, forKey: .packed))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        try container.encode(packed, forKey: .packed)
    }

    public func cloud() throws -> GaussianCloud { try GaussianCloud(packed: packed) }
}

public struct SPZInfo: Hashable, Sendable {
    public let version, count, degree, fractionalBits: Int
    public let antialiased: Bool
    public let centers: BoundingBox3d
}

public struct GaussianSplat: Sendable {
    public let center, sigma: SIMD3<Float>
    public let rotation: simd_quatf
    public let opacity: Float
    public let dc: SIMD3<Float>
    public var baseColor: SIMD3<Float> { simd_clamp(0.5 + dc * 0.2820948, .zero, .one) }
}

private func checkSPZ(_ valid: Bool, _ reason: String = "Invalid or truncated SPZ stream.") throws {
    if !valid { throw PolyCoreError.invalidOperation(reason) }
}

/// The memory footprint of the expanded attribute arrays is at most 92 bytes per splat.
/// Sampling decodes only the requested record. SH rows are RGB interleaved per coefficient.
public struct GaussianCloud: Sendable {
    private struct Layout: Sendable {
        let version, count, degree, fraction, shCount: Int
        let alpha, dc, scales, rotations, harmonics, end: Int
        let antialias: Bool
        var sizes: [Int] {
            let starts = [0, alpha, dc, scales, rotations, harmonics, end]
            return zip(starts.dropFirst(), starts).map(-).filter { $0 > 0 }
        }

        init(_ data: Data, modern: Bool) throws {
            try checkSPZ(data.count >= 16 && data.starts(with: "NGSP".utf8), "Expected an SPZ file with the NGSP header.")
            version = Int(data.uint32(4))
            try checkSPZ(modern ? version == 4 : version == 2 || version == 3, "Use SPZ version 2, 3 or 4.")
            count = Int(data.uint32(8))
            degree = Int(data[12])
            fraction = Int(data[13])
            antialias = data[14] & 1 == 1
            try checkSPZ((1...SPZSource.maxPoints).contains(count), "The SPZ profile supports 1 to 1,000,000 splats.")
            try checkSPZ(degree <= 4 && fraction <= 23 && data[14] <= 1 && (modern || data[15] == 0),
                         "Unsupported SPZ flags, extensions, precision or harmonic degree.")
            shCount = degree * (degree + 2)
            alpha = count * 9
            dc = alpha + count
            scales = dc + 3 * count
            rotations = scales + 3 * count
            harmonics = rotations + (version == 2 ? 3 : 4) * count
            end = harmonics + shCount * 3 * count
        }
    }

    public let info: SPZInfo
    private let layout: Layout
    private let bytes: Data
    private let lease: ResourceLease

    fileprivate init(packed: Data) throws {
        try checkSPZ(packed.count >= 16 && packed.count <= SPZSource.maxBytes, "SPZ input must fit in 32 MiB.")
        let data = packed.startIndex == 0 ? packed : Data(packed)
        let legacy = data.starts(with: [0x1f, 0x8b])
        let header = legacy ? try Self.gzip(data, length: 16, headerOnly: true) : data
        let spec = try Layout(header, modern: !legacy)
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: spec.end + 16))
        let bytes = legacy ? try Self.gzip(data, length: spec.end + 16, headerOnly: false)
                           : try Self.zstd(data, layout: spec)
        var bounds = BoundingBox3d.empty
        for i in 0..<spec.count {
            if i.isMultiple(of: 8192) { try Task.checkCancellation() }
            let p = Self.position(i, bytes, spec)
            bounds = bounds.expanded(by: SIMD3<Double>(p))
            let q = Self.components(i, bytes, spec)
            // The three stored components can exceed unit length slightly
            // after rounding at the equator of a v2 quaternion.
            try checkSPZ(simd_length_squared(q) <= (spec.version == 2 ? 1.015 : 1.00001),
                         "Invalid SPZ rotation at splat \(i).")
        }
        self.layout = spec
        self.bytes = bytes
        self.lease = lease
        info = .init(version: spec.version, count: spec.count, degree: spec.degree,
                     fractionalBits: spec.fraction, antialiased: spec.antialias, centers: bounds)
    }

    private static func gzip(_ data: Data, length: Int, headerOnly: Bool) throws -> Data {
        var stream = z_stream()
        try checkSPZ(inflateInit2_(&stream, 31, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK)
        defer { inflateEnd(&stream) }
        // Only a 16-byte dry run precedes layout validation. One spare byte
        // lets zlib read the trailer and catches overlong data without growing.
        var output = Data(count: length + (headerOnly ? 0 : 1))
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(data.count)
            try output.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
                stream.next_out = out.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(out.count)
                let status = inflate(&stream, Z_NO_FLUSH)
                let valid = headerOnly ? status == Z_OK : status == Z_STREAM_END && stream.avail_in == 0
                try checkSPZ(valid && stream.total_out == length, "Invalid SPZ gzip payload, checksum or expanded size.")
            }
        }
        if !headerOnly { output.removeLast() }
        return output
    }

    private static func zstd(_ data: Data, layout: Layout) throws -> Data {
        let sizes = layout.sizes
        try checkSPZ(data.count >= 32 + sizes.count * 16 && Int(data[15]) == sizes.count &&
                     data.uint32(16) == 32 && data[20..<32].allSatisfy { $0 == 0 },
                     "Expected standard SPZ v4 streams without extensions.")
        var cursor = 32 + sizes.count * 16
        var output = Data(count: layout.end + 16)
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            try output.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) in
                var offset = 16
                for (i, size) in sizes.enumerated() {
                    try Task.checkCancellation()
                    let row = 32 + 16*i
                    let compressed = raw.loadUnaligned(fromByteOffset: row, as: UInt64.self).littleEndian
                    let expanded = raw.loadUnaligned(fromByteOffset: row + 8, as: UInt64.self).littleEndian
                    try checkSPZ(compressed >= 4 && compressed <= data.count - cursor && expanded == size)
                    let source = raw.bindMemory(to: UInt8.self).baseAddress! + cursor
                    let target = dest.bindMemory(to: UInt8.self).baseAddress! + offset
                    try checkSPZ(data.uint32(cursor) == 0xfd2fb528 &&
                                 pg_decode_zstd(target, size, source, Int(compressed)), "Invalid SPZ v4 attribute stream.")
                    cursor += Int(compressed)
                    offset += size
                }
                try checkSPZ(cursor == data.count)
            }
        }
        return output
    }

    private static func position(_ i: Int, _ raw: Data, _ spec: Layout) -> SIMD3<Float> {
        let start = 16 + i * 9
        let divisor = Float(1 << spec.fraction)
        func component(_ k: Int) -> Float {
            let n = Int32(raw[k]) | (Int32(raw[k+1]) << 8) | (Int32(raw[k+2]) << 16)
            return Float((n << 8) >> 8) / divisor
        }
        return .init(component(start), component(start+3), component(start+6))
    }

    private static func components(_ i: Int, _ raw: Data, _ spec: Layout) -> SIMD4<Float> {
        if spec.version == 2 {
            let p = 16 + spec.rotations + i*3
            let xyz = SIMD3(Float(raw[p]), Float(raw[p+1]), Float(raw[p+2])) / 127.5 - 1
            return SIMD4(xyz, sqrt(max(0, 1 - simd_length_squared(xyz))))
        }
        var bits = raw.uint32(16 + spec.rotations + i*4)
        let dominant = Int(bits >> 30)
        var q = SIMD4<Float>.zero
        for j in (0..<4).reversed() where j != dominant {
            let signed = Float(bits & 511) * (bits & 512 == 0 ? 1 : -1)
            q[j] = signed * (0.70710678 / 511)
            bits >>= 10
        }
        q[dominant] = sqrt(max(0, 1 - simd_length_squared(q)))
        return q
    }

    /// Background shells in captured scenes may be hundreds of times larger
    /// than the subject. Use a deterministic sample and a robust orbit pivot.
    public var framing: (center: SIMD3<Float>, radius: Float) {
        let count = min(info.count, 4096)
        let samples = (0..<count).map { sample((2*$0+1) * info.count / (2*count))! }
        var center = SIMD3<Float>.zero
        for j in 0..<3 {
            let values = samples.map { $0.center[j] }.sorted()
            center[j] = (values[(count-1)/2] + values[count/2]) * 0.5
        }
        let distances = samples.map { simd_distance(center, $0.center) + 2 * $0.sigma.max() }.sorted()
        return (center, max(0.0001, distances[count < 32 ? count-1 : count * 3/5]))
    }

    public func sample(_ i: Int) -> GaussianSplat? {
        guard (0..<info.count).contains(i) else { return nil }
        let scale = 16 + layout.scales + i*3
        let sigma = SIMD3<Float>(exp(Float(bytes[scale]) / 16 - 10), exp(Float(bytes[scale+1]) / 16 - 10),
                                 exp(Float(bytes[scale+2]) / 16 - 10))
        let k = 16 + layout.dc + i*3
        let color = SIMD3(Float(bytes[k]), Float(bytes[k+1]), Float(bytes[k+2]))
        return .init(center: Self.position(i, bytes, layout), sigma: sigma,
                     rotation: simd_quatf(vector: simd_normalize(Self.components(i, bytes, layout))),
                     opacity: Float(bytes[16 + layout.alpha + i]) / 255, dc: (color / 255 - 0.5) / 0.15)
    }

    public func coefficient(_ j: Int, at i: Int) -> SIMD3<Float>? {
        guard (0..<info.count).contains(i), (0..<layout.shCount).contains(j) else { return nil }
        let k = 16 + layout.harmonics + (i*layout.shCount + j)*3
        return (SIMD3(Float(bytes[k]), Float(bytes[k+1]), Float(bytes[k+2])) - 128) / 128
    }
}

private extension Data {
    func uint32(_ p: Int) -> UInt32 {
        UInt32(self[p]) | UInt32(self[p+1]) << 8 | UInt32(self[p+2]) << 16 | UInt32(self[p+3]) << 24
    }
}

public extension SPZSource {
    static let proxyLimit = 12_288
    static let proxyMessage = "The scene viewport and scene renders show a sampled, opaque mesh proxy. Open Gaussian Splats in the inspector to view all splats with opacity and directional color."

    /// One oriented octahedron per sampled Gaussian. A small palette avoids
    /// issuing a draw for each splat. Translucency and SH remain in the source.
    func proxy(id: MeshID) throws -> (mesh: MeshHandle, colors: [SIMD3<Double>]) {
        let cloud = try cloud()
        let count = min(Self.proxyLimit, info.count)
        var xyz = [SIMD3<Double>](), indices = [UInt32](), slots = [UInt32]()
        xyz.reserveCapacity(count * 6)
        indices.reserveCapacity(count * 24)
        slots.reserveCapacity(count * 8)
        var palette = [Int: Int](), sums = [SIMD3<Double>](), weights = [Double]()
        let focus = cloud.framing
        let minimum = max(0.0001, Double(focus.radius) * 0.00002)
        for i in 0..<count {
            if i.isMultiple(of: 512) { try Task.checkCancellation() }
            let sample = cloud.sample((2*i+1) * info.count / (2*count))!
            // Keep distant backdrop spheres in the source and splat view. Exclude
            // them from the overview mesh so Frame Selected targets the subject.
            if count == Self.proxyLimit && simd_distance(sample.center, focus.center) > 8 * focus.radius {
                if i+1 < count || !xyz.isEmpty { continue }
            }
            let p = SIMD3<Double>(sample.center)
            let axes = simd_float3x3(sample.rotation)
            let offset = UInt32(xyz.count)
            for j in 0..<3 {
                let length = max(minimum, Double(sample.sigma[j]) * sqrt(Double(sample.opacity)))
                let d = SIMD3<Double>(axes[j]) * length
                xyz.append(p + d)
                xyz.append(p - d)
            }
            let c = SIMD3<Double>(sample.baseColor)
            func channel(_ x: Double) -> Int { min(3, Int(x * 4)) }
            let key = channel(c.x) * 16 + channel(c.y) * 4 + channel(c.z)
            if palette[key] == nil {
                palette[key] = sums.count
                sums.append(.zero)
                weights.append(0)
            }
            let slot = palette[key]!
            sums[slot] += c
            weights[slot] += 1
            let ring: [UInt32] = [0, 2, 1, 3, 0]
            for j in 0..<4 {
                let a = offset + ring[j], b = offset + ring[j+1]
                indices += [a,b,offset+4, b,a,offset+5]
                slots += [UInt32(slot), UInt32(slot)]
            }
        }
        let mesh = try MeshHandle.buildFromRaw(id: id, positions: xyz,
            faceCornerCounts: .init(repeating: 3, count: slots.count),
            faceVertexIndices: indices, faceMaterialSlots: slots).get().mesh
        return (mesh, sums.indices.map { sums[$0] / weights[$0] })
    }
}
