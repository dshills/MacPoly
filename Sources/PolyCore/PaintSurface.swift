import Foundation
import PolyGeometry
import simd

/// The camera of a canvas, in points with Y down.
public struct PaintView: Sendable {
    public let size: SIMD2<Double>
    /// Rows that give x·w, y·w and w of a world position.
    let rows: [SIMD4<Double>]
    private let inverse: simd_double4x4
    /// Unit vectors in the world.
    public let right, up: SIMD3<Double>

    /// `viewProjection` maps world positions to clip space, with depth from 0 to 1 in either order.
    public init?(viewProjection m: simd_double4x4, size: SIMD2<Double>) {
        guard size.x > 0, size.y > 0, abs(m.determinant) > 0, m.determinant.isFinite else { return nil }
        let t = m.transpose
        rows = [(t[0] + t[3]) * (size.x / 2), (t[3] - t[1]) * (size.y / 2), t[3]]
        self.size = size
        inverse = m.inverse
        let r = SIMD3(t[0].x, t[0].y, t[0].z), u = SIMD3(t[1].x, t[1].y, t[1].z)
        guard simd_length(r) > 0, simd_length(u) > 0 else { return nil }
        right = simd_normalize(r)
        up = simd_normalize(u)
    }

    public func ray(at p: SIMD2<Double>) -> (origin: SIMD3<Double>, direction: SIMD3<Double>)? {
        func point(_ z: Double) -> SIMD3<Double>? {
            let q = inverse * SIMD4(p.x / size.x * 2 - 1, 1 - p.y / size.y * 2, z, 1)
            guard abs(q.w) > 1e-300 else { return nil }
            let v = SIMD3(q.x, q.y, q.z) / q.w
            return v.x.isFinite && v.y.isFinite && v.z.isFinite ? v : nil
        }
        // Half depth exists for every projection, also one with its far plane at infinity.
        guard let a = point(0.25), let b = point(0.75) else { return nil }
        // Depth can run either way. The eye side is where w is smaller, or z for a parallel view.
        let wa = simd_dot(rows[2], SIMD4(a, 1)), wb = simd_dot(rows[2], SIMD4(b, 1))
        let forwards = abs(wa - wb) > 1e-9 * max(abs(wa), abs(wb)) ? wa < wb : true
        let direction = simd_normalize(forwards ? b - a : a - b)
        guard direction.x.isFinite else { return nil }
        if abs(wa - wb) > 1e-9 * max(abs(wa), abs(wb)) {
            // Back to the eye, so that nothing near it is missed.
            let near = forwards ? a : b, w = min(wa, wb), step = abs(wb - wa) / simd_length(b - a)
            return (near - direction * (w / step), direction)
        }
        return ((forwards ? a : b) - direction * simd_length(b - a) * 4, direction)
    }

    /// Position on screen, or nil behind the camera.
    public func project(_ p: SIMD3<Double>) -> SIMD2<Double>? {
        let q = SIMD4(p, 1), w = simd_dot(rows[2], q)
        return w > 1e-12 ? SIMD2(simd_dot(rows[0], q), simd_dot(rows[1], q)) / w : nil
    }

    /// World length of one point at this place.
    public func pointLength(at p: SIMD3<Double>) -> Double {
        let across = simd_dot(rows[0], SIMD4(right, 0)) - simd_dot(rows[2], SIMD4(right, 0)) * size.x / 2
        return max(1e-12, abs(simd_dot(rows[2], SIMD4(p, 1)) / across))
    }

    /// Rows for positions around `origin` that give the place in a picture instead, by an affine map of the screen.
    func kernelRows(origin: SIMD3<Double>, u: SIMD3<Double> = [1, 0, 0], v: SIMD3<Double> = [0, 1, 0]) -> [Float] {
        let q = SIMD4(origin, 1)
        return [rows[0] * u.x + rows[1] * u.y + rows[2] * u.z, rows[0] * v.x + rows[1] * v.y + rows[2] * v.z, rows[2]].flatMap { r in
            [Float(r.x), Float(r.y), Float(r.z), Float(simd_dot(r, q))]
        }
    }
}

/// A picture held as RGBA8 with straight alpha.
public struct PaintPicture: Sendable, Hashable {
    public let name: String
    public let width, height: Int
    let bytes: [UInt8]
    public var rgba: [UInt8] { bytes }

    public init?(name: String, width: Int, height: Int, rgba bytes: [UInt8]) {
        guard (1...4096).contains(width), (1...4096).contains(height), bytes.count == width * height * 4 else { return nil }
        self.name = name; self.width = width; self.height = height; self.bytes = bytes
    }

    /// Pictures beyond 2048 pixels are reduced, which keeps every dab quick.
    public init(_ image: ImageResource) throws {
        guard !image.isMissingOrCorrupt, let rgba = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: true), rgba.width > 0 else {
            throw PolyCoreError.invalidOperation("The picture ‘\(image.name)’ could not be read.")
        }
        let step = max(1, (max(rgba.width, rgba.height) + 2047) / 2048)
        name = image.name
        guard step > 1 else { width = rgba.width; height = rgba.height; bytes = rgba.bytes; return }
        let w = rgba.width / step, h = rgba.height / step
        guard w > 0, h > 0 else { throw PolyCoreError.invalidOperation("The picture ‘\(image.name)’ is too narrow.") }
        var made = [UInt8](repeating: 0, count: w * h * 4)
        rgba.bytes.withUnsafeBufferPointer { source in
            for y in 0..<h {
                for x in 0..<w {
                    var sum = SIMD4<Int>.zero
                    for dy in 0..<step { for dx in 0..<step {
                        let i = ((y * step + dy) * rgba.width + x * step + dx) * 4
                        let a = Int(source[i + 3])
                        sum &+= SIMD4(Int(source[i]) * a, Int(source[i + 1]) * a, Int(source[i + 2]) * a, a)
                    } }
                    let i = (y * w + x) * 4
                    if sum.w > 0 { for k in 0..<3 { made[i + k] = UInt8(sum[k] / sum.w) } }
                    made[i + 3] = UInt8(sum.w / (step * step))
                }
            }
        }
        width = w; height = h; bytes = made
    }

    func withKernel<T>(_ body: (PGPaintPicture) throws -> T) rethrows -> T {
        try bytes.withUnsafeBufferPointer { try body(PGPaintPicture(pixels: $0.baseAddress, width: UInt32(width), height: UInt32(height))) }
    }
}

/// One mesh in the world, ready to be painted by position.
public final class PaintSurface: @unchecked Sendable {
    let session: PGPaintSessionRef
    public let width, height: Int
    public let isTiled: Bool
    public let transform: simd_double4x4
    private let lock = NSLock()
    private var prepared: [Int: [Int]] = [:]

    public struct Hit: Sendable {
        public let point, normal: SIMD3<Double>
        public let faceID: UInt64
        public let slot: Int
        /// UDIM number, or nil where the surface has no place in the map.
        public let tile: Int?
        public let x, y: Int
        public let texelSize: Double
        let triangle: UInt32
    }

    /// Reads the shape, so call it away from the main thread for large meshes. Uses the render UV map.
    public init(mesh: MeshHandle, transform: simd_double4x4, width: Int, height: Int, isTiled: Bool) throws {
        guard (1...8192).contains(width), (1...8192).contains(height) else { throw PolyCoreError.invalidOperation("Choose a map size up to 8192.") }
        var setup = PGPaintSetup()
        setup.transform = transform.pgMat4d
        setup.width = UInt32(width); setup.height = UInt32(height)
        setup.margin = UInt32(min(7, max(2, max(width, height) / 256)))
        setup.tiled = isTiled
        var made: PGPaintSessionRef?
        let status = withExtendedLifetime(mesh) { pg_paint_begin(mesh.rawRef, &setup, &made) }
        guard status == PG_OK, let made else {
            throw makeGeometryError(status, diagnostics: [], fallback: "The surface could not be prepared for painting.")
        }
        session = made
        self.width = width; self.height = height; self.isTiled = isTiled; self.transform = transform
    }
    deinit { pg_paint_end(session) }

    /// Tiles that the faces of a slot reach. Heavy the first time.
    @discardableResult
    public func prepare(slot: Int, isCancelled: @Sendable () -> Bool = { false }) throws -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        if let ready = prepared[slot] { return ready }
        guard let number = UInt32(exactly: slot) else { throw PolyCoreError.invalidOperation("There is no such material slot.") }
        var count = 0
        var numbers = [UInt32](repeating: 0, count: 1000)
        let status = pg_paint_tiles(session, number, &numbers, numbers.count, &count)
        guard status == PG_OK else {
            throw PolyCoreError.invalidOperation("These tiles need too much memory to paint. Use a smaller map size.")
        }
        let tiles = numbers.prefix(count).map(Int.init)
        let rows = (height + PaintBlock.side - 1) / PaintBlock.side
        _ = paintParallel(tiles.count * rows) { i in
            isCancelled() ? PG_OK : pg_paint_prepare(session, number, UInt32(tiles[i / rows]), UInt32(i % rows))
        }
        if isCancelled() { throw CancellationError() }
        prepared[slot] = tiles
        return tiles
    }

    public func hit(origin: SIMD3<Double>, direction: SIMD3<Double>) -> Hit? {
        let h = pg_paint_raycast(session, PGVec3d(origin), PGVec3d(direction))
        guard h.hit else { return nil }
        return Hit(point: SIMD3(h.point.x, h.point.y, h.point.z), normal: SIMD3(h.normal.x, h.normal.y, h.normal.z), faceID: h.faceID,
                   slot: Int(h.slot), tile: h.tile == 0 ? nil : Int(h.tile), x: Int(h.x), y: Int(h.y), texelSize: h.texelSize, triangle: h.triangle)
    }

    /// Texels of some part of the surface.
    final class Patch: @unchecked Sendable {
        private let raw: PGPaintPatchRef
        private let surface: PaintSurface
        let origin: SIMD3<Double>
        let places: [PaintPlace]
        fileprivate init(_ raw: PGPaintPatchRef, _ surface: PaintSurface) {
            self.raw = raw
            self.surface = surface
            var blocks: UnsafePointer<PGPaintBlock>?
            var origin = PGVec3d()
            let count = pg_paint_patch_blocks(raw, &blocks, &origin)
            self.origin = SIMD3(origin.x, origin.y, origin.z)
            places = (0..<count).map { PaintPlace(blocks![$0]) }
        }
        deinit { pg_paint_patch_release(raw) }
        /// Returns how many texels belong to the patch.
        func read(_ i: Int, into texels: UnsafeMutablePointer<PGPaintTexel>) -> Int { pg_paint_patch_read(raw, i, texels) }
    }

    private func patch(_ status: PGStatus, _ made: PGPaintPatchRef?) throws -> Patch {
        guard status == PG_OK, let made else {
            throw makeGeometryError(status, diagnostics: [], fallback: "This part of the surface could not be read.")
        }
        return Patch(made, self)
    }
    func near(slot: Int, center: SIMD3<Double>, normal: SIMD3<Double>, radius: Double) throws -> Patch {
        var made: PGPaintPatchRef?
        return try patch(pg_paint_near(session, UInt32(slot), PGVec3d(center), PGVec3d(normal), radius, &made), made)
    }
    func faces(_ ids: Set<UInt64>?, slot: Int) throws -> Patch {
        var made: PGPaintPatchRef?
        let list = ids.map(Array.init)
        return try patch(pg_paint_faces(session, UInt32(slot), list, list?.count ?? 0, &made), made)
    }
    func island(_ hit: Hit) throws -> Patch {
        var made: PGPaintPatchRef?
        return try patch(pg_paint_island(session, hit.triangle, &made), made)
    }
    /// Turns connected marks from 1 into 2, starting at a hit.
    func flood(_ marks: inout [UInt8], tiles: [Int], from hit: Hit) throws {
        guard let tile = hit.tile, marks.count == tiles.count * width * height else {
            throw PolyCoreError.invalidOperation("This place has no texture coordinates.")
        }
        let status = pg_paint_flood(session, UInt32(hit.slot), tiles.map(UInt32.init), tiles.count, UInt32(tile), UInt32(hit.x), UInt32(hit.y), &marks)
        guard status == PG_OK else { throw makeGeometryError(status, diagnostics: [], fallback: "The connected area could not be found.") }
    }

    /// The same place on the other side of the object.
    func mirrored(point: SIMD3<Double>, normal: SIMD3<Double>, across: SIMD3<Double>) -> (point: SIMD3<Double>, normal: SIMD3<Double>, across: SIMD3<Double>)? {
        guard abs(transform.determinant) > 0 else { return nil }
        let m = transform * simd_double4x4(diagonal: [-1, 1, 1, 1]) * transform.inverse
        let p = m * SIMD4(point, 1), a = m * SIMD4(across, 0), n = m.inverse.transpose * SIMD4(normal, 0)
        return (SIMD3(p.x, p.y, p.z), simd_normalize(SIMD3(n.x, n.y, n.z)), simd_normalize(SIMD3(a.x, a.y, a.z)))
    }
}

extension PGVec3d {
    init(_ v: SIMD3<Double>) { self.init(x: v.x, y: v.y, z: v.z) }
}
