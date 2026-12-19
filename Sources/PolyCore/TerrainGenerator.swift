import Foundation
import simd

// MARK: - V2.6 Procedural Multi-Biome Terrain & Landscape Generator

public enum TerrainStyle: String, CaseIterable, Codable, Sendable, Hashable {
    case alpinePeaks
    case canyonMesa
    case rollingHills
    case volcanicCrater

    public var displayName: String {
        switch self {
        case .alpinePeaks: return "Alpine Peaks"
        case .canyonMesa: return "Canyon Mesa"
        case .rollingHills: return "Rolling Hills"
        case .volcanicCrater: return "Volcanic Crater"
        }
    }
}

public enum TerrainGenerator {

    /// Generates a deterministic multi-biome 3D terrain mesh with slope- & elevation-classified material slots:
    /// - Slot 0: Valley Meadow / Soil
    /// - Slot 1: Steep Rock / Cliff
    /// - Slot 2: High Summit Snow / Rim
    public static func generate(
        id: MeshID = MeshID(),
        style: TerrainStyle = .alpinePeaks,
        width: Double = 14.0,
        depth: Double = 14.0,
        maxHeight: Double = 3.2,
        resolution: Int = 64,
        seed: UInt32 = 421,
        skirtBase: Bool = true
    ) throws -> MeshHandle {
        let w = max(1.0, width)
        let d = max(1.0, depth)
        let maxH = max(0.1, maxHeight)
        let res = max(8, min(160, resolution))

        func hash2(_ ix: Int, _ iz: Int, _ s: UInt32) -> Double {
            var h = UInt64(bitPattern: Int64(ix)) &* 374761393
            h &+= UInt64(bitPattern: Int64(iz)) &* 668265263
            h ^= UInt64(s) &* 1274126177
            h = (h ^ (h >> 13)) &* 1274126177
            h ^= (h >> 16)
            return Double(h & 0xFFFFFF) / Double(0xFFFFFF)
        }

        func valueNoise2D(_ x: Double, _ z: Double, _ s: UInt32) -> Double {
            let fx = floor(x), fz = floor(z)
            let ix = Int(fx), iz = Int(fz)
            let tx = x - fx, tz = z - fz
            let u = tx * tx * (3.0 - 2.0 * tx)
            let v = tz * tz * (3.0 - 2.0 * tz)
            let a = hash2(ix, iz, s)
            let b = hash2(ix + 1, iz, s)
            let c = hash2(ix, iz + 1, s)
            let dd = hash2(ix + 1, iz + 1, s)
            return (a + (b - a) * u) + ((c + (dd - c) * u) - (a + (b - a) * u)) * v
        }

        func fbm(_ x: Double, _ z: Double, octaves: Int, baseSeed: UInt32) -> Double {
            var sum = 0.0, amp = 0.5, freq = 1.0, norm = 0.0
            for o in 0..<octaves {
                sum += valueNoise2D(x * freq, z * freq, baseSeed &+ UInt32(o * 997)) * amp
                norm += amp
                freq *= 2.03
                amp *= 0.5
            }
            return norm > 0 ? (sum / norm) : 0.0
        }

        func ridged(_ x: Double, _ z: Double, octaves: Int, baseSeed: UInt32) -> Double {
            var sum = 0.0, amp = 0.5, freq = 1.0, norm = 0.0
            for o in 0..<octaves {
                let n = valueNoise2D(x * freq, z * freq, baseSeed &+ UInt32(o * 1301)) * 2.0 - 1.0
                let r = 1.0 - abs(n)
                sum += (r * r) * amp
                norm += amp
                freq *= 2.1
                amp *= 0.48
            }
            return norm > 0 ? (sum / norm) : 0.0
        }

        func sampleHeight(nx: Double, nz: Double) -> Double {
            // nx, nz in [-1, 1]
            let rad = sqrt(nx * nx + nz * nz)
            // Soft island edge envelope so terrain sits neatly as a sculptural landscape block
            let edgeFade = max(0.0, min(1.0, 1.0 - pow(max(0.0, rad - 0.55) / 0.65, 2.0)))

            switch style {
            case .alpinePeaks:
                // Dramatic twin alpine ridges with carved glacial valley trough in the foreground (+Z)
                let valley = max(0.0, 1.0 - exp(-pow((nx - 0.12) * 2.2, 2.0) - pow((nz - 0.42) * 2.1, 2.0)))
                let ridge = ridged(nx * 2.2 + 3.1, nz * 2.2 - 1.7, octaves: 5, baseSeed: seed)
                let detail = fbm(nx * 5.0, nz * 5.0, octaves: 3, baseSeed: seed &+ 73) * 0.18
                let backBias = max(0.15, min(1.0, 0.72 - nz * 0.42))
                return max(0.0, (pow(ridge, 1.45) * backBias * valley + detail * edgeFade) * edgeFade) * maxH

            case .canyonMesa:
                let base = fbm(nx * 2.4 + 1.3, nz * 2.4 + 2.7, octaves: 4, baseSeed: seed)
                // Stepped sandstone mesa terraces
                let levels = 4.0
                let stepped = (floor(base * levels) + pow((base * levels).truncatingRemainder(dividingBy: 1.0), 3.0)) / levels
                let canyonCut = abs(nx + 0.18 * sin(nz * 3.0))
                let gorge = min(1.0, max(0.0, (canyonCut - 0.14) / 0.25))
                return max(0.0, stepped * gorge * edgeFade) * maxH

            case .rollingHills:
                let h0 = fbm(nx * 1.9 + 4.2, nz * 1.9 - 2.3, octaves: 4, baseSeed: seed)
                let h1 = fbm(nx * 4.5, nz * 4.5, octaves: 2, baseSeed: seed &+ 211) * 0.12
                return max(0.0, (pow(h0, 1.3) + h1) * edgeFade) * maxH * 0.65

            case .volcanicCrater:
                let cone = exp(-pow(rad * 1.95, 2.0))
                let crater = exp(-pow(rad * 5.2, 2.0)) * 0.48
                let rough = ridged(nx * 3.5, nz * 3.5, octaves: 4, baseSeed: seed) * 0.22 * cone
                return max(0.0, (cone - crater + rough) * edgeFade) * maxH
            }
        }

        let cols = res + 1
        var positions: [SIMD3<Double>] = []
        positions.reserveCapacity(cols * cols + (skirtBase ? cols * 4 : 0))
        var heights = [Double](repeating: 0.0, count: cols * cols)

        for iz in 0..<cols {
            let fz = Double(iz) / Double(res)
            let z = (fz - 0.5) * d
            let nz = fz * 2.0 - 1.0
            for ix in 0..<cols {
                let fx = Double(ix) / Double(res)
                let x = (fx - 0.5) * w
                let nx = fx * 2.0 - 1.0
                let y = sampleHeight(nx: nx, nz: nz)
                heights[iz * cols + ix] = y
                positions.append(SIMD3<Double>(x, y, z))
            }
        }

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceMaterialSlots: [UInt32] = []
        let quadTotal = res * res
        faceCounts.reserveCapacity(quadTotal * 2)
        faceIndices.reserveCapacity(quadTotal * 6)
        cornerUVs.reserveCapacity(quadTotal * 6)
        faceMaterialSlots.reserveCapacity(quadTotal * 2)

        func classifyBiome(avgY: Double, normalY: Double) -> UInt32 {
            let relH = avgY / max(maxH, 1e-4)
            switch style {
            case .alpinePeaks:
                if relH > 0.54 && normalY > 0.52 { return 2 } // High altitude snow cap
                if normalY < 0.78 || relH > 0.36 { return 1 } // Steep granite cliffs
                return 0 // Lush valley floor
            case .canyonMesa:
                if relH > 0.65 { return 2 }
                if normalY < 0.80 { return 1 }
                return 0
            case .rollingHills:
                if relH > 0.72 { return 2 }
                if normalY < 0.82 { return 1 }
                return 0
            case .volcanicCrater:
                if relH > 0.68 { return 2 }
                if normalY < 0.84 || relH > 0.25 { return 1 }
                return 0
            }
        }

        // Emit triangulated terrain surface (outward +Y CCW) so steep slopes never fail quad planarity
        for iz in 0..<res {
            let v0 = Float(iz) / Float(res), v1 = Float(iz + 1) / Float(res)
            for ix in 0..<res {
                let u0 = Float(ix) / Float(res), u1 = Float(ix + 1) / Float(res)
                let i00 = UInt32(iz * cols + ix)
                let i10 = UInt32(iz * cols + ix + 1)
                let i11 = UInt32((iz + 1) * cols + ix + 1)
                let i01 = UInt32((iz + 1) * cols + ix)

                let p00 = positions[Int(i00)], p10 = positions[Int(i10)]
                let p11 = positions[Int(i11)], p01 = positions[Int(i01)]

                // Triangle 1: (i00, i01, i11) -> +Y normal
                let n1 = simd_normalize(simd_cross(p01 - p00, p11 - p00))
                let slot1 = classifyBiome(avgY: (p00.y + p01.y + p11.y) / 3.0, normalY: n1.y)
                faceCounts.append(3)
                faceMaterialSlots.append(slot1)
                faceIndices.append(contentsOf: [i00, i01, i11])
                cornerUVs.append(contentsOf: [SIMD2<Float>(u0, v0), SIMD2<Float>(u0, v1), SIMD2<Float>(u1, v1)])

                // Triangle 2: (i00, i11, i10) -> +Y normal
                let n2 = simd_normalize(simd_cross(p11 - p00, p10 - p00))
                let slot2 = classifyBiome(avgY: (p00.y + p11.y + p10.y) / 3.0, normalY: n2.y)
                faceCounts.append(3)
                faceMaterialSlots.append(slot2)
                faceIndices.append(contentsOf: [i00, i11, i10])
                cornerUVs.append(contentsOf: [SIMD2<Float>(u0, v0), SIMD2<Float>(u1, v1), SIMD2<Float>(u1, v0)])
            }
        }

        // Optional clean architectural diorama base skirt down to Y = -0.35
        if skirtBase {
            let skirtY = -max(0.2, maxH * 0.12)
            func emitSkirtEdge(_ topIndices: [UInt32]) {
                var botIndices: [UInt32] = []
                botIndices.reserveCapacity(topIndices.count)
                for ti in topIndices {
                    let p = positions[Int(ti)]
                    botIndices.append(UInt32(positions.count))
                    positions.append(SIMD3<Double>(p.x, skirtY, p.z))
                }
                for i in 0..<(topIndices.count - 1) {
                    let t0 = topIndices[i], t1 = topIndices[i + 1]
                    let b0 = botIndices[i], b1 = botIndices[i + 1]
                    faceCounts.append(3); faceMaterialSlots.append(1)
                    faceIndices.append(contentsOf: [t0, b0, b1])
                    cornerUVs.append(contentsOf: [SIMD2<Float>(0, 1), SIMD2<Float>(0, 0), SIMD2<Float>(1, 0)])
                    faceCounts.append(3); faceMaterialSlots.append(1)
                    faceIndices.append(contentsOf: [t0, b1, t1])
                    cornerUVs.append(contentsOf: [SIMD2<Float>(0, 1), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1)])
                }
            }
            // Front (+Z, left-to-right), Right (+X, front-to-back), Back (-Z, right-to-left), Left (-X, back-to-front)
            emitSkirtEdge((0..<cols).map { UInt32(res * cols + $0) })
            emitSkirtEdge((0..<cols).reversed().map { UInt32($0 * cols + res) })
            emitSkirtEdge((0..<cols).reversed().map { UInt32($0) })
            emitSkirtEdge((0..<cols).map { UInt32($0 * cols) })
        }

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceMaterialSlots: faceMaterialSlots,
            allowReadOnlyFallback: true
        ).get()
        if !built.mesh.isReadOnlyPreview {
            let allFaces = built.mesh.faces.map(\.id)
            return (try? built.mesh.setFaceAttributes(faceIDs: allFaces, smooth: true).get().mesh) ?? built.mesh
        }
        return built.mesh
    }
}
