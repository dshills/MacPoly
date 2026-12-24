import CoreGraphics
import Foundation
import ImageIO
import PolyGeometry
import simd

/// The brightness of a picture as numbers, exactly as the file stores it. A 16-bit file keeps all of its steps.
public final class HeightPicture: Sendable {
    public let width: Int
    public let height: Int
    private let pixels: [Float]

    init(width: Int, height: Int, pixels: [Float]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    // NSCache can be used from every thread.
    private nonisolated(unsafe) static let recent = NSCache<NSString, HeightPicture>()

    /// Decoded once while it is in use.
    public static func of(_ image: ImageResource) throws -> HeightPicture {
        let key = image.sha256 as NSString
        if let known = recent.object(forKey: key) { return known }
        let made = try HeightPicture(decoding: image)
        recent.totalCostLimit = 512 << 20
        recent.setObject(made, forKey: key, cost: made.pixels.count * 4)
        return made
    }

    private init(decoding image: ImageResource) throws {
        let failure = PolyCoreError.invalidOperation("The picture \"\(image.name)\" cannot be read. Choose another one.")
        guard !image.isMissingOrCorrupt, let source = CGImageSourceCreateWithData(image.encodedBytes as CFData, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil), picture.width <= 16_384, picture.height <= 16_384 else { throw failure }
        let gray = picture.colorSpace?.model == .monochrome, parts = gray ? 1 : 4
        // Drawing into the picture's own color space changes no value.
        guard let space = gray ? picture.colorSpace : (picture.colorSpace?.model == .rgb ? picture.colorSpace : CGColorSpace(name: CGColorSpace.sRGB)) else { throw failure }
        let width = picture.width, height = picture.height
        var raw = [Float](repeating: 0, count: width * height * parts)
        let info = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            | (gray ? CGImageAlphaInfo.none : .premultipliedLast).rawValue
        let drawn = raw.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 32,
                                          bytesPerRow: width * parts * 4, space: space, bitmapInfo: info) else { return false }
            context.interpolationQuality = .none
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw failure }
        self.width = width
        self.height = height
        pixels = gray ? raw : (0..<raw.count / 4).map { (raw[$0 * 4] + raw[$0 * 4 + 1] + raw[$0 * 4 + 2]) / 3 }
    }

    /// Repeats past the edges. `v` counts up from the bottom, as UV maps do. The curve through the pixels is smooth, so
    /// a finely divided surface shows no facets between them.
    public func value(u: Double, v: Double) -> Double {
        let x = (u - floor(u)) * Double(width) - 0.5, y = (1 - (v - floor(v))) * Double(height) - 0.5
        guard x.isFinite, y.isFinite else { return 0 }
        let x0 = Int(floor(x)), y0 = Int(floor(y))
        let a = Self.spline(x - floor(x)), b = Self.spline(y - floor(y))
        var sum = 0.0
        for j in 0..<4 {
            let row = Self.wrapped(y0 + j - 1, height) * width
            var line = 0.0
            for i in 0..<4 { line += a[i] * Double(pixels[row + Self.wrapped(x0 + i - 1, width)]) }
            sum += b[j] * line
        }
        return min(1, max(0, sum))
    }

    private static func wrapped(_ i: Int, _ n: Int) -> Int { ((i % n) + n) % n }

    private static func spline(_ t: Double) -> SIMD4<Double> {
        let t2 = t * t, t3 = t2 * t
        return SIMD4(-t + 2 * t2 - t3, 2 - 5 * t2 + 3 * t3, t + 4 * t2 - 3 * t3, t3 - t2) * 0.5
    }

    /// The brightness at every vertex, in mesh order. Where a seam gives a vertex several places in the picture it takes the middle.
    public func values(on mesh: MeshHandle, uvLayer: UInt32?, repeats: Double = 1) throws -> [Double] {
        guard let uv = mesh.uvCoordinates(layerID: uvLayer), mesh.faceCount > 0 else {
            throw PolyCoreError.invalidOperation("The picture needs a UV map on this mesh. Unwrap it, or choose another map.")
        }
        let corners = mesh.corners
        let samples = ParallelWork.map(count: (uv.count + 8191) / 8192) { block in
            (block * 8192..<min((block + 1) * 8192, uv.count)).map { self.value(u: Double(uv[$0].x) * repeats, v: Double(uv[$0].y) * repeats) }
        }.joined()
        var sums = [Double](repeating: 0, count: mesh.vertexCount), counts = [Double](repeating: 0, count: mesh.vertexCount)
        for (corner, sample) in zip(corners, samples) {
            let i = Int(pg_mesh_vertex_index(mesh.rawRef, corner.vertexID))
            guard i < sums.count else { continue }
            sums[i] += sample
            counts[i] += 1
        }
        return zip(sums, counts).map { $1 > 0 ? $0 / $1 : 0 }
    }
}

public extension MeshHandle {
    /// One unit direction for each vertex, weighted by the faces around it.
    func smoothNormals() -> [SIMD3<Double>] {
        let points = vertices.map { SIMD3<Double>(pgVec3d: $0.position) }, corners = corners
        var sums = [SIMD3<Double>](repeating: .zero, count: points.count)
        for face in faces {
            let start = Int(face.cornerStart), indices = (start..<start + Int(face.cornerCount)).map { Int(pg_mesh_vertex_index(rawRef, corners[$0].vertexID)) }
            guard indices.count >= 3 else { continue }
            var normal = SIMD3<Double>.zero
            for k in 1..<indices.count - 1 {
                normal += simd_cross(points[indices[k]] - points[indices[0]], points[indices[k + 1]] - points[indices[0]])
            }
            for i in indices { sums[i] += normal }
        }
        return sums.map { let size = simd_length($0); return size > 1e-300 ? $0 / size : SIMD3(0, 1, 0) }
    }
}
