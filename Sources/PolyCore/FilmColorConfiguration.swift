import CryptoKit
import Foundation
import simd

/// A portable, pinned OCIO display processor sampled by Scripts/Parity/film_color.py.
/// The film stays in linear Rec.709. The LUT is applied only to display RGB.
public struct FilmColorConfiguration: Codable, Hashable, Sendable {
    public let version: Int
    public let workingSpace: String
    public let display: String
    public let view: String
    public let look: String
    public let configDigest: String
    public let dependencyDigests: [String: String]
    public let roles: [String: String]
    public var exposure: Double
    public let dimension: Int
    public let cube: Data
    public let cubeDigest: String

    public static func load(from url: URL) throws -> Self {
        let attrs = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = attrs.fileSize, size <= 8_388_608 else { throw invalid }
        let config = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try config.validate()
        return config
    }

    private static var invalid: PolyCoreError {
        .invalidOperation("Invalid display processor. Check its version, roles, cube, digests and exposure.")
    }

    public func validate() throws {
        func digest(_ s: String) -> Bool {
            s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard version == 1, [17, 33, 65].contains(dimension), cube.count == 12 * dimension * dimension * dimension,
              (-32...32).contains(exposure), workingSpace == "Linear Rec.709",
              !display.isEmpty, !view.isEmpty, roles["scene_linear"] != nil, roles["data"] != nil,
              roles.count <= 256, dependencyDigests.count <= 256, digest(configDigest),
              dependencyDigests.values.allSatisfy(digest),
              ([display, view, look] + roles.keys + roles.values + dependencyDigests.keys).allSatisfy({ $0.utf8.count <= 1024 }),
              SHA256.hash(data: cube).hexText == cubeDigest else { throw Self.invalid }
        try cube.withUnsafeBytes { data in
            for offset in stride(from: 0, to: data.count, by: 4) {
                guard data.loadUnaligned(fromByteOffset: offset, as: Float.self).isFinite else { throw Self.invalid }
            }
        }
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public var metadata: [String: String] {
        func json(_ values: [String: String]) -> String {
            let bytes = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys, .withoutEscapingSlashes])
            return bytes.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        }
        return ["macpoly/workingSpace": workingSpace, "macpoly/display": display, "macpoly/view": view,
                "macpoly/look": look, "macpoly/exposure": String(exposure), "macpoly/ocioConfigSHA256": configDigest,
                "macpoly/ocioLUTSHA256": cubeDigest, "macpoly/ocioDependencies": json(dependencyDigests),
                "macpoly/ocioRoles": json(roles)]
    }

    public func displayRGB(_ linear: SIMD3<Float>) -> SIMD3<Float> {
        cube.withUnsafeBytes { transform(linear, data: $0, gain: exp2f(Float(exposure))) }
    }

    /// Input is scene-linear, output is straight display RGBA. Scalar passes
    /// and alpha are never sent through a transfer function.
    public func displayRGBA8(_ pixels: [SIMD4<Float>], premultiplied: Bool, dither: FineDither? = nil) -> [UInt8] {
        convert(count: pixels.count, premultiplied: premultiplied, dither: dither) { pixels[$0] }
    }

    /// Convert premultiplied RGBA16F or RGBA32F readback, including row padding.
    /// The caller retains the immutable source until the synchronous conversion returns.
    public func displayRGBA8(linearRows source: UnsafeRawBufferPointer, width: Int, height: Int,
                             rowBytes: Int, halfPrecision: Bool, dither: FineDither? = nil) -> [UInt8] {
        let stride = halfPrecision ? 8 : 16
        guard width > 0, height > 0, width <= rowBytes / stride, height <= source.count / rowBytes else { return [] }
        // All workers read the same immutable buffer and join before returning.
        nonisolated(unsafe) let rows = source
        if halfPrecision {
            return convert(count: width * height, premultiplied: true, dither: dither) { i in
                let offset = i / width * rowBytes + i % width * 8
                return SIMD4<Float>(rows.loadUnaligned(fromByteOffset: offset, as: SIMD4<Float16>.self))
            }
        }
        return convert(count: width * height, premultiplied: true, dither: dither) { i in
            let offset = i / width * rowBytes + i % width * 16
            return rows.loadUnaligned(fromByteOffset: offset, as: SIMD4<Float>.self)
        }
    }

    private func convert(count: Int, premultiplied: Bool, dither: FineDither?,
                         read: @escaping @Sendable (Int) -> SIMD4<Float>) -> [UInt8] {
        guard count > 0 else { return [] }
        let gain = exp2f(Float(exposure))
        return [UInt8](unsafeUninitializedCapacity: count * 4) { storage, initialized in
            // Each synchronous worker writes four bytes per pixel in its own
            // disjoint range. Never dispatch an individual row or small tile.
            nonisolated(unsafe) let bytes = storage.baseAddress!
            let chunk = 16384
            let process: @Sendable (Int) -> Void = { block in
                cube.withUnsafeBytes { data in
                    let start = block * chunk
                    for i in start..<min(start + chunk, count) {
                        let pixel = read(i)
                        var rgb = SIMD3(pixel.x, pixel.y, pixel.z)
                        if premultiplied { rgb = pixel.w > 0 ? rgb / pixel.w : .zero }
                        let result = transform(rgb, data: data, gain: gain)
                        let p = i * 4, shift = dither?.shift(i) ?? 0
                        bytes[p] = ColorService.linearToUInt8(result.x, shift: shift)
                        bytes[p+1] = ColorService.linearToUInt8(result.y, shift: shift)
                        bytes[p+2] = ColorService.linearToUInt8(result.z, shift: shift)
                        bytes[p+3] = ColorService.linearToUInt8(pixel.w)
                    }
                }
            }
            if count <= chunk { process(0) }
            else { DispatchQueue.concurrentPerform(iterations: (count + chunk - 1) / chunk, execute: process) }
            initialized = count * 4
        }
    }

    // Signed asinh shaper gives dense coverage around zero. Tetrahedral
    // interpolation follows the neutral diagonal and samples four vertices.
    private func transform(_ linear: SIMD3<Float>, data: UnsafeRawBufferPointer, gain: Float) -> SIMD3<Float> {
        let n = dimension
        guard [17,33,65].contains(n), data.count == n*n*n*12, gain.isFinite else { return .zero }
        func axis(_ value: Float) -> (Int, Float) {
            let x = value.isFinite ? value : 0
            let t = min(1, max(0, 0.25 + asinhf(x * gain * 100) / 16)) * Float(n-1)
            let i = min(n-2, Int(t))
            return (i, t-Float(i))
        }
        let (x, fx) = axis(linear.x), (y, fy) = axis(linear.y), (z, fz) = axis(linear.z)
        let base = x + n * (y + n*z)
        var high = (fx, 1), mid = (fy, n), low = (fz, n*n)
        if high.0 < mid.0 { swap(&high, &mid) }
        if mid.0 < low.0 { swap(&mid, &low) }
        if high.0 < mid.0 { swap(&high, &mid) }
        func sample(_ index: Int) -> SIMD3<Float> {
            let offset = index * 12
            return SIMD3(data.loadUnaligned(fromByteOffset: offset, as: Float.self),
                         data.loadUnaligned(fromByteOffset: offset+4, as: Float.self),
                         data.loadUnaligned(fromByteOffset: offset+8, as: Float.self))
        }
        let p = sample(base), q = sample(base + high.1)
        let r = sample(base + high.1 + mid.1), s = sample(base + n*n+n+1)
        return p + (q-p) * high.0 + (r-q) * mid.0 + (s-r) * low.0
    }
}
