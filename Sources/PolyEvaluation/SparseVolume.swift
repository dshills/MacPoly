import Foundation
import PolyCore
import PolyGeometry
import simd

/// One active value per ascending X-major linear index. Vector samples are
/// interleaved XYZ. Inactive voxels and the exterior are zero.
public struct SparseVolumeGrid: Codable, Equatable, Sendable {
    public var units: String
    public var components: Int
    public var indices: [Int] = []
    public var values: [Float] = []
}

public struct SparseVolume: Codable, Equatable, Sendable {
    public var version = 1
    public var frame, resolution: Int
    /// World locations of sample (0,0,0) and the uniform grid pitch in metres.
    public var origin: SIMD3<Double>
    public var spacing: Double
    public var grids: [String: SparseVolumeGrid]

    public func validate() throws {
        guard version == 1, (0...10_000_000).contains(frame), (1...96).contains(resolution),
              (1e-6...1024).contains(spacing), simd_length_squared(origin) <= 1e14,
              (1...16).contains(grids.count) else { throw SimulationCacheError("Invalid sparse grid metadata.") }
        let count = resolution*resolution*resolution
        for (name, grid) in grids {
            guard (1...128).contains(name.utf8.count), !name.utf8.contains(0),
                  (1...128).contains(grid.units.utf8.count), [1,3].contains(grid.components),
                  grid.indices.count <= count, grid.values.count == grid.indices.count * grid.components,
                  grid.values.allSatisfy(\.isFinite) else {
                throw SimulationCacheError("Invalid sparse grid dimensions, units or components.")
            }
            var last = -1
            for index in grid.indices {
                guard index > last && index < count else { throw SimulationCacheError("Invalid volume index.") }
                last = index
            }
        }
    }

    public static func read(from url: URL) throws -> Self {
        guard url.isFileURL, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 128 << 20 else { throw SimulationCacheError("Volume file exceeds the import budget.") }
        let volume = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url, options: .mappedIfSafe))
        try volume.validate()
        return volume
    }

    public func write(to url: URL) throws {
        try validate()
        guard url.isFileURL, url.pathExtension.lowercased() != "vdb" else {
            throw SimulationCacheError("Write a local .mpvolume and use the OpenVDB exchange adapter.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public func scalar(_ name: String) throws -> [Float] {
        try validate()
        guard let g = grids[name], g.components == 1 else {
            throw SimulationCacheError("Missing scalar volume grid \(name).")
        }
        var result = [Float](repeating: 0, count: resolution*resolution*resolution)
        for (j,index) in g.indices.enumerated() { result[index] = g.values[j] }
        return result
    }
}

public extension FluidState {
    func volume() throws -> SparseVolume {
        try validate()
        return try SparseVolume.fromCells(packed, frame: frame, resolution: settings.resolution,
                                          origin: settings.origin, spacing: settings.cellSize,
                                          gas: settings.medium == .gas)
    }
}

extension SparseVolume {
    static func fromCells(_ packed: Data, frame: Int, resolution n: Int, origin: SIMD3<Double>,
                          spacing: Double, gas: Bool) throws -> Self {
        guard (1...96).contains(n), packed.count == n*n*n*MemoryLayout<PGFluidCell>.stride else {
            throw SimulationCacheError("Invalid fluid voxel buffer.")
        }
        var density = SparseVolumeGrid(units: "fraction", components: 1)
        var temperature = SparseVolumeGrid(units: "K above ambient", components: 1)
        var fuel = SparseVolumeGrid(units: "relative", components: 1)
        var flame = SparseVolumeGrid(units: "relative", components: 1)
        var velocity = SparseVolumeGrid(units: "m/s", components: 3)
        packed.withUnsafeBytes { bytes in
            let cells = bytes.bindMemory(to: PGFluidCell.self)
            for i in cells.indices {
                let cell = cells[i]
                if cell.density > 0 {
                    density.indices.append(i)
                    density.values.append(cell.density)
                }
                if cell.heat > 0 {
                    temperature.indices.append(i)
                    temperature.values.append(cell.heat * 100)
                }
                if cell.fuel > 0 {
                    fuel.indices.append(i)
                    fuel.values.append(cell.fuel)
                }
                if cell.flame > 0 {
                    flame.indices.append(i)
                    flame.values.append(cell.flame)
                }
                // Interpolate staggered face velocities onto voxel centers.
                let vx = (cell.vx + (i % n == 0 ? 0 : cells[i-1].vx)) * 0.5
                let vy = (cell.vy + (i / n % n == 0 ? 0 : cells[i-n].vy)) * 0.5
                let vz = (cell.vz + (i / (n*n) == 0 ? 0 : cells[i-n*n].vz)) * 0.5
                if vx != 0 || vy != 0 || vz != 0 {
                    velocity.indices.append(i)
                    velocity.values.append(contentsOf: [vx,vy,vz])
                }
            }
        }
        if gas { density.units = "relative" }
        let result = SparseVolume(frame: frame, resolution: n, origin: origin + spacing*0.5,
                                  spacing: spacing, grids: ["density":density, "temperature":temperature,
                                                            "fuel":fuel, "flame":flame, "velocity":velocity])
        try result.validate()
        return result
    }
}
