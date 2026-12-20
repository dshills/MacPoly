import Foundation
import PolyGeometry
import simd

public struct TileBake: Sendable {
    public let rgba8: Data
    public let tile: Int
    public let width: Int
    public let height: Int
    public let covered: Int
    public let misses: Int
    public let overlaps: Int
    public let fallbacks: Int
    public let degenerateTriangles: Int
    public let marginPixels: Int

    public func image(name: String) throws -> ImageResource {
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: rgba8, width: width, height: height,
                                                 isSRGB: false, preserveAlpha: false).get()
        return ImageResource(name: name, format: .png, width: width, height: height, encodedBytes: png)
    }
}

public extension MeshHandle {
    /// Bake data into an individual UDIM using that map's tangent basis.
    /// Cage positions are in target space. Misses stay neutral unless fallback is requested.
    func bakeTile(from source: MeshHandle, highToLow: simd_double4x4 = matrix_identity_double4x4,
                  mapType: BakeMapType, width: Int, height: Int, tile: Int = 1001,
                  uvLayerID: UInt32? = nil, cage: MeshHandle? = nil, cageDistance: Double = 0.15,
                  aoSamples: Int = 32, margin: Int = 4, closestFallback: Bool = false) throws -> TileBake {
        guard (1001...2000).contains(tile), (16...8192).contains(width), (16...8192).contains(height),
              (0...64).contains(margin), (1...256).contains(aoSamples) else {
            throw PolyCoreError.invalidOperation("Check the tile, dimensions, samples and margin.")
        }
        let target = try settingRenderUVLayer(uvLayerID ?? renderUVLayerID)
        var buffer = PGByteBuffer()
        var diagnostics = PGDiagnosticList()
        var stats = PGBakeCoverage()
        defer {
            pg_byte_buffer_free(&buffer)
            pg_diagnostic_list_free(&diagnostics)
            withExtendedLifetime((target, source, cage)) {}
        }
        let status = pg_bake_udim(target.rawRef, source.rawRef, highToLow.pgMat4d, mapType.pgMapType,
                                  UInt32(width), UInt32(height), cageDistance, UInt32(aoSamples),
                                  UInt32(margin), UInt32(tile), cage?.rawRef, closestFallback, &stats,
                                  &buffer, &diagnostics)
        guard status == PG_OK, buffer.size == width * height * 4, let ptr = buffer.data else {
            throw makeGeometryError(status, diagnostics: extractDiagnostics(diagnostics), fallback: "Tile bake failed.")
        }
        return TileBake(rgba8: Data(bytes: ptr, count: buffer.size), tile: tile, width: width, height: height,
                        covered: Int(stats.coveredPixels), misses: Int(stats.missedPixels),
                        overlaps: Int(stats.overlappingPixels), fallbacks: Int(stats.fallbackPixels),
                        degenerateTriangles: Int(stats.degenerateTriangles), marginPixels: Int(stats.marginPixels))
    }
}

public struct TileBakeBatch: Sendable {
    public let base: ImageResource
    public let additionalTiles: [Int: ImageResource]?
    public let covered, misses, overlaps, degenerateTriangles: Int

    /// Process one tile at a time. Only encoded results survive to the next tile.
    public init(target: MeshHandle, source: MeshHandle, highToLow: simd_double4x4,
                name: String, map: BakeMapType, resolution: Int, cage: MeshHandle? = nil,
                cageDistance: Double = 0.15, aoSamples: Int = 32, margin: Int = 4,
                tiles: [Int] = [1001]) throws {
        guard (16...4096).contains(resolution), tiles.contains(1001),
              Set(tiles).count == tiles.count, tiles.count <= 16 else {
            throw PolyCoreError.invalidOperation("Choose 1–16 distinct tiles including 1001 and a resolution up to 4096.")
        }
        var output: [Int: ImageResource] = [:]
        var covered = 0, misses = 0, overlaps = 0, collapsed = 0
        let lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: resolution * resolution * 24),
                                                       priority: .foreground)
        defer { lease.release() }
        for tile in tiles.sorted() {
            try Task.checkCancellation()
            let result = try target.bakeTile(from: source, highToLow: highToLow, mapType: map,
                                             width: resolution, height: resolution, tile: tile,
                                             uvLayerID: target.activeUVLayerID, cage: cage,
                                             cageDistance: cageDistance, aoSamples: aoSamples, margin: margin)
            covered += result.covered
            misses += result.misses
            overlaps += result.overlaps
            collapsed = max(collapsed, result.degenerateTriangles)
            output[tile] = try result.image(name: "\(name)_\(map.displayName).\(tile).png")
        }
        guard covered > 0, let base = output.removeValue(forKey: 1001) else {
            throw PolyCoreError.invalidOperation("No UV coverage on the selected tiles. Check the active edit map.")
        }
        self.base = base
        self.additionalTiles = output.isEmpty ? nil : output
        self.covered = covered
        self.misses = misses
        self.overlaps = overlaps
        self.degenerateTriangles = collapsed
    }
}
